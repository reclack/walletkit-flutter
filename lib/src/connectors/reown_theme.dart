import 'package:flutter/material.dart';
import 'package:reown_appkit/reown_appkit.dart';

/// Dresses the wallet picker in the host app's brightness and accent.
///
/// Wrapped above the navigator, because the picker is a modal route and reads
/// its theme from the context it is pushed into. Reown stays inside this
/// package: an app sets a brightness and a colour, not somebody's SDK types.
class WalletConnectorTheme extends StatelessWidget {
  const WalletConnectorTheme({
    required this.child,
    required this.dark,
    this.accent,
    super.key,
  });

  final Widget child;

  /// Follow the app, not the system: an app that has chosen dark should not
  /// hand somebody a white sheet halfway through connecting.
  final bool dark;

  /// The brand colour the picker's buttons and selections take.
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final tint = accent;

    return ReownAppKitModalTheme(
      isDarkMode: dark,
      themeData: tint == null
          ? null
          : ReownAppKitModalThemeData(
              darkColors: ReownAppKitModalColors.darkMode.copyWith(
                accent100: tint,
                accent090: tint.withValues(alpha: 0.9),
                accent080: tint.withValues(alpha: 0.8),
              ),
              lightColors: ReownAppKitModalColors.lightMode.copyWith(
                accent100: tint,
                accent090: tint.withValues(alpha: 0.9),
                accent080: tint.withValues(alpha: 0.8),
              ),
            ),
      child: child,
    );
  }
}
