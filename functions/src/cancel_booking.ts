import {getApp} from "firebase-admin/app";
import {FieldValue, getFirestore, Timestamp} from "firebase-admin/firestore";
import {onCall, HttpsError} from "firebase-functions/v2/https";
import {cancellationSeats, checkReservationOwners, receivedAmount}
  from "./cancellation_validation";

export const cancelBooking = onCall({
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
  const data = request.data || {};
  const id = /^[A-Za-z0-9_-]{1,128}$/;
  if (typeof data.tripId !== "string" || !id.test(data.tripId) ||
      typeof data.bookingId !== "string" || !id.test(data.bookingId) ||
      typeof data.reason !== "string" || !data.reason.trim() ||
      data.reason.trim().length > 200 ||
      !Number.isSafeInteger(data.expectedPaidMinor) ||
      data.expectedPaidMinor < 0) {
    throw new HttpsError("invalid-argument",
      "Select a booking and enter a cancellation reason (1–200 characters).");
  }
  const uid = request.auth.uid;
  const db = getFirestore();
  const tripRef = db.collection("trips").doc(data.tripId);
  const bookingRef = tripRef.collection("bookings").doc(data.bookingId);
  return db.runTransaction(async (tx) => {
    const staff = await tx.get(db.collection("staff").doc(uid));
    if (!staff.exists || staff.get("active") !== true ||
        staff.get("role") !== "owner") {
      throw new HttpsError("permission-denied", "An active owner is required.");
    }
    const booking = (await tx.get(bookingRef)).data();
    if (!booking || booking.testOnly !== true ||
        booking.tripId !== data.tripId) {
      throw new HttpsError("not-found", "Test booking not found.");
    }
    // A retry never touches released seats, even if they have been rebooked.
    if (booking.status === "cancelled") {
      return {bookingId: data.bookingId, status: "cancelled",
        alreadyCancelled: true};
    }
    if (booking.paidMinor !== data.expectedPaidMinor) {
      throw new HttpsError("failed-precondition",
        "A payment changed. Refresh and review the refund amount before cancelling.");
    }
    const trip = (await tx.get(tripRef)).data();
    if (!trip || trip.testOnly !== true || trip.status !== "open" ||
        !(trip.departureAt instanceof Timestamp) ||
        trip.departureAt.toMillis() <= Date.now()) {
      throw new HttpsError("failed-precondition",
        "Cancellation is available before departure on open test trips.");
    }
    let seats: number[];
    try {
      seats = cancellationSeats(booking);
    } catch (e) {
      throw new HttpsError("failed-precondition",
        e instanceof Error ? e.message : "Invalid booking.");
    }
    const refs = seats.map((n) =>
      tripRef.collection("seat_reservations").doc(String(n)));
    const reservations = await tx.getAll(...refs);
    try {
      checkReservationOwners(data.bookingId,
        reservations.map((s) => s.exists ? s.get("bookingId") : null));
    } catch (e) {
      throw new HttpsError("failed-precondition",
        e instanceof Error ? e.message : "Invalid reservations.");
    }
    // Full amount received is owed back; no cancellation fee.
    // Never reduce paidMinor or modify existing payment receipts.
    const refundDueMinor = receivedAmount(booking);
    const now = FieldValue.serverTimestamp();
    refs.forEach((ref) => tx.delete(ref));
    tx.update(bookingRef, {
      status: "cancelled", cancelledAt: now, cancelledBy: uid,
      cancellationReason: data.reason.trim(),
      refundDueMinor, refundedMinor: 0,
      refundStatus: refundDueMinor > 0 ? "pending" : "not_required",
    });
    tx.create(bookingRef.collection("events").doc("cancelled"), {
      action: "booking_cancelled", actorUid: uid, at: now,
      reason: data.reason.trim(), seats, refundDueMinor,
    });
    return {bookingId: data.bookingId, status: "cancelled",
      alreadyCancelled: false, refundDueMinor};
  });
});
