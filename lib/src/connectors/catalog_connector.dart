import 'dart:async';

import 'package:flutter/widgets.dart';

import '../catalog.dart';
import '../connect_request.dart';
import '../errors.dart';
import '../theme.dart';
import '../wallet_connector.dart';
import 'picker.dart';
import 'coinbase_connector.dart';
import 'phantom_connector.dart';
import 'walletconnect_connector.dart';

/// Asks which wallet, then speaks whatever that wallet speaks.
///
/// One connector in front of several, because no single protocol reaches
/// them all: Coinbase ended WalletConnect support and Phantom never offered
/// it, so a kit built on one relay opens two of the most-held wallets to a
/// screen that does nothing.
///
/// What this adds over picking a connector by hand is that the choice is
/// made from the catalogue rather than from a constant: a wallet that
/// changes transport is a row on the server, not an app release.
class CatalogConnector implements WalletConnector {
  CatalogConnector({
    required this.catalog,
    required this.context,
    required this.identity,
    required this.redirectScheme,
    this.walletConnectProjectId,
    this.chainId,
    this.solanaCluster = 'mainnet-beta',
    this.rpcUrl,
    this.theme = const WalletKitTheme(),
    this.only,
  });

  /// Where the wallet list comes from.
  final WalletCatalog catalog;

  /// The context the picker is shown in. A function, because the picker
  /// outlives the screen that opened it.
  final BuildContext Function() context;

  /// How this app introduces itself in a wallet's approval prompt.
  final WalletAppIdentity identity;

  /// Your app's own scheme, as "yourapp://". The wallets that hand back
  /// over a link need somewhere to hand back to.
  final String redirectScheme;

  /// Needed only for the wallets that use WalletConnect.
  final String? walletConnectProjectId;

  final int? chainId;
  final String solanaCluster;

  /// Where to read the chain, for the wallets that do not answer questions
  /// themselves. The networks table holds one per chain; it is passed in
  /// because the API withholds it, a provider url carrying a key.
  final String? rpcUrl;
  final WalletKitTheme theme;

  /// Restricts the picker to one family, where a checkout settles on one.
  final ChainFamily? only;

  final _connections = StreamController<WalletConnection?>.broadcast();

  WalletConnector? _chosen;

  /// The wallet in hand, for an app that wants to name it.
  CatalogWallet? get wallet => _wallet;
  CatalogWallet? _wallet;

  @override
  Stream<WalletConnection?> get connections => _connections.stream;

  @override
  String get name => _chosen?.name ?? _wallet?.name ?? 'Wallet';

  @override
  String? get address => _chosen?.address;

  @override
  String? get chain => _chosen?.chain;

  @override
  ChainFamily get family => _chosen?.family ?? only ?? ChainFamily.evm;

  @override
  Future<WalletConnection> connect({bool fresh = false}) async {
    if (!fresh && _chosen?.address != null) {
      return WalletConnection(
        address: _chosen!.address!,
        chain: _chosen!.chain ?? '',
        family: _chosen!.family,
        connector: _chosen!.name,
      );
    }
    if (fresh) await disconnect();

    final wallets = await catalog.fetch();
    final installed = await installedWallets(wallets);

    final chosen = await showWalletPicker(
      context(),
      wallets: wallets,
      installed: installed,
      family: only,
      theme: theme,
    );
    if (chosen == null) {
      // Dismissing the sheet is a choice, not a fault.
      throw const WalletKitException(
        WalletKitReason.walletRejected,
        'No wallet was chosen.',
      );
    }

    _wallet = chosen;
    _chosen = _connectorFor(chosen);

    try {
      final connection = await _chosen!.connect(fresh: fresh);
      _connections.add(connection);
      return connection;
    } on WalletKitException catch (e) {
      // Named, because "could not be reached" on a screen with six wallets
      // on it does not say which one failed or why, and that is the only
      // thing worth knowing at this point.
      throw WalletKitException(e.reason, '${chosen.name}: ${e.message}');
    } on Object catch (e) {
      throw WalletKitException(
        WalletKitReason.walletNotConnected,
        '${chosen.name} could not be connected: $e',
      );
    }
  }

  /// Builds the connector this wallet actually speaks.
  ///
  /// Refused rather than guessed where the transport is one this build does
  /// not have: opening a wallet that cannot answer is the failure nobody
  /// can diagnose from the outside.
  WalletConnector _connectorFor(CatalogWallet wallet) {
    switch (wallet.transport) {
      case WalletTransport.coinbase:
        // Their SDK needs a link the app owns, not a scheme: it drives
        // the round trip itself and hands the answer back over this.
        return CoinbaseWalletConnector(
          callback: Uri.parse(identity.universalLink),
          chainId: chainId ?? 8453,
          rpcUrl: rpcUrl,
        );

      case WalletTransport.phantom:
        return PhantomWalletConnector(
          redirectScheme: redirectScheme,
          cluster: solanaCluster,
          appUrl: identity.url,
        );

      case WalletTransport.walletConnect:
        final projectId = walletConnectProjectId;
        if (projectId == null || projectId.isEmpty) {
          throw const WalletKitException(
            WalletKitReason.walletNotConnected,
            'This wallet needs a WalletConnect project id.',
          );
        }
        // The relay client, not AppKit: its modal is a second wallet
        // picker, and somebody who has already chosen a wallet in ours
        // should not be asked again.
        return WalletConnectConnector(
          projectId: projectId,
          identity: identity,
          walletScheme: wallet.scheme,
          walletName: wallet.name,
          chainId: chainId ?? 8453,
        );

      case WalletTransport.unknown:
        throw WalletKitException(
          WalletKitReason.unsupported,
          '${wallet.name} cannot be connected from this app yet.',
        );
    }
  }

  /// Hands an incoming link to whichever connector is waiting for one.
  ///
  /// Call it from wherever your app receives links. WalletConnect answers
  /// over its own relay and needs nothing here; the two deep-link wallets
  /// do.
  /// Only Phantom needs this: WalletConnect answers over its own relay,
  /// and Coinbase's SDK catches its own callback natively.
  bool complete(Uri uri) => switch (_chosen) {
    final PhantomWalletConnector p => p.complete(uri),
    _ => false,
  };

  @override
  Future<void> disconnect() async {
    await _chosen?.disconnect();
    _chosen = null;
    _wallet = null;
    _connections.add(null);
  }

  @override
  Future<String> signPersonalMessage(String message) =>
      _required().signPersonalMessage(message);

  @override
  Future<String> sendTransaction({
    required String to,
    required String data,
    String? value,
  }) => _required().sendTransaction(to: to, data: data, value: value);

  @override
  Future<String> ethCall({required String to, required String data}) =>
      _required().ethCall(to: to, data: data);

  @override
  Future<Map<String, dynamic>?> receipt(String hash) =>
      _required().receipt(hash);

  @override
  Future<void> dispose() async {
    await _chosen?.dispose();
    await _connections.close();
  }

  WalletConnector _required() {
    final connector = _chosen;
    if (connector == null) {
      throw const WalletKitException(
        WalletKitReason.walletNotConnected,
        'Choose a wallet first.',
      );
    }
    return connector;
  }
}
