import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'errors.dart';
import 'models/models.dart';

/// Extra headers to send with a request.
///
/// The hook a host app hangs its own credentials on. This package has no
/// session of its own: reading a checkout needs none, and anything that does
/// belongs to whoever is embedding this.
typedef AuthHeaders = Future<Map<String, String>> Function();

/// The HTTP half of the kit: the Reclack API calls a payment needs, and
/// nothing else. Knows nothing about wallets.
///
/// Every call here is anonymous. A checkout reference is the capability, the
/// way a payment link is, so a customer pays without an account anywhere.
class ReclackClient {
  ReclackClient({
    String baseUrl = 'https://api.reclack.com',
    Dio? dio,
    String? appName,
    String? deviceName,
    this.headers,
    Duration timeout = const Duration(seconds: 20),
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               baseUrl: baseUrl,
               connectTimeout: timeout,
               receiveTimeout: timeout,
               sendTimeout: timeout,
               contentType: Headers.jsonContentType,
               // Non-2xx is handled here rather than thrown as a transport
               // error, so a refusal the API explained keeps its body.
               validateStatus: (s) => s != null && s < 500,
             ),
           ) {
    // What the session list calls this phone. Sent rather than derived
    // from the user agent, which on a phone says the HTTP library's name
    // and nothing a person would recognise.
    final device = headerSafe(deviceName);
    if (device != null) _dio.options.headers['Reclack-Device'] = device;

    final client = headerSafe(appName);
    if (client != null) _dio.options.headers['Reclack-Client'] = client;
  }

  /// A header value, or null where nothing usable is left.
  ///
  /// Header values are ASCII. Both of these are labels written for a person
  /// to read, and an app is free to build one out of anything: a single
  /// typographic character makes every request throw before it is sent,
  /// which reaches the person as the whole service being unreachable.
  @visibleForTesting
  static String? headerSafe(String? value) {
    if (value == null) return null;
    final clean = String.fromCharCodes(
      value.runes.map((r) => r >= 0x20 && r < 0x7F ? r : 0x20),
    ).replaceAll(RegExp(r'\s+'), ' ').trim();
    return clean.isEmpty ? null : clean;
  }

  final Dio _dio;

  /// Supplied by the host app where its own calls need a credential. Left
  /// null for a plain integration, which needs none.
  final AuthHeaders? headers;

  /// The Dio instance, for a host app that layers its own calls on this one.
  Dio get http => _dio;

  // --- checkout -------------------------------------------------------------

  /// Reads a payment session your server created.
  Future<Checkout> checkout(String reference) async {
    final data = await send<Map<String, dynamic>>(
      'GET',
      '/v1/checkout/$reference',
    );
    return Checkout.fromJson(data);
  }

  /// Hands Reclack the transaction hash the wallet produced.
  ///
  /// The verdict is usually pending: a submitted transaction is not a payment
  /// until the chain has the confirmations the merchant requires.
  Future<Confirmation> confirmCheckout({
    required String reference,
    required String txHash,
    String? network,
    String? wallet,
  }) async {
    final data = await send<Map<String, dynamic>>(
      'POST',
      '/v1/checkout/$reference/confirm',
      body: {'tx_hash': txHash, 'network': ?network, 'wallet': ?wallet},
    );
    return Confirmation.fromJson(data);
  }

  // --- plumbing -------------------------------------------------------------

  /// One request, with this package's error handling.
  ///
  /// Public so a host app can reach endpoints this package does not wrap and
  /// still get a `WalletKitException` rather than a raw Dio failure.
  Future<T> send<T>(
    String method,
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    Map<String, String>? headers,
  }) async {
    final extra = {...?await this.headers?.call(), ...?headers};

    final Response response;
    try {
      response = await _dio.request<dynamic>(
        path,
        data: body,
        queryParameters: query,
        options: Options(method: method, headers: extra.isEmpty ? null : extra),
      );
    } on DioException catch (e) {
      throw WalletKitException(
        WalletKitReason.unavailable,
        'Reclack could not be reached. Check your connection and try again.',
        status: e.response?.statusCode,
      );
    }

    final code = response.statusCode ?? 0;
    if (code < 200 || code >= 300) throw exceptionFrom(response);
    if (null is T && response.data == null) return null as T;
    return response.data as T;
  }

  /// Reads the error body Reclack returns, so a caller switches on a reason
  /// rather than matching message strings.
  WalletKitException exceptionFrom(Response response) {
    final body = response.data;
    final error = body is Map<String, dynamic>
        ? body['error'] as Map<String, dynamic>?
        : null;
    final code = error?['code'] as String?;
    final message = error?['message'] as String?;
    return WalletKitException(
      reasonFor(code, response.statusCode),
      message ?? 'Something went wrong. Please try again.',
      code: code,
      status: response.statusCode,
    );
  }

  void dispose() => _dio.close(force: true);
}
