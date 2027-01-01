import 'dart:async';
import 'dart:convert';

import 'package:coinbase_wallet_sdk/account.dart';
import 'package:coinbase_wallet_sdk/action.dart';
import 'package:coinbase_wallet_sdk/coinbase_wallet_sdk.dart';
import 'package:coinbase_wallet_sdk/configuration.dart';
import 'package:coinbase_wallet_sdk/request.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart' show PlatformException;

import '../connect_request.dart';
import '../errors.dart';
import '../wallet_connector.dart';

/// Coinbase Wallet, over Coinbase's own SDK.
///
/// Not WalletConnect, which they stopped supporting, and not a hand-rolled
/// client either. Their Mobile Wallet Protocol is an encrypted envelope
/// inside a structured payload; a client written from the shape of the
/// problem rather than from their specification opens their app to a blank
/// screen, which is exactly what the first attempt here did. Their own
/// client knows the format, so it writes it.
///
/// What it costs is a native dependency and two pieces of per-app setup
/// that no package can do on the host's behalf:
///
///  * iOS: `cbwallet` in `LSApplicationQueriesSchemes`, and a universal
///    link the app owns, passed as [callback].
///  * Android: the same link as the app's domain, and `org.toshi`
///    queryable in the manifest.
class CoinbaseWalletConnector implements WalletConnector {
  CoinbaseWalletConnector({
    required this.callback,
    this.chainId = 8453,
    this.rpcUrl,
    Dio? dio,
  }) : _dio = dio ?? Dio();

  /// Where Coinbase hands the answer back: a universal link your app owns,
  /// as `https://wallet.yourapp.com/`. Their SDK drives the round trip, so
  /// nothing here has to catch the incoming link.
  final Uri callback;

  final int chainId;

  /// Where to read the chain. Their SDK carries requests a wallet signs,
  /// not questions a node answers, so a balance needs a node.
  final String? rpcUrl;

  final Dio _dio;
  final _connections = StreamController<WalletConnection?>.broadcast();
  final _sdk = CoinbaseWalletSDK.shared;

  String? _address;

  @override
  Stream<WalletConnection?> get connections => _connections.stream;

  @override
  String get name => 'Coinbase Wallet';

  @override
  String? get address => _address;

  @override
  ChainFamily get family => ChainFamily.evm;

  @override
  String? get chain => _address == null ? null : 'eip155:$chainId';

  /// Configured once per process, not once per connector.
  ///
  /// Their SDK is a singleton behind a platform channel and throws on a
  /// second configure. The picker builds a fresh connector for every
  /// attempt, so an instance flag guards nothing: the second attempt is a
  /// new object in front of the same SDK, which is what turned "cancel and
  /// try again" into a PlatformException.
  static Future<void>? _ready;

  /// Configures their SDK, once. Safe to call repeatedly.
  Future<void> initialize() async {
    try {
      await (_ready ??= _configure());
    } on Object {
      // A failed configure is not remembered: the next attempt should get
      // to try rather than replay the same error out of a cache forever.
      _ready = null;
      rethrow;
    }
  }

  Future<void> _configure() async {
    try {
      await _sdk.configure(
        Configuration(
          ios: IOSConfiguration(
            host: Uri.parse('cbwallet://wsegue'),
            callback: callback,
          ),
          android: AndroidConfiguration(domain: callback),
        ),
      );
    } on PlatformException catch (e) {
      // Already configured is the state being asked for, so it is not a
      // failure: a host app that set their SDK up itself gets to keep its
      // own callback, and this connector does not fight it.
      final already = e.message?.contains('only once') ?? false;
      if (!already) rethrow;
    }
  }

  /// Whether the wallet is on this phone, as their SDK reports it. More
  /// reliable than probing the scheme, which another app can register.
  Future<bool> get installed async {
    await initialize();
    return _sdk.isAppInstalled();
  }

