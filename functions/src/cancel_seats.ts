import {FieldValue, getFirestore, Timestamp} from "firebase-admin/firestore";
import {onCall, HttpsError} from "firebase-functions/v2/https";
import {SEAT_CANCELLATION_POLICY, checkReservationOwners,
  seatCancellationPlan, validateSeatCancellation}
  from "./cancellation_validation";
import {assertEnabledEnvironment, requirePermission, requireSignedIn}
  from "./guards";
import {eventBase} from "./events";
import {shortRef} from "./booking_search";
import {prepareMessage} from "./sms_queue";
import {seatsCancelledText} from "./sms_text";
import {belongsHere, demoData} from "./environment";

/**
 * Cancel SOME seats of a confirmed booking (partial cancellation). Only the
 * chosen seats are released; the booking, its reference, the other seats
 * (and their passenger details) and every payment/refund receipt stay as
 * they are. Cancelling the last seats is a full cancellation
 * (cancelBooking).
 *
 * Idempotent per requestId: a retry after a lost response returns the
 * recorded result and changes nothing. The request also names the seats
 * and the amount received that staff reviewed; if a payment, refund or
 * another cancellation changed them meanwhile, nothing is cancelled.
 */
export const cancelSeats = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  let input;
  try {
    input = validateSeatCancellation(request.data);
  } catch (e) {
    throw new HttpsError("invalid-argument",
      e instanceof Error ? e.message : "Choose seats to cancel.");
  }
  const db = getFirestore();
  const tripRef = db.collection("trips").doc(input.tripId);
  const bookingRef = tripRef.collection("bookings").doc(input.bookingId);
  const eventId = "seats_cancelled_" + input.requestId;
  const eventRef = bookingRef.collection("events").doc(eventId);
  const fingerprint = JSON.stringify({uid, seats: input.seats,
    expectedSeats: input.expectedSeats,
    expectedPaidMinor: input.expectedPaidMinor, reason: input.reason});
  return db.runTransaction(async (tx) => {
    const staff = await requirePermission(tx, db, uid, "cancelBookings");
    const previous = await tx.get(eventRef);
    if (previous.exists) {
      if (previous.get("fingerprint") !== fingerprint) {
        throw new HttpsError("already-exists",
          "This request was already used with different seats. Refresh " +
          "and check the booking history.");
      }
      return {bookingId: input.bookingId, alreadyCancelled: true,
        seats: previous.get("seats"), seatsKept: previous.get("seatsKept"),
        totalMinorAfter: previous.get("totalMinorAfter"),
        refundDueMinorAfter: previous.get("refundDueMinorAfter")};
    }
    const booking = (await tx.get(bookingRef)).data();
    if (!booking || !belongsHere(booking) ||
        booking.tripId !== input.tripId) {
      throw new HttpsError("not-found", "Test booking not found.");
    }
    const trip = (await tx.get(tripRef)).data();
    if (!trip || !belongsHere(trip) || trip.status !== "open" ||
        !(trip.departureAt instanceof Timestamp) ||
        trip.departureAt.toMillis() <= Date.now()) {
      throw new HttpsError("failed-precondition",
        "Cancellation is available before departure on open test trips.");
    }
    let plan;
    try {
      plan = seatCancellationPlan(booking, input, demoData());
    } catch (e) {
      throw new HttpsError("failed-precondition",
        e instanceof Error ? e.message : "Review the booking.");
    }
    const refs = input.seats.map((n) =>
      tripRef.collection("seat_reservations").doc(String(n)));
    const reservations = await tx.getAll(...refs);
    try {
      checkReservationOwners(input.bookingId,
        reservations.map((s) => s.exists ? s.get("bookingId") : null));
    } catch (e) {
      throw new HttpsError("failed-precondition",
        e instanceof Error ? e.message : "Invalid reservations.");
    }
    const m = plan.money;
    const sms = await prepareMessage(tx, db, input.tripId, input.bookingId,
      eventId);
    const now = FieldValue.serverTimestamp();
    const cancelledBefore = Array.isArray(booking.cancelledSeats) ?
      booking.cancelledSeats as number[] : [];
    refs.forEach((ref) => tx.delete(ref));
    tx.update(bookingRef, {
      seats: plan.kept,
      // Kept from the first partial cancellation; never rewritten after.
      originalSeats: booking.originalSeats ?? booking.seats,
      originalTotalMinor: booking.originalTotalMinor ?? booking.totalMinor,
      cancelledSeats: [...cancelledBefore, ...input.seats]
        .sort((a, b) => a - b),
      totalMinor: m.totalMinorAfter,
      paymentStatus: m.paymentStatusAfter,
      ...(m.refundStatusAfter === null ? {} : {
        refundDueMinor: m.refundDueMinorAfter,
        refundedMinor: Number(booking.refundedMinor ?? 0),
        refundStatus: m.refundStatusAfter,
      }),
      seatsCancelledAt: now, seatsCancelledBy: uid,
    });
    tx.create(eventRef, {
      ...eventBase({actorUid: uid, staff, tripId: input.tripId,
        bookingId: input.bookingId, passengerName: booking.passengerName}),
      action: "seats_cancelled", reason: input.reason,
      seats: input.seats, seatsKept: plan.kept,
      fareMinor: booking.fareMinor,
      totalMinorBefore: booking.totalMinor, totalMinorAfter: m.totalMinorAfter,
      paidMinor: booking.paidMinor,
      refundDueMinorBefore: Number(booking.refundDueMinor ?? 0),
      refundDueMinorAfter: m.refundDueMinorAfter,
      refundedMinor: Number(booking.refundedMinor ?? 0),
      balanceMinorAfter: m.balanceMinorAfter,
      refundPolicy: SEAT_CANCELLATION_POLICY, fingerprint,
    });
    sms.queue({kind: "seats_cancelled", eventId, phone: booking.phone,
      actorUid: uid, staff, departureMs: null,
      text: seatsCancelledText({company: sms.company,
        ref: shortRef(input.bookingId),
        routeName: String(trip.route?.name ?? ""),
        departureMs: trip.departureAt.toMillis(), seats: input.seats,
        seatsKept: plan.kept, totalMinor: m.totalMinorAfter,
        paidMinor: Number(booking.paidMinor),
        balanceMinor: m.balanceMinorAfter,
        refundOwedMinor: m.refundOutstandingMinorAfter,
        bookingsPhone: sms.phone, link: sms.link})});
    return {bookingId: input.bookingId, alreadyCancelled: false,
      seats: input.seats, seatsKept: plan.kept,
      totalMinorAfter: m.totalMinorAfter,
      refundDueMinorAfter: m.refundDueMinorAfter};
  });
});
