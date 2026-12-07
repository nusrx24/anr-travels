import {FieldValue, getFirestore} from "firebase-admin/firestore";
import {onCall, HttpsError} from "firebase-functions/v2/https";
import {validateRefund, refundAmount} from "./refund_validation";
import {assertLocalDemo, requireActiveOwner, requireSignedIn}
  from "./guards";

export const recordRefund = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
}, async (request) => {
  assertLocalDemo();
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
  // This version supports one FULL refund, never partial refund instalments.
  const refundRef = bookingRef.collection("refunds").doc("full_refund");
  const fingerprint = JSON.stringify({uid, ...input});
  return db.runTransaction(async (tx) => {
    await requireActiveOwner(tx, db, uid);
    const previous = await tx.get(refundRef);
    if (previous.exists) {
      if (previous.get("fingerprint") !== fingerprint) {
        throw new HttpsError("already-exists",
          "The refund has already been recorded. Check refund history.");
      }
      return {refundId: "full_refund", alreadyRecorded: true};
    }
    const booking = (await tx.get(bookingRef)).data();
    if (!booking || booking.tripId !== input.tripId) {
      throw new HttpsError("not-found", "Booking not found.");
    }
    let amountMinor;
    try {
      amountMinor = refundAmount(booking, input.expectedRefundMinor);
    } catch (e) {
      throw new HttpsError("failed-precondition",
        e instanceof Error ? e.message : "Review refund details.");
    }
    const now = FieldValue.serverTimestamp();
    tx.create(refundRef, {
      amountMinor, method: input.method, reference: input.reference,
      currency: "LKR", recordedBy: uid, recordedAt: now,
      testOnly: true, fingerprint,
    });
    tx.update(bookingRef, {
      refundedMinor: amountMinor, refundStatus: "refunded",
      refundRecordedAt: now, refundRecordedBy: uid,
    });
    tx.create(bookingRef.collection("events").doc("full_refund"), {
      action: "refund_recorded", amountMinor, method: input.method,
      actorUid: uid, at: now,
    });
    // Refund recording NEVER reads or writes seat reservations.
    return {refundId: "full_refund", alreadyRecorded: false};
  });
});
