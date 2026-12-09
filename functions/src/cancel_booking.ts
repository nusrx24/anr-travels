import {FieldValue, getFirestore, Timestamp} from "firebase-admin/firestore";
import {onCall, HttpsError} from "firebase-functions/v2/https";
import {cancellationSeats, checkReservationOwners, receivedAmount}
  from "./cancellation_validation";
import {assertEnabledEnvironment, requirePermission, requireSignedIn}
  from "./guards";
import {eventBase} from "./events";
import {shortRef} from "./booking_search";
import {prepareMessage} from "./sms_queue";
import {cancelledText} from "./sms_text";
import {belongsHere, demoData} from "./environment";

export const cancelBooking = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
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
  const db = getFirestore();
  const tripRef = db.collection("trips").doc(data.tripId);
  const bookingRef = tripRef.collection("bookings").doc(data.bookingId);
  return db.runTransaction(async (tx) => {
    const staff = await requirePermission(tx, db, uid, "cancelBookings");
    const booking = (await tx.get(bookingRef)).data();
    if (!booking || !belongsHere(booking) ||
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
        "A payment changed. Refresh and review the refund amount " +
        "before cancelling.");
    }
    const trip = (await tx.get(tripRef)).data();
    if (!trip || !belongsHere(trip) || trip.status !== "open" ||
        !(trip.departureAt instanceof Timestamp) ||
        trip.departureAt.toMillis() <= Date.now()) {
      throw new HttpsError("failed-precondition",
        "Cancellation is available before departure on open test trips.");
    }
    let seats: number[];
    try {
      seats = cancellationSeats(booking, demoData());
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
    // Never reduce paidMinor or modify existing payment receipts. Refunds
    // already returned (after some seats were cancelled earlier) stay
    // counted, so only the rest is still owed.
    const refundDueMinor = receivedAmount(booking);
    const refundedMinor = Number(booking.refundedMinor ?? 0);
    if (!Number.isSafeInteger(refundedMinor) || refundedMinor < 0 ||
        refundedMinor > refundDueMinor) {
      throw new HttpsError("failed-precondition",
        "The saved refund totals are invalid. Report this.");
    }
    const refundStatus = refundDueMinor === 0 ? "not_required" :
      refundedMinor >= refundDueMinor ? "refunded" :
        refundedMinor > 0 ? "partially_refunded" : "pending";
    const sms = await prepareMessage(tx, db, data.tripId, data.bookingId,
      "cancelled");
    const now = FieldValue.serverTimestamp();
    refs.forEach((ref) => tx.delete(ref));
    tx.update(bookingRef, {
      status: "cancelled", cancelledAt: now, cancelledBy: uid,
      cancellationReason: data.reason.trim(),
      refundDueMinor, refundedMinor, refundStatus,
    });
    tx.create(bookingRef.collection("events").doc("cancelled"), {
      ...eventBase({actorUid: uid, staff, tripId: data.tripId,
        bookingId: data.bookingId, passengerName: booking.passengerName}),
      action: "booking_cancelled", reason: data.reason.trim(), seats,
      totalMinor: booking.totalMinor, paidMinor: booking.paidMinor,
      refundDueMinor, refundedMinor, refundStatus,
    });
    sms.queue({kind: "booking_cancelled", eventId: "cancelled",
      phone: booking.phone, actorUid: uid, staff, departureMs: null,
      text: cancelledText({company: sms.company,
        ref: shortRef(data.bookingId),
        routeName: String(trip.route?.name ?? ""),
        departureMs: trip.departureAt.toMillis(), seats,
        paidMinor: Number(booking.paidMinor ?? 0),
        refundOwedMinor: refundDueMinor - refundedMinor, refundedMinor,
        bookingsPhone: sms.phone, link: sms.link})});
    return {bookingId: data.bookingId, status: "cancelled",
      alreadyCancelled: false, refundDueMinor};
  });
});
