/// Which palette to open in.
enum ThemeMode { light, dark, system }

/// How Reclack's surfaces should look in your app.
///
/// The same four values the browser package takes. Colours must be
/// `#rrggbb`: anything else is ignored and the default stands, so a value
/// from an API response can never end up inside a style.
class WalletKitTheme {
  const WalletKitTheme({
    this.mode = ThemeMode.system,
    this.brand,
    this.radius,
    this.fontFamily,
  });

  /// Light, dark, or whatever the phone is set to.
  final ThemeMode mode;

  /// Worn by the primary action, as `#rrggbb`.
  final String? brand;

  /// The corner radius surfaces use.
  final double? radius;

  /// The type family. Inherited from your app when absent.
  final String? fontFamily;

  /// The brand colour, or null where it is not a colour.
  ///
  /// Validated rather than trusted: a merchant's theme often comes from
  /// their own API, and a string that reaches a style unchecked is a string
  /// that can carry more than a colour.
  String? get validBrand {
    final value = brand;
    if (value == null) return null;
    return RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value) ? value : null;
  }

  /// What the hosted checkout understands in a url. System resolves on the
  /// page itself, so it is left off rather than guessed here.
  String? get hostedMode => switch (mode) {
    ThemeMode.light => 'light',
    ThemeMode.dark => 'dark',
    ThemeMode.system => null,
  };
}
