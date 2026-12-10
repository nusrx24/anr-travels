import 'package:anr_travels/common/anr_theme.dart';
import 'package:anr_travels/home/home_dashboard.dart';
import 'package:anr_travels/preview/home_preview.dart' show sampleSnapshot;
import 'package:anr_travels/staff/staff_access.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

StaffAccess coworker(Map<String, bool> permissions) => StaffAccess(
    uid: 'c1', name: 'Clerk', role: 'coworker', active: true,
    permissions: permissions);
const owner = StaffAccess(uid: 'o1', name: 'Owner', role: 'owner',
    active: true, permissions: {});

Future<void> show(WidgetTester tester, StaffAccess access,
    {HomeSnapshot? snapshot, double width = 1200}) async {
  // Tall enough that every section is built (no scrolling needed).
  tester.view.physicalSize = Size(width, 4000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: anrTheme(),
    home: StaffAccessScope(access: access, child: Scaffold(
      body: HomeDashboard(
        snapshot: snapshot ?? sampleSnapshot,
        onBookSeats: () {}, onFindBooking: () {}, onOpenTrip: (_) {},
        onAllTrips: () {}, onAttention: (_) {},
      ),
    )),
  ));
  await tester.pump();
}

void main() {
  testWidgets('The owner sees money totals and every attention item',
      (tester) async {
    await show(tester, owner);
    expect(find.text('Book seats'), findsOneWidget);
    expect(find.text('Find booking'), findsOneWidget);
    expect(find.text('Received'), findsOneWidget);
    expect(find.text('Net collected'), findsOneWidget);
    for (final title in ['3 balances to collect before today\'s departures',
      '2 refunds to return', '1 text message to check',
      '1 bus has a maintenance hold', '1 trip draft waiting to open']) {
      expect(find.text(title), findsOneWidget, reason: title);
    }
  });

  testWidgets('A booking clerk sees no money and only what they can act on',
      (tester) async {
    await show(tester, coworker({StaffAccess.viewBookings: true,
      StaffAccess.createBookings: true, StaffAccess.recordPayments: true}),
        width: 400);
    expect(find.text('Book seats'), findsOneWidget);
    expect(find.text('Received'), findsNothing);
    expect(find.textContaining('Money totals are shown to staff'),
        findsOneWidget);
    expect(find.text('3 balances to collect before today\'s departures'),
        findsOneWidget);
    for (final hidden in ['2 refunds to return', '1 text message to check',
      '1 bus has a maintenance hold', '1 trip draft waiting to open']) {
      expect(find.text(hidden), findsNothing, reason: hidden);
    }
  });

  testWidgets('View-only staff get no booking buttons', (tester) async {
    await show(tester, coworker({StaffAccess.viewBookings: true}));
    expect(find.text('Book seats'), findsNothing);
    expect(find.text('Book'), findsNothing);
    expect(find.text('Find booking'), findsOneWidget);
    expect(find.text('Nothing needs your attention right now.'),
        findsOneWidget);
  });

  testWidgets('The owner sees text messages used today against the daily '
      'limit', (tester) async {
    HomeSnapshot withUsage(String mode) => HomeSnapshot(
        now: sampleSnapshot.now, today: TodaySummary(bookings: 1, seats: 2,
            messages: TextMessageUsage(mode: mode, sentToday: 3,
                dailyLimit: 10, monthMessages: 41, monthParts: 97)),
        departures: const [], attention: const []);
    await show(tester, owner, snapshot: withUsage('production'),
        width: 400);
    expect(find.text('Text messages'), findsOneWidget);
    expect(find.text('3 of 10'), findsOneWidget);
    expect(find.text('This month: 41 messages, 97 SMS parts'),
        findsOneWidget);
    await show(tester, owner, snapshot: withUsage('simulated'));
    expect(find.text('Simulated'), findsOneWidget);
    expect(find.text('3 of 10'), findsNothing);
  });

  testWidgets('Parts that could not load are named', (tester) async {
    await show(tester, owner, snapshot: HomeSnapshot(
      now: sampleSnapshot.now, today: const TodaySummary(bookings: 0,
          seats: 0), departures: const [], attention: const [],
      unavailable: const ["today's money"]));
    expect(find.textContaining("Could not load today's money"),
        findsOneWidget);
    expect(find.text('Received'), findsNothing);
    expect(find.textContaining('No upcoming trips are open'), findsOneWidget);
  });
}
