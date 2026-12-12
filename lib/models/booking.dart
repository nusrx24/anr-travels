import 'package:cloud_firestore/cloud_firestore.dart';
import '../common/app_environment.dart';
import '../common/format.dart';
import '../common/seat_gender.dart';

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
    this.seatGenders = const {},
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
    this.fareMinor,
    this.cancelledSeats = const [],
    this.originalTotalMinor,
    this.boardingPoint,
    this.boardingTimeAt,
    this.dropOffPoint,
    this.notes,
    this.boarded = false,
    this.boardedAt,
    this.boardedByName,
  });

  final String id;
  final String tripId;
  final String passengerName;
  final String phone;
  final List<int> seats;

  /// Seat → "male", "female" or "unspecified" (staff information only).
  final Map<int, String> seatGenders;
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

  /// The fare per seat saved when the booking was made (later trip fare
  /// changes never apply to it). Null only on records without it.
  final int? fareMinor;

  /// Seats cancelled earlier while the booking stayed confirmed (partial
  /// cancellation); [seats] lists only the seats still booked.
  final List<int> cancelledSeats;

  /// The total before any seat was cancelled (null when none was).
  final int? originalTotalMinor;

  /// Optional boarding stand / staging place.
  final String? boardingPoint;

  /// Optional estimated time the bus passes the boarding stand.
  final Timestamp? boardingTimeAt;

  /// Optional drop-off / alighting stand.
  final String? dropOffPoint;

  /// Optional staff-only notes (never shown to customers).
  final String? notes;

  /// Whether the passenger has been marked as boarded by staff/conductor.
  final bool boarded;
  final Timestamp? boardedAt;
  final String? boardedByName;

  /// One-line summary of boarding stand and estimated pass-through time.
  String? get boardingSummary {
    final stand = boardingPoint?.trim();
    final hasStand = stand != null && stand.isNotEmpty;
    final time = boardingTimeAt != null
        ? formatTimestamp(boardingTimeAt)
        : null;
    if (hasStand && time != null) return 'Boarding: $stand (Est. $time)';
    if (hasStand) return 'Boarding: $stand';
    if (time != null) return 'Est. boarding: $time';
    return null;
  }

  bool get hasCancelledSeats => cancelledSeats.isNotEmpty;

  /// Whether this booking belongs to the environment of this app build.
  bool get inThisEnvironment => belongsHere(testOnly);

  String genderOf(int seat) => seatGenders[seat] ?? 'unspecified';

  /// "Seat 09: Female · Seat 10: Not specified".
  String get seatGenderSummary => seats.map((n) =>
      'Seat ${n.toString().padLeft(2, '0')}: '
      '${seatGenderLabel(genderOf(n))}').join(' · ');

  bool get isConfirmed => status == 'confirmed';
  bool get isCancelled => status == 'cancelled';

  /// Still owed by the passenger. A cancelled booking owes nothing; after
  /// seats were cancelled, money received beyond the remaining total is a
  /// refund due, never a negative balance.
  int get balanceMinor => isConfirmed && totalMinor > paidMinor
      ? totalMinor - paidMinor : 0;

  /// Still to be returned to the passenger.
  int get refundOutstandingMinor => refundDueMinor - refundedMinor;

  /// Money is still owed back (a cancelled booking, or cancelled seats):
  /// nothing returned yet, or only part of it.
  bool get refundPending =>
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
    // Older bookings have no genders: every seat is "Not specified".
    final genders = d['seatGenders'] is Map ? d['seatGenders'] as Map
        : const {};
    return Booking(
      id: id,
      tripId: req<String>('tripId'),
      passengerName: req<String>('passengerName'),
      phone: req<String>('phone'),
      seats: List<int>.from(seats),
      seatGenders: {
        for (final n in seats.cast<int>()) n: seatGenderOf(genders['$n']),
      },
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
      fareMinor: d['fareMinor'] is int ? d['fareMinor'] as int : null,
      cancelledSeats: d['cancelledSeats'] is List
          ? (d['cancelledSeats'] as List).whereType<int>().toList()
          : const [],
      originalTotalMinor: d['originalTotalMinor'] is int
          ? d['originalTotalMinor'] as int : null,
      boardingPoint: d['boardingPoint'] is String &&
              (d['boardingPoint'] as String).trim().isNotEmpty
          ? (d['boardingPoint'] as String).trim()
          : null,
      boardingTimeAt: d['boardingTimeAt'] is Timestamp
          ? d['boardingTimeAt'] as Timestamp
          : null,
      dropOffPoint: d['dropOffPoint'] is String &&
              (d['dropOffPoint'] as String).trim().isNotEmpty
          ? (d['dropOffPoint'] as String).trim()
          : null,
      notes: d['notes'] is String && (d['notes'] as String).trim().isNotEmpty
          ? (d['notes'] as String).trim()
          : null,
      boarded: d['boarded'] == true,
      boardedAt: d['boardedAt'] is Timestamp ? d['boardedAt'] as Timestamp : null,
      boardedByName: d['boardedByName'] is String
          ? d['boardedByName'] as String
          : null,
    );
  }
}
