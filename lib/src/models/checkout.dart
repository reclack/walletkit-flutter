/// A merchant's payment session, opened from a link.
///
/// Read anonymously: the reference is the capability, so paying never requires
/// a Reclack account.
class Checkout {
  const Checkout({
    required this.reference,
    required this.rail,
    required this.status,
    required this.merchantName,
    required this.amount,
    required this.amountAtomic,
    required this.currency,
    required this.networks,
    required this.raw,
    this.name = '',
    this.feePayer = '',
    this.termSeconds = 0,
    this.intervalSeconds = 0,
    this.cadence = '',
    this.mode = 'fixed',
    this.txHash = '',
    this.redirectUrl = '',
  });

  factory Checkout.fromJson(Map<String, dynamic> json) {
    final networks = ((json['networks'] as List?) ?? const [])
        .map((n) => CheckoutNetwork.fromJson(n as Map<String, dynamic>))
        .toList(growable: false);

    return Checkout(
      reference: json['reference'] as String? ?? '',
      // Absent on an older response, which only ever meant a subscription.
      rail: json['rail'] as String? ?? 'subscription',
      status: json['status'] as String? ?? 'open',
      merchantName: json['merchant_name'] as String? ?? 'This merchant',
      // Shown as billing wrote it, never recomputed: two services rounding
      // the same figure differently is a support ticket.
      amount: json['amount'] as String? ?? '',
      amountAtomic: json['amount_atomic'] as String? ?? '',
      currency: json['currency'] as String? ?? '',
      networks: networks.isNotEmpty
          ? networks
          // The single-network fields are the first entry when the array is
          // absent, which is what the hosted checkout assumes too.
          : [CheckoutNetwork.fromJson(json)],
      raw: json,
      name: json['name'] as String? ?? '',
      feePayer: json['fee_payer'] as String? ?? '',
      termSeconds: (json['term_seconds'] as num?)?.toInt() ?? 0,
      intervalSeconds: (json['interval_seconds'] as num?)?.toInt() ?? 0,
      cadence: json['cadence'] as String? ?? '',
      mode: json['mode'] as String? ?? 'fixed',
      txHash: json['tx_hash'] as String? ?? '',
      redirectUrl: json['redirect_url'] as String? ?? '',
    );
  }

  final String reference;

  /// transfer, once or subscription: which rail the payer signs through.
  final String rail;
  final String status;
  final String merchantName;
  final String name;
  final String amount;
  final String amountAtomic;
  final String currency;

  /// Every chain the payer may choose between.
  final List<CheckoutNetwork> networks;

  /// customer or merchant: who bears the platform fee and the gas.
  final String feePayer;

  /// How far past the first charge the subscription's onchain end sits.
  final int termSeconds;
  final int intervalSeconds;
  final String cadence;

  /// fixed charges the exact amount; metered treats it as a per-period cap.
  final String mode;
  final String txHash;
  final String redirectUrl;

  /// Billing's payload as it arrived.
  ///
  /// Kept because the payer signs terms built from it: a field this package
  /// has not mapped yet is still reachable, rather than a release away.
  final Map<String, dynamic> raw;

  bool get isOpen => status != 'completed' && status != 'expired';

  bool get isSubscription => rail == 'subscription';

  /// Whether the payer, rather than the merchant, carries the platform fee.
  bool get payerPaysFee => feePayer == 'customer';

  CheckoutNetwork? get defaultNetwork =>
      networks.isEmpty ? null : networks.first;
}

/// One chain this checkout can be paid on, with everything the payer signs.
class CheckoutNetwork {
  const CheckoutNetwork({
    required this.network,
    required this.chainId,
    required this.tokenAddress,
    required this.tokenDecimals,
    required this.contractAddress,
    required this.recipient,
    required this.amountAtomic,
    required this.upfrontAmountAtomic,
    required this.feeBps,
    required this.feeRecipient,
    this.family = 'evm',
  });

  factory CheckoutNetwork.fromJson(Map<String, dynamic> json) =>
      CheckoutNetwork(
        network: json['network'] as String? ?? '',
        chainId: (json['chain_id'] as num?)?.toInt() ?? 0,
        tokenAddress: json['token_address'] as String? ?? '',
        tokenDecimals: (json['token_decimals'] as num?)?.toInt() ?? 0,
        contractAddress: json['contract_address'] as String? ?? '',
        recipient: json['recipient'] as String? ?? '',
        amountAtomic: json['amount_atomic'] as String? ?? '',
        upfrontAmountAtomic: json['upfront_amount_atomic'] as String? ?? '',
        feeBps: (json['fee_bps'] as num?)?.toInt() ?? 0,
        feeRecipient: json['fee_recipient'] as String? ?? '',
        family: json['family'] as String? ?? 'evm',
      );

  final String network;
  final int chainId;
  final String tokenAddress;
  final int tokenDecimals;

  /// The SubscriptionManager to authorize on this chain.
  final String contractAddress;

  /// Where the payer's tokens land: the merchant's settlement address.
  final String recipient;
  final String amountAtomic;

  /// The one-off leg this chain settles before the subscription starts.
  final String upfrontAmountAtomic;

  /// What Reclack charges here, and where it goes. Both are signed terms, so
  /// they must be the figures billing quoted for this chain.
  final int feeBps;
  final String feeRecipient;
  final String family;

  /// Whether this chain carries everything a signature needs.
  bool get isPayable =>
      chainId != 0 && tokenAddress.isNotEmpty && recipient.isNotEmpty;
}
