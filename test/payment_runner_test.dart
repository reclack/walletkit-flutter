import 'package:flutter_test/flutter_test.dart';
import 'package:reclack_walletkit/reclack_walletkit.dart';

import 'api_client_test.dart' show FakeApi, clientWith, json;

/// A wallet that records what it was asked, in order.
class FakeWallet implements WalletConnector {
  FakeWallet({BigInt? allowance, this.receiptStatus = '0x1'})
    : allowance = allowance ?? BigInt.zero;

  final BigInt allowance;
  final String? receiptStatus;
  final sent = <String>[];
  int receiptCalls = 0;

  @override
  String? get address => '0x4444444444444444444444444444444444444444';

  @override
  String? get chain => 'eip155:8453';

  @override
  ChainFamily get family => ChainFamily.evm;

  @override
  String get name => 'MetaMask';

  @override
  Future<String> ethCall({required String to, required String data}) async {
    // The allowance read, answered as a 32-byte word.
    return '0x${allowance.toRadixString(16).padLeft(64, '0')}';
  }

  @override
  Future<String> sendTransaction({
    required String to,
    required String data,
    String? value,
  }) async {
    sent.add(data.substring(0, 10));
    return '0x${'ab' * 32}';
  }

  @override
  Future<Map<String, dynamic>?> receipt(String hash) async {
    receiptCalls++;
    return receiptStatus == null ? null : {'status': receiptStatus};
  }

  @override
  Future<WalletConnection> connect({bool fresh = false}) async =>
      throw UnimplementedError();

  @override
  Future<void> disconnect() async {}

  @override
  Future<String> signPersonalMessage(String message) async => '0xsig';

  @override
  Stream<WalletConnection?> get connections => const Stream.empty();

  @override
  Future<void> dispose() async {}
}

Checkout checkoutWith(Map<String, dynamic> overrides) => Checkout.fromJson({
  'reference': 'chk_demo',
  'status': 'open',
  'rail': 'subscription',
  'merchant_name': 'Acme',
  'amount': '20.00',
  'amount_atomic': '20000000',
  'currency': 'USDC',
  'interval_seconds': 2592000,
  'approval_periods': 12,
  'networks': [
    {
      'network': 'base',
      'chain_id': 8453,
      'token_address': '0x833589fcd6edb6e08f4c7c32d4f71b54bda02913',
      'token_decimals': 6,
      'contract_address': '0x1111111111111111111111111111111111111111',
      'recipient': '0x2222222222222222222222222222222222222222',
      'amount_atomic': '20000000',
      'fee_bps': 50,
      'fee_recipient': '0x3333333333333333333333333333333333333333',
    },
  ],
  ...overrides,
});

/// A billing stub that answers pending the given number of times, then active.
FakeApi confirmingAfter(int pending) {
  var calls = 0;
  return FakeApi((o) {
    calls++;
    return json({
      'status': calls > pending ? 'active' : 'pending',
      'confirmations': calls,
      'required_confirmations': pending + 1,
    });
  });
}

PaymentRunner runnerWith(FakeWallet wallet, FakeApi billing) => PaymentRunner(
  connector: wallet,
  client: clientWith(billing),
  poll: Duration.zero,
);

void main() {
  test('a subscription approves, then pays, then confirms', () async {
    final wallet = FakeWallet();
    final runner = runnerWith(wallet, confirmingAfter(0));
    final checkout = checkoutWith(const {});

    final stages = <PaymentStage>[];
    await for (final step in runner.pay(
      checkout: checkout,
      network: checkout.defaultNetwork!,
      payer: wallet.address!,
    )) {
      stages.add(step.stage);
    }

    expect(stages.first, PaymentStage.checking);
    expect(stages.last, PaymentStage.settled);
    expect(stages, contains(PaymentStage.approving));
    expect(stages, contains(PaymentStage.waitingForApproval));

    // approve, then subscribeAndPay, in that order and no other.
    expect(wallet.sent, ['0x095ea7b3', '0xac76a733']);
  });

  test(
    'an allowance that is already enough skips the approval prompt',
    () async {
      final wallet = FakeWallet(allowance: BigInt.from(240000000));
      final runner = runnerWith(wallet, confirmingAfter(0));
      final checkout = checkoutWith(const {});

      final stages = <PaymentStage>[];
      await for (final step in runner.pay(
        checkout: checkout,
        network: checkout.defaultNetwork!,
        payer: wallet.address!,
      )) {
        stages.add(step.stage);
      }

      expect(wallet.sent, ['0xac76a733']);
      expect(stages, isNot(contains(PaymentStage.approving)));
    },
  );

  test('a reverted approval stops before anything is paid', () async {
    final wallet = FakeWallet(receiptStatus: '0x0');
    final runner = runnerWith(wallet, confirmingAfter(0));
    final checkout = checkoutWith(const {});

    await expectLater(
      runner
          .pay(
            checkout: checkout,
            network: checkout.defaultNetwork!,
            payer: wallet.address!,
          )
          .drain<void>(),
      throwsA(isA<WalletKitException>()),
    );

    // The approval was sent and the payment was not.
    expect(wallet.sent, ['0x095ea7b3']);
  });

  test('pending is reported as pending, never as paid', () async {
    final wallet = FakeWallet(allowance: BigInt.from(240000000));
    final runner = runnerWith(wallet, confirmingAfter(2));
    final checkout = checkoutWith(const {});

    final steps = <PaymentProgress>[];
    await for (final step in runner.pay(
      checkout: checkout,
      network: checkout.defaultNetwork!,
      payer: wallet.address!,
    )) {
      steps.add(step);
    }

    final confirming = steps
        .where((s) => s.stage == PaymentStage.confirming)
        .toList();
    expect(confirming.length, greaterThan(1), reason: 'it polled');
    expect(
      confirming.every((s) => s.confirmation?.settled != true),
      isTrue,
      reason: 'nothing reads as paid until billing says active',
    );
    expect(steps.last.stage, PaymentStage.settled);
  });

  test('a transfer is one prompt with no approval', () async {
    final wallet = FakeWallet();
    final runner = runnerWith(wallet, confirmingAfter(0));
    final checkout = checkoutWith({'rail': 'transfer'});

    await runner
        .pay(
          checkout: checkout,
          network: checkout.defaultNetwork!,
          payer: wallet.address!,
        )
        .drain<void>();

    expect(wallet.sent, ['0xa9059cbb']);
  });

  test('billing never agreeing is not reported as paid', () async {
    final wallet = FakeWallet(allowance: BigInt.from(240000000));
    final runner = PaymentRunner(
      connector: wallet,
      client: clientWith(FakeApi((o) => json({'status': 'pending'}))),
      poll: Duration.zero,
      deadline: const Duration(milliseconds: 40),
    );
    final checkout = checkoutWith(const {});

    await expectLater(
      runner
          .pay(
            checkout: checkout,
            network: checkout.defaultNetwork!,
            payer: wallet.address!,
          )
          .drain<void>(),
      throwsA(
        isA<WalletKitException>().having(
          (e) => e.message,
          'message',
          contains('still confirming'),
        ),
      ),
    );
  });
}
