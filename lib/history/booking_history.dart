import 'package:cloud_firestore/cloud_firestore.dart';
import '../common/format.dart';
import '../messages/sms_message.dart';

/// One line of a booking's activity history, in plain language.
///
/// Built from what was actually recorded: the booking's `events` (written by
/// Cloud Functions with the change), filled in from payment/refund receipts
/// and the booking itself for older records. Nothing is guessed: a missing
/// name or time reads "Not recorded".
class HistoryEntry {
  const HistoryEntry({
    required this.id,
    required this.kind,
    required this.at,
    required this.actorUid,
    required this.actorName,
    required this.title,
    required this.details,
  });

  /// Source document ID (event or receipt).
  final String id;

  /// created / payment / cancelled / refund / other.
  final String kind;
  final DateTime? at;
  final String? actorUid;

  /// Name at the time of the action, when it was recorded.
  final String? actorName;
  final String title;
  final List<String> details;

  String get actorLabel => actorName ?? 'Name not recorded';
  String get actorIdLabel => 'Staff ID: ${actorUid ?? 'Not recorded'}';
  String get timeLabel => formatFriendlyTime(at);
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug',
  'Sep', 'Oct', 'Nov', 'Dec'];

/// "7 Dec 2026, 2:30 PM" in Sri Lankan time, or "Not recorded".
String formatFriendlyTime(DateTime? instant) {
  if (instant == null) return 'Not recorded';
  final d = toSriLanka(instant);
  final hour = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '${d.day} ${_months[d.month - 1]} ${d.year}, $hour:'
      '${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
}

/// "01", "01 and 02", "01, 02 and 55".
String formatSeats(Object? seats) {
  final list = seats is List
      ? [for (final s in seats) if (s is int) s.toString().padLeft(2, '0')]
      : <String>[];
  if (list.isEmpty) return 'not recorded';
  if (list.length == 1) return list.single;
  return '${list.sublist(0, list.length - 1).join(', ')} and ${list.last}';
}

DateTime? _time(Object? v) => v is Timestamp ? v.toDate() : null;
int? _int(Object? v) => v is int ? v : null;
String? _str(Object? v) => v is String && v.trim().isNotEmpty ? v : null;

String _method(Object? m) => switch (m) {
      'cash' => 'cash',
      'bank' => 'bank transfer',
      _ => 'recorded',
    };

