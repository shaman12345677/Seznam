import 'package:material_ui/material_ui.dart';

import 'color_palette.dart';

class AppTheme {
  static const ink = Color(0xFF0D1B2A);
  static const paper = Color(0xFFF4F6F8);
  static const sand = Color(0xFFE0E5EC);

  static ThemeData light([ColorPalette palette = ColorPalette.slate]) {
    final c = palette.colors;
    final scheme = ColorScheme.fromSeed(
      seedColor: c.primary,
      brightness: Brightness.light,
      primary: c.primary,
      secondary: c.secondary,
      surface: paper,
      onSurface: ink,
    );
    return _base(
      scheme: scheme,
      scaffold: paper,
      card: Colors.white,
      cardBorder: sand,
      inputFill: Colors.white,
      inputBorder: const Color(0xFFCDD5E0),
      appBarFg: ink,
      soft: c.soft,
    );
  }

  static ThemeData dark([ColorPalette palette = ColorPalette.slate]) {
    final c = palette.colors;
    final scheme = ColorScheme.fromSeed(
      seedColor: c.soft,
      brightness: Brightness.dark,
      primary: c.soft,
      secondary: c.secondary,
      surface: c.darkCard,
      onSurface: const Color(0xFFE8EEF6),
      onPrimary: c.darkBg,
    );
    return _base(
      scheme: scheme,
      scaffold: c.darkBg,
      card: c.darkCard,
      cardBorder: Color.lerp(c.darkCard, Colors.white, 0.08)!,
      inputFill: Color.lerp(c.darkBg, c.darkCard, 0.5)!,
      inputBorder: Color.lerp(c.darkCard, Colors.white, 0.12)!,
      appBarFg: const Color(0xFFE8EEF6),
      soft: c.soft,
    );
  }

  static ThemeData _base({
    required ColorScheme scheme,
    required Color scaffold,
    required Color card,
    required Color cardBorder,
    required Color inputFill,
    required Color inputBorder,
    required Color appBarFg,
    required Color soft,
  }) {
    final radius = BorderRadius.circular(14);
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: scaffold,
      fontFamily: '.AppleSystemUIFont',
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: appBarFg,
        elevation: 0,
        centerTitle: false,
        scrolledUnderElevation: 0,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: inputFill,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: inputBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: inputBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.primary, width: 2),
        ),
      ),
      cardTheme: CardThemeData(
        color: card,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: cardBorder),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          visualDensity: VisualDensity.compact,
          side: WidgetStatePropertyAll(BorderSide(color: cardBorder)),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: scheme.primary,
          foregroundColor: scheme.onPrimary,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: scheme.primary,
          side: BorderSide(color: cardBorder),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      dividerTheme: DividerThemeData(color: cardBorder, space: 24),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      listTileTheme: const ListTileThemeData(
        contentPadding: EdgeInsets.symmetric(horizontal: 4),
      ),
      extensions: [SeznamColors(soft: soft)],
    );
  }

  static List<Color> unlockGradient(
    Brightness brightness, [
    ColorPalette palette = ColorPalette.slate,
  ]) {
    final c = palette.colors;
    if (brightness == Brightness.dark) {
      return [c.darkBg, Color.lerp(c.darkBg, c.darkCard, 0.4)!, c.darkCard];
    }
    return [
      Color.lerp(Colors.white, c.soft, 0.25)!,
      paper,
      Color.lerp(paper, c.soft, 0.2)!,
    ];
  }

  static Color muted(BuildContext context) =>
      Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.55);

  static Color accent(BuildContext context) =>
      Theme.of(context).colorScheme.primary;

  static Color avatarBg(BuildContext context, {required bool person}) {
    final soft = Theme.of(context).extension<SeznamColors>()?.soft ??
        const Color(0xFF98C1D9);
    if (Theme.of(context).brightness == Brightness.dark) {
      return Color.lerp(Theme.of(context).colorScheme.surface, soft, 0.15)!;
    }
    return person
        ? Color.lerp(Colors.white, soft, 0.35)!
        : Color.lerp(Colors.white, soft, 0.2)!;
  }
}

class SeznamColors extends ThemeExtension<SeznamColors> {
  const SeznamColors({required this.soft});

  final Color soft;

  @override
  SeznamColors copyWith({Color? soft}) => SeznamColors(soft: soft ?? this.soft);

  @override
  SeznamColors lerp(ThemeExtension<SeznamColors>? other, double t) {
    if (other is! SeznamColors) return this;
    return SeznamColors(soft: Color.lerp(soft, other.soft, t)!);
  }
}
