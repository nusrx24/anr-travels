import {FieldValue, getFirestore, Timestamp} from "firebase-admin/firestore";
import {shortRef} from "./booking_search";
import {prepareMessage} from "./sms_queue";
import {paymentText} from "./sms_text";
import {onCall, HttpsError} from "firebase-functions/v2/https";
import {validatePayment, paymentTotals} from "./payment_validation";
import {assertEnabledEnvironment, requirePermission, requireSignedIn}
  from "./guards";
import {eventBase} from "./events";
import {belongsHere, demoData} from "./environment";

export const recordPayment = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  let input;
  try {
    input = validatePayment(request.data);
  } catch (e) {
    throw new HttpsError("invalid-argument",
      e instanceof Error ? e.message : "Invalid payment.");
  }
  const db = getFirestore();
  const tripRef = db.collection("trips").doc(input.tripId);
  const bookingRef = tripRef.collection("bookings").doc(input.bookingId);
  // One receipt per prior paid balance. Two tabs using the same balance cannot
  // both add payments. Valid here because payments are positive and immutable;
  // cancellation refunds use separate totals and NEVER decrease paidMinor.
  // Reopening cancelled bookings or reversing payments is not supported.
  // CONFIRMED POLICY (ANR, 2026-12-08): authorised staff may record
  // outstanding payments after departure, including after arrival, for
  // CONFIRMED bookings (balances collected at boarding or later). There is
  // deliberately no time limit. Permission, duplicate and overpayment checks
  // and the audit event still apply; cancelled bookings are rejected by
  // paymentTotals().
  const paymentId = "received_" + input.expectedPaidMinor;
  const paymentRef = bookingRef.collection("payments").doc(paymentId);
  // "Full balance" is part of the request only when used, so payments
  // saved before it existed still match their retries.
  const {fullBalance, ...details} = input;
  const fingerprint = JSON.stringify({uid, ...details,
    ...(fullBalance ? {fullBalance} : {})});
  return db.runTransaction(async (tx) => {
    const staff = await requirePermission(tx, db, uid, "recordPayments");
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
    if (!trip || !belongsHere(trip) || trip.status !== "open" ||
        !booking || booking.tripId !== input.tripId) {
      throw new HttpsError("failed-precondition",
        "Choose a confirmed booking on an open trip.");
    }
    let totals;
    try {
      totals = paymentTotals(booking, input, demoData());
    } catch (e) {
      throw new HttpsError("failed-precondition",
        e instanceof Error ? e.message : "Review the booking balance.");
    }
    // Optional "Earlier payments" block in the SMS (off by default).
    const earlier = process.env.SMS_SHOW_EARLIER_PAYMENTS === "true" ?
      (await tx.get(bookingRef.collection("payments"))).docs
        .map((p) => ({atMs: p.get("recordedAt") instanceof Timestamp ?
          p.get("recordedAt").toMillis() : 0,
        amountMinor: Number(p.get("amountMinor") ?? 0),
        method: String(p.get("method") ?? "")}))
        .sort((a, b) => b.atMs - a.atMs).slice(0, 3) : [];
    // One "payment received" SMS per payment receipt (receipt ID = key).
    const sms = await prepareMessage(tx, db, input.tripId, input.bookingId,
      "payment_" + paymentId);
    const now = FieldValue.serverTimestamp();
    tx.create(paymentRef, {
      amountMinor: input.amountMinor, method: input.method,
      reference: input.reference, currency: "LKR",
      previousPaidMinor: input.expectedPaidMinor,
      paidMinorAfter: totals.paidMinor, balanceMinorAfter: totals.balanceMinor,
      recordedBy: uid, recordedAt: now, testOnly: demoData(), fingerprint,
    });
    tx.update(bookingRef, {
      paidMinor: totals.paidMinor, paymentStatus: totals.paymentStatus,
      paymentUpdatedAt: now,
    });
    tx.create(bookingRef.collection("events").doc(paymentId), {
      ...eventBase({actorUid: uid, staff, tripId: input.tripId,
        bookingId: input.bookingId, passengerName: booking.passengerName}),
      action: "payment_recorded", paymentId,
      amountMinor: input.amountMinor, method: input.method,
      reference: input.reference, totalMinor: booking.totalMinor,
      paidMinorBefore: input.expectedPaidMinor,
      paidMinorAfter: totals.paidMinor, balanceMinorAfter: totals.balanceMinor,
      paymentStatusAfter: totals.paymentStatus,
    });
    // Figures as at THIS payment; later changes never rewrite them.
    sms.queue({kind: "payment_received", eventId: paymentId, paymentId,
      phone: booking.phone, actorUid: uid, staff, departureMs: null,
      text: paymentText({company: sms.company,
        ref: shortRef(input.bookingId),
        routeName: String(trip.route?.name ?? ""),
        departureMs: trip.departureAt instanceof Timestamp ?
          trip.departureAt.toMillis() : null,
        seats: Array.isArray(booking.seats) ? booking.seats : [],
        boardingPoint: typeof booking.boardingPoint === "string" ?
          booking.boardingPoint : null,
        boardingTimeMs: booking.boardingTimeAt instanceof Timestamp ?
          booking.boardingTimeAt.toMillis() : null,
        dropOffPoint: typeof booking.dropOffPoint === "string" ?
          booking.dropOffPoint : null,
        amountMinor: input.amountMinor, method: input.method,
        receivedAtMs: Date.now(), totalMinor: Number(booking.totalMinor),
        totalReceivedMinor: totals.paidMinor, earlier,
        bookingsPhone: sms.phone, link: sms.link})});
    return {paymentId, alreadyRecorded: false};
  });
});
