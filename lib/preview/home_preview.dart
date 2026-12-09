// ISOLATED PREVIEW of the proposed staff homepage (Stage 1). No Firebase,
// no sign-in, no network: fixed, clearly labelled sample data only. The
// working app's homepage is not changed by this file.
//
//   flutter build web -t lib/preview/home_preview.dart -o build/web_home_preview
//   ...?role=clerk shows a booking clerk's view (no money, fewer items).
import 'package:flutter/material.dart';
import '../common/anr_theme.dart';
import '../common/format.dart';
import '../home/home_dashboard.dart';
import '../staff/staff_access.dart';

void main() {
  final clerk = Uri.base.queryParameters['role'] == 'clerk';
  runApp(HomePreviewApp(clerk: clerk));
}

/// Sample time: Wednesday 9 December 2026, 18:05 Sri Lankan time.
final sampleNow = fromSriLanka(2026, 12, 9, 18, 5);

DateTime _at(int day, int hour, int minute) =>
    fromSriLanka(2026, 12, day, hour, minute);

final sampleSnapshot = HomeSnapshot(
  now: sampleNow,
  today: const TodaySummary(bookings: 12, seats: 21, money: TodayMoney(
      receivedMinor: 1840000, cashMinor: 1440000, bankMinor: 400000,
      returnedMinor: 320000, refunds: 1)),
  departures: [
    HomeDeparture(tripId: 's1', route: 'Eravur → Colombo',
        departure: _at(9, 19, 30), bus: 'DEMO-1', isAc: true,
        fareMinor: 160000, available: 37, total: 45),
    HomeDeparture(tripId: 's2', route: 'Colombo → Eravur',
        departure: _at(9, 21, 0), bus: 'DEMO-2', isAc: true,
        fareMinor: 160000, available: 43, total: 45),
    HomeDeparture(tripId: 's3', route: 'Eravur → Kandy',
        departure: _at(10, 6, 15), bus: 'DEMO-3', isAc: false,
        fareMinor: 95000, available: 40, total: 40,
        hold: 'bus DEMO-3 is in for a brake check'),
    HomeDeparture(tripId: 's4', route: 'Eravur → Colombo',
        departure: _at(10, 19, 30), bus: 'DEMO-1', isAc: true,
        fareMinor: 160000, available: 45, total: 45),
  ],
  attention: const [
    AttentionItem(AttentionKind.unpaidTonight, count: 3,
        amountMinor: 640000, detail: 'Eravur → Colombo 19:30 and '
            'Colombo → Eravur 21:00'),
    AttentionItem(AttentionKind.refundsPending, count: 2,
        amountMinor: 480000, detail: 'From cancelled bookings'),
    AttentionItem(AttentionKind.messagesToCheck, count: 1,
        detail: 'Result unknown: check before sending again'),
    AttentionItem(AttentionKind.busUnavailable, count: 1,
        detail: 'DEMO-3 · 1 trip has new bookings paused'),
    AttentionItem(AttentionKind.draftsWaiting, count: 1,
        detail: 'Review the seat layout, then open bookings'),
  ],
);

const _owner = StaffAccess(uid: 'sample-owner', name: 'ANR Owner',
    role: 'owner', active: true, permissions: {});
const _clerk = StaffAccess(uid: 'sample-clerk', name: 'Booking Clerk',
    role: 'coworker', active: true, permissions: {
      StaffAccess.viewBookings: true,
      StaffAccess.createBookings: true,
      StaffAccess.recordPayments: true,
    });

class HomePreviewApp extends StatelessWidget {
  const HomePreviewApp({super.key, required this.clerk});
  final bool clerk;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'ANR Travels · homepage preview',
        debugShowCheckedModeBanner: false,
        theme: anrTheme(),
        builder: (context, child) => Column(children: [
          const Material(
            color: Color(0xFF5B21B6),
            child: SafeArea(bottom: false, child: SizedBox(
              width: double.infinity,
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 4, horizontal: 12),
                child: Text('PROTOTYPE PREVIEW · sample data only, not '
                    'connected to any bookings',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white, fontSize: 12,
                        fontWeight: FontWeight.w700)),
              ),
            )),
          ),
          Expanded(child: MediaQuery.removePadding(context: context,
              removeTop: true, child: StaffAccessScope(
                  access: clerk ? _clerk : _owner, child: child!))),
        ]),
        home: const _PreviewShell(),
      );
}

/// The app's header and navigation around the homepage, as in the real
/// app (Home selected). Buttons only show a "preview" note.
class _PreviewShell extends StatelessWidget {
  const _PreviewShell();

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 800;
    final access = StaffAccess.of(context);
    void note(String what) => ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Preview only: "$what" opens the real '
            'screen in the app.')));
    const destinations = [
      (Icons.home_outlined, Icons.home, 'Home'),
      (Icons.directions_bus_outlined, Icons.directions_bus, 'Trips'),
      (Icons.confirmation_number_outlined, Icons.confirmation_number,
        'Bookings'),
      (Icons.grid_view_rounded, Icons.grid_view_rounded, 'More'),
    ];
    final dashboard = HomeDashboard(
      snapshot: sampleSnapshot,
      onBookSeats: () => note('Book seats'),
      onFindBooking: () => note('Find booking'),
      onOpenTrip: (d) => note(d.route),
      onAllTrips: () => note('All trips'),
      onAttention: (a) => note(a.action),
    );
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
              child: Text('${access.name} · '
                  '${access.isOwner ? 'Owner' : 'Coworker'}'),
            ),
          Container(
            margin: const EdgeInsets.only(right: 4),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: const ShapeDecoration(color: AnrColors.cyan,
                shape: StadiumBorder()),
            child: const Text('Preview', style: TextStyle(
                color: AnrColors.navy, fontSize: 12.5,
                fontWeight: FontWeight.w800)),
          ),
          IconButton(onPressed: () => note('Sign out'), tooltip: 'Sign out',
              icon: const Icon(Icons.logout)),
        ],
      ),
      body: Row(children: [
        if (wide) ...[
          NavigationRail(
            selectedIndex: 0,
            labelType: NavigationRailLabelType.all,
            onDestinationSelected: (i) => note(destinations[i].$3),
            destinations: [
              for (final (icon, selected, label) in destinations)
                NavigationRailDestination(icon: Icon(icon),
                    selectedIcon: Icon(selected), label: Text(label)),
            ],
          ),
          const VerticalDivider(width: 1),
        ],
        Expanded(child: ColoredBox(color: AnrColors.surface,
            child: dashboard)),
      ]),
      bottomNavigationBar: wide ? null : NavigationBar(
        selectedIndex: 0,
        onDestinationSelected: (i) => note(destinations[i].$3),
        destinations: [
          for (final (icon, selected, label) in destinations)
            NavigationDestination(icon: Icon(icon),
                selectedIcon: Icon(selected), label: label),
        ],
      ),
    );
  }
}
