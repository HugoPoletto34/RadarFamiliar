import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';

/// "Eu" no mapa: coral escuro da marca, com texto branco acessível.
const meColor = AppColors.tertiaryDark;

const _palette = [
  AppColors.primary,
  AppColors.accentDark,
  Color(0xFF3D6B9A),
  Color(0xFF8E4A62),
  Color(0xFF6B4C7A),
  Color(0xFFB86B3A),
  Color(0xFF2F6B4F),
  Color(0xFF4A6B8A),
];

/// Cor pela ordem de entrada no grupo: os 8 primeiros amigos nunca repetem cor.
Color friendColor(int index) => _palette[index % _palette.length];
