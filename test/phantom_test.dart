import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pinenacl/x25519.dart';
import 'package:reclack_walletkit/reclack_walletkit.dart';

void main() {
  // The envelope is the whole security of this transport: a reply nobody
  // else could have sealed is what makes a deep link safe to act on.
  test('a sealed reply opens with the shared secret and not without', () {
    final app = PrivateKey.generate();
    final wallet = PrivateKey.generate();
    final stranger = PrivateKey.generate();

    final theirs = Box(myPrivateKey: wallet, theirPublicKey: app.publicKey);
    final nonce = PineNaClUtils.randombytes(24);
    final sealed = theirs.encrypt(
      utf8.encode(jsonEncode({'public_key': 'abc', 'session': 'xyz'})),
      nonce: nonce,
    );

    final ours = Box(myPrivateKey: app, theirPublicKey: wallet.publicKey);
    final opened = jsonDecode(
      utf8.decode(ours.decrypt(sealed.cipherText, nonce: nonce)),
    );
    expect(opened['public_key'], 'abc');

    // Somebody else's key opens nothing, which is what stops a link the app
    // did not ask for from signing anybody in.
    final wrong = Box(myPrivateKey: stranger, theirPublicKey: wallet.publicKey);
    expect(
      () => wrong.decrypt(sealed.cipherText, nonce: nonce),
      throwsA(anything),
    );
  });

  test('a connector that has not connected reports nothing', () {
    final connector = PhantomWalletConnector(redirectScheme: 'reclack://');

    expect(connector.address, isNull);
    expect(connector.chain, isNull);
    expect(connector.family, ChainFamily.svm);
    expect(connector.name, 'Phantom');
  });

  // A link for a request nobody made must not be acted on.
  test('an unexpected link is dropped', () {
    final connector = PhantomWalletConnector(redirectScheme: 'reclack://');

    expect(connector.complete(Uri.parse('reclack://connect?data=x')), isFalse);
  });
}
