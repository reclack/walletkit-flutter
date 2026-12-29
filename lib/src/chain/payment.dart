import 'package:reclack_walletkit/src/chain/abi.dart';
import 'package:reclack_walletkit/src/errors.dart';
import 'package:reclack_walletkit/src/models/models.dart';
import 'package:reclack_walletkit/src/wallet_connector.dart';

/// One thing the payer's wallet is asked to do.
class WalletAction {
  const WalletAction({
    required this.kind,
    required this.to,
    required this.data,
    required this.describe,
  });

  /// approval or payment, so a screen can say which prompt is which.
  final String kind;
  final String to;
  final String data;

  /// What to tell the person this prompt is for.
  final String describe;
}

/// The calldata a checkout turns into, worked out before anything is signed.
///
/// Built here rather than in a screen so the terms the wallet shows are the
/// terms billing quoted, and so this can be tested without a wallet.
class PaymentPlan {
  const PaymentPlan({required this.actions, required this.network});

  final List<WalletAction> actions;
  final CheckoutNetwork network;
}

/// Turns a checkout into wallet actions.
///
/// Mirrors the hosted checkout exactly: same selectors, same argument order,
/// same bounded approval. The two must agree, because they authorize the same
/// contract against the same terms.
class PaymentPlanner {
  const PaymentPlanner();

  /// Plans the transfer and subscription rails.
  ///
  /// `allowance` is what the manager may already pull, read from the chain
  /// before calling: an approval that is already enough is not asked for again.
  PaymentPlan plan({
    required Checkout checkout,
    required CheckoutNetwork network,
    required String payer,
    required BigInt allowance,
    DateTime? now,
  }) {
    if (!network.isPayable) {
      throw WalletKitException(
        WalletKitReason.unknown,
        'This payment is missing the details needed to pay it.',
      );
    }

    // The relayed one-off rail signs an EIP-3009 authorization rather than
    // sending a transaction. Refused outright rather than paid some other
    // way: the merchant's fee comes out of that signature's terms.
    if (checkout.rail == 'once') {
      throw WalletKitException(
        WalletKitReason.contractMissing,
        'This payment has to be completed in your browser for now.',
      );
    }

    final settled = _amount(network.amountAtomic, checkout.amountAtomic);

    if (checkout.rail == 'transfer') {
      return PaymentPlan(
        network: network,
        actions: [
          WalletAction(
            kind: 'payment',
            to: network.tokenAddress,
            data: calldata(Selectors.transfer, [
              addressWord(network.recipient),
              word(settled),
            ]),
            describe: 'Send ${checkout.amount} ${checkout.currency}',
          ),
        ],
      );
    }

    return PaymentPlan(
      network: network,
      actions: _subscription(
        checkout: checkout,
        network: network,
        payer: payer,
        allowance: allowance,
        settled: settled,
        now: now ?? DateTime.now().toUtc(),
      ),
    );
  }

  List<WalletAction> _subscription({
    required Checkout checkout,
    required CheckoutNetwork network,
    required String payer,
    required BigInt allowance,
    required BigInt settled,
    required DateTime now,
  }) {
    if (network.contractAddress.isEmpty) {
      throw WalletKitException(
        WalletKitReason.unknown,
        'This subscription cannot be set up on ${network.network} yet.',
      );
    }

    final periods = BigInt.from(_approvalPeriods(checkout));
    final required = settled * periods;
    final actions = <WalletAction>[];

    // Bounded, never unlimited: an unlimited allowance on a recurring
    // authorization means a contract bug or a stolen key drains the wallet,
    // where a bounded one caps the loss at what the person agreed to.
    if (allowance < required) {
      actions.add(
        WalletAction(
          kind: 'approval',
          to: network.tokenAddress,
          data: calldata(Selectors.approve, [
            addressWord(network.contractAddress),
            word(required),
          ]),
          describe: 'Allow up to $periods payments',
        ),
      );
    }

    // An offset from now, not a timestamp: the term runs from the charge this
    // transaction makes. Zero is the contract's spelling for no end.
    final endAt = checkout.termSeconds > 0
        ? BigInt.from(now.millisecondsSinceEpoch ~/ 1000 + checkout.termSeconds)
        : BigInt.zero;

    final mode = checkout.mode == 'metered'
        ? ChargeMode.metered
        : ChargeMode.fixed;

    actions.add(
      WalletAction(
        kind: 'payment',
        to: network.contractAddress,
        data: calldata(Selectors.subscribeAndPay, [
          addressWord(network.recipient),
          word(settled),
          word(BigInt.from(checkout.intervalSeconds)),
          word(endAt),
          word(BigInt.from(mode)),
          // Fixed must equal the amount; metered may be less, including zero.
          word(mode == ChargeMode.metered ? BigInt.zero : settled),
          word(BigInt.from(network.feeBps)),
          addressWord(
            network.feeBps == 0 && network.feeRecipient.isEmpty
                ? noFeeRecipient
                : network.feeRecipient,
          ),
          bytes32(externalRefFromToken(checkout.reference)),
        ]),
        describe: 'Subscribe and pay ${checkout.amount} ${checkout.currency}',
      ),
    );

    return actions;
  }

  /// How many charges the approval covers, as billing decided.
  ///
  /// Twelve is the fallback and a poor one: twelve of anything is twelve days
  /// on a daily price and twelve years on a yearly one, which is why billing
  /// sends the figure.
  int _approvalPeriods(Checkout checkout) {
    final periods = (checkout.raw['approval_periods'] as num?)?.toInt() ?? 0;
    return periods > 0 ? periods : 12;
  }

  BigInt _amount(String chainAmount, String fallback) {
    final raw = chainAmount.isNotEmpty ? chainAmount : fallback;
    final parsed = BigInt.tryParse(raw);
    if (parsed == null || parsed <= BigInt.zero) {
      throw WalletKitException(
        WalletKitReason.unknown,
        'This payment has no amount to charge.',
      );
    }
    return parsed;
  }
}

/// Reads what the manager may already pull from the payer's balance.
Future<BigInt> readAllowance({
  required WalletConnector connector,
  required String token,
  required String owner,
  required String spender,
}) async {
  final result = await connector.ethCall(
    to: token,
    data: calldata(Selectors.allowance, [
      addressWord(owner),
      addressWord(spender),
    ]),
  );
  if (result.isEmpty || result == '0x') return BigInt.zero;
  return BigInt.tryParse(result.replaceFirst('0x', ''), radix: 16) ??
      BigInt.zero;
}
