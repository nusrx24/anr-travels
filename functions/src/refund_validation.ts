export const LEGACY_FULL_REFUND_ID = "full_refund";

export type RefundInput = {
  tripId: string;
  bookingId: string;
  /** Idempotency key; also the refund entry's document ID. */
  requestId: string;
  amountMinor: number;
  /** Total returned so far that staff reviewed before recording. */
  expectedRefundedMinor: number;
  kind: "part" | "full_balance";
  method: "cash" | "bank";
  reference: string;
  /** Exact duplicate-detection key stored on the refund entry. */
  fingerprintFields: Record<string, unknown>;
};

const ID = /^[A-Za-z0-9_-]{1,128}$/;
const MAX_MINOR = 10000000000;

/**
 * Validate an explicit record of money already returned to a passenger.
 *
 * Accepts the instalment payload, and the earlier single-full-refund payload
 * (no `requestId`) so an unconfirmed request saved by an older app version
 * can still be retried and matched to its `full_refund` entry.
 * @param {unknown} input Untrusted callable payload.
 * @return {RefundInput} Normalized refund data.
 */
export function validateRefund(input: unknown): RefundInput {
  if (!input || typeof input !== "object") throw new Error("Invalid refund.");
  const d = input as Record<string, unknown>;
  if (typeof d.tripId !== "string" || !ID.test(d.tripId) ||
      typeof d.bookingId !== "string" || !ID.test(d.bookingId)) {
    throw new Error("Invalid booking reference.");
  }
  if (d.confirmedReturned !== true) {
    throw new Error(
      "Confirm that you already returned this money to the passenger.");
  }
  if (d.method !== "cash" && d.method !== "bank") {
    throw new Error("Choose cash or bank.");
  }
  if (typeof d.reference !== "string" || d.reference.trim().length > 100 ||
      (d.method === "bank" && !d.reference.trim())) {
    throw new Error(
      "Bank refunds require a reference (up to 100 characters).");
  }
  const base = {
    tripId: d.tripId, bookingId: d.bookingId,
    method: d.method, reference: d.reference.trim(),
  } as const;

  if (d.requestId === undefined && d.expectedRefundMinor !== undefined) {
    // Earlier app version: one full refund, fixed entry ID.
    if (!Number.isSafeInteger(d.expectedRefundMinor) ||
        Number(d.expectedRefundMinor) <= 0 ||
        Number(d.expectedRefundMinor) > MAX_MINOR) {
      throw new Error("Enter a refund amount above zero.");
    }
    const amount = Number(d.expectedRefundMinor);
    return {
      ...base, requestId: LEGACY_FULL_REFUND_ID, amountMinor: amount,
      expectedRefundedMinor: 0, kind: "full_balance",
      // Same fields the earlier version fingerprinted, in the same order.
      fingerprintFields: {
        tripId: base.tripId, bookingId: base.bookingId,
        expectedRefundMinor: amount, method: base.method,
        reference: base.reference,
      },
    };
  }

  if (typeof d.requestId !== "string" || !ID.test(d.requestId) ||
      d.requestId === LEGACY_FULL_REFUND_ID) {
    throw new Error("Invalid refund request reference.");
  }
  if (!Number.isSafeInteger(d.amountMinor) || Number(d.amountMinor) <= 0 ||
      Number(d.amountMinor) > MAX_MINOR) {
    throw new Error(
      "Enter an amount above zero with at most two decimal places.");
  }
  if (!Number.isSafeInteger(d.expectedRefundedMinor) ||
      Number(d.expectedRefundedMinor) < 0 ||
      Number(d.expectedRefundedMinor) > MAX_MINOR) {
    throw new Error("Refresh and review the refund before recording.");
  }
  if (d.kind !== "part" && d.kind !== "full_balance") {
    throw new Error("Choose part or full balance.");
  }
  const kind: RefundInput["kind"] = d.kind;
  const result = {
    ...base, requestId: d.requestId, amountMinor: Number(d.amountMinor),
    expectedRefundedMinor: Number(d.expectedRefundedMinor), kind,
  };
  return {
    ...result,
    fingerprintFields: {
      tripId: result.tripId, bookingId: result.bookingId,
      requestId: result.requestId, amountMinor: result.amountMinor,
      expectedRefundedMinor: result.expectedRefundedMinor, kind: result.kind,
      method: result.method, reference: result.reference,
    },
  };
}

export type RefundTotals = {
  amountMinor: number;
  refundedMinorAfter: number;
  remainingMinorAfter: number;
  refundStatus: "partially_refunded" | "refunded";
};

/**
 * Apply one instalment to a cancelled booking's refund totals.
 * The entitlement (`refundDueMinor`) always equals the money originally
 * received and is never changed; only the cumulative total moves.
 * @param {Object} booking Saved booking.
 * @param {RefundInput} input Validated request.
 * @param {boolean} demo Demo environment (see environment.ts).
 * @return {RefundTotals} New totals.
 */
export function refundTotals(
  booking: Record<string, unknown>, input: RefundInput, demo = true,
): RefundTotals {
  // A cancelled booking owes back everything received; a confirmed booking
  // with cancelled seats owes back what was received beyond the remaining
  // seats (see SEAT_CANCELLATION_POLICY in cancellation_validation.ts).
  const cancelled = booking.status === "cancelled";
  const partly = booking.status === "confirmed" &&
    Array.isArray(booking.cancelledSeats) &&
    booking.cancelledSeats.length > 0;
  if ((!cancelled && !partly) || booking.testOnly !== demo) {
    throw new Error("Refunds apply only to cancelled bookings or " +
      "cancelled seats.");
  }
  const due = booking.refundDueMinor;
  const paid = booking.paidMinor;
  const refunded = booking.refundedMinor;
  if (booking.refundStatus === "not_required" || !due) {
    throw new Error(cancelled ? "No refund is due: nothing was received." :
      "No refund is due on this booking.");
  }
  if (booking.refundStatus === "refunded") {
    throw new Error("The full refund has already been recorded.");
  }
  if ((booking.refundStatus !== "pending" &&
       booking.refundStatus !== "partially_refunded") ||
      !Number.isSafeInteger(due) || Number(due) <= 0 ||
      Number(due) > MAX_MINOR || !Number.isSafeInteger(paid) ||
      (cancelled ? due !== paid : Number(due) > Number(paid)) ||
      !Number.isSafeInteger(refunded) || Number(refunded) < 0 ||
      Number(refunded) >= Number(due) ||
      (booking.refundStatus === "pending") !== (refunded === 0)) {
    throw new Error("The saved refund totals are invalid. Report this.");
  }
  if (refunded !== input.expectedRefundedMinor) {
    throw new Error("Another refund was recorded meanwhile. Refresh and " +
      "review the remaining balance; nothing was recorded.");
  }
  const remaining = Number(due) - Number(refunded);
  if (input.amountMinor > remaining) {
    throw new Error("The amount is more than the remaining refund due.");
  }
  if (input.kind === "full_balance" && input.amountMinor !== remaining) {
    throw new Error("The remaining balance changed. Refresh and review " +
      "it; nothing was recorded.");
  }
  const after = Number(refunded) + input.amountMinor;
  return {
    amountMinor: input.amountMinor,
    refundedMinorAfter: after,
    remainingMinorAfter: Number(due) - after,
    refundStatus: after === due ? "refunded" : "partially_refunded",
  };
}
