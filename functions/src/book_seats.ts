import {FieldValue, getFirestore, Timestamp} from "firebase-admin/firestore";
import {onCall, HttpsError} from "firebase-functions/v2/https";
import {validateBooking} from "./booking_validation";
import {bookingSearchFields, shortRef} from "./booking_search";
import {eventBase} from "./events";
import {maintenanceHold} from "./maintenance";
import {prepareMessage} from "./sms_queue";
import {confirmedText, tripSmsDetails} from "./sms_text";
import {belongsHere, demoData} from "./environment";
import {assertEnabledEnvironment, requirePermission, requireSignedIn}
  from "./guards";

// getFirestore is called inside the handler, after index.ts initializes Admin.
export const bookSeats = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  let input;
  try {
    input = validateBooking(request.data);
  } catch (e) {
    throw new HttpsError("invalid-argument",
      e instanceof Error ? e.message : "Invalid booking.");
  }
  const {tripId, requestId, passengerName, phone, seats, seatGenders,
    boardingPoint, boardingTimeMs, dropOffPoint, notes,
    notificationChannel} = input;
  const channel = notificationChannel ?? "sms";
  const db = getFirestore();
  const tripRef = db.collection("trips").doc(tripId);
  const bookingRef = tripRef.collection("bookings").doc(requestId);
  // Gender & stand details are part of the request (a retry must repeat them
  // exactly). Left out when omitted, so earlier requests still match.
  const specified = Object.values(seatGenders).some((g) => g !== "unspecified");
  const fingerprint = JSON.stringify({uid, passengerName, phone, seats,
    ...(specified ? {seatGenders} : {}),
    ...(boardingPoint ? {boardingPoint} : {}),
    ...(boardingTimeMs !== undefined ? {boardingTimeMs} : {}),
    ...(dropOffPoint ? {dropOffPoint} : {}),
    ...(notes ? {notes} : {}),
    ...(channel !== "sms" ? {notificationChannel: channel} : {})});
  return db.runTransaction(async (tx) => {
    const staff = await requirePermission(tx, db, uid, "createBookings");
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
        alreadyBooked: true,
        notificationChannel: existing.get("notificationChannel") ?? "sms"};
    }
    const trip = (await tx.get(tripRef)).data();
    if (!trip || trip.status !== "open" || !belongsHere(trip) ||
        !(trip.departureAt instanceof Timestamp) ||
        trip.departureAt.toMillis() <= Date.now()) {
      throw new HttpsError("failed-precondition",
        "Choose an open test trip with a future departure.");
    }
    const paused = await maintenanceHold(tx, db, trip);
    if (paused) throw new HttpsError("failed-precondition", paused);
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
    // One confirmation text message for the whole booking (all seats) when
    // Normal SMS or Both is chosen. WhatsApp-only skips queuing an SMS credit.
    const sms = channel === "whatsapp" ? null :
      await prepareMessage(tx, db, tripId, requestId, "confirmed");
    const now = FieldValue.serverTimestamp();
    // Every seat is read above and created in the SAME transaction.
    // Concurrent bookings contend on the same deterministic seat documents.
    tx.create(bookingRef, {
      tripId, passengerName, phone, seats, seatGenders, totalMinor,
      fareMinor: trip.fareMinor, status: "confirmed",
      paymentStatus: "unpaid", paidMinor: 0,
      ...(boardingPoint ? {boardingPoint} : {}),
      ...(boardingTimeMs !== undefined ?
        {boardingTimeAt: Timestamp.fromMillis(boardingTimeMs)} : {}),
      ...(dropOffPoint ? {dropOffPoint} : {}),
      ...(notes ? {notes} : {}),
      ...(channel !== "sms" ? {notificationChannel: channel} : {}),
      createdBy: uid, createdAt: now, testOnly: demoData(), fingerprint,
      ...bookingSearchFields(requestId, passengerName, phone,
        trip.departureAt, trip.departureAt.toMillis()),
    });
    seatRefs.forEach((ref, i) => tx.create(ref, {
      seatNumber: seats[i], bookingId: requestId,
      // The seat map shows a small M/F marker for staff (never customers).
      gender: seatGenders[String(seats[i])],
      createdAt: now, testOnly: demoData(),
    }));
    tx.create(bookingRef.collection("events").doc("created"), {
      ...eventBase({actorUid: uid, staff, tripId, bookingId: requestId,
        passengerName}),
      action: "booking_created", seats, totalMinor,
      fareMinor: trip.fareMinor,
      ...(boardingPoint ? {boardingPoint} : {}),
      ...(dropOffPoint ? {dropOffPoint} : {}),
      ...(channel !== "sms" ? {notificationChannel: channel} : {}),
    });
    if (sms) {
      sms.queue({kind: "booking_confirmed", eventId: "created", phone,
        actorUid: uid, staff, departureMs: trip.departureAt.toMillis(),
        text: confirmedText({
          ...tripSmsDetails(trip),
          company: sms.company, ref: shortRef(requestId),
          seats, boardingPoint, boardingTimeMs, dropOffPoint,
          totalMinor, paidMinor: 0, bookingsPhone: sms.phone, link: sms.link,
        })});
    }
    return {bookingId: requestId, totalMinor, alreadyBooked: false,
      notificationChannel: channel};
  });
});
