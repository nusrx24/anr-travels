/**
 * Validate received money without changing the original payment history.
 * @param {Object} booking Saved booking.
 * @return {number} Original amount received.
 */
export function receivedAmount(booking: Record<string, unknown>): number {
  const total = booking.totalMinor;
  const paid = booking.paidMinor;
  if (!Number.isSafeInteger(total) || Number(total) < 1 ||
      Number(total) > 10000000000 || !Number.isSafeInteger(paid) ||
      Number(paid) < 0 || Number(paid) > Number(total)) {
    throw new Error(
      "Saved payment totals are invalid. No seats were released.");
  }
  const status = paid === 0 ? "unpaid" : paid === total ? "paid" : "partial";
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
