import 'package:flutter/material.dart';

/// Paleta do Pino, extraída da logo oficial.
///
/// Petrol `#0F4C5C` é a cor primária. Turquesa `#4ECDC4` é o acento
/// decorativo; em texto e ícones sobre fundo claro use [accentDark].
/// Coral `#FF7E67` é o acento quente (pinos, destaques).
abstract final class AppColors {
  static const Color primary = Color(0xFF0F4C5C);
  static const Color primaryDark = Color(0xFF0A3640);
  static const Color primaryLight = Color(0xFF3D7A88);
  static const Color accent = Color(0xFF4ECDC4);
  static const Color accentDark = Color(0xFF1B7A74);
  static const Color accentSoft = Color(0xFFD4F1EE);

  static const Color tertiary = Color(0xFFFF7E67);
  static const Color tertiaryDark = Color(0xFFC44732);
  static const Color tertiarySoft = Color(0xFFFFE6E1);

  static const Color background = Color(0xFFF6FAFA);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color surfaceMuted = Color(0xFFE7F1F2);

  static const Color onPrimary = Color(0xFFFFFFFF);
  static const Color textPrimary = Color(0xFF14343C);
  static const Color textSecondary = Color(0xFF4A6B72);

  static const Color border = Color(0xFFC5D9DC);
  static const Color error = Color(0xFFC45C5C);
  static const Color success = Color(0xFF1B7A74);
  static const Color warning = Color(0xFFE8A87C);
}
