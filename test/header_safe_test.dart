import 'package:flutter_test/flutter_test.dart';
import 'package:reclack_walletkit/reclack_walletkit.dart';

/// Header values are ASCII. These headers carry labels written for a person
/// to read, so the app supplying one can put anything in it.
void main() {
  test('it keeps a plain label unchanged', () {
    expect(ReclackClient.headerSafe('iPhone - Version 27.2.1'),
        'iPhone - Version 27.2.1');
  });

  /// The one that cost an afternoon: a middle dot used as a separator threw
  /// a FormatException inside the HTTP client, so every call failed before
  /// it left the device and read as the service being down.
  test('it replaces a typographic separator', () {
    expect(ReclackClient.headerSafe('iPhone \u00B7 Version 27.2.1'),
        'iPhone Version 27.2.1');
  });

  test('it strips control characters, header splitting included', () {
    expect(ReclackClient.headerSafe('a\r\nX-Evil: 1'), 'a X-Evil: 1');
  });

  test('a label with nothing usable in it is dropped', () {
    expect(ReclackClient.headerSafe('\u00B7\u00B7'), isNull);
    expect(ReclackClient.headerSafe(''), isNull);
    expect(ReclackClient.headerSafe(null), isNull);
  });
}
