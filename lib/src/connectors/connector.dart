import 'package:flutter/widgets.dart';

import '../connect_request.dart';
import '../wallet_connector.dart';
import 'reown_connector.dart';

/// Reclack's own WalletConnect project id, the same one the browser
/// package ships.
///
/// A public value, not a secret: it identifies Reclack to the relay, which
/// is why a merchant does not have to register for one. Pass your own where
/// you would rather the relay saw your app's name.
const defaultWalletConnectProjectId = '9bb122bca7ef21f2c2110494ad9ad559';

/// The wallet layer, with no third-party name in your code.
///
/// Reclack connects wallets over WalletConnect today. That is an
/// implementation detail of this package, not something your app should
/// have to import or name: this is the type you construct, and swapping
/// what is underneath is our problem rather than yours.
///
/// An app that already connects wallets its own way implements
/// [WalletConnector] instead and skips this entirely.
class ReclackConnector implements WalletConnector {
  ReclackConnector({
    required WalletAppIdentity identity,
    required BuildContext Function() context,
    String walletConnectProjectId = defaultWalletConnectProjectId,
    ConnectRequest request = const ConnectRequest(),
  }) : _request = request,
       _inner = ReownWalletConnector(
         projectId: walletConnectProjectId,
         identity: identity,
         context: context,
         namespace: request.family.namespace,
         requiredChainId: request.chainId,
       );

  final ReownWalletConnector _inner;
  final ConnectRequest _request;

  /// What this connector was asked for.
  ConnectRequest get request => _request;

  /// The connector underneath, for the rare caller that needs something
  /// only it exposes. Using it ties your code to today's implementation.
  ReownWalletConnector get underlying => _inner;

  @override
  String get name => _inner.name;

  @override
  String? get address => _inner.address;

  @override
  String? get chain => _inner.chain;

  @override
  ChainFamily get family => _inner.family;

  @override
  Stream<WalletConnection?> get connections => _inner.connections;

  @override
  Future<WalletConnection> connect({bool fresh = false}) =>
      _inner.connect(fresh: fresh);

  @override
  Future<void> disconnect() => _inner.disconnect();

  @override
  Future<String> signPersonalMessage(String message) =>
      _inner.signPersonalMessage(message);

  @override
  Future<String> sendTransaction({
    required String to,
    required String data,
    String? value,
  }) => _inner.sendTransaction(to: to, data: data, value: value);

  @override
  Future<String> ethCall({required String to, required String data}) =>
      _inner.ethCall(to: to, data: data);

  @override
  Future<Map<String, dynamic>?> receipt(String hash) => _inner.receipt(hash);

  @override
  Future<void> dispose() => _inner.dispose();
}
