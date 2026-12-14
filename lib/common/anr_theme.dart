import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// ANR Royal Cobalt & Sky Blue palette (matched to the ANR Travels emblem)
/// and Corbel-inspired glass design tokens used across phones and desktops.
class AnrColors {
  static const navy = Color(0xFF0A2240);
  static const navyLight = Color(0xFF1A56A8);
  static const ocean = Color(0xFF0F3466);
  static const blue = Color(0xFF1565C0);
  static const cyan = Color(0xFF38BDF8);
  static const cyanSoft = Color(0xFFD6EAFF);
  static const surface = Color(0xFFE7EFF9);
  static const card = Color(0xFFFAFDFE);
  static const outline = Color(0x290A2240);
  static const ink = Color(0xFF0A2240);
  static const muted = Color(0xFF425973);
  static const faint = Color(0xFF5D748E);

  // ANR Logo Blue mesh glows & cohesive sapphire-to-ice KPI tiles
  static const meshA = Color(0xFF9AC8FA);
  static const meshB = Color(0xFFB3DCF8);
  static const meshC = Color(0xFFBFDBFE);
  static const tileSky = Color(0xFFAED7FF);
  static const tileMint = Color(0xFFC4E4FF);
  static const tileMist = Color(0xFFD8ECFF);
  static const tileIce = Color(0xFFEAF4FF);

  static const up = Color(0xFF146C4B);
  static const upSoft = Color(0xFFD6EFE5);
  static const down = Color(0xFFB1412A);
  static const downSoft = Color(0xFFF8E1DA);
  static const warn = Color(0xFF85580A);
  static const warnSoft = Color(0xFFF5EAD2);

  static const glass = Color(0xB3FFFFFF);
  static const glassStrong = Color(0xEAFFFFFF);
  static const glassRim = Color(0xE6FFFFFF);
  static const well = Color(0x101565C0);
  static const line = Color(0x180F3466);

  // Seat states: never colour alone; each also has an icon and a label.
  static const seatAvailable = Colors.white;
  static const seatSelected = Color(0xFFAED7FF);
  static const seatBooked = Color(0xFFD4E0EE);
}

/// The bundled ANR logo (supplied by ANR).
const anrLogoAsset = 'branding/anr_logo_settings.jpg';

/// Minimum touch target for buttons (Material guidance: 48 dp).
const _touch = Size(64, 48);

ThemeData anrTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: AnrColors.blue,
    primary: AnrColors.ocean,
    onPrimary: Colors.white,
    secondary: AnrColors.tileSky,
    onSecondary: AnrColors.ink,
    tertiary: AnrColors.blue,
    surface: AnrColors.card,
    onSurface: AnrColors.ink,
    onSurfaceVariant: AnrColors.muted,
    outline: const Color(0xFF8DAAD0),
    primaryContainer: AnrColors.cyanSoft,
    onPrimaryContainer: AnrColors.ink,
    secondaryContainer: AnrColors.tileMist,
    onSecondaryContainer: AnrColors.ink,
  );
  const pillShape = StadiumBorder();
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: AnrColors.surface,
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    textTheme: Typography.blackMountainView.apply(
      bodyColor: AnrColors.ink,
      displayColor: AnrColors.ink,
    ),
    appBarTheme: const AppBarTheme(
      systemOverlayStyle: SystemUiOverlayStyle.dark,
      backgroundColor: Color(0xFFE7EFF9),
      foregroundColor: AnrColors.ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: AnrColors.ink,
        fontSize: 21,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
      ),
    ),
    cardTheme: CardThemeData(
      color: AnrColors.glassStrong,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: AnrColors.glassRim, width: 1.2),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 44),
        shape: pillShape,
        backgroundColor: AnrColors.ocean,
        foregroundColor: const Color(0xFFF3F8FF),
        textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        minimumSize: _touch,
        shape: pillShape,
        backgroundColor: AnrColors.ocean,
        foregroundColor: Colors.white,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 42),
        shape: pillShape,
        backgroundColor: const Color(0xADFFFFFF),
        foregroundColor: AnrColors.ink,
        side: const BorderSide(color: Color(0x2814202A)),
        textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 42),
        shape: pillShape,
        foregroundColor: AnrColors.blue,
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: Color(0xC2FFFFFF),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(14)),
        borderSide: BorderSide(color: Color(0x2814202A)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(14)),
        borderSide: BorderSide(color: Color(0x2814202A)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(14)),
        borderSide: BorderSide(color: AnrColors.ink, width: 1.5),
      ),
    ),
    chipTheme: ChipThemeData(
      color: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) {
          return const Color(0xFFEAF0F7);
        }
        if (states.contains(WidgetState.selected)) {
          return AnrColors.tileSky;
        }
        return Colors.white;
      }),
      backgroundColor: Colors.white,
      disabledColor: const Color(0xFFEAF0F7),
      selectedColor: AnrColors.tileSky,
      secondarySelectedColor: AnrColors.tileSky,
      checkmarkColor: AnrColors.ocean,
      iconTheme: const IconThemeData(color: AnrColors.ocean, size: 18),
      side: WidgetStateBorderSide.resolveWith(
        (states) => BorderSide(
          color: states.contains(WidgetState.selected)
              ? AnrColors.blue
              : const Color(0x330A2240),
          width: states.contains(WidgetState.selected) ? 1.5 : 1,
        ),
      ),
      shape: const StadiumBorder(),
      // IMPORTANT: Use a concrete TextStyle (never WidgetStateTextStyle) here.
      // Flutter Material 3 RawChip merges ChipThemeData.labelStyle without
      // resolving WidgetStateTextStyle for unselected chips, which makes
      // unselected chip text disappear (white on white).
      labelStyle: const TextStyle(
        color: AnrColors.ink,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
      secondaryLabelStyle: const TextStyle(
        color: AnrColors.navy,
        fontSize: 13,
        fontWeight: FontWeight.w700,
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? AnrColors.tileSky
              : const Color(0xCCFFFFFF),
        ),
        foregroundColor: WidgetStateProperty.all(AnrColors.ink),
        side: WidgetStateProperty.all(
          const BorderSide(color: Color(0x2814202A)),
        ),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: AnrColors.navy,
      indicatorColor: AnrColors.tileMint,
      height: 68,
      labelTextStyle: WidgetStateProperty.all(
        const TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? AnrColors.navy
              : Colors.white,
        ),
      ),
    ),
    navigationRailTheme: const NavigationRailThemeData(
      backgroundColor: AnrColors.navy,
      indicatorColor: AnrColors.tileMint,
      selectedIconTheme: IconThemeData(color: AnrColors.navy),
      unselectedIconTheme: IconThemeData(color: Colors.white),
      selectedLabelTextStyle: TextStyle(
        color: Colors.white,
        fontWeight: FontWeight.w700,
      ),
      unselectedLabelTextStyle: TextStyle(color: Color(0xFFD6E2F0)),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: AnrColors.navy,
      contentTextStyle: TextStyle(color: Colors.white, fontSize: 14.5),
      behavior: SnackBarBehavior.floating,
      shape: StadiumBorder(),
    ),
    dividerTheme: const DividerThemeData(color: AnrColors.line),
  );
}

