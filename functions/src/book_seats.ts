import {getApp} from "firebase-admin/app";
import {FieldValue, getFirestore, Timestamp} from "firebase-admin/firestore";
import {onCall, HttpsError} from "firebase-functions/v2/https";
import {validateBooking} from "./booking_validation";

// getFirestore is called inside the handler, after index.ts initializes Admin.
export const bookSeats = onCall({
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
    input = validateBooking(request.data);
  } catch (e) {
    throw new HttpsError("invalid-argument",
      e instanceof Error ? e.message : "Invalid booking.");
  }
  const {tripId, requestId, passengerName, phone, seats} = input;
  const uid = request.auth.uid;
  const db = getFirestore();
  const tripRef = db.collection("trips").doc(tripId);
  const bookingRef = tripRef.collection("bookings").doc(requestId);
  const fingerprint = JSON.stringify({uid, passengerName, phone, seats});
  return db.runTransaction(async (tx) => {
    const staff = await tx.get(db.collection("staff").doc(uid));
    if (!staff.exists || staff.get("active") !== true ||
        staff.get("role") !== "owner") {
      throw new HttpsError("permission-denied", "An active owner is required.");
    }
    const existing = await tx.get(bookingRef);
    if (existing.exists) {
      if (existing.get("fingerprint") !== fingerprint) {
        throw new HttpsError("already-exists",
          "This request reference belongs to different booking details.");
      }
      if (existing.get("status") !== "confirmed") {
        throw new HttpsError("failed-precondition",
          "This booking was cancelled. Refresh before making a new booking.");
      }
      return {bookingId: requestId, totalMinor: existing.get("totalMinor"),
        alreadyBooked: true};
    }
    const trip = (await tx.get(tripRef)).data();
    if (!trip || trip.status !== "open" || trip.testOnly !== true ||
        !(trip.departureAt instanceof Timestamp) ||
        trip.departureAt.toMillis() <= Date.now()) {
      throw new HttpsError("failed-precondition",
        "Choose an open test trip with a future departure.");
    }
    const numbers = trip.seatNumbers;
    if (!Array.isArray(numbers) ||
        numbers.some((n: unknown) => !Number.isInteger(n)) ||
        new Set(numbers).size !== numbers.length ||
        numbers.length !== trip.seatCount ||
        seats.some((n) => !numbers.includes(n))) {
      throw new HttpsError("failed-precondition",
        "A selected seat is not in this trip's saved layout.");
    }
    if (!Number.isSafeInteger(trip.fareMinor) || trip.fareMinor <= 0 ||
        trip.fareMinor > 100000000) {
      throw new HttpsError("failed-precondition", "The trip fare is invalid.");
    }
    const seatRefs = seats.map((n) =>
      tripRef.collection("seat_reservations").doc(String(n)));
    const reserved = await tx.getAll(...seatRefs);
    if (reserved.some((s) => s.exists)) {
      throw new HttpsError("already-exists",
        "One or more selected seats are already booked. Reload the seat map.");
    }
    const totalMinor = trip.fareMinor * seats.length;
    const now = FieldValue.serverTimestamp();
    // Every seat is read above and created in the SAME transaction.
    // Concurrent bookings contend on the same deterministic seat documents.
    tx.create(bookingRef, {
      tripId, passengerName, phone, seats, totalMinor,
      fareMinor: trip.fareMinor, status: "confirmed",
      paymentStatus: "unpaid", paidMinor: 0,
      createdBy: uid, createdAt: now, testOnly: true, fingerprint,
    });
    seatRefs.forEach((ref, i) => tx.create(ref, {
      seatNumber: seats[i], bookingId: requestId,
      createdAt: now, testOnly: true,
    }));
    tx.create(bookingRef.collection("events").doc("created"), {
      action: "booking_created", actorUid: uid, at: now,
    });
    return {bookingId: requestId, totalMinor, alreadyBooked: false};
  });
});
