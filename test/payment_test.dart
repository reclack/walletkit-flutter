import 'package:flutter_test/flutter_test.dart';
import 'package:reclack_walletkit/reclack_walletkit.dart';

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

const planner = PaymentPlanner();

PaymentPlan planFor(Checkout checkout, {BigInt? allowance, DateTime? now}) =>
    planner.plan(
      checkout: checkout,
      network: checkout.defaultNetwork!,
      payer: '0x4444444444444444444444444444444444444444',
      allowance: allowance ?? BigInt.zero,
      now: now,
    );

void main() {
  group('word encoding', () {
    test('pads an integer to 32 bytes', () {
      expect(word(BigInt.from(20000000)), '0' * 57 + '1312d00');
      expect(word(BigInt.zero), '0' * 64);
    });

    test('pads an address to 32 bytes, lowercased', () {
      expect(
        addressWord('0x2222222222222222222222222222222222222222'),
        '0' * 24 + '2' * 40,
      );
    });

    test('bytes32 is right-padded, unlike every other argument', () {
      // The reference is text the contract records, so it is left-aligned.
      expect(bytes32('abcd'), 'abcd${'0' * 60}');
    });

    test('a value too large for a word is refused, never truncated', () {
      expect(
        () => word(BigInt.parse('f' * 65, radix: 16)),
        throwsA(isA<WalletKitException>()),
      );
    });

    test('a malformed address is refused', () {
      expect(() => addressWord('0xnothex'), throwsA(isA<WalletKitException>()));
    });

    test('a reference that cannot be recorded onchain is refused', () {
      // 33 characters: one past what a bytes32 holds.
      expect(
        () => externalRefFromToken('a' * 33),
        throwsA(isA<WalletKitException>()),
      );
      expect(externalRefFromToken('chk_1'), '63686b5f31');
    });
  });

  group('the transfer rail', () {
    test('is one action, straight to the merchant', () {
      final plan = planFor(checkoutWith({'rail': 'transfer'}));

      expect(plan.actions, hasLength(1));
      final action = plan.actions.single;
      expect(action.kind, 'payment');
      expect(
        action.to,
        '0x833589fcd6edb6e08f4c7c32d4f71b54bda02913',
        reason: 'a transfer is sent to the token, not the manager',
      );
      expect(action.data.startsWith('0xa9059cbb'), isTrue);
      // recipient, then amount.
      expect(action.data.substring(10, 74), '0' * 24 + '2' * 40);
      expect(action.data.substring(74), '0' * 57 + '1312d00');
      expect(action.data.length, 10 + 128);
    });
  });

  group('the subscription rail', () {
    test('approves a bounded amount, then subscribes', () {
      final plan = planFor(checkoutWith(const {}));

      expect(plan.actions, hasLength(2));
      expect(plan.actions.first.kind, 'approval');
      expect(plan.actions.last.kind, 'payment');

      final approval = plan.actions.first;
      expect(approval.data.startsWith('0x095ea7b3'), isTrue);
      // The manager is the spender.
      expect(approval.data.substring(10, 74), '0' * 24 + '1' * 40);
      // 20000000 * 12 periods, and not a penny more: never unlimited.
      expect(
        BigInt.parse(approval.data.substring(74), radix: 16),
        BigInt.from(240000000),
      );
    });

    test('an allowance that is already enough is not asked for again', () {
      final plan = planFor(
        checkoutWith(const {}),
        allowance: BigInt.from(240000000),
      );

      expect(plan.actions, hasLength(1));
      expect(plan.actions.single.kind, 'payment');
    });

    test('encodes subscribeAndPay in the contract\'s argument order', () {
      final at = DateTime.utc(2027, 1, 1);
      final plan = planFor(
        checkoutWith({'term_seconds': 31536000}),
        allowance: BigInt.from(240000000),
        now: at,
      );

      final data = plan.actions.single.data;
      expect(data.startsWith('0xac76a733'), isTrue);

      // Nine arguments, each one word.
      expect(data.length, 10 + 9 * 64);
      String argument(int i) => data.substring(10 + i * 64, 10 + (i + 1) * 64);

      expect(argument(0), '0' * 24 + '2' * 40, reason: 'recipient');
      expect(BigInt.parse(argument(1), radix: 16), BigInt.from(20000000));
      expect(BigInt.parse(argument(2), radix: 16), BigInt.from(2592000));
      // endAt is an offset from now, not a timestamp billing sent.
      expect(
        BigInt.parse(argument(3), radix: 16),
        BigInt.from(at.millisecondsSinceEpoch ~/ 1000 + 31536000),
      );
      expect(
        BigInt.parse(argument(4), radix: 16),
        BigInt.zero,
        reason: 'fixed',
      );
      expect(
        BigInt.parse(argument(5), radix: 16),
        BigInt.from(20000000),
        reason: 'a fixed first charge equals the amount',
      );
      expect(
        BigInt.parse(argument(6), radix: 16),
        BigInt.from(50),
        reason:
            'the fee the payer consents to; the contract reverts on a mismatch',
      );
      expect(argument(7), '0' * 24 + '3' * 40, reason: 'fee recipient');
      expect(
        argument(8),
        '63686b5f64656d6f'.padRight(64, '0'),
        reason: 'the reference, right-padded as a bytes32',
      );
    });

    test('no term means no end, which the contract spells as zero', () {
      final plan = planFor(
        checkoutWith(const {}),
        allowance: BigInt.from(240000000),
      );
      final data = plan.actions.single.data;
      expect(
        BigInt.parse(data.substring(10 + 3 * 64, 10 + 4 * 64), radix: 16),
        BigInt.zero,
      );
    });

    test('metered charges nothing up front, with the amount as the cap', () {
      final plan = planFor(
        checkoutWith({'mode': 'metered'}),
        allowance: BigInt.from(240000000),
      );
      final data = plan.actions.single.data;

      expect(
        BigInt.parse(data.substring(10 + 4 * 64, 10 + 5 * 64), radix: 16),
        BigInt.one,
        reason: 'mode metered',
      );
      expect(
        BigInt.parse(data.substring(10 + 5 * 64, 10 + 6 * 64), radix: 16),
        BigInt.zero,
        reason: 'metered takes nothing on signup',
      );
    });
  });

  group('refusals', () {
    test('the relayed one-off rail is refused, not paid another way', () {
      // Its fee comes out of an EIP-3009 signature this package cannot make
      // yet. Paying it as a plain transfer would skip the merchant's fee.
      expect(
        () => planFor(checkoutWith({'rail': 'once'})),
        throwsA(
          isA<WalletKitException>().having(
            (e) => e.reason,
            'reason',
            WalletKitReason.contractMissing,
          ),
        ),
      );
    });

    test('a chain missing its terms is refused', () {
      final checkout = checkoutWith({
        'networks': [
          {'network': 'base', 'chain_id': 8453},
        ],
      });
      expect(() => planFor(checkout), throwsA(isA<WalletKitException>()));
    });

    test('a zero amount is never signed', () {
      final checkout = checkoutWith({
        'networks': [
          {
            'network': 'base',
            'chain_id': 8453,
            'token_address': '0x833589fcd6edb6e08f4c7c32d4f71b54bda02913',
            'contract_address': '0x1111111111111111111111111111111111111111',
            'recipient': '0x2222222222222222222222222222222222222222',
            'amount_atomic': '0',
          },
        ],
        'amount_atomic': '0',
      });
      expect(() => planFor(checkout), throwsA(isA<WalletKitException>()));
    });
  });
}
