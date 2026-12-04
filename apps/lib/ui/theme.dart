import 'package:flutter/material.dart';

const brand = Color(0xFF4F46E5);

/// Zusätzliche Farben für Hinweise und Status – hell und dunkel wie in der Web-Oberfläche.
@immutable
class Tones extends ThemeExtension<Tones> {
  const Tones({
    required this.ok,
    required this.okSoft,
    required this.warn,
    required this.warnSoft,
    required this.danger,
    required this.dangerSoft,
    required this.brandSoft,
    required this.brandInk,
    required this.mark,
  });

  final Color ok, okSoft, warn, warnSoft, danger, dangerSoft, brandSoft, brandInk, mark;

  static const light = Tones(
    ok: Color(0xFF15803D),
    okSoft: Color(0xFFE6F6EC),
    warn: Color(0xFFB45309),
    warnSoft: Color(0xFFFDF4E1),
    danger: Color(0xFFC92A2A),
    dangerSoft: Color(0xFFFDECEC),
    brandSoft: Color(0xFFEEF0FE),
    brandInk: Color(0xFF3F37C9),
    mark: Color(0xFFFDE68A),
  );

  static const dark = Tones(
    ok: Color(0xFF5FD08A),
    okSoft: Color(0xFF1F3A2A),
    warn: Color(0xFFF2C14E),
    warnSoft: Color(0xFF3B3220),
    danger: Color(0xFFF2817A),
    dangerSoft: Color(0xFF452624),
    brandSoft: Color(0xFF2E2C5A),
    brandInk: Color(0xFFC7CBFB),
    mark: Color(0xFF7A6522),
  );

  @override
  Tones copyWith() => this;

  @override
  Tones lerp(ThemeExtension<Tones>? other, double t) => t < 0.5 ? this : (other as Tones? ?? this);
}

extension ToneAccess on BuildContext {
  Tones get tones => Theme.of(this).extension<Tones>()!;
  ColorScheme get colors => Theme.of(this).colorScheme;
  TextTheme get text => Theme.of(this).textTheme;
}

ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: brand,
    brightness: brightness,
    primary: dark ? const Color(0xFF8B87F7) : brand,
    surface: dark ? const Color(0xFF1B1D24) : Colors.white,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: dark ? const Color(0xFF14161C) : const Color(0xFFF8F9FC),
    extensions: [dark ? Tones.dark : Tones.light],
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? const Color(0xFF14161C) : const Color(0xFFF8F9FC),
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0.5,
      centerTitle: false,
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
    ),
    chipTheme: ChipThemeData(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}
