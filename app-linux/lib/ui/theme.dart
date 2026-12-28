import 'package:flutter/material.dart';

import 'skin.dart';

/// Colours. The accent colours come from the chosen look (Settings › Appearance);
/// green/amber/orange/red keep their meaning (good / warning / hot / danger) in every look.
class AppColors {
  static Color get bg0 => Skin.current.bg[1];
  static Color get bg1 => Skin.current.bg[0];
  static Color get cyan => Skin.current.a1;
  static Color get blue => Skin.current.a3;
  static Color get violet => Skin.current.a2;
  static Color get pink => Skin.current.a4;
  static const green = Color(0xFF3EE6A8);
  static const amber = Color(0xFFFFC857);
  static const orange = Color(0xFFFF9F5A);
  static const red = Color(0xFFFF6B6B);
  static const text = Color(0xFFF4F6FF);
  static const sub = Color(0xB8E6E9FF);
  static const faint = Color(0x73E6E9FF);
  static const line = Color(0x24FFFFFF);
}

/// Text styles used everywhere. Numbers use tabular figures so they don't jiggle.
class T {
  static const _tab = [FontFeature.tabularFigures()];
  static const hero = TextStyle(fontSize: 44, fontWeight: FontWeight.w700, height: 1.0, letterSpacing: -1.2, color: AppColors.text, fontFeatures: _tab);
  static const big = TextStyle(fontSize: 30, fontWeight: FontWeight.w700, height: 1.05, letterSpacing: -0.6, color: AppColors.text, fontFeatures: _tab);
  static const num = TextStyle(fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: -0.3, color: AppColors.text, fontFeatures: _tab);
  static const title = TextStyle(fontSize: 16, fontWeight: FontWeight.w700, letterSpacing: -0.1, color: AppColors.text);
  static const body = TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AppColors.text);
  static const sub = TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: AppColors.sub, fontFeatures: _tab);
  static const small = TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppColors.faint, letterSpacing: 0.2, fontFeatures: _tab);
  static const label = TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.faint, letterSpacing: 1.4);
  static const unit = TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.sub);
}

ThemeData buildTheme() {
  final base = ThemeData(
    brightness: Brightness.dark,
    useMaterial3: true,
    colorSchemeSeed: AppColors.cyan,
    fontFamily: 'Roboto',
    fontFamilyFallback: const ['Noto Sans Bengali'],
  );
  final dialog = Color.lerp(AppColors.bg0, AppColors.bg1, 0.6)!;
  // a thin light edge, like the glass cards have
  final edge = Look.current.card == CardKind.liquid ? BorderSide(color: Colors.white.withValues(alpha: 0.22)) : BorderSide.none;
  return base.copyWith(
    scaffoldBackgroundColor: Colors.transparent,
    canvasColor: Colors.transparent,
    textTheme: base.textTheme.apply(bodyColor: AppColors.text, displayColor: AppColors.text),
    popupMenuTheme: PopupMenuThemeData(color: dialog, surfaceTintColor: Colors.transparent, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: edge)),
    dialogTheme: DialogThemeData(backgroundColor: dialog, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28), side: edge)),
    bottomSheetTheme: const BottomSheetThemeData(backgroundColor: Colors.transparent),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: Color.lerp(dialog, Colors.white, 0.08),
      contentTextStyle: const TextStyle(color: AppColors.text),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: edge),
    ),
    timePickerTheme: TimePickerThemeData(backgroundColor: dialog),
    datePickerTheme: DatePickerThemeData(backgroundColor: dialog),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.white : AppColors.sub),
      trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? AppColors.cyan.withValues(alpha: 0.85) : Colors.white.withValues(alpha: 0.12)),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
    ),
  );
}
