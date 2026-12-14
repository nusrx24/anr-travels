import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'bookings_screen.dart';
import 'home/home_screen.dart';
import 'search/booking_search.dart';
import 'trips_screen.dart';
import 'firebase_options_production.dart';
import 'firebase_options_staging.dart';
import 'common/app_environment.dart';
import 'common/anr_theme.dart';
import 'login_screen.dart';
import 'staff_gate.dart';
import 'staff/staff_access.dart';
import 'staff/staff_screen.dart';
import 'history/history_screens.dart';
import 'ticket/company_screen.dart';
import 'reports/reports_screen.dart';
import 'collections/collections_screen.dart';
import 'schedules/schedules_screen.dart';
import 'messages/message_queue_screen.dart';
import 'common/browser_url.dart';
import 'staff/set_password_screen.dart';
import 'buses_screen.dart';
import 'fleet/crew_profiles_screen.dart';
import 'routes_screen.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';

const useFirebaseEmulators = bool.fromEnvironment(
  'USE_FIREBASE_EMULATORS', defaultValue: false,
);
// Overridable only so automated browser tests can use an isolated emulator
// suite; normal local testing uses the defaults.
const authEmulatorPort = int.fromEnvironment(
  'AUTH_EMULATOR_PORT', defaultValue: 9099);
const firestoreEmulatorPort = int.fromEnvironment(
  'FIRESTORE_EMULATOR_PORT', defaultValue: 8085);
const functionsEmulatorPort = int.fromEnvironment(
  'FUNCTIONS_EMULATOR_PORT', defaultValue: 5001);
// Exposes the accessibility tree so browser automation can find controls.
const enableSemantics = bool.fromEnvironment('ENABLE_SEMANTICS');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (enableSemantics) SemanticsBinding.instance.ensureSemantics();
  if (useFirebaseEmulators) {
    // Placeholders for the local demo project only (never a real project).
    // Android's native SDK rejects values that are not in the real format
    // ("Please set a valid API key"), so it gets format-valid fakes.
    await Firebase.initializeApp(options: FirebaseOptions(
      apiKey: kIsWeb ? 'demo-api-key'
          : 'AIzaSyDemoOnlyLocalEmulatorKey000000000',
      appId: kIsWeb ? '1:1234567890:web:demo'
          : '1:1234567890:android:0000000000000000',
      messagingSenderId: '1234567890',
      projectId: 'demo-anr-travels',
      authDomain: 'demo-anr-travels.firebaseapp.com',
    ));
    // 127.0.0.1 everywhere. On Android, `adb reverse` forwards these ports
    // to this computer (emulator and USB phone alike), so the plugins'
    // automatic 10.0.2.2 rewrite (emulator-only) is switched off.
    await FirebaseAuth.instance.useAuthEmulator('127.0.0.1', authEmulatorPort,
        automaticHostMapping: false);
    FirebaseFirestore.instance.settings = const Settings(persistenceEnabled: false);
    FirebaseFirestore.instance.useFirestoreEmulator(
        '127.0.0.1', firestoreEmulatorPort, automaticHostMapping: false);
    FirebaseFunctions.instanceFor(region: 'us-central1')
        .useFunctionsEmulator('127.0.0.1', functionsEmulatorPort,
            automaticHostMapping: false);
  } else if (isStagingBuild) {
    // The staging project only; never the production project.
    const options = stagingWebOptions;
    if (options.projectId == 'anrbus-bd70a' ||
        options.projectId.startsWith('demo-')) {
      runApp(const _NotConfigured('This staging build has no staging '
          'project settings. See docs/STAGING_RUNBOOK.md.'));
      return;
    }
    await Firebase.initializeApp(options: options);
  } else if (isProductionBuild) {
    // ANR's real project: only a build made with APP_ENV=production.
    final options = kIsWeb ? productionWebOptions
        : defaultTargetPlatform == TargetPlatform.android
            ? productionAndroidOptions : null;
    if (options == null) {
      runApp(const _NotConfigured('This production build has no app '
          'settings for this device yet. See docs/PRODUCTION_RUNBOOK.md.'));
      return;
    }
    await Firebase.initializeApp(options: options);
  } else {
    // No environment chosen: never connect anywhere by default.
    runApp(const _NotConfigured('This build has no environment. Use the '
        'demo scripts or scripts/build-production.ps1.'));
    return;
  }
  // Keep web sessions signed in across browser closes and phone restarts.
  if (kIsWeb) {
    try {
      await FirebaseAuth.instance.setPersistence(Persistence.LOCAL);
    } catch (_) {
      // Some restricted browsers disallow indexedDB/localStorage persistence.
    }
  }
  // Opened from a coworker's password setup link: keep the one-time code
  // in memory only and remove it from the address bar and history at once.
  final setupCode = setupCodeFromUrl(Uri.base);
  if (setupCode != null) clearAddressBarQuery();
  runApp(AnrApp(setupCode: setupCode));
}

