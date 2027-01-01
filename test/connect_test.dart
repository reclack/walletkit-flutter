import 'package:flutter_test/flutter_test.dart';
import 'package:reclack_walletkit/reclack_walletkit.dart';

/// A wallet that answers from a script, so the connect surface can be
/// exercised without a device or a wallet app.
class FakeWallet implements WalletConnector {
  FakeWallet({this.balance, this.rejects = false});

  final String? balance;
  final bool rejects;

  @override
  String? get address => '0x1111111111111111111111111111111111111111';

  @override
  String? get chain => 'eip155:8453';

  @override
  ChainFamily get family => ChainFamily.evm;

  @override
  String get name => 'Test Wallet';

  @override
  Stream<WalletConnection?> get connections => const Stream.empty();

  @override
  Future<WalletConnection> connect({bool fresh = false}) async {
    if (rejects) {
      throw const WalletKitException(
        WalletKitReason.walletRejected,
        'The person closed the sheet.',
      );
    }
    return const WalletConnection(
      address: '0x1111111111111111111111111111111111111111',
      chain: 'eip155:8453',
      connector: 'Test Wallet',
    );
  }

  @override
  Future<String> ethCall({required String to, required String data}) async {
    final value = balance;
    if (value == null) {
      throw const WalletKitException(WalletKitReason.unavailable, 'No node.');
    }
    return value;
  }

  @override
  Future<void> disconnect() async {}

  @override
  Future<String> signPersonalMessage(String message) async => '0xsig';

  @override
  Future<String> sendTransaction({
    required String to,
    required String data,
    String? value,
  }) async => '0xhash';

  @override
  Future<Map<String, dynamic>?> receipt(String hash) async => null;

  @override
  Future<void> dispose() async {}
}

void main() {
  group('solana', () {
    test('a CAIP-2 chain has no numeric id', () {
      const connection = WalletConnection(
        address: '11111111111111111111111111111111',
        chain: 'solana:mainnet',
        family: ChainFamily.svm,
        connector: 'Phantom',
      );

      // The whole reason chain became a string: there is no number here to
      // hold, and a zero would read as a chain.
      expect(connection.chainId, isNull);
      expect(connection.chain, 'solana:mainnet');
    });

    test('an EVM chain still reads as a number', () {
      const connection = WalletConnection(
        address: '0x1111111111111111111111111111111111111111',
        chain: 'eip155:8453',
        connector: 'MetaMask',
      );

      expect(connection.chainId, 8453);
    });

    test('base58 round trips, and refuses what is not', () {
      // A leading zero byte is a '1', and three of them are three: the
      // off-by-one here would make every address one byte too long.
      expect(encodeBase58([0, 0, 0]), '111');
      expect(decodeBase58('111'), [0, 0, 0]);
      expect(
        encodeBase58(decodeBase58('2NEpo7TZRRrLZSi2U')!),
        '2NEpo7TZRRrLZSi2U',
      );
      expect(decodeBase58('0OIl'), isNull);
      expect(isSolanaAddress('11111111111111111111111111111111'), isTrue);
      expect(isSolanaAddress('too short'), isFalse);
    });
  });

  test('a family knows its namespace', () {
    expect(ChainFamily.evm.namespace, 'eip155');
    expect(ChainFamily.svm.namespace, 'solana');
  });

  // Asking for a balance with nothing to read reads nothing, rather than
  // reporting an empty wallet.
  test('a balance with no asset is not wanted', () {
    const bare = ConnectRequest(
      intent: [ConnectIntent.address, ConnectIntent.balance],
    );
    expect(bare.wantsBalance, isFalse);
  });

  test('a balance is read for each asset asked for', () async {
    final wallet = FakeWallet(
      balance:
          '0x00000000000000000000000000000000000000000000000000000000017d7840',
    );

    final result = await wallet.open(
      request: const ConnectRequest(
        intent: [ConnectIntent.address, ConnectIntent.balance],
        assets: [ConnectAsset(chainId: 8453, token: '0xusdc', decimals: 6)],
      ),
    );

    expect(result?.address, '0x1111111111111111111111111111111111111111');
    expect(result?.balances.single.amount, BigInt.from(25000000));
  });

  // One unreachable node is not a failed connection, and an unread asset
  // must not come back as zero.
  test('an asset that does not answer is absent, not zero', () async {
    final result = await FakeWallet().open(
      request: const ConnectRequest(
        intent: [ConnectIntent.balance],
        assets: [ConnectAsset(chainId: 8453, token: '0xusdc', decimals: 6)],
      ),
    );

    expect(result?.address, '0x1111111111111111111111111111111111111111');
    expect(result?.balances, isEmpty);
  });

  // Closing the sheet is a choice, not a fault.
  test('a rejection is a cancel, not an error', () async {
    var cancelled = false;
    String? errored;

    final result = await FakeWallet(rejects: true).open(
      onCancel: () => cancelled = true,
      onError: (message) => errored = message,
    );

    expect(result, isNull);
    expect(cancelled, isTrue);
    expect(errored, isNull);
  });
}
