import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

//
// Flutter has a color profile issue so colors will look different
// on Apple devices.
// https://github.com/flutter/flutter/issues/55092
// https://github.com/flutter/flutter/issues/39113

extension LKColors on Colors {
  // ---- 品牌色：单一深蓝主色 + 亮蓝高亮 ----
  // primary 作为按钮 / FAB / 选中态 / 本地消息气泡填充，白字对比度 ≥ 4.5:1
  static const primary = Color(0xFF2563EB);
  static const primaryBright = Color(0xFF60A5FA); // 高亮强调：焦点边框、链接、状态
  static const primaryDark = Color(0xFF1E40AF); // 按压态

  // ---- 中性色阶（冷灰，暗色主题）----
  static const neutral50 = Color(0xFFF9FAFB);
  static const neutral100 = Color(0xFFF3F4F6);
  static const neutral200 = Color(0xFFE5E7EB);
  static const neutral300 = Color(0xFFD1D5DB);
  static const neutral400 = Color(0xFF9CA3AF);
  static const neutral500 = Color(0xFF6B7280);
  static const neutral600 = Color(0xFF4B5563);
  static const neutral700 = Color(0xFF242834);
  static const neutral800 = Color(0xFF1A1D26); // 抬升表面（弹层、输入框）
  static const neutral900 = Color(0xFF12141B); // 卡片
  static const neutral950 = Color(0xFF0B0C10); // 页面背景

  // ---- 语义色 ----
  static const emerald400 = Color(0xFF34D399);
  static const red400 = Color(0xFFF87171);
  static const amber400 = Color(0xFFFBBF24);

  // ---- 角色映射 ----
  static const bgDark = neutral950;
  static const fgDark = neutral50;
  static const cardDark = neutral900;
  static const primaryFgDark = neutral50; // 主色填充上的前景色
  static const secondaryDark = neutral800;
  static const mutedFgDark = neutral400;
  static const destructiveDark = red400;
  static const borderDark = Color(0x1AFFFFFF);
  static const inputDark = Color(0x29FFFFFF);
  static const inputFillDark = Color(0x0DFFFFFF);

  // ---- 兼容旧别名（指向新色板，避免历史引用编译失败）----
  static const lkAccent = primary;
  static const lkAccentDark = primaryBright;
  static const lkBlue = primary;
  static const lkDarkBlue = neutral900;
  static const lkGreen = emerald400;
  static const lkRed = red400;
  static const lkGray1 = bgDark;
  static const lkGray2 = cardDark;
  static const lkGray3 = neutral700;
  static const surface = cardDark;
  static const surfaceAlt = neutral800;
  static const border = borderDark;
  static const textPrimary = fgDark;
  static const textSecondary = mutedFgDark;
}

class LiveKitTheme {
  final bgColor = LKColors.bgDark;
  final textColor = LKColors.fgDark;
  final cardColor = LKColors.cardDark;
  final accentColor = LKColors.primary;
  final destructiveColor = LKColors.destructiveDark;

  ThemeData buildThemeData(BuildContext ctx) {
    final baseTextTheme = GoogleFonts.interTextTheme(Theme.of(ctx).textTheme);
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      appBarTheme: AppBarTheme(
        backgroundColor: bgColor,
        foregroundColor: textColor,
        elevation: 0,
      ),
      cardColor: cardColor,
      scaffoldBackgroundColor: bgColor,
      canvasColor: bgColor,
      dividerTheme: const DividerThemeData(color: LKColors.border),
      iconTheme: IconThemeData(color: textColor),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ButtonStyle(
          textStyle: WidgetStateProperty.all<TextStyle>(
            baseTextTheme.labelLarge!.copyWith(fontWeight: FontWeight.w700),
          ),
          padding: WidgetStateProperty.all<EdgeInsets>(
            const EdgeInsets.symmetric(vertical: 14, horizontal: 20),
          ),
          shape: WidgetStateProperty.all<OutlinedBorder>(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) {
              return Colors.white.withValues(alpha: 0.6);
            }
            return Colors.white;
          }),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) {
              return accentColor.withValues(alpha: 0.4);
            }
            if (states.contains(WidgetState.pressed)) {
              return LKColors.primaryDark;
            }
            if (states.contains(WidgetState.hovered) ||
                states.contains(WidgetState.focused)) {
              return LKColors.primaryBright;
            }
            return accentColor;
          }),
          overlayColor: WidgetStateProperty.all<Color>(Colors.transparent),
          animationDuration: const Duration(milliseconds: 150),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: accentColor,
        foregroundColor: Colors.white,
      ),
      checkboxTheme: CheckboxThemeData(
        checkColor: WidgetStateProperty.all(Colors.white),
        fillColor: WidgetStateProperty.all(accentColor),
      ),
      switchTheme: SwitchThemeData(
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return accentColor;
          }
          return LKColors.lkGray3;
        }),
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return Colors.white;
          }
          return LKColors.textSecondary;
        }),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: LKColors.surfaceAlt,
        selectedColor: accentColor,
        labelStyle: const TextStyle(color: LKColors.textPrimary),
        secondaryLabelStyle: const TextStyle(color: Colors.white),
        checkmarkColor: Colors.white,
        side: const BorderSide(color: LKColors.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: cardColor,
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: LKColors.border),
          borderRadius: BorderRadius.circular(12),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: LKColors.surfaceAlt,
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: LKColors.border),
          borderRadius: BorderRadius.circular(12),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: textColor,
          side: const BorderSide(color: LKColors.border),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: textColor,
          disabledForegroundColor: LKColors.textSecondary.withValues(alpha: 0.5),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: LKColors.surfaceAlt,
        contentTextStyle: const TextStyle(color: LKColors.textPrimary),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      textTheme: baseTextTheme.apply(
        displayColor: textColor,
        bodyColor: textColor,
        decorationColor: textColor,
      ),
      hintColor: LKColors.textSecondary,
      inputDecorationTheme: InputDecorationTheme(
        labelStyle: const TextStyle(color: LKColors.primaryBright),
        hintStyle: TextStyle(color: LKColors.textSecondary.withValues(alpha: 0.8)),
        filled: true,
        fillColor: LKColors.inputFillDark,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 14,
        ),
        border: const OutlineInputBorder(
          borderSide: BorderSide(color: LKColors.inputDark),
          borderRadius: BorderRadius.all(Radius.circular(8)),
        ),
        enabledBorder: const OutlineInputBorder(
          borderSide: BorderSide(color: LKColors.inputDark),
          borderRadius: BorderRadius.all(Radius.circular(8)),
        ),
        focusedBorder: const OutlineInputBorder(
          borderSide: BorderSide(color: LKColors.primary),
          borderRadius: BorderRadius.all(Radius.circular(8)),
        ),
      ),
      colorScheme: ColorScheme.fromSeed(
        brightness: Brightness.dark,
        seedColor: accentColor,
        primary: accentColor,
        onPrimary: Colors.white,
        surface: bgColor,
        secondary: LKColors.lkGreen,
        error: destructiveColor,
      ),
    );
  }
}
