import 'package:anr_travels/history/booking_history.dart';
import 'package:anr_travels/messages/message_widgets.dart';
import 'package:anr_travels/messages/sms_message.dart';
import 'package:anr_travels/staff/staff_access.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

SmsMessage message(Map<String, dynamic> patch) => SmsMessage('t~b~confirmed', {
      'kind': 'booking_confirmed', 'status': 'accepted',
      'provider': 'notifylk', 'recipientMasked': '+94 77 *** 4567',
      'text': 'ANR Travels: Booking XYZ123 confirmed for சுரேஷ் குமார்.',
      'encoding': 'unicode', 'units': 56, 'segments': 1, 'attempts': 1,
      'shortRef': 'XYZ123',
      'createdAt': Timestamp.fromDate(DateTime.utc(2026, 12, 8, 4, 30)),
      ...patch,
    });

const coworker = StaffAccess(uid: 'c', name: 'Co', role: 'coworker',
    active: true, permissions: {'viewBookings': true});
const resender = StaffAccess(uid: 'r', name: 'Re', role: 'coworker',
    active: true, permissions: {'viewBookings': true, 'resendMessages': true});
const owner = StaffAccess(uid: 'o', name: 'Owner', role: 'owner',
    active: true, permissions: {});

void main() {
  test('Accepted is never shown as delivered; simulated says nothing was '
      'sent', () {
    final real = message({});
    expect(real.statusLabel, 'Accepted by provider');
    expect(real.explanation, contains('does not report whether it reached'));
    final sim = message({'provider': 'simulated', 'providerRef': 'SIM-1'});
    expect(sim.statusLabel, 'Simulated (not sent)');
    expect(sim.explanation, contains('no text message was sent'));
  });

  test('Statuses and reasons are explained in plain language', () {
    expect(message({'status': 'queued'}).statusLabel, 'Queued');
    expect(message({'status': 'queued', 'statusReason': 'rate_limited'})
        .statusLabel, 'Waiting to retry');
    final unknown = message({'status': 'unknown', 'statusReason': 'timeout'});
    expect(unknown.statusLabel, 'Outcome unknown');
    expect(unknown.explanation, contains('not retried automatically'));
    expect(message({'status': 'unknown', 'statusReason': 'http_502'})
        .explanation, contains('Notify.lk log'));
    expect(message({'status': 'skipped',
      'statusReason': 'superseded_cancelled'}).explanation,
        contains('cancelled before this confirmation'));
    for (final code in ['not_mobile', 'expired', 'not_test_recipient',
      'test_limit_reached', 'not_configured', 'invalid_number',
      'insufficient_credit', 'retries_exhausted', 'production_disabled',
      'declined_by_owner', 'daily_limit_reached']) {
      final text = explainReason(code);
      expect(text, isNot(contains(code)), reason: code);
      expect(text.length, greaterThan(20), reason: code);
    }
    // Unknown server codes never leak to the screen.
    expect(explainReason('provider_said_xyz_123'), 'See the owner for '
        'details.');
  });

  test('Length estimate is labelled as an estimate', () {
    expect(message({}).lengthLabel, '1 SMS part (estimate; Unicode text, 56 '
        'characters). The provider may count differently.');
    expect(message({'segments': 3, 'encoding': 'gsm7', 'units': 400})
        .lengthLabel, startsWith('3 SMS parts (estimate; standard text'));
    expect(message({'resendOf': 'x'}).kindLabel,
        'Booking confirmation (resent copy)');
    expect(messageKindLabel('payment_received'), 'Payment received');
  });

  test('Resend and review events read clearly in booking history', () {
    final resend = describeEvent('sms_resend_rs1', {
      'action': 'sms_resend_requested', 'actorName': 'Ravi',
      'messageKind': 'booking_cancelled', 'recipientMasked': '+94 77 *** 4567',
    });
    expect(resend.title, 'Ravi asked to send the cancellation notice text '
        'message again');
    expect(resend.details, ['To +94 77 *** 4567']);
    final review = describeEvent('sms_review_1', {
      'action': 'sms_outcome_reviewed', 'actorName': 'Owner',
      'outcome': 'not_sent', 'note': 'Checked log',
    });
    expect(review.details, ['Not in the Notify.lk log', 'Note: Checked log']);
  });

  Future<void> showDetails(WidgetTester tester, StaffAccess access,
      SmsMessage m) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) =>
          StaffAccessScope(access: access, child: child!),
      home: Scaffold(body: ListView(children: [MessageTile(message: m)])),
    ));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byType(MessageTile));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  testWidgets('Phone width: tile and details fit; resend needs permission',
      (tester) async {
    await showDetails(tester, coworker, message({}));
    expect(find.textContaining('சுரேஷ் குமார்'), findsOneWidget);
    expect(find.textContaining('1 SMS part (estimate'), findsOneWidget);
    expect(find.text('Send again…'), findsNothing);
    expect(find.textContaining('You do not have permission to resend'),
        findsOneWidget);
  });

  testWidgets('Resend asks for explicit acknowledgement', (tester) async {
    await showDetails(tester, resender, message({}));
    await tester.tap(find.text('Send again…'));
    await tester.pumpAndSettle();
    expect(find.textContaining('may receive another copy'), findsWidgets);
    final send = find.widgetWithText(FilledButton, 'Send again');
    expect(tester.widget<FilledButton>(send).onPressed, isNull);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    expect(tester.widget<FilledButton>(send).onPressed, isNotNull);
    expect(find.text('Record what the log shows'), findsNothing);
  });

  test('Test-mode messages wait for the owner; mode changes are explained',
      () {
    final held = message({'status': 'queued', 'mode': 'test'});
    expect(held.awaitingApproval, isTrue);
    expect(held.statusLabel, 'Held for owner approval (test)');
    expect(held.explanation, contains('until the owner presses'));
    expect(message({'status': 'queued', 'mode': 'test',
      'testApprovedAt': Timestamp.now()}).awaitingApproval, isFalse);
    expect(message({'status': 'queued'}).awaitingApproval, isFalse);
    expect(explainReason('mode_changed'),
        contains('different text message settings'));
    expect(explainReason('unrecognized_response'),
        contains('not retried automatically'));
  });

  testWidgets('Only the owner may approve one real test SMS, after ticking '
      'the authorisation', (tester) async {
    final held = message({'status': 'queued', 'mode': 'test'});
    await showDetails(tester, resender, held);
    expect(find.text('Send this test message…'), findsNothing);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await showDetails(tester, owner, held);
    await tester.tap(find.text('Send this test message…'));
    await tester.pumpAndSettle();
    expect(find.text('Send ONE real test SMS?'), findsOneWidget);
    expect(find.textContaining('uses Notify.lk credits'), findsOneWidget);
    final send = find.widgetWithText(FilledButton, 'Send one SMS');
    expect(tester.widget<FilledButton>(send).onPressed, isNull);
    await tester.ensureVisible(find.byType(CheckboxListTile)); // scrolls
    await tester.pumpAndSettle();
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    expect(tester.widget<FilledButton>(send).onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('"Open test customer page": owner only, simulated messages '
      'with a link only; no approval needed for simulated messages',
      (tester) async {
    final sim = message({'provider': 'simulated', 'linkState': 'created',
      'mode': 'simulated'});
    expect(sim.awaitingApproval, isFalse);
    await showDetails(tester, resender, sim);
    expect(find.text('Open test customer page'), findsNothing);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await showDetails(tester, owner, sim);
    expect(find.text('Open test customer page'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await showDetails(tester, owner, message({'linkState': 'created'}));
    expect(find.text('Open test customer page'), findsNothing); // real send
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await showDetails(tester, owner, message({'provider': 'simulated',
      'linkState': 'none', 'linkOmittedReason': 'not_configured'}));
    expect(find.text('Open test customer page'), findsNothing);
  });

  testWidgets('Only the owner reviews unknown outcomes; no resend while '
      'queued', (tester) async {
    await showDetails(tester, owner,
        message({'status': 'unknown', 'statusReason': 'timeout'}));
    expect(find.text('Record what the log shows'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await showDetails(tester, owner, message({'status': 'queued'}));
    expect(find.text('Send again…'), findsNothing);
  });
}
