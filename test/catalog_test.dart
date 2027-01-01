import 'package:flutter_test/flutter_test.dart';
import 'package:reclack_walletkit/reclack_walletkit.dart';

void main() {
  test('the wallets people actually hold have bundled artwork', () {
    for (final id in ['metamask', 'coinbase', 'phantom', 'trust', 'rainbow']) {
      expect(walletLogo(id), isNotNull, reason: id);
      expect(walletLogo(id), contains('packages/reclack_walletkit/'));
    }
  });

  // A wallet with no file is a monogram, not a broken image.
  test('an unknown wallet has none', () {
    expect(walletLogo('nothing-like-this'), isNull);
  });

  test('a catalogue row reads its transport and families', () {
    final wallet = CatalogWallet.fromJson(const {
      'id': 'coinbase',
      'name': 'Coinbase Wallet',
      'transport': 'coinbase',
      'families': ['evm'],
      'schemes': {'ios': 'cbwallet://', 'android': 'cbwallet://'},
      'install_url': 'https://example.com',
    });

    expect(wallet.transport, WalletTransport.coinbase);
    expect(wallet.signsFor(ChainFamily.evm), isTrue);
    expect(wallet.signsFor(ChainFamily.svm), isFalse);
    expect(wallet.reachable, isTrue);
    // install_url on the wire, installUrl here: a cast renames nothing at
    // runtime, and the link would be an empty string nobody noticed.
    expect(wallet.installUrl, 'https://example.com');
  });

  test('a transport this build does not have is not reachable', () {
    final wallet = CatalogWallet.fromJson(const {
      'id': 'x',
      'name': 'X',
      'transport': 'carrier-pigeon',
      'families': ['evm'],
    });

    expect(wallet.transport, WalletTransport.unknown);
    expect(wallet.reachable, isFalse);
  });

  test('the transports this build does speak are offered', () {
    for (final transport in ['walletconnect', 'phantom', 'coinbase']) {
      final wallet = CatalogWallet.fromJson({
        'id': 'x',
        'name': 'X',
        'transport': transport,
        'families': const ['evm'],
      });
      expect(wallet.reachable, isTrue, reason: transport);
    }
  });
}