/// Describe one event (optionally completed by its receipt).
HistoryEntry describeEvent(String id, Map<String, dynamic> e,
    {Map<String, dynamic>? receipt}) {
  final r = receipt ?? const <String, dynamic>{};
  final name = _str(e['actorName']) ?? _str(r['recordedByName']);
  final who = name ?? 'A staff member (name not recorded)';
  final reference = _str(e['reference']) ?? _str(r['reference']);
  final amount = _int(e['amountMinor']) ?? _int(r['amountMinor']);
  final details = <String>[];
  String title;
  String kind;
  switch (e['action']) {
    case 'booking_created':
      kind = 'created';
      title = '$who created this booking';
      if (e['seats'] != null) details.add('Seats ${formatSeats(e['seats'])}');
      if (_int(e['totalMinor']) != null) {
        details.add('Total ${formatMoney(e['totalMinor'] as int)}');
      }
    case 'payment_recorded':
      kind = 'payment';
      title = '$who recorded a ${_method(e['method'] ?? r['method'])} '
          'payment of ${amount == null ? 'an amount not recorded'
              : formatMoney(amount)}';
      final after = _int(e['paidMinorAfter']) ?? _int(r['paidMinorAfter']);
      final balance =
          _int(e['balanceMinorAfter']) ?? _int(r['balanceMinorAfter']);
      if (after != null) details.add('Received so far: ${formatMoney(after)}');
      if (balance != null) {
        details.add('Balance after this: ${formatMoney(balance)}');
      }
    case 'booking_cancelled':
      kind = 'cancelled';
      title = '$who cancelled this booking';
      details.add('Reason: ${_str(e['reason']) ?? 'not recorded'}');
      details.add('Seats ${formatSeats(e['seats'])} released');
      final owed = _int(e['refundDueMinor']);
      if (owed != null) {
        details.add(owed > 0
            ? 'Refund owed: ${formatMoney(owed)} (everything received, no fee)'
            : 'No refund owed (nothing was received)');
      }
    case 'seats_cancelled':
      kind = 'cancelled';
      title = '$who cancelled seats ${formatSeats(e['seats'])}';
      details.add('Reason: ${_str(e['reason']) ?? 'not recorded'}');
      if (e['seatsKept'] != null) {
        details.add('Seats still booked: ${formatSeats(e['seatsKept'])}');
      }
      final before = _int(e['totalMinorBefore']);
      final after = _int(e['totalMinorAfter']);
      if (before != null && after != null) {
        details.add('Total ${formatMoney(before)} → ${formatMoney(after)}');
      }
      final due = _int(e['refundDueMinorAfter']);
      final balance = _int(e['balanceMinorAfter']);
      if (due != null && due > 0) {
        details.add('Refund due on cancelled seats: ${formatMoney(due)}');
      } else if (balance != null) {
        details.add('Balance after this: ${formatMoney(balance)}');
      }
    case 'refund_recorded':
      kind = 'refund';
      title = '$who recorded a ${_method(e['method'] ?? r['method'])} '
          'refund of ${amount == null ? 'an amount not recorded'
              : formatMoney(amount)}';
      final remaining =
          _int(e['remainingMinorAfter']) ?? _int(r['remainingMinorAfter']);
      if (remaining != null) {
        details.add(remaining == 0
            ? 'Refund complete: nothing more owed'
            : 'Refund remaining: ${formatMoney(remaining)}');
      }
    case 'sms_resend_requested':
      kind = 'message';
      title = '$who asked to send the '
          '${messageKindLabel(e['messageKind']).toLowerCase()} text message '
          'again';
      if (_str(e['recipientMasked']) != null) {
        details.add('To ${e['recipientMasked']}');
      }
    case 'sms_outcome_reviewed':
      kind = 'message';
      title = '$who reviewed a text message whose outcome was unknown';
      details.add(e['outcome'] == 'sent'
          ? 'Found in the Notify.lk log'
          : 'Not in the Notify.lk log');
      if (_str(e['note']) != null) details.add('Note: ${e['note']}');
    case 'whatsapp_message_prepared':
      kind = 'message';
      title = '$who prepared a '
          '${messageKindLabel(e['messageKind']).toLowerCase()} WhatsApp message';
      if (_str(e['recipientMasked']) != null) {
        details.add('To ${e['recipientMasked']}');
      }
    case 'customer_link_created':
      kind = 'link';
      title = '$who created a customer link to share';
      final expires = _time(e['expiresAt']);
      if (expires != null) {
        details.add('Valid until ${formatFriendlyTime(expires)}');
      }
    case 'customer_links_revoked':
      kind = 'link';
      title = '$who revoked the customer links';
      if (_int(e['revokedCount']) != null) {
        details.add('${e['revokedCount']} link(s) stopped working');
      }
    default:
      kind = 'other';
      title = '$who: ${e['action'] ?? 'unknown action'}';
  }
  if (reference != null) details.add('Reference: $reference');
  return HistoryEntry(
    id: id,
    kind: kind,
    at: _time(e['at']) ?? _time(r['recordedAt']),
    actorUid: _str(e['actorUid']) ?? _str(r['recordedBy']),
    actorName: name,
    title: title,
    details: details,
  );
}

typedef Doc = ({String id, Map<String, dynamic> data});

