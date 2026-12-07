import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'bookings_screen.dart';
import 'trips_screen.dart';
import 'firebase_options.dart';
import 'login_screen.dart';
import 'staff_gate.dart';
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
    await Firebase.initializeApp(options: const FirebaseOptions(
      apiKey: 'demo-api-key',
      appId: '1:1234567890:web:demo',
      messagingSenderId: '1234567890',
      projectId: 'demo-anr-travels',
      authDomain: 'demo-anr-travels.firebaseapp.com',
    ));
    await FirebaseAuth.instance.useAuthEmulator('127.0.0.1', authEmulatorPort);
    FirebaseFirestore.instance.settings = const Settings(persistenceEnabled: false);
    FirebaseFirestore.instance.useFirestoreEmulator(
        '127.0.0.1', firestoreEmulatorPort);
    FirebaseFunctions.instanceFor(region: 'us-central1')
        .useFunctionsEmulator('127.0.0.1', functionsEmulatorPort);
  } else {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  }
  runApp(const AnrApp());
}

class AnrApp extends StatelessWidget {
  const AnrApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ANR Travels',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF006B9F),
        ),
        scaffoldBackgroundColor: const Color(0xFFF5F7FA),
      ),
      home: const AuthGate(),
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
  int bookingsVisit = 0;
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
      name: 'SMS History',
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

  void selectDestination(int index) {
    if (index == 3) {
      openMore();
      return;
    }

    setState(() {
      selectedIndex = index;
      if (index == 2) bookingsVisit++;
    });
  }

  Future<void> openMore() async {
    if (moreOpen) return;
    moreOpen = true;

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
                    child: GridView.builder(
                      itemCount: features.length,
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: 180,
                        mainAxisExtent: 125,
                        crossAxisSpacing: 12,
                        mainAxisSpacing: 12,
                      ),
                      itemBuilder: (context, index) {
                        final feature = features[index];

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

    final feature = features[selected];

    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) {
          if (feature.name == 'Buses & Seats') {
            return BusesScreen(buses: buses);
          }

          if (feature.name == 'Routes & Stops') {
            return const RoutesScreen();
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

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'ANR TRAVELS',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: const [
          Padding(
            padding: EdgeInsets.only(right: 16),
            child: Chip(label: Text(useFirebaseEmulators ? 'Local test' : 'Setup mode')),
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
                HomePage(
                  onOpenTrips: () => selectDestination(1),
                  onOpenMore: openMore,
                ),
                const TripsScreen(),
                BookingsScreen(visit: bookingsVisit),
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

class HomePage extends StatelessWidget {
  const HomePage({
    super.key,
    required this.onOpenTrips,
    required this.onOpenMore,
  });

  final VoidCallback onOpenTrips;
  final VoidCallback onOpenMore;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          'Welcome to ANR',
          style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Manage your buses, routes, and service setup.',
        ),
        const SizedBox(height: 24),
        Card(
          elevation: 0,
          color: Theme.of(context).colorScheme.primaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.directions_bus_rounded, size: 42),
                const SizedBox(height: 16),
                Text(
                  'Set up your fleet and routes',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Add bus profiles, prepare seat-layout drafts, '
                  'and enter stops in travel order.',
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: onOpenMore,
                  icon: const Icon(Icons.grid_view),
                  label: const Text('Open setup features'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
          leading: const Icon(Icons.calendar_month_outlined),
          title: const Text('Trips'),
          subtitle: const Text('Create, review and open test trips'),
          trailing: const Icon(Icons.chevron_right),
          onTap: onOpenTrips,
        ),
        const SizedBox(height: 24),
        const Text(
          'Local test version: buses, layouts, routes, trips, bookings, '
          'booking search, payments, cancellations and refunds work on the '
          'local emulator. Coworker permissions, tickets, reports and SMS '
          'are not implemented yet.',
          style: TextStyle(color: Colors.black54),
        ),
      ],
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