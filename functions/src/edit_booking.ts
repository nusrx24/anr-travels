import {FieldValue, getFirestore, Timestamp} from "firebase-admin/firestore";
import {onCall, HttpsError} from "firebase-functions/v2/https";
import {bookingSearchFields, shortRef} from "./booking_search";
import {
  validateChangeSeats,
  validateMarkBoarded,
  validateUpdateBookingDetails,
} from "./edit_booking_validation";
import {belongsHere, demoData} from "./environment";
import {eventBase} from "./events";
import {assertEnabledEnvironment, requirePermission, requireSignedIn}
  from "./guards";
import {maintenanceHold} from "./maintenance";
import {prepareMessage} from "./sms_queue";
import {bookingUpdatedText, seatsChangedText} from "./sms_text";

/**
 * Mark or unmark a confirmed booking as boarded on the trip passenger list.
 */
export const markBoarded = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  let input;
  try {
    input = validateMarkBoarded(request.data);
  } catch (e) {
    throw new HttpsError("invalid-argument",
      e instanceof Error ? e.message : "Invalid boarding request.");
  }
  const db = getFirestore();
  const tripRef = db.collection("trips").doc(input.tripId);
  const bookingRef = tripRef.collection("bookings").doc(input.bookingId);
  return db.runTransaction(async (tx) => {
    const staff = await requirePermission(tx, db, uid, "viewBookings");
    const trip = (await tx.get(tripRef)).data();
    const booking = (await tx.get(bookingRef)).data();
    if (!trip || !belongsHere(trip) || !booking || !belongsHere(booking) ||
        booking.tripId !== input.tripId) {
      throw new HttpsError("not-found", "Booking not found.");
    }
    if (booking.status !== "confirmed") {
      throw new HttpsError("failed-precondition",
        "Only confirmed bookings can be marked as boarded.");
    }
    const now = FieldValue.serverTimestamp();
    tx.update(bookingRef, {
      boarded: input.boarded,
      boardedAt: input.boarded ? now : null,
      boardedBy: input.boarded ? uid : null,
      boardedByName: input.boarded ? staff.name : null,
    });
    const eventRef = bookingRef.collection("events").doc();
    tx.create(eventRef, {
      ...eventBase({actorUid: uid, staff, tripId: input.tripId,
        bookingId: input.bookingId, passengerName: booking.passengerName}),
      action: input.boarded ? "passenger_boarded" : "boarding_unmarked",
    });
    return {bookingId: input.bookingId, boarded: input.boarded};
  });
});

/**
 * Update passenger details (name, phone, boarding/drop-off stand, estimated
 * boarding time, staff notes) on a confirmed booking, optionally queueing an
 * updated SMS to the passenger.
 */
