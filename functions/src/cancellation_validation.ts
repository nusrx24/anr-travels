/**
 * Validate received money without changing the original payment history.
 * @param {Object} booking Saved booking.
 * @return {number} Original amount received.
 */
export function receivedAmount(booking: Record<string, unknown>): number {
  const total = booking.totalMinor;
  const paid = booking.paidMinor;
  // After seats were cancelled, money received can exceed the (lower)
  // remaining total; the excess is the refund due on those seats.
  const partly = hasCancelledSeats(booking);
  if (!Number.isSafeInteger(total) || Number(total) < 1 ||
      Number(total) > 10000000000 || !Number.isSafeInteger(paid) ||
      Number(paid) < 0 || (Number(paid) > Number(total) && !partly)) {
    throw new Error(
      "Saved payment totals are invalid. No seats were released.");
  }
  const status = paymentStatusOf(Number(paid), Number(total));
  if (booking.paymentStatus !== status) {
    throw new Error("Saved payment status does not match the amount received.");
  }
  return Number(paid);
}

/**
 * Check a confirmed booking before releasing ALL of its seats.
 * @param {Object} booking Saved booking.
 * @param {boolean} demo Demo environment (see environment.ts).
 * @return {number[]} Seat labels.
 */
export function cancellationSeats(
  booking: Record<string, unknown>,
  demo = true,
): number[] {
  if (booking.status !== "confirmed" || booking.testOnly !== demo) {
    throw new Error("Only confirmed bookings can be cancelled.");
  }
  receivedAmount(booking);
  const seats = booking.seats;
  if (!Array.isArray(seats) || seats.length < 1 || seats.length > 100 ||
      seats.some((n) => !Number.isInteger(n) || n < 1 || n > 999) ||
      new Set(seats).size !== seats.length) {
    throw new Error("Booking seat data is invalid. No seats were released.");
  }
  return [...seats];
}

/**
 * Refuse to release missing or reassigned reservations.
 * @param {string} bookingId Original booking.
 * @param {unknown[]} owners Reservation booking IDs.
 * @return {void} Throws on inconsistent data.
 */
export function checkReservationOwners(
  bookingId: string, owners: unknown[],
): void {
  if (!owners.length || owners.some((owner) => owner !== bookingId)) {
    throw new Error("Seat ownership does not match. No seats were released.");
  }
}

/**
 * "unpaid", "partial" or "paid" (paid also when more than the remaining
 * total was received before seats were cancelled).
 * @param {number} paid Money received.
 * @param {number} total Current booking total.
 * @return {string} Payment status.
 */
export function paymentStatusOf(paid: number, total: number): string {
  return paid === 0 ? "unpaid" : paid >= total ? "paid" : "partial";
}

/**
 * Whether some seats of this booking were cancelled earlier.
 * @param {Object} booking Saved booking.
 * @return {boolean} Partly cancelled.
 */
export function hasCancelledSeats(booking: Record<string, unknown>): boolean {
  return Array.isArray(booking.cancelledSeats) &&
    booking.cancelledSeats.length > 0;
}

/**
 * The refund policy used when SOME seats are cancelled.
 *
 * CONFIRMED BY ANR'S OWNER (2026-12-09): money already received stays
 * against the remaining seats; only the excess becomes refundable, less
 * refunds already returned. (Cancelling the whole booking refunds all money
 * received, less refunds already returned: cancel_booking.ts.) Payment and
 * refund receipts and earlier history are never changed. Every partial
 * cancellation records this policy name; records made while the rule was
 * still proposed say "proposed-retain-against-remaining-v1" (same rule).
 */
export const SEAT_CANCELLATION_POLICY = "retain-against-remaining-v1";

export type SeatCancellationMoney = {
  /** Remaining booking value: the booking's own fare × seats kept. */
  totalMinorAfter: number;
  /** Still owed by the passenger after this change. */
  balanceMinorAfter: number;
  /** Total refund due on this booking after this change (cumulative). */
  refundDueMinorAfter: number;
  /** Refund that becomes due because of THIS change. */
  newlyRefundableMinor: number;
  /** Refund still to return (due − already returned). */
  refundOutstandingMinorAfter: number;
  refundStatusAfter: "pending" | "partially_refunded" | "refunded" | null;
  paymentStatusAfter: string;
};

/**
 * Money after cancelling some seats (see SEAT_CANCELLATION_POLICY).
 * Integer minor units only. Refunds already returned stay counted, and
 * repeated partial cancellations never reduce what is already due.
 * @param {Object} m Current figures.
 * @return {SeatCancellationMoney} Figures after the change.
 */
