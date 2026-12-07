export type RefundInput = {
  tripId: string;
  bookingId: string;
  expectedRefundMinor: number;
  method: "cash" | "bank";
  reference: string;
};

/**
 * Validate an explicit record of money already returned.
 * @param {unknown} input Untrusted callable payload.
 * @return {RefundInput} Normalized refund data.
 */
export function validateRefund(input: unknown): RefundInput {
  if (!input || typeof input !== "object") throw new Error("Invalid refund.");
  const d = input as Record<string, unknown>;
  const id = /^[A-Za-z0-9_-]{1,128}$/;
  if (typeof d.tripId !== "string" || !id.test(d.tripId) ||
      typeof d.bookingId !== "string" || !id.test(d.bookingId)) {
    throw new Error("Invalid booking reference.");
  }
  if (!Number.isSafeInteger(d.expectedRefundMinor) ||
      Number(d.expectedRefundMinor) <= 0 ||
      Number(d.expectedRefundMinor) > 10000000000 ||
      d.confirmedReturned !== true) {
    throw new Error(
      "Confirm that you returned the full refund to the passenger.");
  }
  if (d.method !== "cash" && d.method !== "bank") {
    throw new Error("Choose cash or bank.");
  }
  if (typeof d.reference !== "string" || d.reference.trim().length > 100 ||
      (d.method === "bank" && !d.reference.trim())) {
    throw new Error("Bank refunds require a reference (up to 100 characters).");
  }
  return {
    tripId: d.tripId, bookingId: d.bookingId,
    expectedRefundMinor: Number(d.expectedRefundMinor),
    method: d.method, reference: d.reference.trim(),
  };
}

/**
 * Return the exact refund liability without altering original receipts.
 * @param {Object} booking Cancelled booking.
 * @param {number} expected Amount reviewed by owner.
 * @return {number} Full amount to record as returned.
 */
export function refundAmount(
  booking: Record<string, unknown>, expected: number,
): number {
  const due = booking.refundDueMinor;
  const paid = booking.paidMinor;
  const total = booking.totalMinor;
  if (booking.status !== "cancelled" || booking.testOnly !== true ||
      booking.refundStatus !== "pending" || booking.refundedMinor !== 0 ||
      !Number.isSafeInteger(due) || Number(due) <= 0 ||
      Number(due) > 10000000000 || due !== paid ||
      !Number.isSafeInteger(total) || Number(total) < Number(paid) ||
      Number(total) > 10000000000 || due !== expected) {
    throw new Error(
      "The refund state changed or is invalid. Refresh and review.");
  }
  return Number(due);
}
