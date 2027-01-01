/// Base58, Bitcoin's alphabet, which Solana also uses.
///
/// Here because a Solana wallet is handed the message base58-encoded and
/// answers with a base58 signature, and the one thing this package must not
/// do is guess at either.
library;

const _alphabet = '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz';

/// Encodes bytes, as a wallet expects the message to arrive.
String encodeBase58(List<int> raw) {
  var zeros = 0;
  while (zeros < raw.length && raw[zeros] == 0) {
    zeros++;
  }

  // Starts empty, not at [0]: all-zero input has no digits of its own, and
  // a placeholder zero would be written as one '1' too many.
  final digits = <int>[];
  for (final byte in raw.skip(zeros)) {
    var carry = byte;
    for (var i = 0; i < digits.length; i++) {
      carry += digits[i] << 8;
      digits[i] = carry % 58;
      carry ~/= 58;
    }
    while (carry > 0) {
      digits.add(carry % 58);
      carry ~/= 58;
    }
  }

  final out = StringBuffer();
  for (var i = 0; i < zeros; i++) {
    out.write(_alphabet[0]);
  }
  for (var i = digits.length - 1; i >= 0; i--) {
    out.write(_alphabet[digits[i]]);
  }
  return out.toString();
}

/// Decodes one, for checking an address is well formed. Null where the text
/// is not base58 at all.
List<int>? decodeBase58(String value) {
  if (value.isEmpty) return null;

  // Empty for the same reason as above: "11" is two zero bytes, not three.
  final bytes = <int>[];
  for (final rune in value.runes) {
    final index = _alphabet.indexOf(String.fromCharCode(rune));
    if (index < 0) return null;

    var carry = index;
    for (var i = 0; i < bytes.length; i++) {
      carry += bytes[i] * 58;
      bytes[i] = carry & 0xff;
      carry >>= 8;
    }
    while (carry > 0) {
      bytes.add(carry & 0xff);
      carry >>= 8;
    }
  }

  var zeros = 0;
  while (zeros < value.length && value[zeros] == _alphabet[0]) {
    zeros++;
  }
  return [...List<int>.filled(zeros, 0), ...bytes.reversed];
}

/// Whether this is a well-formed Solana account address: 32 bytes, base58.
bool isSolanaAddress(String value) => decodeBase58(value.trim())?.length == 32;
