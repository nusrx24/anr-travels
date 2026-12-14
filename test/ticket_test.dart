import 'package:anr_travels/models/booking.dart';
import 'package:anr_travels/ticket/ticket.dart';
import 'package:anr_travels/ticket/ticket_view.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Booking booking(Map<String, dynamic> patch) => Booking.fromMap('abcdXYZ123', {
      'tripId': 't', 'passengerName': 'Fathima Rizna',
      'phone': '+94771234567', 'seats': [1, 55], 'status': 'confirmed',
      'totalMinor': 320000, 'paidMinor': 0, 'paymentStatus': 'unpaid',
      'testOnly': true, ...patch,
    });

final trip = <String, dynamic>{
  'fareMinor': 160000,
  'departureAt': Timestamp.fromDate(DateTime.utc(2026, 12, 8, 16, 30)),
  'route': {'name': 'Eravur → Colombo', 'stops': ['Eravur', 'Colombo']},
  'bus': {'registration': 'NC-1234', 'isAc': true},
};
const company = CompanyDetails(businessName: 'ANR Travels',
    phone: '065 222 2222', address: 'Main Street, Eravur');

void main() {
  test('A confirmed, unpaid booking is clearly not a payment receipt', () {
    final t = buildTicket(booking: booking({}), trip: trip, company: company);
    expect(t.reference, 'XYZ123');
    expect(t.statusLabel, 'CONFIRMED');
    expect(t.departure, '8 Dec 2026, 10:00 PM (Sri Lankan time)');
    expect(t.seats, '01 and 55');
    expect(t.busLabel, 'NC-1234 · AC');
    expect(t.fare, 'Rs. 1,600.00');
    expect(t.balance, 'Rs. 3,200.00');
    expect(t.fullyPaid, isFalse);
    expect(t.paymentNote, 'This is a booking confirmation, not a payment '
        'receipt. Balance due: Rs. 3,200.00.');
    expect(t.phoneMasked, '+94 77 *** 4567');
  });

  test('Only a fully paid booking says FULLY PAID', () {
    final advance = buildTicket(booking: booking({'paidMinor': 100000,
      'paymentStatus': 'partial'}), trip: trip, company: company);
    expect(advance.received, 'Rs. 1,000.00');
    expect(advance.fullyPaid, isFalse);
    final paid = buildTicket(booking: booking({'paidMinor': 320000,
      'paymentStatus': 'paid'}), trip: trip, company: company);
    expect(paid.fullyPaid, isTrue);
    expect(paid.paymentNote, 'FULLY PAID. This is a booking confirmation, '
        'not a payment receipt.');
  });

  test('A cancelled booking says so, with its refund state, never the '
      'reason', () {
    final t = buildTicket(booking: booking({'status': 'cancelled',
      'paidMinor': 320000, 'paymentStatus': 'paid',
      'cancellationReason': 'Internal: customer was rude',
      'refundDueMinor': 320000, 'refundedMinor': 100000,
      'refundStatus': 'partially_refunded'}), trip: trip, company: company);
    expect(t.statusLabel, 'CANCELLED');
    expect(t.fullyPaid, isFalse);
    expect(t.paymentNote, contains('not valid for travel'));
    expect(t.refundLine, 'Refunded so far: Rs. 1,000.00\nStill due: '
        'Rs. 2,200.00');
    final printed = [t.passengerName, t.route, t.stops, t.departure,
      t.busLabel, t.seats, t.paymentNote, t.refundLine, t.phoneMasked];
    expect(printed.join(' '), isNot(contains('rude')));
  });

  test('Missing company details are left off and reported, not invented',
      () {
    final c = CompanyDetails.fromMap({'businessName': '  '});
    expect(c.businessName, 'ANR Travels');
    expect(c.missing, ['phone number', 'address']);
    expect(CompanyDetails.fromMap(null).phone, '');
    expect(company.missing, isEmpty);
  });

  test('The logo is optional; only an embedded PNG/JPEG/WebP is used', () {
    expect(company.logoBytes, isNull);
    final png = CompanyDetails.fromMap({'businessName': 'ANR Travels',
      'logoDataUrl': 'data:image/png;base64,iVBORw0KGgo='});
    expect(png.logoBytes, isNotNull);
    for (final bad in ['https://example.com/logo.png',
      'data:image/svg+xml;base64,PHN2Zz4=', 'data:image/png;base64,%%']) {
      expect(CompanyDetails(logoDataUrl: bad).logoBytes, isNull, reason: bad);
    }
  });

  test('Phone numbers are partly hidden', () {
    expect(maskPhone('+94771234567'), '+94 77 *** 4567');
    expect(maskPhone('0771234567'), '07 *** 4567');
    expect(maskPhone('12'), '***');
  });

  testWidgets('The ticket fits a phone screen and shows Tamil names',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final t = buildTicket(booking: booking({'passengerName': 'சுரேஷ் குமார்'}),
        trip: trip, company: company);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body:
        SingleChildScrollView(child: FittedBox(fit: BoxFit.scaleDown,
            child: TicketView(data: t))))));
    expect(tester.takeException(), isNull);
    expect(find.text('சுரேஷ் குமார்'), findsOneWidget);
    expect(find.text('Booking confirmation'), findsOneWidget);
    expect(find.text('Reference: XYZ123'), findsOneWidget);
    expect(find.text('Bookings: 065 222 2222'), findsOneWidget);
  });

  test('Both booking numbers are kept whole; a line breaks only between them',
      () {
    expect(bookingNumbers('077 93 93 967 / 076 01 62 610'),
        '077 93 93 967 / 076 01 62 610');
    expect(bookingNumbers('0772 373979\n0777776697'),
        '0772 373979 / 0777776697');
    expect(bookingNumbers('065 222 2222'), '065 222 2222');
  });

  testWidgets('Confirmation shows local Conductor No when set on trip bus',
      (tester) async {
    final tripWithConductor = <String, dynamic>{
      ...trip,
      'bus': {
        'registration': 'NC-1234',
        'isAc': true,
        'conductorPhone': '+94778775252',
      },
    };
    final t = buildTicket(
      booking: booking({}),
      trip: tripWithConductor,
      company: company,
    );
    expect(t.conductorPhone, '0778775252');
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: TicketView(data: t))),
    ));
    expect(find.text('Conductor No'), findsOneWidget);
    expect(find.text('0778775252'), findsOneWidget);
  });
}
