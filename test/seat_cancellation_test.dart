import 'package:anr_travels/common/seat_cancellation.dart';
import 'package:anr_travels/history/booking_history.dart';
import 'package:anr_travels/models/booking.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

const fare = 100000; // Rs. 1,000.00

Booking booking(Map<String, dynamic> patch) => Booking.fromMap('b1', {
      'tripId': 't1', 'passengerName': 'Fathima', 'phone': '+94771234567',
      'seats': [1, 2, 3, 4, 5], 'status': 'confirmed', 'fareMinor': fare,
      'totalMinor': 5 * fare, 'paidMinor': 0, 'paymentStatus': 'unpaid',
      'testOnly': true, ...patch,
    });

void main() {
  test('5 seats, cancel 2: the summary matches the server calculation', () {
    final unpaid = SeatCancellationPreview.of(booking({}), [4, 2]);
    expect(unpaid.cancel, [2, 4]);
    expect(unpaid.kept, [1, 3, 5]);
    expect(unpaid.totalAfterMinor, 3 * fare);
    expect(unpaid.balanceAfterMinor, 3 * fare);
    expect(unpaid.refundDueAfterMinor, 0);
    // Partly paid above the new total: only the excess is refundable.
    final part = SeatCancellationPreview.of(
        booking({'paidMinor': 4 * fare, 'paymentStatus': 'partial'}), [4, 5]);
    expect(part.balanceAfterMinor, 0);
    expect(part.refundDueAfterMinor, fare);
    // Fully paid.
    final full = SeatCancellationPreview.of(
        booking({'paidMinor': 5 * fare, 'paymentStatus': 'paid'}), [4, 5]);
    expect(full.refundDueAfterMinor, 2 * fare);
    expect(SeatCancellationPreview.of(booking({}), [1, 2, 3, 4, 5]).cancelsAll,
        isTrue);
  });

  test('Repeated cancellations count refunds already returned', () {
    final b = booking({'seats': [3, 4, 5], 'cancelledSeats': [1, 2],
      'totalMinor': 3 * fare, 'originalTotalMinor': 5 * fare,
      'paidMinor': 5 * fare, 'paymentStatus': 'paid',
      'refundDueMinor': 2 * fare, 'refundedMinor': 150000,
      'refundStatus': 'partially_refunded'});
    final p = SeatCancellationPreview.of(b, [3]);
    expect(p.refundDueAfterMinor, 3 * fare);
    expect(p.newlyRefundableMinor, fare);
    expect(p.refundOutstandingAfterMinor, 150000);
  });

  test('A partly cancelled booking: active seats, no negative balance, '
      'refund pending', () {
    final b = booking({'seats': [1, 2, 3], 'cancelledSeats': [4, 5],
      'totalMinor': 3 * fare, 'originalTotalMinor': 5 * fare,
      'paidMinor': 4 * fare, 'paymentStatus': 'paid',
      'refundDueMinor': fare, 'refundedMinor': 0, 'refundStatus': 'pending'});
    expect(b.isConfirmed, isTrue);
    expect(b.hasCancelledSeats, isTrue);
    expect(b.seats, [1, 2, 3]);
    expect(b.balanceMinor, 0);
    expect(b.refundPending, isTrue);
    expect(b.refundOutstandingMinor, fare);
    expect(b.fareMinor, fare);
    expect(b.originalTotalMinor, 5 * fare);
    // Older bookings: no cancelled seats.
    expect(booking({}).hasCancelledSeats, isFalse);
    expect(booking({}).refundPending, isFalse);
  });

  test('History shows who cancelled which seats, why, and the totals', () {
    final history = buildBookingHistory(
      booking: {'status': 'confirmed'},
      events: [
        (id: 'seats_cancelled_r1', data: {'action': 'seats_cancelled',
          'actorUid': 'u', 'actorName': 'Kamal', 'seats': [4, 5],
          'seatsKept': [1, 2, 3], 'reason': 'Two cannot travel',
          'totalMinorBefore': 5 * fare, 'totalMinorAfter': 3 * fare,
          'refundDueMinorAfter': fare, 'balanceMinorAfter': 0,
          'at': Timestamp.fromDate(DateTime.utc(2026, 12, 9, 8))}),
      ],
      payments: const [],
      refunds: const [],
    );
    expect(history.single.title, 'Kamal cancelled seats 04 and 05');
    expect(history.single.details, [
      'Reason: Two cannot travel',
      'Seats still booked: 01, 02 and 03',
      'Total Rs. 5,000.00 → Rs. 3,000.00',
      'Refund due on cancelled seats: Rs. 1,000.00',
    ]);
  });
}
