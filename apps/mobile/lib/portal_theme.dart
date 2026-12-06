import 'package:flutter/material.dart';

abstract final class PortalColors {
  static const canvas = Color(0xFFF7F7F5);
  static const surface = Colors.white;
  static const text = Color(0xFF202124);
  static const muted = Color(0xFF62625D);
  static const border = Color(0xFFE5E5DF);
  static const brand = Color(0xFF14A800);
  static const green = Color(0xFF1F7A13);
  static const greenWash = Color(0xFFEAF6E7);
  static const blue = Color(0xFF236294);
  static const blueWash = Color(0xFFDCEEFF);
  static const amber = Color(0xFF805B00);
  static const amberWash = Color(0xFFFFF5DB);
  static const red = Color(0xFFA84637);
  static const redWash = Color(0xFFFFF0ED);
  static const neutral = Color(0xFFF1F1ED);
}

abstract final class PortalSpacing {
  static const small = 8.0;
  static const medium = 12.0;
  static const large = 16.0;
  static const page = 20.0;
  static const section = 24.0;
}

abstract final class PortalRadii {
  static const control = 8.0;
  static const panel = 12.0;
}

ThemeData portalTheme() {
  const colors = ColorScheme.light(
    primary: PortalColors.green,
    onPrimary: Colors.white,
    surface: PortalColors.surface,
    onSurface: PortalColors.text,
    onSurfaceVariant: PortalColors.muted,
    outline: PortalColors.border,
    secondaryContainer: PortalColors.greenWash,
    onSecondaryContainer: PortalColors.green,
    error: PortalColors.red,
  );

  return ThemeData(
    colorScheme: colors,
    scaffoldBackgroundColor: PortalColors.canvas,
    fontFamilyFallback: const ['Arial', 'Helvetica'],
    appBarTheme: const AppBarTheme(
      backgroundColor: PortalColors.surface,
      foregroundColor: PortalColors.text,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      shape: Border(bottom: BorderSide(color: PortalColors.border)),
    ),
    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: PortalColors.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: PortalColors.greenWash,
      labelTextStyle: WidgetStatePropertyAll(
        TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: PortalColors.surface,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
    ),
    dividerTheme: const DividerThemeData(
      color: PortalColors.border,
      space: 1,
      thickness: 1,
    ),
  );
}
