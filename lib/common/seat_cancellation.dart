import 'dart:math' as math;
import '../models/booking.dart';

/// What cancelling some seats of [booking] would do: the same calculation
/// as the server (functions/src/cancellation_validation.ts,
/// seatCancellationMoney), shown to staff before they confirm.
///
/// Refund policy CONFIRMED by ANR's owner (2026-12-09): money received
/// stays against the seats kept; only the excess becomes refundable, less
/// refunds already returned.
class SeatCancellationPreview {
  SeatCancellationPreview._({required this.cancel, required this.kept,
      required this.fareMinor, required this.totalBeforeMinor,
      required this.totalAfterMinor, required this.paidMinor,
      required this.refundDueBeforeMinor, required this.refundDueAfterMinor,
      required this.refundedMinor});

  factory SeatCancellationPreview.of(Booking b, Iterable<int> seats) {
    final cancel = seats.toSet().toList()..sort();
    final kept = (b.seats.where((n) => !cancel.contains(n)).toList()..sort());
    // The fare saved with the booking (never a later trip fare).
    final fare = b.fareMinor ??
        (b.seats.isEmpty ? 0 : b.totalMinor ~/ b.seats.length);
    final total = fare * kept.length;
    return SeatCancellationPreview._(
      cancel: cancel, kept: kept, fareMinor: fare,
      totalBeforeMinor: b.totalMinor, totalAfterMinor: total,
      paidMinor: b.paidMinor, refundDueBeforeMinor: b.refundDueMinor,
      refundDueAfterMinor: math.max(b.refundDueMinor,
          math.max(0, b.paidMinor - total)),
      refundedMinor: b.refundedMinor,
    );
  }

  final List<int> cancel;
  final List<int> kept;
  final int fareMinor;
  final int totalBeforeMinor;
  final int totalAfterMinor;
  final int paidMinor;
  final int refundDueBeforeMinor;
  final int refundDueAfterMinor;
  final int refundedMinor;

  /// Every remaining seat chosen: the usual full cancellation applies.
  bool get cancelsAll => kept.isEmpty;

  int get balanceAfterMinor => math.max(0, totalAfterMinor - paidMinor);

  /// Refund that becomes due because of this change.
  int get newlyRefundableMinor => refundDueAfterMinor - refundDueBeforeMinor;

  /// Refund still to return after this change.
  int get refundOutstandingAfterMinor => refundDueAfterMinor - refundedMinor;
}
