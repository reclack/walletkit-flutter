/// Minimal ABI encoding: the four calls Reclack's payment path makes.
///
/// A port of the web SDK's `abi.ts`, byte for byte. The hosted checkout and
/// this app must produce identical calldata, because they authorize the same
/// contract against the same terms.
library;

import 'package:reclack_walletkit/src/errors.dart';

/// A left-padded 32-byte word, from an integer or a hex string.
String word(Object value) {
  String hex;
  if (value is BigInt) {
    if (value.isNegative) {
      throw WalletKitException(
        WalletKitReason.unknown,
        'negative values are not encodable here',
      );
    }
    hex = value.toRadixString(16);
  } else if (value is int) {
    return word(BigInt.from(value));
  } else {
    hex = (value as String).toLowerCase().replaceFirst(RegExp(r'^0x'), '');
  }
  if (hex.length > 64) {
    throw WalletKitException(
      WalletKitReason.unknown,
      'value does not fit in a 32-byte word',
    );
  }
  return hex.padLeft(64, '0');
}

/// An address as a word, refusing anything that is not one.
String addressWord(String address) {
  if (!RegExp(r'^0x[0-9a-fA-F]{40}$').hasMatch(address)) {
    throw WalletKitException(
      WalletKitReason.unknown,
      'invalid address: $address',
    );
  }
  return word(address);
}

/// A bytes32 value, right-padded: the one argument that is not left-aligned.
String bytes32(String hex) {
  final raw = hex.toLowerCase().replaceFirst(RegExp(r'^0x'), '');
  if (raw.length > 64 || RegExp(r'[^0-9a-f]').hasMatch(raw)) {
    throw WalletKitException(WalletKitReason.unknown, 'invalid bytes32');
  }
  return raw.padRight(64, '0');
}

/// Concatenates a selector and its already-encoded words into calldata.
String calldata(String selector, List<String> words) => selector + words.join();

/// The checkout reference as the bytes the contract records.
///
/// Refused rather than truncated when it will not fit: a reference the chain
/// records wrongly is a payment nobody can reconcile.
String externalRefFromToken(String token) {
  if (!RegExp(r'^[A-Za-z0-9_-]{1,32}$').hasMatch(token)) {
    throw WalletKitException(
      WalletKitReason.unknown,
      'This payment link cannot be referenced onchain.',
    );
  }
  return token.codeUnits.map((c) => c.toRadixString(16).padLeft(2, '0')).join();
}

/// Selectors are pinned constants rather than hashed at runtime: these
/// signatures are fixed, and a hash computed here is a second place to get
/// them wrong.
class Selectors {
  const Selectors._();

  /// transfer(address,uint256)
  static const transfer = '0xa9059cbb';

  /// approve(address,uint256)
  static const approve = '0x095ea7b3';

  /// allowance(address,address)
  static const allowance = '0xdd62ed3e';

  /// balanceOf(address)
  static const balanceOf = '0x70a08231';

  /// Nine arguments, with feeTo between the rate and the reference:
  /// subscribeAndPay(address,uint128,uint32,uint48,uint8,uint128,uint16,address,bytes32)
  static const subscribeAndPay = '0xac76a733';
}

/// The contract's Mode enum.
class ChargeMode {
  const ChargeMode._();

  static const fixed = 0;
  static const metered = 1;
}

/// A chain Reclack charges nothing on needs no fee destination, and the
/// contract refuses a non-zero rate without one.
const noFeeRecipient = '0x0000000000000000000000000000000000000000';
