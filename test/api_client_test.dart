import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reclack_walletkit/reclack_walletkit.dart';

/// Answers requests from a script, and records what it was asked.
class FakeApi implements HttpClientAdapter {
  FakeApi(this.handler);

  final ResponseBody Function(RequestOptions options) handler;
  final calls = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, _, _) async {
    calls.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody json(Map<String, dynamic> body, {int status = 200}) =>
    ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

Map<String, dynamic> errorBody(String code, String message) => {
  'error': {'type': 'invalid_request_error', 'code': code, 'message': message},
};

ReclackClient clientWith(FakeApi fake) {
  final dio = Dio(
    BaseOptions(
      baseUrl: 'https://api.test',
      validateStatus: (s) => s != null && s < 500,
    ),
  )..httpClientAdapter = fake;
  return ReclackClient(baseUrl: 'https://api.test', dio: dio);
}

void main() {
  test('a checkout is readable with no session at all', () async {
    final fake = FakeApi(
      (o) => json({
        'reference': 'chk_1',
        'status': 'open',
        'rail': 'subscription',
        'merchant_name': 'Acme',
        'amount': '20.00',
        'amount_atomic': '20000000',
        'currency': 'USDC',
        'fee_payer': 'customer',
        'term_seconds': 31536000,
        'networks': [
          {
            'network': 'base',
            'chain_id': 8453,
            'token_address': '0xtoken',
            'token_decimals': 6,
            'contract_address': '0xmanager',
            'recipient': '0xmerchant',
            'amount_atomic': '20000000',
            'fee_bps': 50,
            'fee_recipient': '0xfees',
          },
        ],
      }),
    );

    final checkout = await clientWith(fake).checkout('chk_1');

    expect(checkout.merchantName, 'Acme');
    expect(checkout.amount, '20.00');
    expect(checkout.isOpen, isTrue);
    expect(checkout.payerPaysFee, isTrue);

    // Everything the payer signs has to survive the trip.
    final chain = checkout.defaultNetwork!;
    expect(chain.chainId, 8453);
    expect(chain.contractAddress, '0xmanager');
    expect(chain.recipient, '0xmerchant');
    expect(chain.feeBps, 50);
    expect(chain.tokenDecimals, 6);
    expect(chain.isPayable, isTrue);
    expect(
      fake.calls.single.headers['Authorization'],
      isNull,
      reason: 'paying a link must not require an account',
    );
  });

  test('a confirmed transaction is pending, not paid', () async {
    final fake = FakeApi(
      (o) => json({
        'status': 'pending',
        'confirmations': 1,
        'required_confirmations': 3,
      }),
    );

    final result = await clientWith(fake)
        .confirmCheckout(reference: 'chk_1', txHash: '0xabc', network: 'base');

    // The property that matters: a submission is not a settled payment until
    // billing says the chain agrees.
    expect(result.settled, isFalse);
    expect(result.pending, isTrue);
    expect(result.confirmations, 1);
    expect(result.required, 3);
  });

  test('only active counts as paid', () {
    expect(Confirmation.fromJson(const {'status': 'active'}).settled, isTrue);
    for (final status in ['pending', 'failed', 'submitted', '']) {
      expect(
        Confirmation.fromJson({'status': status}).settled,
        isFalse,
        reason: '"$status" must never read as paid',
      );
    }
  });

  test('a single-network payload is read as one chain', () {
    // Older responses carry the chain inline rather than in an array.
    final checkout = Checkout.fromJson(const {
      'reference': 'chk_1',
      'merchant_name': 'Acme',
      'chain_id': 8453,
      'token_address': '0xtoken',
      'recipient': '0xmerchant',
    });

    expect(checkout.networks, hasLength(1));
    expect(checkout.defaultNetwork!.chainId, 8453);
    expect(checkout.rail, 'subscription', reason: 'the old default');
  });

  test('the raw payload is kept for terms this package has not mapped', () {
    final checkout = Checkout.fromJson(const {
      'reference': 'chk_1',
      'merchant_name': 'Acme',
      'something_billing_added_later': 'value',
    });

    expect(checkout.raw['something_billing_added_later'], 'value');
  });
  // Amounts are uint256. Parsed through a double they would be quietly wrong,
  // which on somebody's payment history is the worst kind of wrong.
  test('an unknown refusal is still classified', () {
    expect(reasonFor(null, 429), WalletKitReason.rateLimited);
    expect(reasonFor(null, 503), WalletKitReason.unavailable);
    expect(
      reasonFor('challenge_expired', 401),
      WalletKitReason.challengeExpired,
    );
    expect(reasonFor('something_new', 400), WalletKitReason.unknown);
  });
}