export const updateBookingDetails = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  let input;
  try {
    input = validateUpdateBookingDetails(request.data);
  } catch (e) {
    throw new HttpsError("invalid-argument",
      e instanceof Error ? e.message : "Invalid booking details.");
  }
  const db = getFirestore();
  const tripRef = db.collection("trips").doc(input.tripId);
  const bookingRef = tripRef.collection("bookings").doc(input.bookingId);
  const eventId = `edit_${input.requestId}`;
  const eventRef = bookingRef.collection("events").doc(eventId);
  return db.runTransaction(async (tx) => {
    const staff = await requirePermission(tx, db, uid, "createBookings");
    const existingEvent = await tx.get(eventRef);
    if (existingEvent.exists) {
      return {bookingId: input.bookingId, alreadyUpdated: true};
    }
    const trip = (await tx.get(tripRef)).data();
    const booking = (await tx.get(bookingRef)).data();
    if (!trip || !belongsHere(trip) || !booking || !belongsHere(booking) ||
        booking.tripId !== input.tripId) {
      throw new HttpsError("not-found", "Booking not found.");
    }
    if (booking.status !== "confirmed") {
      throw new HttpsError("failed-precondition",
        "Cancelled bookings cannot be edited.");
    }
    const depTs = trip.departureAt instanceof Timestamp ?
      trip.departureAt : null;
    const sms = input.notifyCustomer ?
      await prepareMessage(tx, db, input.tripId, input.bookingId, eventId) :
      null;
    const now = FieldValue.serverTimestamp();
    const update: Record<string, unknown> = {
      passengerName: input.passengerName,
      phone: input.phone,
      boardingPoint: input.boardingPoint ?? null,
      boardingTimeAt: input.boardingTimeMs !== undefined ?
        Timestamp.fromMillis(input.boardingTimeMs) : null,
      dropOffPoint: input.dropOffPoint ?? null,
      notes: input.notes ?? null,
      updatedBy: uid,
      updatedAt: now,
    };
    if (depTs) {
      Object.assign(update, bookingSearchFields(input.bookingId,
        input.passengerName, input.phone, depTs, depTs.toMillis()));
    }
    tx.update(bookingRef, update);
    tx.create(eventRef, {
      ...eventBase({actorUid: uid, staff, tripId: input.tripId,
        bookingId: input.bookingId, passengerName: input.passengerName}),
      action: "booking_edited",
      boardingPoint: input.boardingPoint ?? null,
      dropOffPoint: input.dropOffPoint ?? null,
    });
    if (sms) {
      sms.queue({
        kind: "booking_updated",
        eventId,
        phone: input.phone,
        actorUid: uid,
        staff,
        departureMs: depTs ? depTs.toMillis() : null,
        text: bookingUpdatedText({
          company: sms.company,
          ref: shortRef(input.bookingId),
          routeName: String(trip.route?.name ?? ""),
          departureMs: depTs ? depTs.toMillis() : null,
          seats: Array.isArray(booking.seats) ? booking.seats : [],
          boardingPoint: input.boardingPoint ?? null,
          boardingTimeMs: input.boardingTimeMs ?? null,
          dropOffPoint: input.dropOffPoint ?? null,
          totalMinor: Number(booking.totalMinor ?? 0),
          paidMinor: Number(booking.paidMinor ?? 0),
          bookingsPhone: sms.phone,
          link: sms.link,
        }),
      });
    }
    return {bookingId: input.bookingId, alreadyUpdated: false};
  });
});

/**
 * Atomically swap seats on the same open trip (secures every replacement seat
 * before releasing the original seats in the same Firestore transaction).
 */