  @override
  Future<WalletConnection> connect({bool fresh = false}) async {
    await initialize();
    if (fresh) await disconnect();

    if (!fresh && _address != null && await _sdk.isConnected()) {
      return _current()!;
    }

    // The handshake carries its first request with it, so connecting and
    // reading the account are one trip to the wallet rather than two.
    final results = await _sdk.initiateHandshake([
      const Action(method: 'eth_requestAccounts', paramsJson: '{}'),
    ]);

    final first = results.isEmpty ? null : results.first;
    _refuseOn(first?.error);

    _address = first?.account?.address.toLowerCase();
    if (_address == null) {
      throw const WalletKitException(
        WalletKitReason.walletRejected,
        'Coinbase Wallet returned no account.',
      );
    }

    final connection = _current()!;
    _connections.add(connection);
    return connection;
  }

  @override
  Future<void> disconnect() async {
    if (_ready != null) {
      try {
        await _sdk.resetSession();
      } on Object {
        // Already gone. Nothing to undo.
      }
    }
    _address = null;
    _connections.add(null);
  }

  @override
  Future<String> signPersonalMessage(String message) async {
    final from = _requireAddress('signing');

    // Order is message first, address second. Reversed, a wallet signs the
    // address and the engine recovers somebody else.
    return _request('personal_sign', [message, from], 'No signature');
  }

  @override
  Future<String> sendTransaction({
    required String to,
    required String data,
    String? value,
  }) async {
    final from = _requireAddress('paying');

    return _request('eth_sendTransaction', [
      {'from': from, 'to': to, 'data': data, 'value': ?value},
    ], 'No transaction');
  }

  /// Reading the chain goes through a node, never the wallet: a balance is
  /// a question with an answer, and a prompt in front of one teaches people
  /// to approve things without reading them.
  @override
  Future<String> ethCall({required String to, required String data}) async {
    final url = rpcUrl;
    if (url == null || url.isEmpty) {
      throw const WalletKitException(
        WalletKitReason.unsupported,
        'Give this connector an rpcUrl to read the chain.',
      );
    }

    try {
      final response = await _dio.post<Map<String, dynamic>>(
        url,
        data: {
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'eth_call',
          'params': [
            {'to': to, 'data': data},
            'latest',
          ],
        },
      );
      final result = response.data?['result'];
      return result is String ? result : '0x';
    } on Object {
      // An unreachable node is not a failed connection: a balance nobody
      // could read is empty rather than an error on a connect screen.
      return '0x';
    }
  }

  @override
  Future<Map<String, dynamic>?> receipt(String hash) async => null;

  @override
  Future<void> dispose() async {
    await _connections.close();
  }

  Future<String> _request(
    String method,
    List<dynamic> params,
    String missing,
  ) async {
    final results = await _sdk.makeRequest(
      Request(
        account: Account(chain: 'eth', networkId: chainId, address: _address!),
        actions: [Action(method: method, paramsJson: jsonEncode(params))],
      ),
    );

    final first = results.isEmpty ? null : results.first;
    _refuseOn(first?.error);

    final value = first?.value;
    if (value == null || value.isEmpty) {
      throw WalletKitException(
        WalletKitReason.walletRejected,
        '$missing came back from Coinbase Wallet.',
      );
    }
    // Their SDK answers in JSON, so a signature arrives quoted.
    return value.startsWith('"') && value.endsWith('"')
        ? jsonDecode(value) as String
        : value;
  }

  /// Their refusal, in their words. A wallet that says why is more use to
  /// the person holding it than anything this package could invent.
  void _refuseOn(Object? error) {
    if (error == null) return;
    final message = (error as dynamic).message as String?;
    throw WalletKitException(
      WalletKitReason.walletRejected,
      message == null || message.isEmpty
          ? 'Coinbase Wallet refused the request.'
          : message,
    );
  }

  WalletConnection? _current() {
    final a = _address;
    if (a == null) return null;
    return WalletConnection(
      address: a,
      chain: 'eip155:$chainId',
      connector: name,
    );
  }

  String _requireAddress(String doing) {
    final from = _address;
    if (from == null) {
      throw WalletKitException(
        WalletKitReason.walletNotConnected,
        'Connect Coinbase Wallet before $doing.',
      );
    }
    return from;
  }
}
