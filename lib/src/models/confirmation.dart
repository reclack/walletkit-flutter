/// What billing says after a transaction hash is handed in.
///
/// `settled` is billing's word, not the chain's and not ours. An app that
/// showed "paid" on anything else would tell the person something the
/// merchant does not believe.
class Confirmation {
  const Confirmation({
    required this.status,
    required this.confirmations,
    required this.required,
    this.subscriptionId = '',
    this.txHash = '',
  });

  factory Confirmation.fromJson(Map<String, dynamic> json) => Confirmation(
    status: json['status'] as String? ?? '',
    confirmations: (json['confirmations'] as num?)?.toInt() ?? 0,
    required: (json['required_confirmations'] as num?)?.toInt() ?? 0,
    subscriptionId: json['subscription_id'] as String? ?? '',
    txHash: json['tx_hash'] as String? ?? '',
  );

  final String status;
  final int confirmations;
  final int required;
  final String subscriptionId;
  final String txHash;

  /// The only thing that means paid.
  bool get settled => status == 'active';

  /// Still on the chain's clock: show progress, not a result.
  bool get pending => !settled;
}