export const changeBookingSeats = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  let input;
  try {
    input = validateChangeSeats(request.data);
  } catch (e) {
    throw new HttpsError("invalid-argument",
      e instanceof Error ? e.message : "Invalid seat change request.");
  }
  const db = getFirestore();
  const tripRef = db.collection("trips").doc(input.tripId);
  const bookingRef = tripRef.collection("bookings").doc(input.bookingId);
  const eventId = `seats_${input.requestId}`;
  const eventRef = bookingRef.collection("events").doc(eventId);
  return db.runTransaction(async (tx) => {
    const staff = await requirePermission(tx, db, uid, "createBookings");
    const existingEvent = await tx.get(eventRef);
    if (existingEvent.exists) {
      return {
        bookingId: input.bookingId,
        seats: input.newSeats,
        alreadyChanged: true,
      };
    }
    const trip = (await tx.get(tripRef)).data();
    const booking = (await tx.get(bookingRef)).data();
    if (!trip || trip.status !== "open" || !belongsHere(trip) ||
        !(trip.departureAt instanceof Timestamp) ||
        trip.departureAt.toMillis() <= Date.now()) {
      throw new HttpsError("failed-precondition",
        "Seats can only be changed on an open trip before departure.");
    }
    const paused = await maintenanceHold(tx, db, trip);
    if (paused) throw new HttpsError("failed-precondition", paused);
    if (!booking || !belongsHere(booking) || booking.tripId !== input.tripId ||
        booking.status !== "confirmed") {
      throw new HttpsError("failed-precondition",
        "Choose a confirmed booking on this trip.");
    }
    const currentSeats: number[] = Array.isArray(booking.seats) ?
      [...booking.seats].sort((a, b) => a - b) : [];
    if (currentSeats.length !== input.expectedSeats.length ||
        currentSeats.some((n, i) => n !== input.expectedSeats[i])) {
      throw new HttpsError("failed-precondition",
        "This booking's seats changed elsewhere. Refresh and try again.");
    }
    const tripSeats = Array.isArray(trip.seatNumbers) ? trip.seatNumbers : [];
    if (input.newSeats.some((n) => !tripSeats.includes(n))) {
      throw new HttpsError("failed-precondition",
        "A chosen seat is not in this trip's saved layout.");
    }
    const currentSet = new Set(currentSeats);
    const newSet = new Set(input.newSeats);
    const toAcquire = input.newSeats.filter((n) => !currentSet.has(n));
    const toRelease = currentSeats.filter((n) => !newSet.has(n));

    const acquireRefs = toAcquire.map((n) =>
      tripRef.collection("seat_reservations").doc(String(n)));
    const releaseRefs = toRelease.map((n) =>
      tripRef.collection("seat_reservations").doc(String(n)));

    const [acquiredSnaps, releaseSnaps] = await Promise.all([
      acquireRefs.length ? tx.getAll(...acquireRefs) : Promise.resolve([]),
      releaseRefs.length ? tx.getAll(...releaseRefs) : Promise.resolve([]),
    ]);
    if (acquiredSnaps.some((s) => s.exists)) {
      throw new HttpsError("already-exists",
        "One or more replacement seats are already booked. Reload the map.");
    }
    if (releaseSnaps.some(
      (s) => !s.exists || s.get("bookingId") !== input.bookingId)) {
      throw new HttpsError("failed-precondition",
        "Original seat reservation no longer matches this booking.");
    }

    const sms = await prepareMessage(
      tx, db, input.tripId, input.bookingId, eventId);
    const now = FieldValue.serverTimestamp();
    acquireRefs.forEach((ref, i) => tx.create(ref, {
      seatNumber: toAcquire[i],
      bookingId: input.bookingId,
      gender: input.seatGenders[String(toAcquire[i])],
      createdAt: now,
      testOnly: demoData(),
    }));
    releaseRefs.forEach((ref) => tx.delete(ref));
    // Update gender on seats that were kept as well.
    for (const n of input.newSeats) {
      if (currentSet.has(n)) {
        tx.update(tripRef.collection("seat_reservations").doc(String(n)), {
          gender: input.seatGenders[String(n)],
        });
      }
    }
    tx.update(bookingRef, {
      seats: input.newSeats,
      seatGenders: input.seatGenders,
      updatedBy: uid,
      updatedAt: now,
    });
    tx.create(eventRef, {
      ...eventBase({actorUid: uid, staff, tripId: input.tripId,
        bookingId: input.bookingId, passengerName: booking.passengerName}),
      action: "seats_changed",
      oldSeats: currentSeats,
      newSeats: input.newSeats,
    });
    sms.queue({
      kind: "seats_changed",
      eventId,
      phone: booking.phone,
      actorUid: uid,
      staff,
      departureMs: trip.departureAt.toMillis(),
      text: seatsChangedText({
        company: sms.company,
        ref: shortRef(input.bookingId),
        routeName: String(trip.route?.name ?? ""),
        departureMs: trip.departureAt.toMillis(),
        oldSeats: currentSeats,
        seats: input.newSeats,
        boardingPoint: typeof booking.boardingPoint === "string" ?
          booking.boardingPoint : null,
        boardingTimeMs: booking.boardingTimeAt instanceof Timestamp ?
          booking.boardingTimeAt.toMillis() : null,
        dropOffPoint: typeof booking.dropOffPoint === "string" ?
          booking.dropOffPoint : null,
        bookingsPhone: sms.phone,
        link: sms.link,
      }),
    });
    return {
      bookingId: input.bookingId,
      seats: input.newSeats,
      alreadyChanged: false,
    };
  });
});

