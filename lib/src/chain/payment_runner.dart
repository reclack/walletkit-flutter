import 'dart:async';

import 'package:reclack_walletkit/src/chain/payment.dart';

import '../api_client.dart';

import 'package:reclack_walletkit/src/errors.dart';
import 'package:reclack_walletkit/src/models/models.dart';
import 'package:reclack_walletkit/src/wallet_connector.dart';

/// Where a payment has got to, in the order it happens.
enum PaymentStage {
  /// Reading what the manager may already pull.
  checking,

  /// The wallet is showing the approval prompt.
  approving,

  /// The approval is mined but not yet confirmed.
  waitingForApproval,

  /// The wallet is showing the payment itself.
  signing,

  /// Billing is being told, and asked whether the chain agrees.
  confirming,

  /// Billing says the merchant has been paid.
  settled,
}

/// One step of progress, for a screen to narrate.
class PaymentProgress {
  const PaymentProgress(this.stage, {this.txHash, this.confirmation});

  final PaymentStage stage;
  final String? txHash;
  final Confirmation? confirmation;
}

/// Runs a payment: approve if needed, sign, hand the hash to billing, and
/// keep asking until billing says the chain agrees.
///
/// The order is the hosted checkout's, because the two sign the same terms
/// against the same contract.
class PaymentRunner {
  PaymentRunner({
    required this.connector,
    required this.client,
    this.planner = const PaymentPlanner(),
    this.poll = const Duration(seconds: 3),
    this.deadline = const Duration(minutes: 3),
  });

  final WalletConnector connector;
  final ReclackClient client;
  final PaymentPlanner planner;
  final Duration poll;
  final Duration deadline;

  /// Pays a checkout, reporting each step as it happens.
  ///
  /// The last value is only [PaymentStage.settled] when billing says so. A
  /// submitted transaction is never reported as a payment.
  Stream<PaymentProgress> pay({
    required Checkout checkout,
    required CheckoutNetwork network,
    required String payer,
  }) async* {
    yield const PaymentProgress(PaymentStage.checking);

    var allowance = BigInt.zero;
    if (checkout.isSubscription && network.contractAddress.isNotEmpty) {
      allowance = await readAllowance(
        connector: connector,
        token: network.tokenAddress,
        owner: payer,
        spender: network.contractAddress,
      );
    }

    final plan = planner.plan(
      checkout: checkout,
      network: network,
      payer: payer,
      allowance: allowance,
    );

    String? paymentHash;
    for (final action in plan.actions) {
      final approval = action.kind == 'approval';
      yield PaymentProgress(
        approval ? PaymentStage.approving : PaymentStage.signing,
      );

      final hash = await connector.sendTransaction(
        to: action.to,
        data: action.data,
      );

      if (approval) {
        // Waited for, not assumed: subscribing against an allowance that has
        // not landed reverts, and the person sees a failure they did nothing
        // to cause.
        yield PaymentProgress(PaymentStage.waitingForApproval, txHash: hash);
        final ok = await _mined(hash);
        if (!ok) {
          throw WalletKitException(
            WalletKitReason.walletRejected,
            'The approval did not go through. Nothing was charged.',
          );
        }
        continue;
      }

      paymentHash = hash;
      final ok = await _mined(hash);
      if (!ok) {
        throw WalletKitException(
          WalletKitReason.unknown,
          'The transaction failed onchain. Nothing was charged.',
        );
      }
    }

    if (paymentHash == null) {
      throw WalletKitException(
        WalletKitReason.unknown,
        'This payment had nothing to sign.',
      );
    }

    yield PaymentProgress(PaymentStage.confirming, txHash: paymentHash);

    final until = DateTime.now().add(deadline);
    while (DateTime.now().isBefore(until)) {
      final result = await client.confirmCheckout(
        reference: checkout.reference,
        txHash: paymentHash,
        network: network.network,
        wallet: connector.name,
      );
      if (result.settled) {
        yield PaymentProgress(
          PaymentStage.settled,
          txHash: paymentHash,
          confirmation: result,
        );
        return;
      }
      yield PaymentProgress(
        PaymentStage.confirming,
        txHash: paymentHash,
        confirmation: result,
      );
      await Future<void>.delayed(poll);
    }

    // Out of patience, not out of luck: the chain has it, and billing will
    // record it. Said that way rather than as a failure.
    throw WalletKitException(
      WalletKitReason.unknown,
      'Your payment went through, but we are still confirming it. It will '
      'appear shortly.',
    );
  }

  /// Polls for the receipt and reports whether the chain accepted it.
  Future<bool> _mined(String hash) async {
    final until = DateTime.now().add(deadline);
    while (DateTime.now().isBefore(until)) {
      final receipt = await connector.receipt(hash);
      final status = receipt?['status'];
      if (status != null) {
        // 0x1 succeeded, 0x0 reverted. Anything else is not a yes.
        return status == '0x1' || status == 1;
      }
      await Future<void>.delayed(poll);
    }
    return false;
  }
}
