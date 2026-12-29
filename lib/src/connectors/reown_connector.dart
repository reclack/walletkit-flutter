import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:reown_appkit/reown_appkit.dart';

import '../errors.dart';
import '../wallet_connector.dart';

/// A [WalletConnector] over Reown AppKit: MetaMask, Coinbase Wallet, Rainbow
/// and the rest of WalletConnect, with AppKit's own picker as the UI.
///
/// Reown is confined to this file. Everything else in the kit talks to the
/// interface, so replacing it is one class rather than a rewrite.
class ReownWalletConnector implements WalletConnector {
  ReownWalletConnector({
    required this.projectId,
    required this.identity,
    required this.context,
    this.requiredChainId,
    this.namespace = 'eip155',
  });

  /// The WalletConnect project id. A public value, not a secret.
  final String projectId;

  /// How the app introduces itself to a wallet, in this package's own type so
  /// a caller never imports Reown to configure it.
  final WalletAppIdentity identity;

  /// AppKit builds its UI from a context, so it needs one that outlives a
  /// screen: pass a navigator key's context, not a widget's.
  final BuildContext Function() context;

  /// The chain this app works on. A wallet sitting on another one is asked
  /// to switch before it signs, because the engine refuses a message that
  /// names a chain it does not use.
  final int? requiredChainId;

  final String namespace;

  ReownAppKitModal? _modal;
  final _connections = StreamController<WalletConnection?>.broadcast();

  @override
  Stream<WalletConnection?> get connections => _connections.stream;

  @override
  String get name => _modal?.session?.peer?.metadata.name ?? 'Wallet';

  @override
  String? get address {
    final value = _modal?.session?.getAddress(namespace);
    return value?.toLowerCase();
  }

  @override
  int? get chainId {
    final raw = _modal?.selectedChain?.chainId ?? _modal?.session?.chainId;
    if (raw == null || raw.isEmpty) return null;
    // AppKit reports CAIP-2 ("eip155:8453") on some services and a bare id on
    // others, so the tail is what gets parsed either way.
    return int.tryParse(raw.split(':').last);
  }

