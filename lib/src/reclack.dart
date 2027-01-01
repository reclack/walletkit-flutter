import 'package:dio/dio.dart';

import 'api_client.dart';
import 'checkout/checkout_api.dart';

/// Where the API lives, unless you are pointed at a sandbox.
const defaultApiUrl = 'https://api.reclack.com';

/// Where the hosted checkout lives.
const defaultCheckoutOrigin = 'https://pay.reclack.com';

/// Prefixes that mean somebody has pasted the wrong key.
const _secretPrefixes = ['rk_live_', 'rk_sandbox_', 'sk_'];

/// Reclack, as one object: create a checkout, open one, and know how it
/// ended. The same surface as the browser package.
class Reclack {
  Reclack({
    String? publicKey,
    String apiUrl = defaultApiUrl,
    String checkoutOrigin = defaultCheckoutOrigin,
    Dio? dio,
    String? appName,
    String? deviceName,
    AuthHeaders? headers,
  }) : _publicKey = publicKey?.trim() {
    // Caught here rather than at the API, because by then it has already
    // been sent. An app bundle is readable by anybody who downloads it, so a
    // secret key in one is a secret key in everybody's hands.
    final key = _publicKey;
    if (key != null && _secretPrefixes.any(key.startsWith)) {
      throw ArgumentError.value(
        '***',
        'publicKey',
        'That is a secret key. An app bundle is public; use the '
            'publishable key (pk_...).',
      );
    }

    client = ReclackClient(
      baseUrl: apiUrl,
      dio: dio,
      appName: appName,
      deviceName: deviceName,
      headers: headers,
    );
    checkout = CheckoutApi(
      client: client,
      origin: checkoutOrigin,
      publicKey: key,
    );
  }

  final String? _publicKey;

  /// The HTTP client, for calls this package does not wrap.
  late final ReclackClient client;

  /// Creating a checkout, and opening one.
  late final CheckoutApi checkout;

  void dispose() => client.dispose();
}
