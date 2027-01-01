import 'dart:async';

import 'package:reown_core/reown_core.dart';
import 'package:reown_sign/reown_sign.dart';
import 'package:url_launcher/url_launcher.dart';

import '../connect_request.dart';
import '../errors.dart';
import '../wallet_connector.dart';

/// WalletConnect, paired straight to the wallet somebody already chose.
///
/// The relay client, not AppKit's modal. AppKit owns a wallet picker, so
/// choosing MetaMask in our sheet opened a second sheet to choose it again.
/// The browser package has the same note beside `showQrModal: false`: the
/// bundled modal is a second design to keep in step with ours, and most of
/// the weight.
///
/// So this takes the pairing uri the relay hands back and deep-links the
/// chosen wallet with it, which is the whole of what AppKit's sheet was
/// doing after the tap.
class WalletConnectConnector implements WalletConnector {
  WalletConnectConnector({
    required this.projectId,
    required this.identity,
    required this.walletScheme,
    required this.walletName,
    this.chainId = 8453,
  });

  final String projectId;
  final WalletAppIdentity identity;

  /// The wallet's own scheme, as `metamask://`. Empty opens nothing and
  /// leaves the pairing for a wallet that is watching the relay already.
  final String walletScheme;

  final String walletName;
  final int chainId;

  /// How long the relay has to hand back a pairing.
  ///
  /// Not somebody's wait: reaching the relay happens before anybody is
  /// asked to do anything, so a relay that never answers is a failure
  /// rather than a person taking their time. Approving in the wallet is
  /// their wait, and it is never timed.
  static const relayTimeout = Duration(seconds: 12);

  final _connections = StreamController<WalletConnection?>.broadcast();

  ReownSignClient? _sign;
  SessionData? _session;

  @override
  Stream<WalletConnection?> get connections => _connections.stream;

  @override
  String get name => walletName;

  @override
  ChainFamily get family => ChainFamily.evm;

  @override
  String? get address {
    final accounts = _session?.namespaces['eip155']?.accounts ?? const [];
    if (accounts.isEmpty) return null;
    // CAIP-10: eip155:8453:0xabc...
    return accounts.first.split(':').last.toLowerCase();
  }

  @override
  String? get chain => _session == null ? null : 'eip155:$chainId';

  @override
  Future<WalletConnection> connect({bool fresh = false}) async {
    if (fresh) await disconnect();
    if (!fresh && address != null) return _current()!;

    final sign = await _client();

    final response = await sign
        .connect(
          optionalNamespaces: {
            'eip155': RequiredNamespace(
              chains: ['eip155:$chainId'],
              methods: const [
                'personal_sign',
                'eth_sendTransaction',
                'eth_signTypedData_v4',
              ],
              events: const ['chainChanged', 'accountsChanged'],
            ),
          },
        )
        .timeout(
          relayTimeout,
          onTimeout: () => throw const WalletKitException(
            WalletKitReason.unavailable,
            'Could not reach the connection service. Check your network '
            'and try again.',
          ),
        );

    final uri = response.uri;
    if (uri == null) {
      throw const WalletKitException(
        WalletKitReason.unavailable,
        'The connection service returned no pairing.',
      );
    }

    await _open(uri);

    // Unbounded on purpose: what happens now is somebody reading an
    // approval screen, and a timer on that is a timer on a person.
    final session = await response.session.future;
    _session = session;

    final connection = _current();
    if (connection == null) {
      throw WalletKitException(
        WalletKitReason.walletRejected,
        '$walletName returned no account.',
      );
    }
    _connections.add(connection);
    return connection;
  }

