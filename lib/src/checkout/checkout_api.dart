import 'package:url_launcher/url_launcher.dart';

import '../api_client.dart';
import '../errors.dart';
import '../theme.dart';
import '../models/models.dart';
import 'launch.dart';
import 'params.dart';

/// Creating a checkout, and opening one.
///
/// The same four things the browser package does: initialize, url, redirect
/// and launch. What differs is where a launched checkout opens and how it
/// comes back, because a phone has no iframe to talk to.
class CheckoutApi {
  const CheckoutApi({
    required ReclackClient client,
    required String origin,
    String? publicKey,
  }) : _client = client, // ignore: prefer_initializing_formals
       _origin = origin, // ignore: prefer_initializing_formals
       _publicKey = publicKey; // ignore: prefer_initializing_formals

  final ReclackClient _client;
  final String _origin;
  final String? _publicKey;

  /// Reads a checkout your server created.
  Future<Checkout> read(String reference) => _client.checkout(reference);

  /// Opens a checkout from the app, with the publishable key.
  ///
  /// For an app with no server of its own to call. One that has should
  /// create the session with its secret key and hand the reference down: it
  /// can set terms this cannot.
  Future<CheckoutSession> initialize(CheckoutParams params) async {
    final key = _publicKey?.trim();
    if (key == null || key.isEmpty) {
      throw const WalletKitException(
        WalletKitReason.invalidRequest,
        'checkout.initialize needs a publishable key. Pass publicKey, or '
        'create the session on your server and launch its reference.',
      );
    }

    final data = await _client.send<Map<String, dynamic>>(
      'POST',
      '/v1/checkouts',
      body: params.toJson(),
      headers: {'API-Key': key},
    );
    return CheckoutSession.fromJson(data);
  }

  /// Where the hosted checkout for this reference is.
  String url(String reference, {WalletKitTheme? theme}) {
    final base =
        '${_origin.replaceAll(RegExp(r"/$"), "")}'
        '/${Uri.encodeComponent(reference)}';
    // The only thing a redirect can carry: there is no frame to send an init
    // message to, so the palette travels in the address.
    final mode = theme?.hostedMode;
    return mode == null ? base : '$base?theme=$mode';
  }

  /// Sends the payer to the hosted checkout and forgets about it.
  ///
  /// Use [launch] where you want to know how it ended.
  Future<bool> redirect(
    String reference, {
    WalletKitTheme? theme,
    CheckoutLaunchMode mode = CheckoutLaunchMode.inApp,
  }) => _open(url(reference, theme: theme), mode);

  /// Opens the hosted checkout and hands back something that finishes.
  ///
  /// Completion arrives through the checkout's own `redirect_url`: point it
  /// at your deep link, and give the url you receive to
  /// [LaunchedCheckout.complete].
  Future<LaunchedCheckout> launch(
    String reference, {
    LaunchOptions options = const LaunchOptions(),
  }) async {
    final target = url(reference, theme: options.theme);
    final launched = LaunchedCheckout(reference: reference, url: target)
      ..attach(options);

    final opened = await _open(target, options.mode);
    if (!opened) {
      launched.finish(
        CheckoutOutcome(
          status: CheckoutStatus.failed,
          reference: reference,
          message: 'The checkout could not be opened on this device.',
        ),
      );
      return launched;
    }

    options.onReady?.call(reference);
    return launched;
  }

  Future<bool> _open(String target, CheckoutLaunchMode mode) => launchUrl(
    Uri.parse(target),
    mode: mode == CheckoutLaunchMode.inApp
        ? LaunchMode.inAppBrowserView
        : LaunchMode.externalApplication,
  );
}
