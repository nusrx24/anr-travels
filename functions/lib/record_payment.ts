import {getApp} from "firebase-admin/app";
import {FieldValue, getFirestore} from "firebase-admin/firestore";
import {onCall, HttpsError} from "firebase-functions/v2/https";
import {validatePayment, paymentTotals} from "./payment_validation";

export const recordPayment = onCall({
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
    input = validatePayment(request.data);
  } catch (e) {
    throw new HttpsError("invalid-argument",
      e instanceof Error ? e.message : "Invalid payment.");
  }
  const uid = request.auth.uid;
  const db = getFirestore();
  const tripRef = db.collection("trips").doc(input.tripId);
  const bookingRef = tripRef.collection("bookings").doc(input.bookingId);
  // One receipt per prior paid balance. Two tabs using the same balance cannot
  // both add payments. Valid here because payments are positive and immutable;
  // cancellation refunds use separate totals and NEVER decrease paidMinor.
  // Reopening cancelled bookings or reversing payments is not supported.
  const paymentId = "received_" + input.expectedPaidMinor;
  const paymentRef = bookingRef.collection("payments").doc(paymentId);
  const fingerprint = JSON.stringify({uid, ...input});
  return db.runTransaction(async (tx) => {
    const staff = await tx.get(db.collection("staff").doc(uid));
    if (!staff.exists || staff.get("active") !== true ||
        staff.get("role") !== "owner") {
      throw new HttpsError("permission-denied", "An active owner is required.");
    }
    const previous = await tx.get(paymentRef);
    if (previous.exists) {
      if (previous.get("fingerprint") !== fingerprint) {
        throw new HttpsError("already-exists",
          "A payment was already recorded from this balance. " +
          "Refresh and check history before recording another.");
      }
      return {paymentId, alreadyRecorded: true};
    }
    const trip = (await tx.get(tripRef)).data();
    const booking = (await tx.get(bookingRef)).data();
    if (!trip || trip.testOnly !== true || trip.status !== "open" ||
        !booking || booking.tripId !== input.tripId) {
      throw new HttpsError("failed-precondition",
        "Choose a confirmed booking on an open test trip.");
    }
    let totals;
    try {
      totals = paymentTotals(booking, input);
    } catch (e) {
      throw new HttpsError("failed-precondition",
        e instanceof Error ? e.message : "Review the booking balance.");
    }
    const now = FieldValue.serverTimestamp();
    tx.create(paymentRef, {
      amountMinor: input.amountMinor, method: input.method,
      reference: input.reference, currency: "LKR",
      previousPaidMinor: input.expectedPaidMinor,
      paidMinorAfter: totals.paidMinor, balanceMinorAfter: totals.balanceMinor,
      recordedBy: uid, recordedAt: now, testOnly: true, fingerprint,
    });
    tx.update(bookingRef, {
      paidMinor: totals.paidMinor, paymentStatus: totals.paymentStatus,
      paymentUpdatedAt: now,
    });
    tx.create(bookingRef.collection("events").doc(paymentId), {
      action: "payment_recorded", paymentId, actorUid: uid, at: now,
      amountMinor: input.amountMinor, method: input.method,
    });
    return {paymentId, alreadyRecorded: false};
  });
});
