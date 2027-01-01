import 'dart:async';
import 'dart:convert';

import 'package:pinenacl/x25519.dart';
import 'package:url_launcher/url_launcher.dart';

import '../chain/base58.dart';
import '../connect_request.dart';
import '../errors.dart';
import '../wallet_connector.dart';

/// Phantom, over its own deep links.
///
/// Not WalletConnect: Phantom never offered it, so a picker that assumes a
/// relay opens Phantom to a screen that does nothing. This speaks the
/// protocol Phantom publishes instead, which is a browser-style hand-off
/// with an encrypted envelope either way.
///
/// How it works, because the shape is unusual: this app makes an X25519
/// keypair, sends the public half in a link, and Phantom answers with its
/// own plus a payload sealed to the shared secret. Every later request is
/// sealed the same way, so nothing between the two apps can read or forge
/// one.
class PhantomWalletConnector implements WalletConnector {
  PhantomWalletConnector({
    required this.redirectScheme,
    this.cluster = 'mainnet-beta',
    this.appUrl = 'https://reclack.com',
  });

  /// Where Phantom sends the answer: your app's own scheme, as
  /// "yourapp://phantom". It must be a link your app already handles.
  final String redirectScheme;

  /// mainnet-beta, devnet or testnet.
  final String cluster;

  /// The site Phantom shows on its approval screen.
  final String appUrl;

  static const _base = 'https://phantom.app/ul/v1';

  final _connections = StreamController<WalletConnection?>.broadcast();
  final _pending = <String, Completer<Map<String, dynamic>>>{};

  PrivateKey? _secret;
  Box? _shared;
  String? _session;
  String? _address;

  @override
  Stream<WalletConnection?> get connections => _connections.stream;

  @override
  String get name => 'Phantom';

  @override
  String? get address => _address;

  @override
  ChainFamily get family => ChainFamily.svm;

  @override
  String? get chain => _address == null ? null : 'solana:$cluster';

  @override
  Future<WalletConnection> connect({bool fresh = false}) async {
    if (fresh) await disconnect();
    if (_address != null && _shared != null) return _current()!;

    final secret = PrivateKey.generate();
    _secret = secret;

    final answer = await _open('connect', {
      'app_url': appUrl,
      'dapp_encryption_public_key': encodeBase58(
        secret.publicKey.toUint8List(),
      ),
      'cluster': cluster,
      'redirect_link': '$redirectScheme/connect',
    }, sealed: false);

    // The reply is sealed to a secret only these two keys can make, so a
    // link somebody else sends this app cannot open a session in it.
    final theirs = answer['phantom_encryption_public_key'] as String?;
    final nonce = answer['nonce'] as String?;
    final data = answer['data'] as String?;
    if (theirs == null || nonce == null || data == null) {
      throw const WalletKitException(
        WalletKitReason.walletRejected,
        'Phantom did not complete the connection.',
      );
    }

    final box = Box(
      myPrivateKey: secret,
      theirPublicKey: PublicKey(_bytes(theirs)),
    );
    final opened = _open58(box, nonce, data);

    _shared = box;
    _session = opened['session'] as String?;
    _address = opened['public_key'] as String?;
    if (_address == null || _session == null) {
      throw const WalletKitException(
        WalletKitReason.walletRejected,
        'Phantom returned no account.',
      );
    }

    final connection = _current()!;
    _connections.add(connection);
    return connection;
  }

  @override
  Future<void> disconnect() async {
    _secret = null;
    _shared = null;
    _session = null;
    _address = null;
    _connections.add(null);
  }