/// The full history of one booking, newest first. Receipts or booking
/// fields fill in actions that have no event (older records); actions that
/// do have an event are never listed twice.
List<HistoryEntry> buildBookingHistory({
  required Map<String, dynamic> booking,
  required List<Doc> events,
  required List<Doc> payments,
  required List<Doc> refunds,
}) {
  final eventIds = {for (final e in events) e.id};
  final paymentById = {for (final p in payments) p.id: p.data};
  final refundById = {for (final r in refunds) r.id: r.data};
  Map<String, dynamic>? receiptFor(Doc e) {
    if (e.data['action'] == 'payment_recorded') return paymentById[e.id];
    if (e.data['action'] == 'refund_recorded') {
      final id = e.id.startsWith('refund_') ? e.id.substring(7) : e.id;
      return refundById[id];
    }
    return null;
  }

  final entries = <HistoryEntry>[
    for (final e in events) describeEvent(e.id, e.data, receipt: receiptFor(e)),
  ];

  if (!eventIds.contains('created') &&
      (booking['createdAt'] != null || booking['createdBy'] != null)) {
    entries.add(describeEvent('created', {
      'action': 'booking_created', 'actorUid': booking['createdBy'],
      'at': booking['createdAt'], 'seats': booking['seats'],
      'totalMinor': booking['totalMinor'],
    }));
  }
  for (final p in payments) {
    if (!eventIds.contains(p.id)) {
      entries.add(describeEvent(p.id, {'action': 'payment_recorded'},
          receipt: p.data));
    }
  }
  if (booking['status'] == 'cancelled' && !eventIds.contains('cancelled')) {
    entries.add(describeEvent('cancelled', {
      'action': 'booking_cancelled', 'actorUid': booking['cancelledBy'],
      'at': booking['cancelledAt'], 'reason': booking['cancellationReason'],
      'seats': booking['seats'], 'refundDueMinor': booking['refundDueMinor'],
    }));
  }
  for (final r in refunds) {
    // The earlier full-refund version wrote its event as "full_refund".
    final covered = eventIds.contains('refund_${r.id}') ||
        (r.id == 'full_refund' && eventIds.contains('full_refund'));
    if (!covered) {
      entries.add(describeEvent('refund_${r.id}',
          {'action': 'refund_recorded'}, receipt: r.data));
    }
  }
  entries.sort((a, b) {
    if (a.at == null || b.at == null) {
      return a.at == null ? (b.at == null ? 0 : 1) : -1;
    }
    return b.at!.compareTo(a.at!);
  });
  return entries;
}

/// Activity view filters → query shape (for the owner's company-wide view).
class ActivityQuery {
  const ActivityQuery({this.actorUid, this.action, required this.from,
    required this.to});

  final String? actorUid;
  final String? action;

  /// Start (inclusive) and end (exclusive) instants.
  final DateTime from;
  final DateTime to;

  /// Index fields in order; matches firestore.indexes.json.
  List<String> get indexShape => [
        if (actorUid != null) 'actorUid ASCENDING',
        if (action != null) 'action ASCENDING',
        'at DESCENDING',
      ];

  Query<Map<String, dynamic>> build(FirebaseFirestore db,
      {DocumentSnapshot? after, required int limit}) {
    Query<Map<String, dynamic>> q = db.collectionGroup('events');
    if (actorUid != null) q = q.where('actorUid', isEqualTo: actorUid);
    if (action != null) q = q.where('action', isEqualTo: action);
    q = q
        .where('at', isGreaterThanOrEqualTo: Timestamp.fromDate(from))
        .where('at', isLessThan: Timestamp.fromDate(to))
        .orderBy('at', descending: true)
        .limit(limit);
    return after == null ? q : q.startAfterDocument(after);
  }
}

/// Action filter choices for the owner's activity view.
const activityActions = <({String? value, String label})>[
  (value: null, label: 'All actions'),
  (value: 'booking_created', label: 'Booking created'),
  (value: 'payment_recorded', label: 'Payment recorded'),
  (value: 'booking_cancelled', label: 'Booking cancelled'),
  (value: 'seats_cancelled', label: 'Seats cancelled'),
  (value: 'refund_recorded', label: 'Refund recorded'),
  (value: 'sms_resend_requested', label: 'Text message resent'),
  (value: 'sms_outcome_reviewed', label: 'Text message reviewed'),
  (value: 'customer_link_created', label: 'Customer link created'),
  (value: 'customer_links_revoked', label: 'Customer links revoked'),
];
