/// What a checkout sells, for a session this app creates itself.
///
/// A server that has a secret key should create the session there instead and
/// hand the app the reference: it can set terms this cannot.
class CheckoutParams {
  const CheckoutParams({
    this.priceId,
    this.amount,
    this.networks,
    this.customer,
    this.redirectUrl,
    this.feePayer,
    this.expiresIn,
    this.metadata,
  });

  /// The catalogue price this checkout sells. A recurring price makes paying
  /// it start a subscription, since the price carries the cadence.
  final String? priceId;

  /// What to charge when no price is named, written the way it is read:
  /// "100.00", not base units. A string, because money does not survive a
  /// double. A [priceId] wins over this.
  final String? amount;

  /// The networks the payer may choose between, the first leading. Empty
  /// offers every chain you can actually be paid on.
  final List<String>? networks;

  /// Whatever you know about who is paying. Shown, never trusted as
  /// identity: the wallet the chain records is what identifies a payer.
  final Map<String, Object?>? customer;

  /// Where the payer goes once they have paid.
  ///
  /// On a phone this is how a hosted checkout gets back to you: set it to
  /// your own deep link and hand the incoming url to
  /// `LaunchedCheckout.complete`.
  final String? redirectUrl;

  /// Who bears the fees on this checkout. The merchant by default.
  final String? feePayer;

  /// How long the page stays payable, in seconds. Unguessable is not the
  /// same as valid forever.
  final int? expiresIn;

  final Map<String, Object?>? metadata;

  Map<String, Object?> toJson() => {
    'price_id': ?priceId,
    'amount': ?amount,
    'networks': ?networks,
    'customer': ?customer,
    'redirect_url': ?redirectUrl,
    'fee_payer': ?feePayer,
    'expires_in': ?expiresIn,
    'metadata': ?metadata,
  };
}

/// A checkout that exists and can be paid.
class CheckoutSession {
  const CheckoutSession({required this.reference, required this.url});

  factory CheckoutSession.fromJson(Map<String, dynamic> json) =>
      CheckoutSession(
        // The API calls the reference `id`; everything else here calls it a
        // reference, and one name is better than two for the same string.
        reference: (json['id'] ?? json['reference']) as String,
        url: json['url'] as String? ?? '',
      );

  /// `chk_…`, which is what launch takes.
  final String reference;

  /// The hosted page, for a caller that would rather redirect than embed.
  final String url;
}
