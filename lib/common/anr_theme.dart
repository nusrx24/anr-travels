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
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));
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
      elevation: 1,
      shadowColor: const Color(0x220B2545),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: Color(0xFFDDE4EE)),
      ),
    ),
    // Primary actions: cyan with navy text (white on cyan is too faint).
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(
      minimumSize: const Size(64, 50), shape: shape,
      backgroundColor: AnrColors.cyan, foregroundColor: AnrColors.navy,
      textStyle: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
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
      border: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(12))),
      enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
          borderSide: BorderSide(color: AnrColors.outline)),
      focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
          borderSide: BorderSide(color: AnrColors.blue, width: 2)),
    ),
    chipTheme: const ChipThemeData(
      backgroundColor: Colors.white,
      selectedColor: AnrColors.cyanSoft,
      side: BorderSide(color: AnrColors.outline),
      shape: StadiumBorder(),
      labelStyle: TextStyle(color: AnrColors.ink),
    ),
    // Navy navigation (phone bar and desktop rail): white labels, the
    // current tab on a cyan pill.
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: AnrColors.navy,
      indicatorColor: AnrColors.cyan,
      height: 68,
      labelTextStyle: WidgetStateProperty.all(const TextStyle(
          fontSize: 12.5, fontWeight: FontWeight.w600,
          color: Colors.white)),
      iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? AnrColors.navy : Colors.white)),
    ),
    navigationRailTheme: const NavigationRailThemeData(
      backgroundColor: AnrColors.navy,
      indicatorColor: AnrColors.cyan,
      selectedIconTheme: IconThemeData(color: AnrColors.navy),
      unselectedIconTheme: IconThemeData(color: Colors.white),
      selectedLabelTextStyle: TextStyle(color: Colors.white,
          fontWeight: FontWeight.w700),
      unselectedLabelTextStyle: TextStyle(color: Color(0xFFD6E2F0)),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: AnrColors.navy,
      contentTextStyle: TextStyle(color: Colors.white, fontSize: 15),
      behavior: SnackBarBehavior.floating,
    ),
    dividerTheme: const DividerThemeData(color: Color(0xFFDDE4EE)),
  );
}

/// An app-bar title that shrinks to fit a small phone instead of being cut
/// off ("Booking deta…").
class BarTitle extends StatelessWidget {
  const BarTitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(text),
      );
}

/// The light title bar of a main tab (Trips, Bookings) under the navy ANR
/// header, so the two never look like two stacked headers.
AppBar pageBar(String title, {List<Widget> actions = const []}) => AppBar(
      automaticallyImplyLeading: false,
      backgroundColor: AnrColors.surface,
      foregroundColor: AnrColors.navy,
      elevation: 0,
      scrolledUnderElevation: 0,
      toolbarHeight: 60,
      titleSpacing: 20,
      titleTextStyle: const TextStyle(color: AnrColors.navy, fontSize: 24,
          fontWeight: FontWeight.w800),
      title: BarTitle(title),
      actions: [...actions, const SizedBox(width: 8)],
    );

/// A small rounded status label ("Open · local test"). Green-tinted when
/// [good]; the words carry the meaning, never the colour alone.
class StatusPill extends StatelessWidget {
  const StatusPill(this.text, {super.key, this.good = false});
  final String text;
  final bool good;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: ShapeDecoration(
          color: good ? const Color(0xFFE3F5EA) : const Color(0xFFEDF1F6),
          shape: StadiumBorder(side: BorderSide(color: good
              ? const Color(0xFF8CC9A3) : AnrColors.outline)),
        ),
        child: Text(text, style: TextStyle(fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: good ? const Color(0xFF14532D) : AnrColors.ink)),
      );
}

/// An icon and a short fact on a light tag (bus, AC, fare).
class InfoTag extends StatelessWidget {
  const InfoTag(this.icon, this.text, {super.key});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(color: const Color(0xFFEFF4FA),
            borderRadius: BorderRadius.circular(10)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          ExcludeSemantics(child: Icon(icon, size: 16,
              color: AnrColors.navyLight)),
          const SizedBox(width: 6),
          Text(text, style: const TextStyle(fontSize: 13.5,
              fontWeight: FontWeight.w600, color: AnrColors.ink)),
        ]),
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
