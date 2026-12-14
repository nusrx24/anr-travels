import type {NotificationChannel} from "./sms_text";

export type PaymentInput = {
  tripId: string;
  bookingId: string;
  amountMinor: number;
  expectedPaidMinor: number;
  method: "cash" | "bank";
  reference: string;
  /** Staff used "Full balance": the amount must still be the exact balance. */
  fullBalance: boolean;
  /** Optional channel ("sms" default, "whatsapp", or "both"). */
  notificationChannel?: NotificationChannel;
};

/**
 * Validate an owner's record of money already received.
 * @param {unknown} input Callable payload.
 * @return {PaymentInput} Normalized payment.
 */
export function validatePayment(input: unknown): PaymentInput {
  if (!input || typeof input !== "object") throw new Error("Invalid payment.");
  const d = input as Record<string, unknown>;
  const id = /^[A-Za-z0-9_-]{1,128}$/;
  if (typeof d.tripId !== "string" || !id.test(d.tripId) ||
      typeof d.bookingId !== "string" || !id.test(d.bookingId)) {
    throw new Error("Invalid booking reference.");
  }
  if (!Number.isSafeInteger(d.amountMinor) ||
      Number(d.amountMinor) <= 0 || Number(d.amountMinor) > 10000000000 ||
      !Number.isSafeInteger(d.expectedPaidMinor) ||
      Number(d.expectedPaidMinor) < 0 ||
      Number(d.expectedPaidMinor) > 10000000000) {
    throw new Error("Enter a positive amount with at most two decimal places.");
  }
  if (d.method !== "cash" && d.method !== "bank") {
    throw new Error("Choose cash or bank.");
  }
  if (typeof d.reference !== "string" || d.reference.trim().length > 100 ||
      (d.method === "bank" && !d.reference.trim())) {
    throw new Error(
      "Bank payments require a reference (up to 100 characters).");
  }
  if (d.fullBalance !== undefined && typeof d.fullBalance !== "boolean") {
    throw new Error("Invalid payment.");
  }
  const rawCh = d.notificationChannel;
  if (rawCh !== undefined && rawCh !== null &&
      rawCh !== "sms" && rawCh !== "whatsapp" && rawCh !== "both") {
    throw new Error(
      "Choose a valid notification method (SMS, WhatsApp, or both).");
  }
  const ch = (rawCh ?? "sms") as NotificationChannel;
  return {
    tripId: d.tripId, bookingId: d.bookingId,
    amountMinor: Number(d.amountMinor),
    expectedPaidMinor: Number(d.expectedPaidMinor),
    method: d.method, reference: d.reference.trim(),
    fullBalance: d.fullBalance === true,
    ...(ch !== "sms" ? {notificationChannel: ch} : {}),
  };
}

/**
 * Calculate the next balance using integer minor currency units.
 * @param {Object} booking Saved booking.
 * @param {PaymentInput} input Validated payment.
 * @param {boolean} demo Demo environment (see environment.ts).
 * @return {Object} New payment totals.
 */
export function paymentTotals(
  booking: Record<string, unknown>, input: PaymentInput, demo = true,
) {
  if (booking.status !== "confirmed" || booking.testOnly !== demo) {
    throw new Error("Only confirmed bookings can receive payments.");
  }
  const total = booking.totalMinor;
  const paid = booking.paidMinor;
  // More than the total can only have been received before some seats
  // were cancelled (the excess is then a refund due, not a balance).
  const partly = Array.isArray(booking.cancelledSeats) &&
    booking.cancelledSeats.length > 0;
  if (!Number.isSafeInteger(total) || !Number.isSafeInteger(paid) ||
      Number(total) <= 0 || Number(total) > 10000000000 ||
      Number(paid) < 0 || (Number(paid) > Number(total) && !partly)) {
    throw new Error("The saved payment totals are invalid.");
  }
  if (paid !== input.expectedPaidMinor) {
    throw new Error("Payments changed. Refresh and review payment history.");
  }
  const balance = Number(total) - Number(paid);
  if (balance <= 0) {
    throw new Error("Nothing is owed on this booking. Refresh it.");
  }
  if (input.fullBalance && input.amountMinor !== balance) {
    // Seats were cancelled (or the total changed) since staff reviewed it.
    throw new Error("The balance changed. Refresh and review the new " +
      "balance; nothing was recorded.");
  }
  const nextPaid = Number(paid) + input.amountMinor;
  if (nextPaid > Number(total)) {
    throw new Error("The payment exceeds the remaining balance.");
  }
  return {
    paidMinor: nextPaid,
    balanceMinor: Number(total) - nextPaid,
    paymentStatus: nextPaid === total ? "paid" : "partial",
  };
}