  @override
  Future<String> signPersonalMessage(String message) async {
    final box = _shared;
    final session = _session;
    if (box == null || session == null) {
      throw const WalletKitException(
        WalletKitReason.walletNotConnected,
        'Connect Phantom before signing.',
      );
    }

    final payload = _seal(box, {
      'session': session,
      'message': encodeBase58(utf8.encode(message)),
      'display': 'utf8',
    });

    final answer = await _open('signMessage', {
      'dapp_encryption_public_key': encodeBase58(
        _secret!.publicKey.toUint8List(),
      ),
      'nonce': payload.nonce,
      'payload': payload.data,
      'redirect_link': '$redirectScheme/sign',
    }, sealed: false);

    final nonce = answer['nonce'] as String?;
    final data = answer['data'] as String?;
    if (nonce == null || data == null) {
      throw const WalletKitException(
        WalletKitReason.walletRejected,
        'Phantom did not return a signature.',
      );
    }

    final opened = _open58(box, nonce, data);
    final signature = opened['signature'] as String?;
    if (signature == null || signature.isEmpty) {
      throw const WalletKitException(
        WalletKitReason.walletRejected,
        'Phantom did not return a signature.',
      );
    }
    return signature;
  }

  /// Phantom is Solana, and nothing here settles there yet.
  @override
  Future<String> sendTransaction({
    required String to,
    required String data,
    String? value,
  }) async => throw const WalletKitException(
    WalletKitReason.unsupported,
    'Paying from Solana is not supported yet.',
  );

  @override
  Future<String> ethCall({required String to, required String data}) async =>
      throw const WalletKitException(
        WalletKitReason.unsupported,
        'Solana does not answer eth_call.',
      );

  @override
  Future<Map<String, dynamic>?> receipt(String hash) async => null;

  @override
  Future<void> dispose() async {
    await _connections.close();
  }

  /// Hands the answer back to whichever request is waiting for it.
  ///
  /// Call this from wherever your app receives incoming links. A link for a
  /// request nobody is waiting on is dropped rather than acted on: an app
  /// that acts on any link it is sent is an app anybody can drive.
  bool complete(Uri uri) {
    final waiting = _pending.remove(uri.pathSegments.lastOrNull ?? '');
    if (waiting == null || waiting.isCompleted) return false;

    final error = uri.queryParameters['errorMessage'];
    if (error != null) {
      waiting.completeError(
        WalletKitException(WalletKitReason.walletRejected, error),
      );
      return true;
    }
    waiting.complete(uri.queryParameters);
    return true;
  }

  WalletConnection? _current() {
    final a = _address;
    if (a == null) return null;
    return WalletConnection(
      address: a,
      chain: 'solana:$cluster',
      family: ChainFamily.svm,
      connector: name,
    );
  }

  /// Opens one request and waits for its answer.
  Future<Map<String, dynamic>> _open(
    String method,
    Map<String, String> params, {
    required bool sealed,
  }) async {
    final key = method == 'connect' ? 'connect' : 'sign';
    final waiting = Completer<Map<String, dynamic>>();
    _pending[key] = waiting;

    final url = Uri.parse('$_base/$method').replace(queryParameters: params);
    if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
      _pending.remove(key);
      throw const WalletKitException(
        WalletKitReason.walletNotConnected,
        'Phantom could not be opened. Is it installed?',
      );
    }

    // Bounded, because a wallet that never answers leaves a spinner with no
    // end: the person approved it over there and this side waits forever.
    return waiting.future.timeout(
      const Duration(minutes: 2),
      onTimeout: () {
        _pending.remove(key);
        throw const WalletKitException(
          WalletKitReason.walletRejected,
          'Phantom did not answer. Open it and try again.',
        );
      },
    );
  }

  Map<String, dynamic> _open58(Box box, String nonce, String data) {
    final opened = box.decrypt(ByteList(_bytes(data)), nonce: _bytes(nonce));
    return jsonDecode(utf8.decode(opened)) as Map<String, dynamic>;
  }

  ({String nonce, String data}) _seal(Box box, Map<String, dynamic> payload) {
    final nonce = PineNaClUtils.randombytes(24);
    final sealed = box.encrypt(utf8.encode(jsonEncode(payload)), nonce: nonce);
    return (
      nonce: encodeBase58(nonce),
      data: encodeBase58(sealed.cipherText.toUint8List()),
    );
  }

  static Uint8List _bytes(String value) {
    final out = decodeBase58(value);
    if (out == null) {
      throw const WalletKitException(
        WalletKitReason.walletRejected,
        'Phantom sent something this app cannot read.',
      );
    }
    return Uint8List.fromList(out);
  }
}
