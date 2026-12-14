import 'package:cloud_firestore/cloud_firestore.dart';

/// All operational times are Sri Lankan time (Asia/Colombo, UTC+05:30).
/// Sri Lanka has no daylight saving, so a fixed offset is exact. The
/// computer's own timezone is never used.
const sriLankaOffset = Duration(hours: 5, minutes: 30);

/// The wall-clock date/time in Sri Lanka for an instant. The returned value
/// is a UTC DateTime whose fields read as Sri Lankan local time.
DateTime toSriLanka(DateTime instant) => instant.toUtc().add(sriLankaOffset);

/// The instant for a Sri Lankan wall-clock date/time.
DateTime fromSriLanka(int year, int month, int day, int hour, int minute) =>
    DateTime.utc(year, month, day, hour, minute).subtract(sriLankaOffset);

String _two(int n) => n.toString().padLeft(2, '0');

/// `dd/MM/yyyy HH:mm` in Sri Lankan time.
String formatSriLankaDateTime(DateTime instant) {
  final d = toSriLanka(instant);
  return '${_two(d.day)}/${_two(d.month)}/${d.year} '
      '${_two(d.hour)}:${_two(d.minute)}';
}

/// `19:30` in Sri Lankan time.
String sriLankaClock(DateTime instant) {
  final d = toSriLanka(instant);
  return '${_two(d.hour)}:${_two(d.minute)}';
}

/// `Wed, 9 Dec` in Sri Lankan time.
String sriLankaDay(DateTime instant) {
  final d = toSriLanka(instant);
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug',
    'Sep', 'Oct', 'Nov', 'Dec'];
  return '${days[d.weekday - 1]}, ${d.day} ${months[d.month - 1]}';
}

/// `7h 05m` between two instants (empty when the order is wrong).
String travelTime(DateTime from, DateTime to) {
  final m = to.difference(from).inMinutes;
  return m <= 0 ? '' : '${m ~/ 60}h ${_two(m % 60)}m';
}

/// Formats a Firestore timestamp; server timestamps not yet written show
/// as pending.
String formatTimestamp(Object? value) => value is Timestamp
    ? formatSriLankaDateTime(value.toDate())
    : 'Time pending';

/// `Rs. 1,600.00` from integer minor units, using integer arithmetic only.
String formatMoney(int minor) {
  final negative = minor < 0;
  final abs = minor.abs();
  final rupees = (abs ~/ 100).toString();
  final grouped = StringBuffer();
  for (var i = 0; i < rupees.length; i++) {
    if (i > 0 && (rupees.length - i) % 3 == 0) grouped.write(',');
    grouped.write(rupees[i]);
  }
  return '${negative ? '-' : ''}Rs. $grouped.${_two(abs % 100)}';
}

/// Parses a rupee amount typed by staff (e.g. `1500`, `1500.5`, `1500.50`)
/// into minor units. Commas, signs and more than two decimals are rejected
/// so a typo is never silently rounded. Returns null when invalid.
int? parseRupees(String text) {
  final value = text.trim();
  if (!RegExp(r'^\d{1,9}(\.\d{1,2})?$').hasMatch(value)) return null;
  final parts = value.split('.');
  return int.parse(parts[0]) * 100 +
      (parts.length == 2 ? int.parse(parts[1].padRight(2, '0')) : 0);
}

String bookingStatusLabel(String status) => switch (status) {
      'confirmed' => 'Confirmed',
      'cancelled' => 'Cancelled',
      _ => 'Unknown status ($status)',
    };

String paymentStatusLabel(int paidMinor, int totalMinor) => paidMinor == 0
    ? 'Unpaid'
    : paidMinor >= totalMinor
        ? 'Fully paid'
        : 'Advance paid';

String refundStatusLabel(String? status) => switch (status) {
      'pending' => 'Refund pending',
      'partially_refunded' => 'Partially refunded',
      'refunded' => 'Refunded',
      'not_required' || null => 'No refund required (nothing was received)',
      _ => 'Unknown refund status ($status)',
    };

String methodLabel(Object? method) => switch (method) {
      'cash' => 'Cash',
      'bank' => 'Bank transfer',
      _ => '$method',
    };

/// Normalizes a Sri Lankan phone number by stripping spaces, dashes, and
/// parentheses, returning `null` if it is not `0XXXXXXXXX` or `+94XXXXXXXXX`.
String? normalizeSriLankanPhone(String raw) {
  final stripped = raw.replaceAll(RegExp(r'[\s()-]'), '');
  return RegExp(r'^(0[0-9]{9}|\+94[0-9]{9})$').hasMatch(stripped)
      ? stripped
      : null;
}

/// Formats a normalized Sri Lankan phone as `0XXXXXXXXX` for local display.
String formatLocalSriLankanPhone(String phone) {
  final trimmed = phone.trim();
  if (trimmed.startsWith('+94') && trimmed.length == 12) {
    return '0${trimmed.substring(3)}';
  }
  return trimmed;
}
