import '../theme.dart';

import 'dart:async';

/// Where the hosted checkout opens.
enum CheckoutLaunchMode {
  /// A browser tab over your app: SFSafariViewController on iOS, a Custom
  /// Tab on Android. The person stays in your app and comes back to it.
  inApp,

  /// The system browser, as its own task. Use it where a wallet extension or
  /// a password manager the payer relies on lives in that browser.
  external,
}

/// How a launched checkout ended.
enum CheckoutStatus {
  /// Paid, as far as this device knows. Move somebody along with it; never
  /// release what they bought. Fulfil on the webhook.
  paid,

  /// They closed it, or came back without paying.
  cancelled,

  /// The checkout reported a failure.
  failed,
}

/// What came back from a launched checkout.
class CheckoutOutcome {
  const CheckoutOutcome({
    required this.status,
    this.reference,
    this.transaction,
    this.message,
  });

  final CheckoutStatus status;
  final String? reference;

  /// The transaction hash, where the return url carried one.
  final String? transaction;

  /// What went wrong, for [CheckoutStatus.failed].
  final String? message;

  bool get isPaid => status == CheckoutStatus.paid;
}

/// What a caller can say about a checkout it opens.
class LaunchOptions {
  const LaunchOptions({
    this.mode = CheckoutLaunchMode.inApp,
    this.theme,
    this.onReady,
    this.onSuccess,
    this.onError,
    this.onClose,
  });

  final CheckoutLaunchMode mode;

  /// How the page should look. Merchant branding wins over it.
  final WalletKitTheme? theme;

  /// The page is open.
  final void Function(String reference)? onReady;

  /// The payment went through, as far as this device knows.
  ///
  /// Use it to move somebody along, never to release what they bought: it
  /// reports what one device believes, and a device is not where money
  /// settles. Fulfil on the webhook.
  final void Function(CheckoutOutcome payment)? onSuccess;

  final void Function(String message)? onError;

  /// They closed it, or came back without paying.
  final void Function()? onClose;
}

/// A checkout that is open, and the way it finishes.
///
/// A phone has no iframe to listen to, so completion arrives the way the web
/// handles a redirect: the hosted page sends the payer to the checkout's
/// `redirect_url`. Point that at your own deep link and hand the url you
/// receive to [complete].
class LaunchedCheckout {
  LaunchedCheckout({required this.reference, required this.url});

  final String reference;

  /// The page that was opened, for a caller that would rather present it
  /// itself in a web view.
  final String url;

  final _done = Completer<CheckoutOutcome>();
  LaunchOptions _options = const LaunchOptions();

  /// Completes once the checkout finishes, one way or another.
  Future<CheckoutOutcome> get result => _done.future;

  bool get isDone => _done.isCompleted;

  // ignore: use_setters_to_change_properties
  void attach(LaunchOptions options) => _options = options;

  /// Reads the deep link the hosted page came back to.
  ///
  /// Anything the url does not say is read as cancelled rather than paid: a
  /// return somebody triggered by closing the tab must never look like money
  /// arriving.
  void complete(Uri uri) {
    final status = uri.queryParameters['status']?.toLowerCase();
    final reference = uri.queryParameters['reference'] ?? this.reference;
    final transaction =
        uri.queryParameters['transaction'] ?? uri.queryParameters['tx'];

    switch (status) {
      case 'paid':
      case 'succeeded':
      case 'success':
        finish(
          CheckoutOutcome(
            status: CheckoutStatus.paid,
            reference: reference,
            transaction: transaction,
          ),
        );
      case 'failed':
      case 'error':
        finish(
          CheckoutOutcome(
            status: CheckoutStatus.failed,
            reference: reference,
            message: uri.queryParameters['message'] ?? 'The payment failed.',
          ),
        );
      default:
        finish(
          CheckoutOutcome(
            status: CheckoutStatus.cancelled,
            reference: reference,
          ),
        );
    }
  }

  /// Gives up on this checkout, for a caller whose web view was dismissed.
  void close() => finish(
    CheckoutOutcome(status: CheckoutStatus.cancelled, reference: reference),
  );

  /// Settles the result and fires the callback that matches it. Safe to call
  /// twice: a payer who pays and then closes the tab has still paid.
  void finish(CheckoutOutcome outcome) {
    if (_done.isCompleted) return;
    _done.complete(outcome);

    switch (outcome.status) {
      case CheckoutStatus.paid:
        _options.onSuccess?.call(outcome);
      case CheckoutStatus.failed:
        _options.onError?.call(outcome.message ?? 'The payment failed.');
      case CheckoutStatus.cancelled:
        _options.onClose?.call();
    }
  }
}
