import 'package:flutter_test/flutter_test.dart';
import 'package:reclack_walletkit/reclack_walletkit.dart';

void main() {
  CoinbaseWalletConnector build() => CoinbaseWalletConnector(
    callback: Uri.parse('https://wallet.reclack.com/'),
  );

  test('a connector that has not connected reports nothing', () {
    final connector = build();

    expect(connector.address, isNull);
    expect(connector.chain, isNull);
    expect(connector.family, ChainFamily.evm);
    expect(connector.name, 'Coinbase Wallet');
  });

  // The first attempt here wrote their wire format by hand and their app
  // opened to a blank screen. Their own client writes it now, so what this
  // can still check is that nothing asks the wallet before it is connected.
  test('signing before connecting is refused, not sent', () {
    final connector = build();

    expect(
      () => connector.signPersonalMessage('hello'),
      throwsA(
        isA<WalletKitException>().having(
          (e) => e.reason,
          'reason',
          WalletKitReason.walletNotConnected,
        ),
      ),
    );
  });

  test('paying before connecting is refused too', () {
    final connector = build();

    expect(
      () => connector.sendTransaction(to: '0xabc', data: '0x'),
      throwsA(isA<WalletKitException>()),
    );
  });

  // A balance is a question a node answers. Without one, say so rather
  // than putting a prompt in front of somebody.
  test('reading the chain without a node says so', () {
    final connector = build();

    expect(
      () => connector.ethCall(to: '0xabc', data: '0x'),
      throwsA(
        isA<WalletKitException>().having(
          (e) => e.reason,
          'reason',
          WalletKitReason.unsupported,
        ),
      ),
    );
  });
}
