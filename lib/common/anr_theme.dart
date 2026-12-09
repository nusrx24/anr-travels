import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// ANR brand colours (navy, blue, cyan) and the one shared theme used on
/// phones and desktops. Text on every surface meets WCAG AA contrast.
class AnrColors {
  static const navy = Color(0xFF0B2545);
  static const navyLight = Color(0xFF13315C);
  static const blue = Color(0xFF1565C0);
  static const cyan = Color(0xFF00A8E8);
  static const cyanSoft = Color(0xFFD7F2FC);
  static const surface = Color(0xFFF4F7FB);
  static const card = Colors.white;
  static const outline = Color(0xFF8DA2BB);
  static const ink = Color(0xFF0E1A2B);
  static const muted = Color(0xFF4A5B70);
  // Seat states: never colour alone; each also has an icon and a label.
  static const seatAvailable = Colors.white;
  static const seatSelected = cyan;
  static const seatBooked = Color(0xFFD5DCE6);
}

/// The bundled ANR logo (supplied by ANR).
const anrLogoAsset = 'branding/anr_logo_settings.jpg';

/// Minimum touch target for buttons (Material guidance: 48 dp).
const _touch = Size(64, 48);

ThemeData anrTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: AnrColors.blue,
    primary: AnrColors.navy,
    onPrimary: Colors.white,
    secondary: AnrColors.cyan,
    onSecondary: AnrColors.navy,
    tertiary: AnrColors.blue,
    surface: AnrColors.card,
    onSurface: AnrColors.ink,
    onSurfaceVariant: AnrColors.muted,
    outline: AnrColors.outline,
    primaryContainer: const Color(0xFFDCE8F7),
    onPrimaryContainer: AnrColors.navy,
    secondaryContainer: AnrColors.cyanSoft,
    onSecondaryContainer: AnrColors.navy,
  );
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(10));
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: AnrColors.surface,
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    textTheme: Typography.blackMountainView.apply(
      bodyColor: AnrColors.ink, displayColor: AnrColors.ink),
    appBarTheme: const AppBarTheme(
      // Light status-bar icons over the navy bar (Android).
      systemOverlayStyle: SystemUiOverlayStyle.light,
      backgroundColor: AnrColors.navy,
      foregroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
      titleTextStyle: TextStyle(color: Colors.white, fontSize: 20,
          fontWeight: FontWeight.w700),
    ),
    cardTheme: CardThemeData(
      color: AnrColors.card,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFFDDE4EE)),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(
      minimumSize: _touch, shape: shape,
      backgroundColor: AnrColors.navy, foregroundColor: Colors.white,
      textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
    )),
    elevatedButtonTheme: ElevatedButtonThemeData(style: ElevatedButton.styleFrom(
      minimumSize: _touch, shape: shape,
      backgroundColor: AnrColors.navy, foregroundColor: Colors.white,
    )),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(
      minimumSize: _touch, shape: shape, foregroundColor: AnrColors.navy,
      side: const BorderSide(color: AnrColors.navyLight),
    )),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(
      minimumSize: _touch, foregroundColor: AnrColors.blue,
    )),
    iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(
      minimumSize: const Size(48, 48),
    )),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(),
      enabledBorder: OutlineInputBorder(
          borderSide: BorderSide(color: AnrColors.outline)),
      focusedBorder: OutlineInputBorder(
          borderSide: BorderSide(color: AnrColors.blue, width: 2)),
    ),
    chipTheme: const ChipThemeData(
      backgroundColor: Colors.white,
      selectedColor: AnrColors.cyanSoft,
      side: BorderSide(color: AnrColors.outline),
      labelStyle: TextStyle(color: AnrColors.ink),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.white,
      indicatorColor: AnrColors.cyanSoft,
      labelTextStyle: WidgetStateProperty.all(const TextStyle(
          fontSize: 12.5, fontWeight: FontWeight.w600,
          color: AnrColors.navy)),
      iconTheme: WidgetStateProperty.all(
          const IconThemeData(color: AnrColors.navy)),
    ),
    navigationRailTheme: const NavigationRailThemeData(
      backgroundColor: Colors.white,
      indicatorColor: AnrColors.cyanSoft,
      selectedIconTheme: IconThemeData(color: AnrColors.navy),
      unselectedIconTheme: IconThemeData(color: AnrColors.muted),
      selectedLabelTextStyle: TextStyle(color: AnrColors.navy,
          fontWeight: FontWeight.w700),
      unselectedLabelTextStyle: TextStyle(color: AnrColors.muted),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: AnrColors.navy,
      contentTextStyle: TextStyle(color: Colors.white, fontSize: 15),
      behavior: SnackBarBehavior.floating,
    ),
    dividerTheme: const DividerThemeData(color: Color(0xFFDDE4EE)),
  );
}

/// The ANR logo, sized for headers (rounded, never stretched).
class AnrLogo extends StatelessWidget {
  const AnrLogo({super.key, this.size = 40});
  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.18),
        child: Image.asset(anrLogoAsset, width: size, height: size,
            fit: BoxFit.cover, semanticLabel: 'ANR Travels logo'),
      );
}
