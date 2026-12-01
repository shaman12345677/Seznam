import 'package:material_ui/material_ui.dart';

enum ColorPalette {
  slate,
  graphite,
  ocean,
  wine,
  forest,
}

extension ColorPaletteX on ColorPalette {
  String get label => switch (this) {
        ColorPalette.slate => 'Modrošedá',
        ColorPalette.graphite => 'Grafit',
        ColorPalette.ocean => 'Oceán',
        ColorPalette.wine => 'Vínová',
        ColorPalette.forest => 'Lesní',
      };

  String get id => name;

  static ColorPalette fromId(String? id) => ColorPalette.values.firstWhere(
        (p) => p.name == id,
        orElse: () => ColorPalette.slate,
      );

  /// primary, secondary, lightScaffold accents
  ({Color primary, Color secondary, Color soft, Color darkBg, Color darkCard})
      get colors => switch (this) {
            ColorPalette.slate => (
                primary: const Color(0xFF1E3A5F),
                secondary: const Color(0xFFEE6C4D),
                soft: const Color(0xFF98C1D9),
                darkBg: const Color(0xFF0B1220),
                darkCard: const Color(0xFF1B2A44),
              ),
            ColorPalette.graphite => (
                primary: const Color(0xFF2F343A),
                secondary: const Color(0xFFC9A227),
                soft: const Color(0xFF9AA3AD),
                darkBg: const Color(0xFF121417),
                darkCard: const Color(0xFF22262B),
              ),
            ColorPalette.ocean => (
                primary: const Color(0xFF0B6E6E),
                secondary: const Color(0xFFF4A261),
                soft: const Color(0xFF7BC9C9),
                darkBg: const Color(0xFF071A1A),
                darkCard: const Color(0xFF123333),
              ),
            ColorPalette.wine => (
                primary: const Color(0xFF6D2E4B),
                secondary: const Color(0xFFD4A373),
                soft: const Color(0xFFC9A0B0),
                darkBg: const Color(0xFF160B12),
                darkCard: const Color(0xFF2A1522),
              ),
            ColorPalette.forest => (
                primary: const Color(0xFF1B4332),
                secondary: const Color(0xFFB08968),
                soft: const Color(0xFF95D5B2),
                darkBg: const Color(0xFF0B1410),
                darkCard: const Color(0xFF1C2E26),
              ),
          };

  Color get swatch => colors.primary;
}
