/// Which address shape a wallet uses.
///
/// The same choice the browser package offers: restricting the picker to one
/// family where your checkout only settles on one.
enum ChainFamily {
  evm('eip155'),
  svm('solana');

  const ChainFamily(this.namespace);

  /// The CAIP-2 namespace this family connects under.
  final String namespace;
}

/// A token to read a balance of.
///
/// An intent of [ConnectIntent.balance] needs something to be a balance of,
/// which is more than a flag can carry: a chain, a token and the decimals it
/// is written in.
class ConnectAsset {
  const ConnectAsset({
    required this.chainId,
    required this.token,
    required this.decimals,
    this.family = ChainFamily.evm,
    this.symbol = '',
  });

  final int chainId;

  /// The token's contract address.
  final String token;

  /// How many decimals the token is written in. Kept beside the amount
  /// rather than guessed from it: six and eighteen look the same in raw
  /// units and differ by a factor of a trillion.
  final int decimals;

  final ChainFamily family;
  final String symbol;
}

/// What a connection is being asked for.
///
/// The mobile counterpart of the browser package's `<reclack-connect>`
/// attributes, minus the two that only mean something in a page: `variant`,
/// because a wallet picker on a phone is always a sheet, and `assetBase`,
/// because nothing here is served from a host's directory.
class ConnectRequest {
  const ConnectRequest({
    this.family = ChainFamily.evm,
    this.chainId,
    this.intent = const [ConnectIntent.address],
    this.assets = const [],
  });

  /// Restricts the picker to one chain family.
  final ChainFamily family;

  /// The chain the wallet must end up on. A wallet sitting on another one is
  /// asked to switch before it signs; without this, no switch is forced.
  final int? chainId;

  /// What the caller actually needs. A list because an address and a
  /// balance are not alternatives.
  ///
  /// Address is always included whatever this says: a connection that does
  /// not yield one is not a connection.
  final List<ConnectIntent> intent;

  /// What to read a balance of, where [ConnectIntent.balance] was asked
  /// for. Asking for a balance with no asset reads nothing.
  final List<ConnectAsset> assets;

  bool get wantsBalance =>
      intent.contains(ConnectIntent.balance) && assets.isNotEmpty;
}

/// What a caller wants out of the connection.
enum ConnectIntent {
  /// The address, which every connection gives.
  address,

  /// The balance of the checkout's token, read after connecting.
  balance,
}

/// A wallet that connected, and what was learned from it.
class ConnectResult {
  const ConnectResult({
    required this.address,
    required this.chainId,
    required this.connector,
    this.family = ChainFamily.evm,
    this.balances = const [],
  });

  final String address;
  final int chainId;

  /// How the wallet named itself, for the person's recognition. Never used
  /// to decide anything.
  final String connector;

  final ChainFamily family;

  /// One entry per asset that answered, where [ConnectIntent.balance] was
  /// asked for. An asset the chain would not answer for is absent rather
  /// than zero: not knowing and holding nothing are different facts.
  final List<AssetBalance> balances;
}

/// What a wallet holds of one token.
class AssetBalance {
  const AssetBalance({required this.asset, required this.amount});

  final ConnectAsset asset;

  /// Raw token units. Divide by `asset.decimals` to show it.
  final BigInt amount;
}
