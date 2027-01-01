import 'chain/abi.dart';
import 'connect_request.dart';
import 'errors.dart';

/// A wallet this package can ask for a signature.
///
/// An interface rather than a Reown type so the engine half of this package
/// stays testable, and so an app that already connects wallets its own way can
/// supply that instead of carrying a second SDK.
abstract class WalletConnector {
  /// The connected address, lowercased, or null when nothing is connected.
  String? get address;

  /// The chain the wallet is on, as a CAIP-2 id ("eip155:8453",
  /// "solana:mainnet"), or null when disconnected.
  ///
  /// A string rather than a number because not every chain has a numeric id:
  /// Solana names its clusters, and an int cannot hold one.
  String? get chain;

  /// Which address shape this connector speaks.
  ChainFamily get family;

  /// How the wallet named itself, for the person's recognition. Never used to
  /// decide anything.
  String get name;

  /// Emits on connect, disconnect and account or chain change, so the app can
  /// follow a wallet the person switched inside their wallet app.
  Stream<WalletConnection?> get connections;

  /// Opens the wallet picker and waits for a choice.
  /// Opens the picker and returns what was chosen.
  ///
  /// [fresh] drops the session in hand first, so somebody adding a second
  /// wallet gets the picker rather than the one they are already on.
  Future<WalletConnection> connect({bool fresh = false});

  /// Ends the wallet session. Does not end the Reclack session: signing out is
  /// a separate call, because a disconnected wallet is still a proved one.
  Future<void> disconnect();

  /// Asks the wallet to sign a message with personal_sign, returning the
  /// signature as 0x-prefixed hex.
  Future<String> signPersonalMessage(String message);

  /// Asks the wallet to send a transaction, returning its hash.
  ///
  /// A hash is a submission, never a payment: what makes it a payment is
  /// billing confirming the chain accepted it.
  Future<String> sendTransaction({
    required String to,
    required String data,
    String? value,
  });

  /// Reads the chain, through an RPC node rather than the wallet.
  ///
  /// Used for an allowance or a balance: questions with answers, which should
  /// not put a prompt in front of the person.
  Future<String> ethCall({required String to, required String data});

  /// The receipt for a hash, or null while it is still unmined.
  ///
  /// Also through a node: the wallet has no obligation to tell anybody what
  /// happened after it broadcast.
  Future<Map<String, dynamic>?> receipt(String hash);

  /// Releases whatever the implementation holds.
  Future<void> dispose();
}

/// A connected wallet, as the connector sees it.
class WalletConnection {
  const WalletConnection({
    required this.address,
    required this.chain,
    required this.connector,
    this.family = ChainFamily.evm,
  });

  final String address;

  /// CAIP-2, as "eip155:8453" or "solana:mainnet".
  final String chain;
  final ChainFamily family;
  final String connector;

  /// The numeric chain id where there is one, else null.
  int? get chainId =>
      family == ChainFamily.evm ? int.tryParse(chain.split(':').last) : null;

  /// 0x1234…abcd.
  String get short => address.length <= 10
      ? address
      : '${address.substring(0, 6)}…${address.substring(address.length - 4)}';
}

/// How the app introduces itself in a wallet's approval prompt.
///
/// Its own type rather than a connector SDK's, so an app configures the kit
/// without importing whatever that connector happens to be.
class WalletAppIdentity {
  const WalletAppIdentity({
    required this.name,
    required this.description,
    required this.url,
    required this.icons,
    required this.nativeScheme,
    required this.universalLink,
  });

  final String name;
  final String description;
  final String url;
  final List<String> icons;

  /// Where a wallet sends the person back to, as "reclack://".
  final String nativeScheme;

  /// The same hand-back, as an https link the app claims. Must be a path the
  /// host's apple-app-site-association and assetlinks.json cover, or the
  /// link opens a browser instead of the app.
  final String universalLink;
}

/// The connect surface every connector gets, whoever wrote it.
///
/// An extension rather than a method on the interface: an app that brought
/// its own connector should not have to implement this to get it, and
/// putting it here means the logic is testable against a fake wallet rather
/// than only against a real one.
extension WalletConnectorConnect on WalletConnector {
  /// The numeric chain id where the family has one. Null on Solana, which
  /// is the whole reason [chain] is a string.
  ///
  /// Derived rather than declared: there is one right way to read a CAIP-2
  /// id, and a connector should not get to disagree with it.
  int? get chainId {
    final value = chain;
    if (value == null || family != ChainFamily.evm) return null;
    return int.tryParse(value.split(':').last);
  }

  /// Opens the picker and reports what happened, the way the browser
  /// package's component does.
  ///
  /// The callbacks exist so a screen does not have to wrap this in its own
  /// try/catch to tell a refusal from a failure: somebody closing the sheet
  /// is [onCancel], and only a real fault is [onError].
  Future<ConnectResult?> open({
    ConnectRequest request = const ConnectRequest(),
    void Function(ConnectResult result)? onConnect,
    void Function()? onCancel,
    void Function(String message)? onError,
  }) async {
    try {
      final connection = await connect();
      final result = ConnectResult(
        address: connection.address,
        chainId: connection.chainId ?? 0,
        connector: connection.connector,
        family: connection.family,
        balances: await balancesOf(connection.address, request),
      );
      onConnect?.call(result);
      return result;
    } on WalletKitException catch (e) {
      // Dismissing the sheet is a choice, not a fault, and a screen that
      // shows an error for it is a screen that nags.
      if (e.reason == WalletKitReason.walletRejected) {
        onCancel?.call();
        return null;
      }
      onError?.call(e.message);
      return null;
    }
  }

  /// Reads what the wallet holds of each asset asked for.
  ///
  /// An asset the chain will not answer for is left out rather than
  /// reported as zero: a connection must not fail because one token's node
  /// was unreachable, and nor should it claim an empty wallet.
  Future<List<AssetBalance>> balancesOf(
    String owner,
    ConnectRequest request,
  ) async {
    if (!request.wantsBalance) return const [];

    final out = <AssetBalance>[];
    for (final asset in request.assets) {
      if (asset.family != ChainFamily.evm) continue;
      try {
        final raw = await ethCall(
          to: asset.token,
          data: calldata(Selectors.balanceOf, [addressWord(owner)]),
        );
        final hex = raw.startsWith('0x') ? raw.substring(2) : raw;
        if (hex.isEmpty) continue;
        out.add(
          AssetBalance(asset: asset, amount: BigInt.parse(hex, radix: 16)),
        );
      } on Object {
        // One unreachable node is not a failed connection.
        continue;
      }
    }
    return out;
  }
}