export function seatCancellationMoney(m: {
  fareMinor: number; seatsKept: number; paidMinor: number;
  refundDueMinor: number; refundedMinor: number;
}): SeatCancellationMoney {
  const total = m.fareMinor * m.seatsKept;
  // Received money covers the remaining seats first.
  const due = Math.max(m.refundDueMinor, m.paidMinor - total, 0);
  const outstanding = due - m.refundedMinor;
  return {
    totalMinorAfter: total,
    balanceMinorAfter: Math.max(0, total - m.paidMinor),
    refundDueMinorAfter: due,
    newlyRefundableMinor: due - m.refundDueMinor,
    refundOutstandingMinorAfter: outstanding,
    refundStatusAfter: due === 0 ? null : outstanding === 0 ? "refunded" :
      m.refundedMinor > 0 ? "partially_refunded" : "pending",
    paymentStatusAfter: paymentStatusOf(m.paidMinor, total),
  };
}

export type SeatCancellationInput = {
  tripId: string; bookingId: string; requestId: string;
  seats: number[]; expectedSeats: number[]; expectedPaidMinor: number;
  reason: string;
};

/**
 * Validate a request to cancel SOME seats of a booking.
 * @param {unknown} input Callable payload.
 * @return {SeatCancellationInput} Normalized request.
 */
export function validateSeatCancellation(
  input: unknown,
): SeatCancellationInput {
  if (!input || typeof input !== "object") {
    throw new Error("Choose seats to cancel.");
  }
  const d = input as Record<string, unknown>;
  const id = /^[A-Za-z0-9_-]{1,128}$/;
  if (typeof d.tripId !== "string" || !id.test(d.tripId) ||
      typeof d.bookingId !== "string" || !id.test(d.bookingId) ||
      typeof d.requestId !== "string" || !id.test(d.requestId)) {
    throw new Error("Invalid booking or request reference.");
  }
  const seatList = (v: unknown) => Array.isArray(v) && v.length >= 1 &&
    v.length <= 100 && v.every((n) => Number.isInteger(n) && n >= 1 &&
      n <= 999) && new Set(v).size === v.length ?
    [...(v as number[])].sort((a, b) => a - b) : null;
  const seats = seatList(d.seats);
  const expected = seatList(d.expectedSeats);
  if (!seats || !expected) throw new Error("Choose valid seats to cancel.");
  if (typeof d.reason !== "string" || !d.reason.trim() ||
      d.reason.trim().length > 200) {
    throw new Error("Enter a cancellation reason (1–200 characters).");
  }
  if (!Number.isSafeInteger(d.expectedPaidMinor) ||
      Number(d.expectedPaidMinor) < 0) {
    throw new Error("Refresh the booking before cancelling seats.");
  }
  return {tripId: d.tripId, bookingId: d.bookingId, requestId: d.requestId,
    seats, expectedSeats: expected,
    expectedPaidMinor: Number(d.expectedPaidMinor), reason: d.reason.trim()};
}

/**
 * Check a confirmed booking and work out the change. Throws with a
 * message for staff when the booking changed or the request is invalid.
 * @param {Object} booking Saved booking.
 * @param {SeatCancellationInput} input Validated request.
 * @param {boolean} demo Demo environment (see environment.ts).
 * @return {Object} Seats kept and money after the change.
 */
export function seatCancellationPlan(booking: Record<string, unknown>,
  input: SeatCancellationInput, demo = true) {
  const active = cancellationSeats(booking, demo).sort((a, b) => a - b);
  if (active.join(",") !== input.expectedSeats.join(",") ||
      booking.paidMinor !== input.expectedPaidMinor) {
    throw new Error("This booking changed (seats or payments). Refresh and " +
      "review it; nothing was cancelled.");
  }
  if (input.seats.some((n) => !active.includes(n))) {
    throw new Error("A chosen seat is not active on this booking.");
  }
  if (input.seats.length >= active.length) {
    throw new Error("Cancelling every remaining seat cancels the whole " +
      "booking: use Cancel booking.");
  }
  const fare = booking.fareMinor;
  const due = booking.refundDueMinor ?? 0;
  const refunded = booking.refundedMinor ?? 0;
  // The fare saved when the booking was made (never today's trip fare).
  if (!Number.isSafeInteger(fare) || Number(fare) <= 0 ||
      booking.totalMinor !== Number(fare) * active.length ||
      !Number.isSafeInteger(due) || !Number.isSafeInteger(refunded) ||
      Number(due) < 0 || Number(refunded) < 0 ||
      Number(refunded) > Number(due)) {
    throw new Error("The booking's fare or refund figures are " +
      "inconsistent. Report this; nothing was cancelled.");
  }
  const kept = active.filter((n) => !input.seats.includes(n));
  return {kept, money: seatCancellationMoney({fareMinor: Number(fare),
    seatsKept: kept.length, paidMinor: Number(booking.paidMinor),
    refundDueMinor: Number(due), refundedMinor: Number(refunded)})};
}
