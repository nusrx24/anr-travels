import {getApp} from "firebase-admin/app";
import {FieldValue, getFirestore} from "firebase-admin/firestore";
import {onCall, HttpsError} from "firebase-functions/v2/https";
import {validateRefund, refundAmount} from "./refund_validation";

export const recordRefund = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
}, async (request) => {
  const projectId = getApp().options.projectId || process.env.GCLOUD_PROJECT;
  if (process.env.FUNCTIONS_EMULATOR !== "true" ||
      projectId !== "demo-anr-travels" ||
      !process.env.FIRESTORE_EMULATOR_HOST ||
      !process.env.FIREBASE_AUTH_EMULATOR_HOST) {
    throw new HttpsError("failed-precondition", "Local demo testing only.");
  }
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "Please sign in again.");
  }
  let input;
  try {
    input = validateRefund(request.data);
  } catch (e) {
    throw new HttpsError("invalid-argument",
      e instanceof Error ? e.message : "Invalid refund.");
  }
  const uid = request.auth.uid;
  const db = getFirestore();
  const bookingRef = db.collection("trips").doc(input.tripId)
    .collection("bookings").doc(input.bookingId);
  // This version supports one FULL refund, never partial refund instalments.
  const refundRef = bookingRef.collection("refunds").doc("full_refund");
  const fingerprint = JSON.stringify({uid, ...input});
  return db.runTransaction(async (tx) => {
    const staff = await tx.get(db.collection("staff").doc(uid));
    if (!staff.exists || staff.get("active") !== true ||
        staff.get("role") !== "owner") {
      throw new HttpsError("permission-denied", "An active owner is required.");
    }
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
