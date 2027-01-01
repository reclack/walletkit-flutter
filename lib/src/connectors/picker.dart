import 'package:flutter/material.dart' hide ThemeMode;
import 'package:url_launcher/url_launcher.dart';

import '../catalog.dart';
import '../connect_request.dart';
import '../icons.dart';
import '../theme.dart';

/// Asks which wallet, in your app's own colours.
///
/// Ours rather than a connector SDK's sheet, for the reason the browser
/// package draws its own: a picker that lists a wallet it cannot reach is
/// worse than one that lists fewer. Every row here has a transport behind it
/// or says plainly that it has not.
Future<CatalogWallet?> showWalletPicker(
  BuildContext context, {
  required List<CatalogWallet> wallets,
  Set<String> installed = const {},
  ChainFamily? family,
  WalletKitTheme theme = const WalletKitTheme(),
  String title = 'Choose a wallet',
}) {
  final shown = family == null
      ? wallets
      : wallets.where((w) => w.signsFor(family)).toList(growable: false);

  // Installed first, then the rest: somebody holding a wallet should not
  // scroll past five they do not.
  final sorted = [...shown]
    ..sort((a, b) {
      final left = installed.contains(a.id) ? 0 : 1;
      final right = installed.contains(b.id) ? 0 : 1;
      return left == right ? a.name.compareTo(b.name) : left - right;
    });

  final palette = _Palette.of(context, theme);

  // Five, then a way to the rest. A sheet that opens onto sixty-eight rows
  // asks somebody to read a directory; almost everybody holds one of the
  // first few, and the long tail is a search away rather than in the way.
  return showModalBottomSheet<CatalogWallet>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheet) => _Compact(
      wallets: sorted,
      installed: installed,
      palette: palette,
      title: title,
      onSearch: () async {
        final chosen = await _showAll(
          sheet,
          wallets: sorted,
          installed: installed,
          palette: palette,
        );
        if (chosen != null && sheet.mounted) Navigator.of(sheet).pop(chosen);
      },
    ),
  );
}

/// The whole list, taller, with the search that makes it usable.
Future<CatalogWallet?> _showAll(
  BuildContext context, {
  required List<CatalogWallet> wallets,
  required Set<String> installed,
  required _Palette palette,
}) {
  return showModalBottomSheet<CatalogWallet>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * 0.88,
    ),
    builder: (context) =>
        _All(wallets: wallets, installed: installed, palette: palette),
  );
}

/// The colours a row is drawn in, resolved once.
///
/// From the merchant's theme where they set one, from the app's own
/// otherwise: a picker that ignores the surrounding app is the thing that
/// makes an embedded sheet look embedded.
class _Palette {
  const _Palette({
    required this.surface,
    required this.ink,
    required this.muted,
    required this.brand,
    required this.radius,
    required this.fontFamily,
  });

  factory _Palette.of(BuildContext context, WalletKitTheme theme) {
    final dark = switch (theme.mode) {
      ThemeMode.light => false,
      ThemeMode.dark => true,
      // The app's own, which already followed the phone if it was set to.
      ThemeMode.system => Theme.of(context).brightness == Brightness.dark,
    };

    final brand = theme.validBrand;

    return _Palette(
      surface: dark ? const Color(0xFF15151A) : Colors.white,
      ink: dark ? Colors.white : const Color(0xFF0B0B10),
      muted: dark ? const Color(0xFF9A9AA6) : const Color(0xFF6B6B78),
      brand: brand == null
          ? Theme.of(context).colorScheme.primary
          : Color(int.parse('FF${brand.substring(1)}', radix: 16)),
      radius: theme.radius ?? 18,
      fontFamily: theme.fontFamily,
    );
  }

  final Color surface;
  final Color ink;
  final Color muted;
  final Color brand;
  final double radius;
  final String? fontFamily;
}

/// What opens first: the few, and a door to the many.
class _Compact extends StatelessWidget {
  const _Compact({
    required this.wallets,
    required this.installed,
    required this.palette,
    required this.title,
    required this.onSearch,
  });

  final List<CatalogWallet> wallets;
  final Set<String> installed;
  final _Palette palette;
  final String title;
  final VoidCallback onSearch;

  static const _shown = 5;

  @override
  Widget build(BuildContext context) {
    final top = wallets.take(_shown).toList(growable: false);
    final rest = wallets.length - top.length;

    return _Surface(
      palette: palette,
      title: title,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final wallet in top)
            _Row(
              wallet: wallet,
              isInstalled: installed.contains(wallet.id),
              palette: palette,
            ),
          if (rest > 0)
            _SearchRow(count: rest, palette: palette, onTap: onSearch),
        ],
      ),
    );
  }
}

/// The row that opens the rest, counted so nobody has to guess how many.
class _SearchRow extends StatelessWidget {
  const _SearchRow({
    required this.count,
    required this.palette,
    required this.onTap,
  });

