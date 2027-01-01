import 'dart:io' show Platform;

import 'package:url_launcher/url_launcher.dart';

import 'api_client.dart';
import 'connect_request.dart';

/// How a wallet is reached from inside an app.
///
/// Not every wallet speaks the same protocol, and the ones that do not are
/// the ones people actually hold: Coinbase ended WalletConnect support, and
/// Phantom never offered it. A picker that assumes one transport opens those
/// wallets to a screen that does nothing.
enum WalletTransport {
  /// A relay session, which most wallets still speak.
  walletConnect('walletconnect'),

  /// Coinbase's own handshake, over cbwallet://.
  coinbase('coinbase'),

  /// Phantom's deep links, with their own encrypted envelope.
  phantom('phantom'),

  /// Named by the catalogue but not implemented here.
  unknown('');

  const WalletTransport(this.wire);

  final String wire;

  static WalletTransport parse(String? value) => values.firstWhere(
    (t) => t.wire == value,
    orElse: () => WalletTransport.unknown,
  );
}

/// One wallet the app can offer, as the catalogue describes it.
class CatalogWallet {
  const CatalogWallet({
    required this.id,
    required this.name,
    required this.transport,
    required this.families,
    this.iosScheme = '',
    this.androidScheme = '',
    this.installUrl = '',
    this.iconUrl = '',
  });

  factory CatalogWallet.fromJson(Map<String, dynamic> json) {
    final schemes = (json['schemes'] as Map<String, dynamic>?) ?? const {};

    return CatalogWallet(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      transport: WalletTransport.parse(json['transport'] as String?),
      families: ((json['families'] as List?) ?? const [])
          .map((f) => f == 'svm' ? ChainFamily.svm : ChainFamily.evm)
          .toList(growable: false),
      iosScheme: schemes['ios'] as String? ?? '',
      androidScheme: schemes['android'] as String? ?? '',
      // The API sends install_url. Read, not cast: a cast renames nothing at
      // runtime, and the link would be an empty string nobody noticed.
      installUrl: json['install_url'] as String? ?? '',
      iconUrl: json['icon_url'] as String? ?? '',
    );
  }

  final String id;
  final String name;
  final WalletTransport transport;
  final List<ChainFamily> families;
  final String iosScheme;
  final String androidScheme;
  final String installUrl;
  final String iconUrl;

  /// The scheme this platform would open, or empty where none is published.
  String get scheme => Platform.isIOS ? iosScheme : androidScheme;

  bool signsFor(ChainFamily family) => families.contains(family);

  /// Whether this build can actually reach it. A transport the catalogue
  /// names and this build does not have is listed and not offered: a row
  /// that says so is far better than one that silently does nothing.
  bool get reachable => transport != WalletTransport.unknown;
}

/// The wallets this app can offer, read from public configuration.
///
/// Configuration rather than a list in the bundle, for the reason the
/// browser kit's catalogue exists: copies drift, and a wallet that changes
/// its scheme should not need an app release.
///
/// Never throws. An empty catalogue is a working picker with nothing in it
/// rather than a screen that fails to open.
class WalletCatalog {
  const WalletCatalog(this._client);

  final ReclackClient _client;

  Future<List<CatalogWallet>> fetch() async {
    try {
      final data = await _client.send<Map<String, dynamic>>(
        'GET',
        '/v1/configurations',
        query: {'name': 'wallets'},
      );

      final rows = (data['data'] as List?) ?? const [];
      if (rows.isEmpty) return const [];

      final value = (rows.first as Map<String, dynamic>)['value'];
      if (value is! List) return const [];

      return value
          .whereType<Map<String, dynamic>>()
          .map(CatalogWallet.fromJson)
          .where((w) => w.id.isNotEmpty && w.name.isNotEmpty)
          .toList(growable: false);
    } on Object {
      return const [];
    }
  }
}

/// Which of these wallets are on this phone.
///
/// Best effort, and deliberately so. iOS answers only for schemes declared
/// in LSApplicationQueriesSchemes, capped at fifty, and Android needs
/// matching `<queries>` entries. An undeclared wallet reads as not installed,
/// so it is offered rather than hidden: a wallet somebody holds that we
/// failed to detect must still be reachable.
Future<Set<String>> installedWallets(List<CatalogWallet> wallets) async {
  final out = <String>{};

  for (final wallet in wallets) {
    final scheme = wallet.scheme;
    if (scheme.isEmpty) continue;
    try {
      if (await canLaunchUrl(Uri.parse(scheme))) out.add(wallet.id);
    } on Object {
      continue;
    }
  }
  return out;
}