/// Ambient multi-radial Ocean Blue mesh canvas behind the workspace.
class CorbelBackdrop extends StatelessWidget {
  const CorbelBackdrop({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: const BoxDecoration(color: AnrColors.surface),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const IgnorePointer(
              child: CustomPaint(painter: _MeshPainter()),
            ),
            child,
          ],
        ),
      );
}

class _MeshPainter extends CustomPainter {
  const _MeshPainter();

  @override
  void paint(Canvas canvas, Size size) {
    void blob(Offset center, double radius, Color color) {
      final rect = Rect.fromCircle(center: center, radius: radius);
      final paint = Paint()
        ..shader = RadialGradient(
          colors: [color, color.withValues(alpha: 0)],
        ).createShader(rect);
      canvas.drawCircle(center, radius, paint);
    }

    final m = size.longestSide;
    blob(Offset(size.width * 0.08, size.height * 0.05), m * 0.55,
        AnrColors.meshA.withValues(alpha: 0.72));
    blob(Offset(size.width * 0.92, size.height * 0.88), m * 0.6,
        AnrColors.meshB.withValues(alpha: 0.75));
    blob(Offset(size.width * 0.82, size.height * 0.04), m * 0.42,
        AnrColors.meshC.withValues(alpha: 0.7));
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Translucent Corbel glass container (`22px` radius, crisp white rim).
class CorbelGlassPane extends StatelessWidget {
  const CorbelGlassPane({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.radius = 22,
    this.color,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? color;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          color: color ?? AnrColors.glass,
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: AnrColors.glassRim, width: 1.2),
          boxShadow: const [
            BoxShadow(
              color: Color(0x1E1C3C52),
              blurRadius: 34,
              spreadRadius: -10,
              offset: Offset(0, 18),
            ),
          ],
        ),
        child: Padding(padding: padding, child: child),
      );
}

/// Solid Corbel Ocean-pastel tile (`22px` radius, subtle highlight edge).
class CorbelTile extends StatelessWidget {
  const CorbelTile({
    super.key,
    required this.color,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(18, 16, 18, 14),
    this.dark = false,
  });

  final Color color;
  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool dark;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: dark ? const Color(0x1EFFFFFF) : const Color(0x66FFFFFF),
            width: 1.1,
          ),
          boxShadow: [
            BoxShadow(
              color: dark
                  ? const Color(0x380E2336)
                  : const Color(0x181C3C52),
              blurRadius: 26,
              spreadRadius: -8,
              offset: const Offset(0, 14),
            ),
          ],
        ),
        child: Padding(padding: padding, child: child),
      );
}