  /// Starts AppKit. Call once, before anything else, with the app running: it
  /// restores a previous wallet session from disk as part of this.
  Future<void> initialize() async {
    if (_modal != null) return;
    final modal = ReownAppKitModal(
      context: context(),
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
    await modal.init();

    modal.onModalConnect.subscribe(_onConnect);
    modal.onModalUpdate.subscribe(_onConnect);
    modal.onModalNetworkChange.subscribe(_onNetworkChange);
    modal.onModalDisconnect.subscribe(_onDisconnect);

    _modal = modal;
    if (address != null) _connections.add(_current());
  }

  /// The AppKit instance, for the screens that want its own widgets: the
  /// network button, the account button, the balance notifier.
  ReownAppKitModal get modal {
    final m = _modal;
    if (m == null) {
      throw WalletKitException(
        WalletKitReason.walletNotConnected,
        'Call initialize() before using the wallet.',
      );
    }
    return m;
  }

  @override
  Future<WalletConnection> connect() async {
    await initialize();
    if (address != null) return _current()!;

    final connected = Completer<WalletConnection>();
    void onConnect(ModalConnect? _) {
      if (!connected.isCompleted && address != null) {
        connected.complete(_current());
      }
    }

    void onError(ModalError? error) {
      if (!connected.isCompleted) {
        connected.completeError(
          WalletKitException(
            WalletKitReason.walletRejected,
            error?.message ?? 'The wallet could not be connected.',
          ),
        );
      }
    }

    modal.onModalConnect.subscribe(onConnect);
    modal.onModalError.subscribe(onError);
    try {
      // Returns when the sheet closes, whether or not anything was picked.
      await modal.openModalView();
      if (address != null) {
        await ensureChain();
        return _current()!;
      }

      // A connection chosen a moment before the sheet closed may still be
      // arriving, so this waits briefly rather than deciding immediately.
      // Past that, the sheet is gone and nobody is connecting: a refusal, and
      // the caller must be told now instead of spinning.
      final connection = await connected.future.timeout(
        const Duration(seconds: 2),
        onTimeout: () => throw WalletKitException(
          WalletKitReason.walletRejected,
          'No wallet was connected.',
        ),
      );
      await ensureChain();
      return _current() ?? connection;
    } finally {
      modal.onModalConnect.unsubscribe(onConnect);
      modal.onModalError.unsubscribe(onError);
    }
  }

  /// Puts the wallet on the app's chain, asking it to switch if it is not.
  ///
  /// A wallet that refuses the switch is told plainly: signing on the wrong
  /// chain produces a message the engine will not accept.
  Future<void> ensureChain() async {
    final wanted = requiredChainId;
    if (wanted == null || chainId == wanted) return;

    final network = ReownAppKitModalNetworks.getNetworkById(
      namespace,
      '$wanted',
    );
    if (network == null) {
      throw WalletKitException(
        WalletKitReason.wrongChain,
        'This app runs on chain $wanted, which your wallet does not offer.',
      );
    }

    try {
      await modal.selectChain(network, switchChain: true);
    } catch (_) {
      // Reported below, in the words the person needs.
    }

    if (chainId != wanted) {
      throw WalletKitException(
        WalletKitReason.wrongChain,
        'Switch your wallet to ${network.name} and try again.',
      );
    }
  }

  @override
  Future<void> disconnect() async {
    if (_modal?.isConnected == true) await _modal!.disconnect();
  }

  @override
  Future<String> signPersonalMessage(String message) async {
    await initialize();
    await ensureChain();
    final from = address;
    final session = modal.session;
    if (from == null || session == null) {
      throw WalletKitException(
        WalletKitReason.walletNotConnected,
        'Connect a wallet before signing.',
      );
    }

    try {
      final signature = await modal.request(
        topic: session.topic,
        chainId: modal.selectedChain?.chainId ?? session.chainId,
        request: SessionRequestParams(
          method: 'personal_sign',
          // Order is message first, address second. Reversed, a wallet signs
          // the address and the engine recovers somebody else.
          params: [message, from],
        ),
      );
      if (signature is! String || signature.isEmpty) {
        throw WalletKitException(
          WalletKitReason.walletRejected,
          'The wallet returned no signature.',
        );
      }
      return signature;
    } on WalletKitException {
      rethrow;
    } catch (e) {
      throw WalletKitException(
        WalletKitReason.walletRejected,
        'The request was not approved in your wallet.',
      );
    }
  }

  @override
  Future<String> sendTransaction({
    required String to,
    required String data,
    String? value,
  }) async {
    await initialize();
    await ensureChain();
    final from = address;
    final session = modal.session;
    if (from == null || session == null) {
      throw WalletKitException(
        WalletKitReason.walletNotConnected,
        'Connect a wallet before paying.',
      );
    }

    try {
      final hash = await modal.request(
        topic: session.topic,
        chainId: modal.selectedChain?.chainId ?? session.chainId,
        request: SessionRequestParams(
          method: 'eth_sendTransaction',
          params: [
            {'from': from, 'to': to, 'data': data, 'value': ?value},
          ],
        ),
      );
      if (hash is! String || hash.isEmpty) {
        throw WalletKitException(
          WalletKitReason.walletRejected,
          'The wallet returned no transaction.',
        );
      }
      return hash;
    } on WalletKitException {
      rethrow;
    } catch (e) {
      throw WalletKitException(
        WalletKitReason.walletRejected,
        'The payment was not approved in your wallet.',
      );
    }
  }

  @override
  Future<String> ethCall({required String to, required String data}) async {
    await initialize();
    final chain = modal.selectedChain?.chainId ?? modal.session?.chainId;
    if (chain == null) {
      throw WalletKitException(
        WalletKitReason.walletNotConnected,
        'Connect a wallet first.',
      );
    }

    // Through an RPC node, not the wallet: a balance is a question with an
    // answer, and putting a prompt in front of it teaches people to approve
    // things without reading them.
    final response = await modal.rpcRequest(
      chainId: chain,
      method: 'eth_call',
      params: [
        {'to': to, 'data': data},
        'latest',
      ],
    );
    final result = response.result;
    return result is String ? result : '0x';
  }

  @override
  Future<Map<String, dynamic>?> receipt(String hash) async {
    await initialize();
    final chain = modal.selectedChain?.chainId ?? modal.session?.chainId;
    if (chain == null) return null;

    final response = await modal.rpcRequest(
      chainId: chain,
      method: 'eth_getTransactionReceipt',
      params: [hash],
    );
    final result = response.result;
    return result is Map ? Map<String, dynamic>.from(result) : null;
  }

  @override
  Future<void> dispose() async {
    _modal?.onModalConnect.unsubscribe(_onConnect);
    _modal?.onModalUpdate.unsubscribe(_onConnect);
    _modal?.onModalNetworkChange.unsubscribe(_onNetworkChange);
    _modal?.onModalDisconnect.unsubscribe(_onDisconnect);
    await _connections.close();
  }

  WalletConnection? _current() {
    final a = address;
    if (a == null) return null;
    return WalletConnection(address: a, chainId: chainId ?? 0, connector: name);
  }

  void _onConnect(ModalConnect? _) => _connections.add(_current());
  void _onNetworkChange(ModalNetworkChange? _) => _connections.add(_current());
  void _onDisconnect(ModalDisconnect? _) => _connections.add(null);
}
