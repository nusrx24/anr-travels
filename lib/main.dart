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
          // system navigation/gesture bar (no effect on desktop web). The
          // strip behind that bar is navy, like the app's navigation.
          final scoped = ColoredBox(color: AnrColors.navy,
              child: SafeArea(top: false,
                  child: StaffAccessScope(access: access, child: child!)));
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
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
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

  /// Features in the More menu that this person may use. Placeholders for
  /// later phases are shown to owners only.
  static bool featureVisible(String name, StaffAccess access) =>
      switch (name) {
        'Buses & Seats' || 'Routes & Stops' || 'Schedules' =>
          access.can(StaffAccess.manageFleet),
        'Staff & Permissions' => access.isOwner,
        'Reports' || 'Collections' => access.can(StaffAccess.viewReports),
        _ => access.isOwner,
      };

  Future<void> signOut() async {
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
      builder: (sheetContext) {
        return SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(sheetContext).height * 0.7,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'More',
                    style: Theme.of(sheetContext).textTheme.headlineSmall,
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
                        maxCrossAxisExtent: 180,
                        mainAxisExtent: 125,
                        crossAxisSpacing: 12,
                        mainAxisSpacing: 12,
                      ),
                      itemBuilder: (context, index) {
                        final feature = visible[index];

                        return Card(
                          margin: EdgeInsets.zero,
                          elevation: 0,
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () {
                              Navigator.of(sheetContext).pop(index);
                            },
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(feature.icon, size: 30),
                                  const SizedBox(height: 10),
                                  Text(
                                    feature.name,
                                    textAlign: TextAlign.center,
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

    final feature = visible[selected];

    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) {
          if (feature.name == 'Buses & Seats') {
            return BusesScreen(buses: buses);
          }

          if (feature.name == 'Routes & Stops') {
            return const RoutesScreen();
          }

          if (feature.name == 'Schedules') {
            return const SchedulesScreen();
          }

          if (feature.name == 'Collections') {
            return const CollectionsScreen();
          }

          if (feature.name == 'Staff & Permissions') {
            return const StaffScreen();
          }

          if (feature.name == 'Activity History') {
            return const ActivityScreen();
          }

          if (feature.name == 'Settings') {
            return const CompanyScreen();
          }

          if (feature.name == 'Reports') {
            return const ReportsScreen();
          }

          if (feature.name == 'Text Messages') {
            return const MessageQueueScreen();
          }

          return FeatureScreen(
            title: feature.name,
            icon: feature.icon,
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 800;
    final access = StaffAccess.of(context);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 12,
        title: const Row(mainAxisSize: MainAxisSize.min, children: [
          AnrLogo(size: 34),
          SizedBox(width: 10),
          Flexible(child: Text('ANR Travels', overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800,
                  letterSpacing: 0.3))),
        ]),
        actions: [
          if (wide)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Text('${access.name.isEmpty ? 'Staff' : access.name}'
                  ' · ${access.isOwner ? 'Owner' : 'Coworker'}'),
            ),
          // Which data this is (a small badge; the banner says more). The
          // real system has none.
          if (!isProductionBuild) Container(
            margin: const EdgeInsets.only(right: 4),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: const ShapeDecoration(color: AnrColors.cyan,
                shape: StadiumBorder()),
            child: const Text(demoPresentation ? 'Demo'
                : useFirebaseEmulators ? 'Local test'
                : isStagingBuild ? 'STAGING test' : 'Setup mode',
                style: TextStyle(color: AnrColors.navy, fontSize: 12.5,
                    fontWeight: FontWeight.w800)),
          ),
          IconButton(
            tooltip: 'Sign out',
            onPressed: signOut,
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: Row(
        children: [
          if (wide) ...[
            NavigationRail(
              selectedIndex: selectedIndex,
              labelType: NavigationRailLabelType.all,
              onDestinationSelected: selectDestination,
              destinations: const [
                NavigationRailDestination(
                  icon: Icon(Icons.home_outlined),
                  selectedIcon: Icon(Icons.home),
                  label: Text('Home'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.directions_bus_outlined),
                  selectedIcon: Icon(Icons.directions_bus),
                  label: Text('Trips'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.confirmation_number_outlined),
                  selectedIcon: Icon(Icons.confirmation_number),
                  label: Text('Bookings'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.grid_view_rounded),
                  label: Text('More'),
                ),
              ],
            ),
            const VerticalDivider(width: 1),
          ],
          Expanded(
            child: IndexedStack(
              index: selectedIndex,
              children: [
                HomeScreen(
                  visit: homeVisit,
                  onOpenTrips: () => selectDestination(1),
                  onOpenBookings: openBookings,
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
                    ? BookingsScreen(visit: bookingsVisit,
                        requestedView: bookingsView)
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
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: selectedIndex,
              onDestinationSelected: selectDestination,
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.home_outlined),
                  selectedIcon: Icon(Icons.home),
                  label: 'Home',
                ),
                NavigationDestination(
                  icon: Icon(Icons.directions_bus_outlined),
                  selectedIcon: Icon(Icons.directions_bus),
                  label: 'Trips',
                ),
                NavigationDestination(
                  icon: Icon(Icons.confirmation_number_outlined),
                  selectedIcon: Icon(Icons.confirmation_number),
                  label: 'Bookings',
                ),
                NavigationDestination(
                  icon: Icon(Icons.grid_view_rounded),
                  label: 'More',
                ),
              ],
            ),
    );
  }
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
