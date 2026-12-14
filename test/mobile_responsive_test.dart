import 'package:anr_travels/booking_screen.dart';
import 'package:anr_travels/common/anr_theme.dart';
import 'package:anr_travels/home/home_dashboard.dart';
import 'package:anr_travels/messages/message_widgets.dart';
import 'package:anr_travels/messages/sms_message.dart';
import 'package:anr_travels/preview/home_preview.dart' show sampleSnapshot;
import 'package:anr_travels/reports/report_charts.dart';
import 'package:anr_travels/staff/staff_access.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _owner = StaffAccess(
  uid: 'o1',
  name: 'Ansar',
  role: 'owner',
  active: true,
  permissions: {},
);

Future<void> _pumpPhone(
  WidgetTester tester, {
  required Widget child,
  Size size = const Size(360, 780),
  double textScale = 1.25,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      theme: anrTheme(),
      builder: (context, inner) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: StaffAccessScope(access: _owner, child: inner!),
      ),
      home: child,
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void main() {
  testWidgets('HomeDashboard fits narrow phones (320px & 360px) at 1.25x scale',
      (tester) async {
    for (final width in [320.0, 360.0]) {
      await _pumpPhone(
        tester,
        size: Size(width, 900),
        child: Scaffold(
          body: HomeDashboard(
            snapshot: sampleSnapshot,
            onBookSeats: () {},
            onFindBooking: () {},
            onOpenTrip: (_) {},
            onAllTrips: () {},
            onAttention: (_) {},
            onRefresh: () {},
          ),
        ),
      );
      expect(find.text('Book seats'), findsOneWidget);
      expect(find.text('Find booking'), findsOneWidget);
    }
  });

  testWidgets('Charts, segmented pills, and seat legends fit 320px phones',
      (tester) async {
    await _pumpPhone(
      tester,
      size: const Size(320, 900),
      child: CorbelBackdrop(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: ListView(
            padding: const EdgeInsets.all(14),
            children: [
              CorbelSegmented<String>(
                items: const [
                  (id: 'all', label: 'All'),
                  (id: 'active', label: 'Active'),
                  (id: 'unpaid', label: 'Unpaid'),
                  (id: 'paid', label: 'Paid'),
                  (id: 'cancelled', label: 'Cancelled'),
                ],
                value: 'all',
                counts: const {
                  'all': 18,
                  'active': 12,
                  'unpaid': 4,
                  'paid': 8,
                  'cancelled': 2,
                },
                onChanged: (_) {},
              ),
              const SizedBox(height: 14),
              const CorbelArcGauge(
                ratio: 0.72,
                valueText: '72%',
                subtitle: '39 / 54 seats booked',
                dark: false,
              ),
              const SizedBox(height: 14),
              CorbelBarChart(
                primaryLabel: 'Booked value',
                secondaryLabel: 'Received',
                formatAxis: (v) => 'Rs.${v.round()}',
                items: const [
                  BarChartDatum(
                    label: '12 Dec',
                    primary: 12800,
                    secondary: 3200,
                    primaryText: 'Rs. 12,800',
                    secondaryText: 'Rs. 3,200',
                  ),
                  BarChartDatum(
                    label: '13 Dec',
                    primary: 16400,
                    secondary: 8400,
                    primaryText: 'Rs. 16,400',
                    secondaryText: 'Rs. 8,400',
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const CorbelDonutChart(
                totalFormatted: 'Rs. 16,400',
                totalCaption: 'Total collections',
                segments: [
                  DonutSegment(
                    label: 'Cash',
                    value: 11200,
                    formattedValue: 'Rs. 11,200',
                    color: AnrColors.blue,
                  ),
                  DonutSegment(
                    label: 'Bank',
                    value: 5200,
                    formattedValue: 'Rs. 5,200',
                    color: AnrColors.up,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const SeatLegend(),
              const SizedBox(height: 10),
              const Align(
                alignment: Alignment.centerRight,
                child: DriverMarker(),
              ),
              const SizedBox(height: 10),
              MessageTile(
                showBooking: true,
                message: SmsMessage('id1', {
                  'kind': 'booking_confirmed',
                  'status': 'failed',
                  'statusReason': 'insufficient_credit',
                  'provider': 'notifylk',
                  'recipientMasked': '+94 77 *** 7424',
                  'shortRef': '5QSUKM',
                  'createdAt':
                      Timestamp.fromDate(DateTime.utc(2026, 12, 12, 0, 11)),
                }),
              ),
            ],
          ),
        ),
      ),
    );
  });

  testWidgets('Floating bottom bar with heightFactor 1 stays anchored at bottom',
      (tester) async {
    await _pumpPhone(
      tester,
      size: const Size(360, 780),
      textScale: 1.0,
      child: Scaffold(
        extendBody: true,
        body: const SizedBox.expand(),
        bottomNavigationBar: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Center(
              heightFactor: 1,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: const Text('FloatingDock'),
              ),
            ),
          ),
        ),
      ),
    );
    final rect = tester.getRect(find.text('FloatingDock'));
    expect(rect.center.dy, greaterThan(780 * 0.85));
  });

  testWidgets(
      'ChoiceChip, FilterChip, and ActionChip render dark visible ink labels when unselected',
      (tester) async {
    await _pumpPhone(
      tester,
      size: const Size(360, 780),
      textScale: 1.0,
      child: Scaffold(
        body: Wrap(
          spacing: 8,
          children: [
            ChoiceChip(label: const Text('All'), selected: false, onSelected: (_) {}),
            ChoiceChip(label: const Text('Queued'), selected: true, onSelected: (_) {}),
            FilterChip(label: const Text('Inactive'), selected: false, onSelected: (_) {}),
            ActionChip(label: const Text('Date range'), onPressed: () {}),
          ],
        ),
      ),
    );
    final chipTheme = anrTheme().chipTheme;
    expect(chipTheme.labelStyle?.color, AnrColors.ink);
    expect(chipTheme.secondaryLabelStyle?.color, AnrColors.navy);
    for (final text in ['All', 'Queued', 'Inactive', 'Date range']) {
      final ctx = tester.element(find.text(text));
      final style = DefaultTextStyle.of(ctx).style;
      expect(style.color, isNotNull);
      expect(style.color, isNot(Colors.white));
      expect(style.color!.a, greaterThan(0.9));
    }
  });
}

