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
  int? get chainId => 8453;

  @override
  String get name => 'Test Wallet';

  @override
  Stream<WalletConnection?> get connections => const Stream.empty();

  @override
  Future<WalletConnection> connect() async {
    if (rejects) {
      throw const WalletKitException(
        WalletKitReason.walletRejected,
        'The person closed the sheet.',
      );
    }
    return const WalletConnection(
      address: '0x1111111111111111111111111111111111111111',
      chainId: 8453,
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