/// Pill-shaped segmented control (`cb-well` track + elevated white pill).
class CorbelSegmented<T> extends StatelessWidget {
  const CorbelSegmented({
    super.key,
    required this.items,
    required this.value,
    required this.onChanged,
    this.counts,
  });

  final List<({T id, String label})> items;
  final T value;
  final ValueChanged<T> onChanged;
  final Map<T, int>? counts;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: AnrColors.well,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final item in items)
                _SegmentBtn(
                  label: item.label,
                  selected: item.id == value,
                  count: counts?[item.id],
                  onTap: () => onChanged(item.id),
                ),
            ],
          ),
        ),
      );
}

class _SegmentBtn extends StatelessWidget {
  const _SegmentBtn({
    required this.label,
    required this.selected,
    required this.onTap,
    this.count,
  });

  final String label;
  final bool selected;
  final int? count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
            boxShadow: selected
                ? const [
                    BoxShadow(
                      color: Color(0x1A142838),
                      blurRadius: 8,
                      offset: Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: selected ? AnrColors.ink : AnrColors.muted,
                ),
              ),
              if (count != null) ...[
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: selected ? AnrColors.cyanSoft : AnrColors.well,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$count',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: selected ? AnrColors.blue : AnrColors.faint,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
}

/// Circular initials avatar badge (`cb-av`).
class CorbelAvatar extends StatelessWidget {
  const CorbelAvatar({
    super.key,
    required this.name,
    this.size = 34,
    this.seed,
  });

  final String name;
  final double size;
  final int? seed;

  static String initials(String raw) {
    final parts = raw
        .trim()
        .split(RegExp(r'\s+'))
        .where((s) => s.isNotEmpty)
        .toList();
    if (parts.isEmpty) return 'A';
    if (parts.length == 1) {
      return parts.first.substring(0, parts.first.length.clamp(1, 2)).toUpperCase();
    }
    return '${parts.first[0]}${parts[1][0]}'.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final h = ((seed ?? name.hashCode).abs() % 360).toDouble();
    final bg = HSLColor.fromAHSL(1, h, 0.58, 0.88).toColor();
    final fg = HSLColor.fromAHSL(1, h, 0.45, 0.24).toColor();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      child: Text(
        initials(name),
        style: TextStyle(
          color: fg,
          fontWeight: FontWeight.w700,
          fontSize: size <= 28 ? 11 : 12.5,
          letterSpacing: 0.3,
        ),
      ),
    );
  }
}

/// Corbel colored dot + label status badge (`cb-delta` / `StatusDot`).
class CorbelStatusDot extends StatelessWidget {
  const CorbelStatusDot({
    super.key,
    required this.label,
    required this.dotColor,
    this.backgroundColor,
    this.textColor,
  });

  final String label;
  final Color dotColor;
  final Color? backgroundColor;
  final Color? textColor;

  @override
  Widget build(BuildContext context) {
    final inner = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: textColor ?? AnrColors.ink,
          ),
        ),
      ],
    );
    if (backgroundColor == null) return inner;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: inner,
    );
  }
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

/// The glass header bar of a tab (`Bookings`, `Trips`) integrated smoothly into
/// the Corbel Ocean canvas.
AppBar pageBar(String title, {List<Widget> actions = const []}) => AppBar(
      automaticallyImplyLeading: false,
      backgroundColor: Colors.transparent,
      foregroundColor: AnrColors.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      toolbarHeight: 58,
      titleSpacing: 24,
      titleTextStyle: const TextStyle(
        color: AnrColors.ink,
        fontSize: 28,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.6,
      ),
      title: BarTitle(title),
      actions: [...actions, const SizedBox(width: 12)],
    );

/// A small rounded status label ("Open · local test"). Green-tinted when
/// [good]; the words carry the meaning, never the colour alone.
class StatusPill extends StatelessWidget {
  const StatusPill(this.text, {super.key, this.good = false});
  final String text;
  final bool good;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: BoxDecoration(
          color: good ? AnrColors.cyanSoft : const Color(0xFFE8EFF7),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: good ? const Color(0x441565C0) : const Color(0x200F3466),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: good ? AnrColors.blue : AnrColors.muted,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                text,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: good ? AnrColors.ocean : AnrColors.ink,
                ),
              ),
            ),
          ],
        ),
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
        decoration: BoxDecoration(
          color: AnrColors.tileIce,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          ExcludeSemantics(
            child: Icon(icon, size: 15, color: AnrColors.ocean),
          ),
          const SizedBox(width: 6),
          Text(
            text,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AnrColors.ink,
            ),
          ),
        ]),
      );
}

/// The ANR logo, sized for headers (rounded, never stretched).
class AnrLogo extends StatelessWidget {
  const AnrLogo({super.key, this.size = 40});
  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.28),
        child: Image.asset(
          anrLogoAsset,
          width: size,
          height: size,
          fit: BoxFit.cover,
          semanticLabel: 'ANR Travels logo',
        ),
      );
}
