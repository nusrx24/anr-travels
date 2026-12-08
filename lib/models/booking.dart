import 'package:cloud_firestore/cloud_firestore.dart';
import '../common/app_environment.dart';
import '../common/format.dart';

/// A passenger booking: `trips/{tripId}/bookings/{id}`.
///
/// Written only by Cloud Functions. Refund fields exist only after a
/// cancellation, so older records without them still parse.
class Booking {
  const Booking({
    required this.id,
    required this.tripId,
    required this.passengerName,
    required this.phone,
    required this.seats,
    required this.status,
    required this.totalMinor,
    required this.paidMinor,
    required this.paymentStatus,
    required this.refundDueMinor,
    required this.refundedMinor,
    this.refundStatus,
    this.cancellationReason,
    this.createdAt,
    this.cancelledAt,
    this.refundRecordedAt,
    this.testOnly,
  });

  final String id;
  final String tripId;
  final String passengerName;
  final String phone;
  final List<int> seats;
  final String status;
  final int totalMinor;

  /// Money originally received. Never reduced by a refund.
  final int paidMinor;
  final String paymentStatus;
  final int refundDueMinor;
  final int refundedMinor;
  final String? refundStatus;
  final String? cancellationReason;
  final Timestamp? createdAt;
  final Timestamp? cancelledAt;
  final Timestamp? refundRecordedAt;
  /// The saved environment mark (`true` demo, `false` staging/production,
  /// null when missing).
  final bool? testOnly;

  /// Whether this booking belongs to the environment of this app build.
  bool get inThisEnvironment => belongsHere(testOnly);

  bool get isConfirmed => status == 'confirmed';
  bool get isCancelled => status == 'cancelled';

  /// Still owed by the passenger. A cancelled booking owes nothing.
  int get balanceMinor => isConfirmed ? totalMinor - paidMinor : 0;

  /// Still to be returned to the passenger.
  int get refundOutstandingMinor => refundDueMinor - refundedMinor;

  /// Money is still owed back: nothing returned yet, or only part of it.
  bool get refundPending => isCancelled &&
      (refundStatus == 'pending' || refundStatus == 'partially_refunded') &&
      refundOutstandingMinor > 0;

  /// One line describing the refund state of a cancelled booking.
  String get refundSummary => switch (refundStatus) {
        'pending' => 'Refund pending: ${formatMoney(refundOutstandingMinor)} '
            'to return',
        'partially_refunded' => 'Partially refunded: '
            '${formatMoney(refundedMinor)} returned, '
            '${formatMoney(refundOutstandingMinor)} still to return',
        'refunded' => 'Refunded in full: ${formatMoney(refundedMinor)}',
        _ => 'No refund required (nothing was received)',
      };

  /// The last 6 characters of the document ID, uppercased, for reading
  /// out over the phone. The full ID remains the real reference.
  String get shortRef => shortRefOf(id);

  static String shortRefOf(String bookingId) => bookingId.length <= 6
      ? bookingId.toUpperCase()
      : bookingId.substring(bookingId.length - 6).toUpperCase();

  /// Throws [FormatException] when a required field is missing or invalid,
  /// so a damaged record is reported instead of shown with wrong money.
  factory Booking.fromSnapshot(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data();
    if (d == null) throw FormatException('Booking ${doc.id} not found.');
    return Booking.fromMap(doc.id, d);
  }

  factory Booking.fromMap(String id, Map<String, dynamic> d) {
    T req<T>(String key) {
      final value = d[key];
      if (value is! T) {
        throw FormatException('Booking $id has invalid "$key".');
      }
      return value;
    }

    int optInt(String key) {
      final value = d[key];
      if (value == null) return 0;
      if (value is! int) {
        throw FormatException('Booking $id has invalid "$key".');
      }
      return value;
    }

    final seats = req<List>('seats');
    if (seats.any((n) => n is! int)) {
      throw FormatException('Booking $id has invalid seats.');
    }
    return Booking(
      id: id,
      tripId: req<String>('tripId'),
      passengerName: req<String>('passengerName'),
      phone: req<String>('phone'),
      seats: List<int>.from(seats),
      status: req<String>('status'),
      totalMinor: req<int>('totalMinor'),
      paidMinor: req<int>('paidMinor'),
      paymentStatus: req<String>('paymentStatus'),
      refundDueMinor: optInt('refundDueMinor'),
      refundedMinor: optInt('refundedMinor'),
      refundStatus: d['refundStatus'] as String?,
      cancellationReason: d['cancellationReason'] as String?,
      createdAt: d['createdAt'] as Timestamp?,
      cancelledAt: d['cancelledAt'] as Timestamp?,
      refundRecordedAt: d['refundRecordedAt'] as Timestamp?,
      testOnly: d['testOnly'] is bool ? d['testOnly'] as bool : null,
    );
  }
}