/// Shown instead of the app when a build cannot be connected safely.
class _NotConfigured extends StatelessWidget {
  const _NotConfigured(this.message);

  final String message;

  @override
  Widget build(BuildContext context) => MaterialApp(home: Scaffold(
      body: Center(child: Padding(padding: const EdgeInsets.all(24),
          child: Text(message, textAlign: TextAlign.center)))));
}

class AnrApp extends StatelessWidget {
  const AnrApp({super.key, this.setupCode});

  /// Present when the app was opened from a password setup link.
  final String? setupCode;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ANR Travels',
      debugShowCheckedModeBanner: false,
      theme: anrTheme(),
      // Staff access sits above the Navigator so pushed screens and dialogs
      // see permission changes immediately.
      builder: (context, child) => ValueListenableBuilder<StaffAccess?>(
        valueListenable: currentStaff,
        builder: (context, access, _) {
          // Android edge-to-edge: keep every screen's content above the
          // system navigation/gesture bar (no effect on desktop web). Matches
          // the docked mobile bottom bar surface cleanly.
          final scoped = AnnotatedRegion<SystemUiOverlayStyle>(
            value: const SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness: Brightness.dark,
              systemNavigationBarColor: Color(0xFFF7FAFF),
              systemNavigationBarIconBrightness: Brightness.dark,
            ),
            child: ColoredBox(
              color: const Color(0xFFF7FAFF),
              child: SafeArea(
                top: false,
                child: StaffAccessScope(access: access, child: child!),
              ),
            ),
          );
          if (!demoPresentation) return scoped;
          return Column(children: [
            // Light status-bar icons over the dark banner (Android).
            const AnnotatedRegion<SystemUiOverlayStyle>(
              value: SystemUiOverlayStyle.light,
              child: Material(
              color: Color(0xFF7A4B00),
              child: SafeArea(bottom: false, child: SizedBox(
                width: double.infinity,
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 4, horizontal: 12),
                  child: Text('DEMONSTRATION · sample data for the ANR '
                      'proposal',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white, fontSize: 12,
                          fontWeight: FontWeight.w700)),
                ),
              )),
            )),
            // The banner already sits below the status bar: screens below
            // must not add the status-bar gap again (Android edge-to-edge).
            Expanded(child: MediaQuery.removePadding(
                context: context, removeTop: true, child: scoped)),
          ]);
        },
      ),
      home: setupCode == null
          ? const AuthGate()
          : _SetupThenSignIn(code: setupCode!),
    );
  }
}

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late final Stream<User?> authStream =
      FirebaseAuth.instance.authStateChanges();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: authStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Scaffold(
            body: Center(
              child: Text(
                'Unable to check your login. Restart the app.',
              ),
            ),
          );
        }

        if (snapshot.connectionState == ConnectionState.waiting) {
          return const CorbelBackdrop(
            child: Scaffold(
              backgroundColor: Colors.transparent,
              body: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnrLogo(size: 72),
                    SizedBox(height: 18),
                    CircularProgressIndicator(color: AnrColors.blue),
                  ],
                ),
              ),
            ),
          );
        }

        final user = snapshot.data;

        if (user == null) {
          return const LoginScreen();
        }

        return StaffGate(
          key: ValueKey(user.uid),
          userId: user.uid,
          child: const MainScreen(),
        );
      },
    );
  }
}

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int selectedIndex = 0;
  int homeVisit = 0;
  int bookingsVisit = 0;
  int tripsVisit = 0;

  /// The Bookings list requested from Home ("Refund pending"); null when
  /// the tab is opened normally.
  BookingView? bookingsView;
  bool moreOpen = false;

  final List<BusProfile> buses = [];

  static const features = <({String name, IconData icon})>[
    (
      name: 'Buses & Seats',
      icon: Icons.directions_bus_outlined,
    ),
    (
      name: 'Drivers & Conductors',
      icon: Icons.badge_outlined,
    ),
    (
      name: 'Routes & Stops',
      icon: Icons.route_outlined,
    ),
    (
      name: 'Schedules',
      icon: Icons.calendar_month_outlined,
    ),
    (
      name: 'Collections',
      icon: Icons.account_balance_wallet_outlined,
    ),
    (
      name: 'Reports',
      icon: Icons.bar_chart_outlined,
    ),
    (
      name: 'Text Messages',
      icon: Icons.sms_outlined,
    ),
    (
      name: 'Staff & Permissions',
      icon: Icons.admin_panel_settings_outlined,
    ),
    (
      name: 'Activity History',
      icon: Icons.history,
    ),
    (
      name: 'Settings',
      icon: Icons.settings_outlined,
    ),
  ];

  /// Features in the More menu that this person may use. View-only bookings
  /// staff can inspect buses (including driver & conductor profiles); fleet
  /// changes stay restricted to fleet managers.
  static bool featureVisible(String name, StaffAccess access) =>
      switch (name) {
        'Buses & Seats' || 'Drivers & Conductors' => access.canSeeTrips,
        'Routes & Stops' || 'Schedules' =>
          access.can(StaffAccess.manageFleet),
        'Staff & Permissions' => access.isOwner,
        'Reports' || 'Collections' => access.can(StaffAccess.viewReports),
        _ => access.isOwner,
      };

  Future<void> signOut() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Sign out of ANR Travels?'),
        content: const Text(
          'You will need to enter your email and password again to sign back in.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Stay signed in'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AnrColors.down,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    try {
      await FirebaseAuth.instance.signOut();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Could not sign out. Please try again.')));
    }
  }

  void selectDestination(int index) {
    if (index == 3) {
      openMore();
      return;
    }

    setState(() {
      selectedIndex = index;
      if (index == 0) homeVisit++;
      if (index == 1) tripsVisit++;
      if (index == 2) {
        bookingsView = null;
        bookingsVisit++;
      }
    });
  }

  /// The Bookings tab showing [view] (from Home).
  void openBookings(BookingView view) => setState(() {
        selectedIndex = 2;
        bookingsView = view;
        bookingsVisit++;
      });

  Future<void> _launchFeature(String name) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) {
          if (name == 'Buses & Seats') return BusesScreen(buses: buses);
          if (name == 'Drivers & Conductors') return const CrewProfilesScreen();
          if (name == 'Routes & Stops') return const RoutesScreen();
          if (name == 'Schedules') return const SchedulesScreen();
          if (name == 'Collections') return const CollectionsScreen();
          if (name == 'Staff & Permissions') return const StaffScreen();
          if (name == 'Activity History') return const ActivityScreen();
          if (name == 'Settings') return const CompanyScreen();
          if (name == 'Reports') return const ReportsScreen();
          if (name == 'Text Messages') return const MessageQueueScreen();
          final icon = features
              .firstWhere((f) => f.name == name,
                  orElse: () => (name: name, icon: Icons.apps))
              .icon;
          return FeatureScreen(title: name, icon: icon);
        },
      ),
    );
  }

  Future<void> openMore() async {
    if (moreOpen) return;
    moreOpen = true;
    final access = StaffAccess.of(context);
    final visible = [
      for (final f in features)
        if (featureVisible(f.name, access)) f,
    ];

    final selected = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: const Color(0xFFF6F9FC),
      builder: (sheetContext) {
        return SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(sheetContext).height * 0.72,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Workspace & tools',
                    style: Theme.of(sheetContext)
                        .textTheme
                        .headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 16),
                  Expanded(
                    child: visible.isEmpty
                        ? const Text('No extra features are available '
                            'for your account.')
                        : GridView.builder(
                            itemCount: visible.length,
                            gridDelegate:
                                const SliverGridDelegateWithMaxCrossAxisExtent(
                              maxCrossAxisExtent: 190,
                              mainAxisExtent: 136,
                              crossAxisSpacing: 12,
                              mainAxisSpacing: 12,
                            ),
                            itemBuilder: (context, index) {
                              final feature = visible[index];
                              return CorbelGlassPane(
                                padding: EdgeInsets.zero,
                                color: Colors.white,
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(22),
                                  onTap: () =>
                                      Navigator.of(sheetContext).pop(index),
                                  child: Padding(
                                    padding: const EdgeInsets.all(14),
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Container(
                                          width: 40,
                                          height: 40,
                                          decoration: BoxDecoration(
                                            color: AnrColors.tileIce,
                                            borderRadius:
                                                BorderRadius.circular(12),
                                          ),
                                          child: Icon(feature.icon,
                                              color: AnrColors.ocean, size: 22),
                                        ),
                                        const SizedBox(height: 10),
                                        Text(
                                          feature.name,
                                          textAlign: TextAlign.center,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                            fontSize: 13,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

    moreOpen = false;
    if (!mounted || selected == null) return;
    await _launchFeature(visible[selected].name);
  }

  Widget _desktopSidebar({
    required StaffAccess access,
    required bool expanded,
  }) {
    final visibleTools = [
      for (final f in features)
        if (featureVisible(f.name, access)) f,
    ];
    final coreTabs = [
      (0, 'Home', Icons.home_outlined, Icons.home_rounded),
      (1, 'Trips', Icons.directions_bus_outlined, Icons.directions_bus_rounded),
      (
        2,
        'Bookings',
        Icons.confirmation_number_outlined,
        Icons.confirmation_number_rounded,
      ),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 16),
      child: Align(
        alignment: Alignment.topCenter,
        child: Container(
          width: expanded ? 228 : 68,
          height: double.infinity,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [AnrColors.ocean, AnrColors.navy],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: const Color(0x4038BDF8), width: 1.1),
            boxShadow: const [
              BoxShadow(
                color: Color(0x3D0A2240),
                blurRadius: 28,
                spreadRadius: -6,
                offset: Offset(0, 14),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: SingleChildScrollView(
              padding: EdgeInsets.symmetric(
                horizontal: expanded ? 12 : 8,
                vertical: 14,
              ),
              child: Column(
                crossAxisAlignment: expanded
                    ? CrossAxisAlignment.stretch
                    : CrossAxisAlignment.center,
                children: [
                  if (expanded)
                    const Padding(
                      padding: EdgeInsets.fromLTRB(10, 2, 10, 8),
                      child: Text(
                        'WORKSPACE',
                        style: TextStyle(
                          color: AnrColors.tileSky,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ),
                  for (final (idx, label, icon, activeIcon) in coreTabs)
                    _SidebarItem(
                      label: label,
                      icon: selectedIndex == idx ? activeIcon : icon,
                      selected: selectedIndex == idx,
                      expanded: expanded,
                      onTap: () => selectDestination(idx),
                    ),
                  if (visibleTools.isNotEmpty) ...[
                    Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: expanded ? 8 : 10,
                        vertical: 12,
                      ),
                      child: const Divider(
                        color: Color(0x289AC8FA),
                        height: 1,
                      ),
                    ),
                    if (expanded)
                      const Padding(
                        padding: EdgeInsets.fromLTRB(10, 0, 10, 8),
                        child: Text(
                          'OPERATIONS',
                          style: TextStyle(
                            color: AnrColors.tileSky,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.2,
                          ),
                        ),
                      ),
                    for (final f in visibleTools)
                      _SidebarItem(
                        label: f.name,
                        icon: f.icon,
                        selected: false,
                        expanded: expanded,
                        onTap: () => _launchFeature(f.name),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _mobileBottomBar() {
    final items = [
      (0, 'Home', Icons.home_outlined, Icons.home_rounded),
      (1, 'Trips', Icons.directions_bus_outlined, Icons.directions_bus_rounded),
      (2, 'Bookings', Icons.confirmation_number_outlined, Icons.confirmation_number_rounded),
      (3, 'More', Icons.grid_view_outlined, Icons.grid_view_rounded),
    ];
    final compactBar = MediaQuery.sizeOf(context).width < 360;
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: Color(0xFAF7FAFF),
        border: Border(
          top: BorderSide(color: Color(0x220F3466), width: 1),
        ),
        boxShadow: [
          BoxShadow(
            color: Color(0x140A2240),
            blurRadius: 18,
            offset: Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: SizedBox(
              height: 66,
              child: Row(
                children: [
                  for (final (idx, label, icon, activeIcon) in items)
                    Expanded(
                      child: _MobileNavItem(
                        label: label,
                        icon: selectedIndex == idx ? activeIcon : icon,
                        selected: selectedIndex == idx,
                        compact: compactBar,
                        onTap: () => selectDestination(idx),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenW = MediaQuery.sizeOf(context).width;
    final wide = screenW >= 900;
    final expandedSidebar = screenW >= 1160;
    final access = StaffAccess.of(context);
    final displayName = access.name.isEmpty ? 'Staff' : access.name;

    return CorbelBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        extendBody: false,
        appBar: PreferredSize(
          preferredSize: Size.fromHeight(wide ? 70 : 64),
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: wide ? 24 : 14,
                vertical: wide ? 10 : 8,
              ),
              child: Row(
                children: [
                  // Brand mark matched to ANR logo. Expanded (not Flexible
                  // plus a Spacer, which split the free space in half and
                  // cut the name to "AN…" on phones); the tap area stays
                  // the size of the logo and name.
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => selectDestination(0),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(2),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(13),
                                border: Border.all(
                                  color: const Color(0x441565C0),
                                ),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x221565C0),
                                    blurRadius: 12,
                                    offset: Offset(0, 4),
                                  ),
                                ],
                              ),
                              child: AnrLogo(size: wide ? 38 : 34),
                            ),
                            const SizedBox(width: 10),
                            Flexible(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Text(
                                    'ANR Travels',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -0.3,
                                      color: AnrColors.ink,
                                    ),
                                  ),
                                  if (wide)
                                    const Text(
                                      'Eravur · Bus Operations',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: AnrColors.muted,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (!isProductionBuild)
                    Container(
                      margin: const EdgeInsets.only(right: 8),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: AnrColors.tileSky,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: const Text(
                        demoPresentation
                            ? 'Demo'
                            : useFirebaseEmulators
                                ? 'Local test'
                                : isStagingBuild
                                    ? 'STAGING test'
                                    : 'Setup mode',
                        style: TextStyle(
                          color: AnrColors.ink,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  Container(
                    padding: wide
                        ? const EdgeInsets.fromLTRB(5, 4, 10, 4)
                        : const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: AnrColors.glassStrong,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: AnrColors.glassRim),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x140F3466),
                          blurRadius: 14,
                          offset: Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CorbelAvatar(name: displayName, size: 30, seed: 212),
                        if (wide) ...[
                          const SizedBox(width: 8),
                          Text(
                            '$displayName · ${access.isOwner ? 'Owner' : 'Staff'}',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: AnrColors.ink,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Tooltip(
                    message: 'Sign out',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: signOut,
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: AnrColors.glassStrong,
                          shape: BoxShape.circle,
                          border: Border.all(color: AnrColors.glassRim),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x140F3466),
                              blurRadius: 14,
                              offset: Offset(0, 4),
                            ),
                          ],
                        ),
                        child: const Icon(Icons.logout_rounded,
                            size: 18, color: AnrColors.ocean),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        body: Row(
          children: [
            if (wide)
              _desktopSidebar(access: access, expanded: expandedSidebar),
            Expanded(
              child: IndexedStack(
                index: selectedIndex,
                children: [
                  HomeScreen(
                    visit: homeVisit,
                    onOpenTrips: () => selectDestination(1),
                    onOpenBookings: openBookings,
                    onOpenTool: _launchFeature,
                  ),
                  access.canSeeTrips
                      ? TripsScreen(visit: tripsVisit)
                      : const EmptyPage(
                          icon: Icons.lock_outline,
                          title: 'No access to trips',
                          description: 'Ask the owner for permission to view '
                              'trips and bookings.',
                        ),
                  access.can(StaffAccess.viewBookings)
                      ? BookingsScreen(
                          visit: bookingsVisit,
                          requestedView: bookingsView,
                        )
                      : const EmptyPage(
                          icon: Icons.lock_outline,
                          title: 'No access to bookings',
                          description: 'Ask the owner for permission to view '
                              'trips and bookings.',
                        ),
                ],
              ),
            ),
          ],
        ),
        bottomNavigationBar: wide ? null : _mobileBottomBar(),
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    required this.label,
    required this.icon,
    required this.selected,
    required this.expanded,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final pill = Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(expanded ? 14 : 999),
        onTap: onTap,
        hoverColor: const Color(0x1C38BDF8),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          padding: expanded
              ? const EdgeInsets.symmetric(horizontal: 12, vertical: 10)
              : const EdgeInsets.all(10),
          margin: const EdgeInsets.symmetric(vertical: 2),
          decoration: BoxDecoration(
            gradient: selected
                ? const LinearGradient(
                    colors: [AnrColors.tileSky, AnrColors.tileMint],
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                  )
                : null,
            borderRadius: BorderRadius.circular(expanded ? 14 : 999),
            boxShadow: selected
                ? const [
                    BoxShadow(
                      color: Color(0x4038BDF8),
                      blurRadius: 12,
                      offset: Offset(0, 4),
                    ),
                  ]
                : null,
          ),
          child: expanded
              ? Row(
                  children: [
                    Icon(
                      icon,
                      size: 19,
                      color: selected
                          ? AnrColors.navy
                          : const Color(0xE0E6F2FF),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected
                              ? AnrColors.navy
                              : const Color(0xEBEBF4FF),
                        ),
                      ),
                    ),
                  ],
                )
              : Icon(
                  icon,
                  size: 20,
                  color:
                      selected ? AnrColors.navy : const Color(0xE0E6F2FF),
                ),
        ),
      ),
    );
    return expanded
        ? pill
        : Tooltip(
            message: label,
            waitDuration: const Duration(milliseconds: 160),
            child: pill,
          );
  }
}

class _MobileNavItem extends StatelessWidget {
  const _MobileNavItem({
    required this.label,
    required this.icon,
    required this.selected,
    required this.compact,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        selected: selected,
        button: true,
        label: label,
        child: InkWell(
          onTap: onTap,
          splashColor: AnrColors.cyanSoft,
          highlightColor: Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  width: selected ? (compact ? 48 : 58) : 34,
                  height: 30,
                  decoration: BoxDecoration(
                    gradient: selected
                        ? const LinearGradient(
                            colors: [AnrColors.ocean, AnrColors.blue],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          )
                        : null,
                    borderRadius: BorderRadius.circular(999),
                    boxShadow: selected
                        ? const [
                            BoxShadow(
                              color: Color(0x331565C0),
                              blurRadius: 8,
                              offset: Offset(0, 3),
                            ),
                          ]
                        : null,
                  ),
                  child: Icon(
                    icon,
                    size: selected ? 19 : 21,
                    color: selected ? Colors.white : AnrColors.muted,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: compact ? 10.5 : 11.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? AnrColors.ocean : AnrColors.muted,
                    letterSpacing: -0.1,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

class EmptyPage extends StatelessWidget {
  const EmptyPage({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
  });

  final IconData icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 64,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(height: 20),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 10),
            Text(
              description,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class FeatureScreen extends StatelessWidget {
  const FeatureScreen({
    super.key,
    required this.title,
    required this.icon,
  });

  final String title;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: EmptyPage(
        icon: icon,
        title: title,
        description:
            'This feature is not implemented yet. '
            'It will be added in a later development stage.',
      ),
    );
  }
}
/// Shows "Set your password" first, then the normal sign-in flow.
class _SetupThenSignIn extends StatefulWidget {
  const _SetupThenSignIn({required this.code});
  final String code;

  @override
  State<_SetupThenSignIn> createState() => _SetupThenSignInState();
}

class _SetupThenSignInState extends State<_SetupThenSignIn> {
  bool finished = false;

  @override
  Widget build(BuildContext context) => finished
      ? const AuthGate()
      : SetPasswordScreen(code: widget.code,
          onDone: () => setState(() => finished = true));
}