  /// Hands the pairing to the wallet the person picked.
  ///
  /// `wc?uri=` is the form every WalletConnect wallet registers. A wallet
  /// with no scheme in the catalogue is left to find the pairing itself,
  /// which is what a desktop wallet watching the relay already does.
  Future<void> _open(Uri uri) async {
    if (walletScheme.isEmpty) return;

    final link = Uri.parse(
      '${walletScheme}wc?uri=${Uri.encodeComponent(uri.toString())}',
    );
    try {
      await launchUrl(link, mode: LaunchMode.externalApplication);
    } on Object {
      throw WalletKitException(
        WalletKitReason.walletNotConnected,
        '$walletName could not be opened. Is it installed?',
      );
    }
  }

  @override
  Future<void> disconnect() async {
    final session = _session;
    final sign = _sign;
    if (session != null && sign != null) {
      try {
        await sign.disconnect(
          topic: session.topic,
          reason: const ReownSignError(
            code: 6000,
            message: 'User disconnected',
          ),
        );
      } on Object {
        // Already gone, or the relay is unreachable. Nothing to undo.
      }
    }
    _session = null;
    _connections.add(null);
  }

  @override
  Future<String> signPersonalMessage(String message) async {
    final from = address;
    if (from == null) {
      throw WalletKitException(
        WalletKitReason.walletNotConnected,
        'Connect $walletName before signing.',
      );
    }

    // Order is message first, address second. Reversed, a wallet signs the
    // address and the engine recovers somebody else.
    return _request('personal_sign', [message, from]);
  }

  @override
  Future<String> sendTransaction({
    required String to,
    required String data,
    String? value,
  }) async {
    final from = address;
    if (from == null) {
      throw WalletKitException(
        WalletKitReason.walletNotConnected,
        'Connect $walletName before paying.',
      );
    }

    return _request('eth_sendTransaction', [
      {'from': from, 'to': to, 'data': data, 'value': ?value},
    ]);
  }

  @override
  Future<String> ethCall({required String to, required String data}) async =>
      throw const WalletKitException(
        WalletKitReason.unsupported,
        'Read the chain through a node, not the wallet.',
      );

  @override
  Future<Map<String, dynamic>?> receipt(String hash) async => null;

  @override
  Future<void> dispose() async {
    await _connections.close();
  }

  Future<String> _request(String method, List<dynamic> params) async {
    final session = _session;
    final sign = _sign;
    if (session == null || sign == null) {
      throw WalletKitException(
        WalletKitReason.walletNotConnected,
        'Connect $walletName first.',
      );
    }

    // The wallet is another app: it has to be in front of the person
    // before they can approve anything.
    await _openWallet();

    try {
      final answer = await sign.request(
        topic: session.topic,
        chainId: 'eip155:$chainId',
        request: SessionRequestParams(method: method, params: params),
      );
      if (answer is! String || answer.isEmpty) {
        throw WalletKitException(
          WalletKitReason.walletRejected,
          '$walletName returned nothing.',
        );
      }
      return answer;
    } on WalletKitException {
      rethrow;
    } on Object {
      throw WalletKitException(
        WalletKitReason.walletRejected,
        'The request was not approved in $walletName.',
      );
    }
  }

  Future<void> _openWallet() async {
    if (walletScheme.isEmpty) return;
    try {
      await launchUrl(
        Uri.parse(walletScheme),
        mode: LaunchMode.externalApplication,
      );
    } on Object {
      // The request still goes over the relay; the wallet may be open.
    }
  }

  WalletConnection? _current() {
    final a = address;
    if (a == null) return null;
    return WalletConnection(
      address: a,
      chain: 'eip155:$chainId',
      connector: walletName,
    );
  }

  Future<ReownSignClient> _client() async {
    final existing = _sign;
    if (existing != null) return existing;

    final sign = await ReownSignClient.createInstance(
      projectId: projectId,
      metadata: PairingMetadata(
        name: identity.name,
        description: identity.description,
        url: identity.url,
        icons: identity.icons,
        redirect: Redirect(
          native: identity.nativeScheme,
          universal: identity.universalLink,
        ),
      ),
    );
    _sign = sign;
    return sign;
  }
}
