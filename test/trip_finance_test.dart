import 'package:anr_travels/common/anr_theme.dart';
import 'package:anr_travels/fleet/bus_crew_widgets.dart';
import 'package:anr_travels/fleet/crew_profiles_screen.dart';
import 'package:anr_travels/home/home_dashboard.dart';
import 'package:anr_travels/reports/report_models.dart';
import 'package:anr_travels/staff/staff_access.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _owner = StaffAccess(
  uid: 'owner-1',
  name: 'Ansar',
  role: 'owner',
  active: true,
  permissions: {},
);

void main() {
  test('CashLine and TripRow compute expenses and live profit accurately', () {
    const cash = CashLine({
      'day': '2026-12-13',
      'receivedMinor': 3200000,
      'receivedCashMinor': 2000000,
      'receivedBankMinor': 1200000,
      'paymentsCount': 8,
      'returnedMinor': 200000,
      'refundsCount': 1,
      'netMinor': 3000000,
      'expensesMinor': 1250000,
      'crewExpensesMinor': 650000,
      'otherExpensesMinor': 600000,
      'expensesCount': 3,
      'netProfitMinor': 1750000,
    });
    expect(cash.net, 3000000);
    expect(cash.expenses, 1250000);
    expect(cash.crewExpenses, 650000);
    expect(cash.otherExpenses, 600000);
    expect(cash.netProfit, 1750000);
    expect(cash.isEmpty, isFalse);

    const row = TripRow({
      'tripId': 't1',
      'routeName': 'Eravur → Colombo',
      'busRegistration': 'NB-5226',
      'status': 'open',
      'confirmedBookings': 10,
      'cancelledBookings': 1,
      'occupiedSeats': 20,
      'seatCount': 54,
      'activeValueMinor': 4000000,
      'receivedMinor': 3200000,
      'refundsReturnedMinor': 200000,
      'outstandingMinor': 1000000,
      'refundLiabilityMinor': 0,
      'driverSpendMinor': 400000,
      'conductorSpendMinor': 250000,
      'crewSpendMinor': 650000,
      'otherExpenseMinor': 1200000,
      'totalExpenseMinor': 1850000,
      'netCollectedMinor': 3000000,
      'netProfitMinor': 1150000,
      'projectedProfitMinor': 2150000,
    });
    expect(row.driverSpend, 400000);
    expect(row.conductorSpend, 250000);
    expect(row.crewSpend, 650000);
    expect(row.totalExpense, 1850000);
    expect(row.netProfit, 1150000);
    expect(row.projectedProfit, 2150000);
  });

  test('CrewProfile exposes driver & conductor fields cleanly', () {
    const p = CrewProfile(
      id: 'crew-1',
      role: 'driver',
      name: 'Kamal',
      phone: '+94771234567',
      licenseNo: 'B123456',
      defaultTripWageMinor: 350000,
      notes: 'Senior driver',
      active: true,
    );
    expect(p.id, 'crew-1');
    expect(p.isDriver, isTrue);
    expect(p.roleLabel, 'Driver');
    expect(p.displayPhone, '0771234567');
    expect(p.defaultTripWageMinor, 350000);
    expect(p.active, isTrue);
  });

  testWidgets(
      'HomeDashboard renders trip expenses, net profit, and crew chips on 320px/360px/412px phones',
      (tester) async {
    final snapshot = HomeSnapshot(
      now: DateTime.utc(2026, 12, 13, 3, 30),
      today: const TodaySummary(
        bookings: 12,
        seats: 24,
        money: TodayMoney(
          receivedMinor: 3200000,
          cashMinor: 2000000,
          bankMinor: 1200000,
          returnedMinor: 200000,
          refunds: 1,
          expensesMinor: 1250000,
          crewExpensesMinor: 650000,
          otherExpensesMinor: 600000,
          netProfitMinor: 1750000,
        ),
      ),
      departures: [
        HomeDeparture(
          tripId: 't1',
          route: 'Eravur → Colombo',
          departure: DateTime.utc(2026, 12, 13, 16, 0),
          bus: 'NB-5226',
          isAc: true,
          fareMinor: 200000,
          available: 30,
          total: 54,
          crewSpendMinor: 650000,
          totalExpenseMinor: 1850000,
          driverStatus: 'present',
          conductorStatus: 'present',
        ),
      ],
      attention: const [],
    );

    for (final width in [320.0, 360.0, 412.0]) {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      var financeOpened = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: anrTheme(),
          builder: (context, inner) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.25)),
            child: StaffAccessScope(access: _owner, child: inner!),
          ),
          home: Scaffold(
            body: HomeDashboard(
              snapshot: snapshot,
              onBookSeats: () {},
              onFindBooking: () {},
              onOpenTrip: (_) {},
              onOpenTripFinance: (_) => financeOpened = true,
              onAllTrips: () {},
              onAttention: (_) {},
              onRefresh: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Trip expenses'), findsOneWidget);
      expect(find.text("Today's net profit"), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Crew & profit →'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Crew & profit →'), findsOneWidget);
      await tester.tap(find.text('Crew & profit →'));
      expect(financeOpened, isTrue);
    }
  });

  testWidgets('CrewFormSection selects a saved driver profile and fills fields',
      (tester) async {
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    addTearDown(() {
      nameCtrl.dispose();
      phoneCtrl.dispose();
    });
    var changed = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: anrTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: CrewFormSection(
              title: 'Driver profile',
              subtitle: 'Assigned driver',
              icon: Icons.drive_eta_rounded,
              tint: AnrColors.tileIce,
              nameLabel: 'Driver name',
              nameHint: 'Name',
              phoneLabel: 'Driver phone',
              phoneHint: 'Phone',
              nameController: nameCtrl,
              phoneController: phoneCtrl,
              savedProfiles: const [
                CrewProfileOption(
                  id: 'drv-1',
                  name: 'Kamal Perera',
                  role: 'driver',
                  phone: '+94771234567',
                ),
              ],
              onChanged: () => changed++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kamal Perera · 0771234567').last);
    await tester.pumpAndSettle();

    expect(nameCtrl.text, 'Kamal Perera');
    expect(phoneCtrl.text, '0771234567');
    expect(changed, greaterThan(0));
  });
}
