import 'dart:convert';
import 'dart:io';
import 'package:anr_travels/history/booking_history.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

Timestamp t(String utc) => Timestamp.fromDate(DateTime.parse(utc));

void main() {
  test('Sri Lankan friendly time and seat wording', () {
    expect(formatFriendlyTime(DateTime.utc(2026, 12, 7, 9, 0)),
        '7 Dec 2026, 2:30 PM');
    expect(formatFriendlyTime(DateTime.utc(2026, 12, 7, 18, 45)),
        '8 Dec 2026, 12:15 AM');
    expect(formatFriendlyTime(null), 'Not recorded');
    expect(formatSeats([1]), '01');
    expect(formatSeats([1, 2]), '01 and 02');
    expect(formatSeats([1, 2, 55]), '01, 02 and 55');
  });

  test('Current events read as plain sentences, newest first', () {
    final common = {'actorUid': 'u', 'seats': [1, 2]};
    final history = buildBookingHistory(
      booking: {'status': 'cancelled'},
      events: [
        (id: 'created', data: {...common, 'action': 'booking_created',
          'actorName': 'Ela', 'totalMinor': 320000,
          'at': t('2026-12-07T08:00:00Z')}),
        (id: 'cancelled', data: {...common, 'action': 'booking_cancelled',
          'actorName': 'Kamal', 'reason': 'Passenger changed plans',
          'refundDueMinor': 320000, 'at': t('2026-12-07T09:00:00Z')}),
        (id: 'refund_r1', data: {'action': 'refund_recorded',
          'actorUid': 'n1', 'actorName': 'Nusair', 'method': 'cash',
          'amountMinor': 100000, 'remainingMinorAfter': 220000,
          'at': t('2026-12-07T10:00:00Z')}),
      ],
      payments: const [],
      refunds: const [],
    );
    expect(history.map((e) => e.kind), ['refund', 'cancelled', 'created']);
    final refund = history[0];
    expect(refund.title, 'Nusair recorded a cash refund of Rs. 1,000.00');
    expect(refund.details, ['Refund remaining: Rs. 2,200.00']);
    expect(refund.actorIdLabel, 'Staff ID: n1');
    expect(refund.timeLabel, '7 Dec 2026, 3:30 PM');
    final cancel = history[1];
    expect(cancel.title, 'Kamal cancelled this booking');
    expect(cancel.timeLabel, '7 Dec 2026, 2:30 PM');
    expect(cancel.details, [
      'Reason: Passenger changed plans',
      'Seats 01 and 02 released',
      'Refund owed: Rs. 3,200.00 (everything received, no fee)',
    ]);
    expect(history[2].title, 'Ela created this booking');
  });

  test('Older events without names stay honest and use their receipts', () {
    final history = buildBookingHistory(
      booking: {'status': 'cancelled'},
      events: [
        (id: 'received_0', data: {'action': 'payment_recorded',
          'actorUid': 'old', 'amountMinor': 50000, 'method': 'bank',
          'at': t('2026-12-06T08:00:00Z')}),
      ],
      payments: [
        (id: 'received_0', data: {'amountMinor': 50000, 'method': 'bank',
          'reference': 'BOC-1', 'paidMinorAfter': 50000,
          'balanceMinorAfter': 270000, 'recordedBy': 'old',
          'recordedAt': t('2026-12-06T08:00:00Z')}),
      ],
      refunds: const [],
    );
    final payment = history.firstWhere((e) => e.kind == 'payment');
    expect(payment.actorLabel, 'Name not recorded');
    expect(payment.title, 'A staff member (name not recorded) recorded a '
        'bank transfer payment of Rs. 500.00');
    expect(payment.details, ['Received so far: Rs. 500.00',
      'Balance after this: Rs. 2,700.00', 'Reference: BOC-1']);
    expect(history.where((e) => e.kind == 'payment'), hasLength(1));
  });

  test('Actions without events come from receipts and the booking, once',
      () {
    final history = buildBookingHistory(
      booking: {'status': 'cancelled', 'createdBy': 'a',
        'createdAt': t('2026-12-01T00:00:00Z'), 'seats': [3],
        'totalMinor': 160000, 'cancelledBy': 'b',
        'cancellationReason': 'Ill', 'refundDueMinor': 160000},
      events: [
        // The earlier full-refund version named its event "full_refund".
        (id: 'full_refund', data: {'action': 'refund_recorded',
          'actorUid': 'c', 'amountMinor': 160000, 'method': 'cash',
          'at': t('2026-12-03T00:00:00Z')}),
      ],
      payments: [
        (id: 'received_0', data: {'amountMinor': 160000, 'method': 'cash',
          'recordedBy': 'p', 'recordedAt': t('2026-12-02T00:00:00Z')}),
      ],
      refunds: [
        (id: 'full_refund', data: {'amountMinor': 160000, 'method': 'cash',
          'recordedBy': 'c', 'recordedAt': t('2026-12-03T00:00:00Z')}),
      ],
    );
    expect(history.map((e) => e.kind).toList()
      ..sort(), ['cancelled', 'created', 'payment', 'refund']);
    final cancel = history.firstWhere((e) => e.kind == 'cancelled');
    // No cancellation time was saved: shown as not recorded, listed last.
    expect(cancel.timeLabel, 'Not recorded');
    expect(history.last.kind, 'cancelled');
    expect(cancel.actorUid, 'b');
    expect(cancel.details.first, 'Reason: Ill');
    final created = history.firstWhere((e) => e.kind == 'created');
    expect(created.details, ['Seats 03', 'Total Rs. 1,600.00']);
    expect(created.actorLabel, 'Name not recorded');
  });

  test('Activity filters map to deployed indexes', () {
    final config = jsonDecode(File('firestore.indexes.json')
        .readAsStringSync()) as Map<String, dynamic>;
    final composites = {
      for (final i in config['indexes'] as List)
        if (i['collectionGroup'] == 'events' &&
            i['queryScope'] == 'COLLECTION_GROUP')
          [for (final f in i['fields'] as List)
            '${f['fieldPath']} ${f['order']}'].join(', '),
    };
    final override = (config['fieldOverrides'] as List).firstWhere((o) =>
        o['collectionGroup'] == 'events' && o['fieldPath'] == 'at');
    expect((override['indexes'] as List).any((i) =>
        i['queryScope'] == 'COLLECTION_GROUP' &&
        i['order'] == 'DESCENDING'), isTrue);
    final from = DateTime.utc(2026, 12, 1);
    final to = DateTime.utc(2026, 12, 8);
    for (final actor in [null, 'u1']) {
      for (final action in activityActions.map((a) => a.value)) {
        final q = ActivityQuery(actorUid: actor, action: action, from: from,
            to: to);
        if (actor == null && action == null) {
          expect(q.indexShape, ['at DESCENDING']);
        } else {
          expect(composites, contains(q.indexShape.join(', ')),
              reason: q.indexShape.join(', '));
        }
      }
    }
  });
}
