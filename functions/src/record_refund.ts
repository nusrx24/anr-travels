import {FieldValue, getFirestore} from "firebase-admin/firestore";
import {onCall, HttpsError} from "firebase-functions/v2/https";
import {validateRefund, refundTotals} from "./refund_validation";
import {assertEnabledEnvironment, requirePermission, requireSignedIn}
  from "./guards";
import {eventBase} from "./events";
import {shortRef} from "./booking_search";
import {prepareMessage} from "./sms_queue";
import {refundText} from "./sms_text";
import {demoData} from "./environment";

/**
 * Records money already returned to a passenger for a cancelled booking.
 * Each call records ONE instalment as an immutable entry
 * `refunds/{requestId}`; the request ID makes retries safe. Recordkeeping
 * only: no money is transferred, and seat reservations are never touched.
 */
export const recordRefund = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  let input;
  try {
    input = validateRefund(request.data);
  } catch (e) {
    throw new HttpsError("invalid-argument",
      e instanceof Error ? e.message : "Invalid refund.");
  }
  const db = getFirestore();
  const bookingRef = db.collection("trips").doc(input.tripId)
    .collection("bookings").doc(input.bookingId);
  const refundRef = bookingRef.collection("refunds").doc(input.requestId);
  const fingerprint = JSON.stringify({uid, ...input.fingerprintFields});
  return db.runTransaction(async (tx) => {
    // Permission is re-checked on every attempt, including retries.
    const staff = await requirePermission(tx, db, uid, "recordRefunds");
    const previous = await tx.get(refundRef);
    if (previous.exists) {
      if (previous.get("fingerprint") !== fingerprint) {
        throw new HttpsError("already-exists",
          "This refund request was already used with different details. " +
          "Check the refund history before recording again.");
      }
      return {refundId: input.requestId, alreadyRecorded: true,
        amountMinor: previous.get("amountMinor")};
    }
    const booking = (await tx.get(bookingRef)).data();
    if (!booking || booking.tripId !== input.tripId) {
      throw new HttpsError("not-found", "Booking not found.");
    }
    let totals;
    try {
      totals = refundTotals(booking, input, demoData());
    } catch (e) {
      throw new HttpsError("failed-precondition",
        e instanceof Error ? e.message : "Review refund details.");
    }
    const sms = await prepareMessage(tx, db, input.tripId, input.bookingId,
      "refund_" + input.requestId);
    const now = FieldValue.serverTimestamp();
    tx.create(refundRef, {
      amountMinor: totals.amountMinor, method: input.method,
      reference: input.reference, currency: "LKR", kind: input.kind,
      previousRefundedMinor: input.expectedRefundedMinor,
      refundedMinorAfter: totals.refundedMinorAfter,
      remainingMinorAfter: totals.remainingMinorAfter,
      recordedBy: uid,
      recordedByName: typeof staff.name === "string" ? staff.name : null,
      recordedAt: now, testOnly: demoData(), fingerprint,
    });
    // refundDueMinor (entitlement) and paidMinor (money received) are
    // deliberately NOT written.
    tx.update(bookingRef, {
      refundedMinor: totals.refundedMinorAfter,
      refundStatus: totals.refundStatus,
      refundRecordedAt: now, refundRecordedBy: uid,
    });
    tx.create(bookingRef.collection("events").doc("refund_" + input.requestId),
      {
        ...eventBase({actorUid: uid, staff, tripId: input.tripId,
          bookingId: input.bookingId, passengerName: booking.passengerName}),
        action: "refund_recorded", refundId: input.requestId,
        amountMinor: totals.amountMinor, method: input.method,
        reference: input.reference, kind: input.kind,
        refundDueMinor: booking.refundDueMinor,
        refundedMinorBefore: input.expectedRefundedMinor,
        refundedMinorAfter: totals.refundedMinorAfter,
        remainingMinorAfter: totals.remainingMinorAfter,
        refundStatus: totals.refundStatus,
      });
    sms.queue({kind: "refund_recorded", eventId: "refund_" + input.requestId,
      phone: booking.phone, actorUid: uid, staff, departureMs: null,
      text: refundText({company: sms.company,
        ref: shortRef(input.bookingId), amountMinor: totals.amountMinor,
        method: input.method, recordedAtMs: Date.now(),
        totalReturnedMinor: totals.refundedMinorAfter,
        remainingMinor: totals.remainingMinorAfter,
        bookingsPhone: sms.phone, link: sms.link})});
    return {refundId: input.requestId, alreadyRecorded: false,
      amountMinor: totals.amountMinor,
      refundedMinor: totals.refundedMinorAfter,
      remainingMinor: totals.remainingMinorAfter,
      refundStatus: totals.refundStatus};
  });
});
