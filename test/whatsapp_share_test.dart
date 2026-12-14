import 'package:anr_travels/history/booking_history.dart';
import 'package:anr_travels/messages/message_widgets.dart';
import 'package:anr_travels/messages/sms_message.dart';
import 'package:anr_travels/messages/whatsapp_share.dart';
import 'package:anr_travels/staff/staff_access.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('canSendWhatsApp enforces operational booking/message permissions', () {
    const owner = StaffAccess(
      uid: 'o', name: 'Owner', role: 'owner', active: true, permissions: {},
    );
    const desk = StaffAccess(
      uid: 'd', name: 'Desk', role: 'coworker', active: true,
      permissions: {
        StaffAccess.viewBookings: true,
        StaffAccess.createBookings: true,
      },
    );
    const viewer = StaffAccess(
      uid: 'v', name: 'View', role: 'coworker', active: true,
      permissions: {StaffAccess.viewBookings: true},
    );
    const inactive = StaffAccess(
      uid: 'x', name: 'Off', role: 'owner', active: false, permissions: {},
    );
    expect(canSendWhatsApp(owner), isTrue);
    expect(canSendWhatsApp(desk), isTrue);
    expect(canSendWhatsApp(viewer), isFalse);
    expect(canSendWhatsApp(inactive), isFalse);
  });

  test('MessageDeliveryMethod values and booking history label match', () {
    expect(MessageDeliveryMethod.sms.apiValue, 'sms');
    expect(MessageDeliveryMethod.whatsapp.apiValue, 'whatsapp');
    expect(MessageDeliveryMethod.both.apiValue, 'both');

    final entry = describeEvent('whatsapp_r1', {
      'action': 'whatsapp_message_prepared',
      'actorName': 'Nusair',
      'messageKind': 'booking_confirmed',
      'recipientMasked': '+94 77 *** 7424',
    });
    expect(entry.title,
        'Nusair prepared a booking confirmation WhatsApp message');
    expect(entry.details, ['To +94 77 *** 7424']);
  });

  testWidgets('DeliveryMethodSelector toggles between Normal SMS, WhatsApp, and Both',
      (tester) async {
    var selected = MessageDeliveryMethod.sms;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => DeliveryMethodSelector(
            value: selected,
            onChanged: (v) => setState(() => selected = v),
          ),
        ),
      ),
    ));
    expect(find.text('Normal SMS'), findsOneWidget);
    expect(find.text('WhatsApp'), findsOneWidget);
    expect(find.text('Both'), findsOneWidget);
    await tester.tap(find.text('WhatsApp'));
    await tester.pumpAndSettle();
    expect(selected, MessageDeliveryMethod.whatsapp);
    expect(find.textContaining('0 SMS credits'), findsOneWidget);
  });

  testWidgets('MessageDetailsDialog explains #[private link] and offers Send on WhatsApp',
      (tester) async {
    final msg = SmsMessage('trip1~b1~confirmed', {
      'kind': 'booking_confirmed',
      'status': 'accepted',
      'provider': 'notifylk',
      'tripId': 'trip1',
      'bookingId': 'b1',
      'recipientMasked': '+94 77 *** 7424',
      'text': 'Booking Confirmed!\nView your booking:\n'
          'https://anr-travels.anrtravelsevr26.workers.dev/t/#${SmsMessage.linkMark}',
      'encoding': 'gsm7',
      'units': 200,
      'segments': 2,
      'attempts': 1,
      'shortRef': 'B10001',
      'createdAt': Timestamp.fromDate(DateTime.utc(2026, 12, 12, 10, 0)),
    });
    const owner = StaffAccess(
      uid: 'o', name: 'Owner', role: 'owner', active: true, permissions: {},
    );
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) =>
          StaffAccessScope(access: owner, child: child!),
      home: Scaffold(body: MessageDetailsDialog(message: msg)),
    ));
    expect(find.textContaining('#[private link]'), findsWidgets);
    expect(find.textContaining('masked for staff privacy'), findsOneWidget);
    expect(find.text('Send on WhatsApp'), findsOneWidget);
  });
}