  final int count;
  final _Palette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 4),
      child: Material(
        color: palette.muted.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(palette.radius),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(palette.radius),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            child: Row(
              children: [
                Icon(Icons.search, size: 19, color: palette.muted),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Search wallet',
                    style: TextStyle(
                      color: palette.ink,
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      fontFamily: palette.fontFamily,
                    ),
                  ),
                ),
                Text(
                  '$count',
                  style: TextStyle(
                    color: palette.muted,
                    fontSize: 13,
                    fontFamily: palette.fontFamily,
                  ),
                ),
                const SizedBox(width: 6),
                Icon(Icons.chevron_right, size: 18, color: palette.muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Every wallet, as a grid, filtered as you type.
///
/// A grid rather than a list because sixty-eight rows is a directory and a
/// grid of marks is a page somebody can scan: the logo is what people
/// recognise, and four to a row puts twenty on screen instead of six.
class _All extends StatefulWidget {
  const _All({
    required this.wallets,
    required this.installed,
    required this.palette,
  });

  final List<CatalogWallet> wallets;
  final Set<String> installed;
  final _Palette palette;

  @override
  State<_All> createState() => _AllState();
}

class _AllState extends State<_All> {
  final _search = TextEditingController();

  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final query = _query.trim().toLowerCase();
    final shown = query.isEmpty
        ? widget.wallets
        : widget.wallets
              .where((w) => w.name.toLowerCase().contains(query))
              .toList(growable: false);

    // Material, not a DecoratedBox: a ListTile paints its background and its
    // ink on the nearest Material ancestor, and asserts when a coloured box
    // sits in between. In debug that assert throws inside the tile's build,
    // so the rows come out as error boxes and a tap on one reaches nothing.
    return Material(
      color: palette.surface,
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(palette.radius + 8),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Back to the five, and out altogether: a sheet two deep needs
            // both, or the way out of the second is to guess.
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
              child: Row(
                children: [
                  _Bar(
                    icon: Icons.chevron_left,
                    tooltip: 'Back',
                    palette: palette,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  Expanded(
                    child: Text(
                      'All wallets',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: palette.ink,
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        fontFamily: palette.fontFamily,
                      ),
                    ),
                  ),
                  _Bar(
                    icon: Icons.close,
                    tooltip: 'Close',
                    palette: palette,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: palette.muted.withValues(alpha: 0.16)),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: _Search(
                controller: _search,
                palette: palette,
                onChanged: (value) => setState(() => _query = value),
              ),
            ),
            if (shown.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
                child: Text(
                  'No wallet matches "$query".',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: palette.muted,
                    fontSize: 13.5,
                    fontFamily: palette.fontFamily,
                  ),
                ),
              )
            else
              Flexible(
                child: GridView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 4,
                    childAspectRatio: 0.82,
                  ),
                  itemCount: shown.length,
                  itemBuilder: (context, i) => _Tile(
                    wallet: shown[i],
                    isInstalled: widget.installed.contains(shown[i].id),
                    palette: palette,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// One wallet in the grid: its mark, and its name under it.
class _Tile extends StatelessWidget {
  const _Tile({
    required this.wallet,
    required this.isInstalled,
    required this.palette,
  });

  final CatalogWallet wallet;
  final bool isInstalled;
  final _Palette palette;

  @override
  Widget build(BuildContext context) {
    final reachable = wallet.reachable;

    return Opacity(
      opacity: reachable ? 1 : 0.45,
      child: InkWell(
        borderRadius: BorderRadius.circular(palette.radius),
        onTap: !reachable
            ? null
            : isInstalled || wallet.installUrl.isEmpty
            ? () => Navigator.of(context).pop(wallet)
            : () => _install(),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _Mark(
              wallet: wallet,
              palette: palette,
              isInstalled: isInstalled && reachable,
              size: 56,
              radius: 16,
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                wallet.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: palette.ink,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  fontFamily: palette.fontFamily,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _install() async {
    final url = Uri.tryParse(wallet.installUrl);
    if (url != null) await launchUrl(url, mode: LaunchMode.externalApplication);
  }
}

/// A round button in the sheet's own bar.
class _Bar extends StatelessWidget {
  const _Bar({
    required this.icon,
    required this.tooltip,
    required this.palette,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final _Palette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onTap,
      tooltip: tooltip,
      icon: Icon(icon, size: 24, color: palette.ink),
    );
  }
}

/// The handle, the title and the surface both sheets share.
class _Surface extends StatelessWidget {
  const _Surface({
    required this.palette,
    required this.title,
    required this.child,
  });

  final _Palette palette;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Material, not a DecoratedBox: a ListTile paints its background and its
    // ink on the nearest Material ancestor, and asserts when a coloured box
    // sits in between. In debug that assert throws inside the tile's build,
    // so the rows come out as error boxes and a tap on one reaches nothing.
    return Material(
      color: palette.surface,
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(palette.radius + 8),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(top: 10, bottom: 12),
              decoration: BoxDecoration(
                color: palette.muted.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
              child: Text(
                title,
                style: TextStyle(
                  color: palette.ink,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  fontFamily: palette.fontFamily,
                ),
              ),
            ),
            Flexible(child: child),
          ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.wallet,
    required this.isInstalled,
    required this.palette,
  });

  final CatalogWallet wallet;
  final bool isInstalled;
  final _Palette palette;

  @override
  Widget build(BuildContext context) {
    // A wallet this build cannot reach is shown and disabled rather than
    // hidden: somebody looking for it should learn it is coming, not think
    // we never heard of it.
    final reachable = wallet.reachable;

    return Opacity(
      opacity: reachable ? 1 : 0.45,
      child: ListTile(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(palette.radius),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 20),
        leading: _Mark(
          wallet: wallet,
          palette: palette,
          isInstalled: isInstalled && reachable,
        ),
        title: Text(
          wallet.name,
          style: TextStyle(
            color: palette.ink,
            fontSize: 15.5,
            fontWeight: FontWeight.w600,
            fontFamily: palette.fontFamily,
          ),
        ),
        // Nothing under the name: the check on the mark says installed in
        // no room at all, and a column of "Get it" under every other name
        // is noise that says nothing.
        subtitle: reachable
            ? null
            : Text(
                'Not supported here yet',
                style: TextStyle(
                  color: palette.muted,
                  fontSize: 12.5,
                  fontFamily: palette.fontFamily,
                ),
              ),
        // No trailing glyph: the row is the tap target, the check says
        // installed, and a chevron on every line is furniture.
        trailing: null,
        onTap: !reachable
            ? null
            : isInstalled || wallet.installUrl.isEmpty
            ? () => Navigator.of(context).pop(wallet)
            : () => _install(context),
      ),
    );
  }

  Future<void> _install(BuildContext context) async {
    final url = Uri.tryParse(wallet.installUrl);
    if (url == null) return;
    await launchUrl(url, mode: LaunchMode.externalApplication);
  }
}

class _Mark extends StatelessWidget {
  const _Mark({
    required this.wallet,
    required this.palette,
    this.isInstalled = false,
    this.size = 40,
    this.radius = 12,
  });

  final CatalogWallet wallet;
  final _Palette palette;
  final bool isInstalled;
  final double size;
  final double radius;

  /// Where this wallet's artwork lives inside the package, or null where
  /// none ships for it and the monogram stands instead.
  String? get _logo =>
      walletLogo(wallet.id)?.replaceFirst('packages/reclack_walletkit/', '');

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size + 4,
      height: size + 4,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          _artwork(size),
          if (isInstalled)
            Positioned(
              right: 0,
              bottom: 0,
              child: _Installed(palette: palette),
            ),
        ],
      ),
    );
  }

  Widget _artwork(double size) {
    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: palette.muted.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(radius),
      ),
      child: _logo == null
          ? Center(
              child: Text(
                wallet.name.characters.first.toUpperCase(),
                style: TextStyle(
                  color: palette.ink,
                  fontWeight: FontWeight.w700,
                  fontFamily: palette.fontFamily,
                ),
              ),
            )
          : Image.asset(
              _logo!,
              package: 'reclack_walletkit',
              fit: BoxFit.cover,
              // A missing file must not take the sheet with it.
              errorBuilder: (context, _, _) => Center(
                child: Text(
                  wallet.name.characters.first.toUpperCase(),
                  style: TextStyle(color: palette.ink),
                ),
              ),
            ),
    );
  }
}

/// A check on the corner of the mark: this wallet is already on the phone.
///
/// A badge rather than a word, because the row has a name to show and the
/// fact fits in eighteen points.
class _Installed extends StatelessWidget {
  const _Installed({required this.palette});

  final _Palette palette;

  static const _green = Color(0xFF2ECC71);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 17,
      height: 17,
      decoration: BoxDecoration(
        color: _green,
        shape: BoxShape.circle,
        // A ring in the sheet's own colour, so the badge reads as separate
        // from whatever artwork it lands on.
        border: Border.all(color: palette.surface, width: 2),
      ),
      child: const Icon(Icons.check, size: 10, color: Colors.white),
    );
  }
}

/// The filter, in the picker's own colours rather than the form field the
/// host app happens to have themed.
class _Search extends StatelessWidget {
  const _Search({
    required this.controller,
    required this.palette,
    required this.onChanged,
  });

  final TextEditingController controller;
  final _Palette palette;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      onChanged: onChanged,
      textInputAction: TextInputAction.search,
      autocorrect: false,
      style: TextStyle(
        color: palette.ink,
        fontSize: 15,
        fontFamily: palette.fontFamily,
      ),
      decoration: InputDecoration(
        hintText: 'Search wallets',
        hintStyle: TextStyle(
          color: palette.muted,
          fontSize: 15,
          fontFamily: palette.fontFamily,
        ),
        prefixIcon: Icon(Icons.search, size: 19, color: palette.muted),
        filled: true,
        fillColor: palette.muted.withValues(alpha: 0.10),
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(palette.radius),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }
}
