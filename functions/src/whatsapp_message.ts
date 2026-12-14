// Builds a WhatsApp confirmation/receipt message with a real customer link
// on the server (so staff can tap "Send on WhatsApp" with zero Notify.lk SMS
// credits spent, while still logging an auditable event and a revocable link).
import {Firestore, getFirestore, Timestamp} from "firebase-admin/firestore";
import {HttpsError, onCall} from "firebase-functions/v2/https";
import {shortRef} from "./booking_search";
import {linkBase, linkExpiry, linkFor, newToken, tokenHash}
  from "./customer_link";
import {belongsHere, demoData} from "./environment";
import {eventBase} from "./events";
import {assertEnabledEnvironment, requireSignedIn} from "./guards";
import {hasPermission, Permission} from "./permissions";
import {
  bookingUpdatedText,
  cancelledText,
  confirmedText,
  isSriLankanMobile,
  maskPhone,
  paymentText,
  providerNumber,
  refundText,
  seatsCancelledText,
  seatsChangedText,
  SmsKind,
  tripSmsDetails,
} from "./sms_text";

const ID = /^[A-Za-z0-9_-]{1,128}$/;
const KINDS: readonly SmsKind[] = [
  "booking_confirmed", "payment_received", "booking_cancelled",
  "seats_cancelled", "refund_recorded", "booking_updated", "seats_changed",
];
const SEND_PERMS: readonly Permission[] = [
  "createBookings", "recordPayments", "cancelBookings",
  "recordRefunds", "resendMessages",
];

type PrepInput = {
  tripId: string;
  bookingId: string;
  requestId: string;
  kind: "auto" | SmsKind;
  paymentId?: string;
};

/**
 * Validate input payload for prepareWhatsAppMessage.
 * @param {unknown} raw Untrusted callable payload.
 * @return {PrepInput} Validated input.
 */
function parseInput(raw: unknown): PrepInput {
  const d = (raw && typeof raw === "object" ? raw : {}) as
    Record<string, unknown>;
  for (const key of ["tripId", "bookingId", "requestId"]) {
    const val = d[key];
    if (typeof val !== "string" || !ID.test(val)) {
      throw new HttpsError("invalid-argument",
        "Choose a valid booking before sending via WhatsApp.");
    }
  }
  let kind: PrepInput["kind"] = "auto";
  if (d.kind !== undefined && d.kind !== null && d.kind !== "auto") {
    if (typeof d.kind !== "string" ||
        !(KINDS as readonly string[]).includes(d.kind)) {
      throw new HttpsError("invalid-argument", "Invalid message type.");
    }
    kind = d.kind as SmsKind;
  }
  let paymentId: string | undefined;
  if (d.paymentId !== undefined && d.paymentId !== null && d.paymentId !== "") {
    if (typeof d.paymentId !== "string" || !ID.test(d.paymentId)) {
      throw new HttpsError("invalid-argument", "Invalid payment reference.");
    }
    paymentId = d.paymentId;
  }
  return {
    tripId: d.tripId as string,
    bookingId: d.bookingId as string,
    requestId: d.requestId as string,
    kind,
    paymentId,
  };
}

/**
 * Read a numeric timestamp field as epoch milliseconds or fallback.
 * @param {unknown} v Raw Timestamp or null.
 * @param {number} fallback Default value.
 * @return {number} Milliseconds.
 */
function toMs(v: unknown, fallback: number): number {
  return v instanceof Timestamp ? v.toMillis() : fallback;
}

/**
 * Extract sorted integer seat numbers from an untrusted array.
 * @param {unknown} v Raw array.
 * @return {number[]} Integer seat numbers.
 */
function seatNums(v: unknown): number[] {
  return Array.isArray(v) ? v.filter((n): n is number => Number.isInteger(n)) :
    [];
}

/**
 * Resolve which message kind to format and build the passenger-facing text.
 * @param {Object} o Transaction facts.
 * @return {Object} Resolved message kind and formatted text.
 */
function formatMessage(o: {
  kind: PrepInput["kind"];
  bookingId: string;
  booking: Record<string, unknown>;
  trip: Record<string, unknown> | undefined;
  company: string;
  phone: string;
  link: string | null;
  now: number;
  payments: Record<string, unknown>[];
  refunds: Record<string, unknown>[];
  paymentId?: string;
}): {resolvedKind: SmsKind; text: string; focusPaymentId: string | null} {
  const b = o.booking;
  const ref = shortRef(o.bookingId);
  const seats = seatNums(b.seats);
  const totalMinor = Number(b.totalMinor ?? 0);
  const paidMinor = Number(b.paidMinor ?? 0);
  const tripInfo = tripSmsDetails(o.trip, b);
  const shared = {...tripInfo, company: o.company, ref, seats,
    bookingsPhone: o.phone, link: o.link};
  const resolvedKind: SmsKind = o.kind !== "auto" ? o.kind :
    o.paymentId ? "payment_received" :
      b.status === "cancelled" ? "booking_cancelled" : "booking_confirmed";

  if (resolvedKind === "booking_cancelled") {
    const due = Number(b.refundDueMinor ?? 0);
    const refunded = Number(b.refundedMinor ?? 0);
    return {
      resolvedKind,
      focusPaymentId: null,
      text: cancelledText({...shared, paidMinor,
        refundOwedMinor: Math.max(0, due - refunded), refundedMinor: refunded}),
    };
  }
  if (resolvedKind === "seats_cancelled") {
    const released = seatNums(b.cancelledSeats);
    const due = Number(b.refundDueMinor ?? 0);
    const refunded = Number(b.refundedMinor ?? 0);
    return {
      resolvedKind,
      focusPaymentId: null,
      text: seatsCancelledText({...shared,
        seats: released.length ? released : seats,
        seatsKept: seats,
        totalMinor,
        paidMinor,
        balanceMinor: Math.max(0, totalMinor - paidMinor),
        refundOwedMinor: Math.max(0, due - refunded)}),
    };
  }
  if (resolvedKind === "payment_received") {
    const sorted = [...o.payments].sort((a, x) =>
      toMs(x.recordedAt, 0) - toMs(a.recordedAt, 0));
    const chosen = (o.paymentId ?
      sorted.find((p) => p.id === o.paymentId) : sorted[0]) ?? sorted[0];
    if (!chosen) {
      throw new HttpsError("failed-precondition",
        "No payment receipt has been recorded yet for this booking.");
    }
    const id = typeof chosen.id === "string" ? chosen.id : null;
    const earlier = sorted.filter((p) => p.id !== chosen.id).slice(0, 3)
      .map((p) => ({atMs: toMs(p.recordedAt, o.now),
        amountMinor: Number(p.amountMinor ?? 0),
        method: String(p.method ?? "cash")}));
    return {
      resolvedKind,
      focusPaymentId: id,
      text: paymentText({
        ...shared,
        amountMinor: Number(chosen.amountMinor ?? 0),
        method: String(chosen.method ?? "cash"),
        receivedAtMs: toMs(chosen.recordedAt, o.now),
        totalMinor,
        totalReceivedMinor: paidMinor,
        earlier: process.env.SMS_SHOW_EARLIER_PAYMENTS === "true" ?
          earlier : undefined,
      }),
    };
  }
  if (resolvedKind === "refund_recorded") {
    const sorted = [...o.refunds].sort((a, x) =>
      toMs(x.recordedAt, 0) - toMs(a.recordedAt, 0));
    const chosen = sorted[0];
    if (!chosen) {
      throw new HttpsError("failed-precondition",
        "No refund entry has been recorded yet for this booking.");
    }
    const due = Number(b.refundDueMinor ?? 0);
    const returned = Number(b.refundedMinor ?? 0);
    return {
      resolvedKind,
      focusPaymentId: null,
      text: refundText({
        company: o.company,
        ref,
        amountMinor: Number(chosen.amountMinor ?? 0),
        method: String(chosen.method ?? "cash"),
        recordedAtMs: toMs(chosen.recordedAt, o.now),
        totalReturnedMinor: returned,
        remainingMinor: Math.max(0, due - returned),
        bookingsPhone: o.phone,
        link: o.link,
      }),
    };
  }
  if (resolvedKind === "booking_updated") {
    return {
      resolvedKind,
      focusPaymentId: null,
      text: bookingUpdatedText({...shared, totalMinor, paidMinor}),
    };
  }
  if (resolvedKind === "seats_changed") {
    return {
      resolvedKind,
      focusPaymentId: null,
      text: seatsChangedText({...shared, oldSeats: seats}),
    };
  }
  return {
    resolvedKind: "booking_confirmed",
    focusPaymentId: null,
    text: confirmedText({...shared, totalMinor, paidMinor}),
  };
}

/**
 * Prepare a WhatsApp confirmation/update message with a fresh, revocable
 * customer link and write an auditable booking event.
 * @param {Firestore} db Firestore.
 * @param {string} uid Authenticated caller.
 * @param {unknown} raw Request payload.
 * @param {number} now Current epoch milliseconds.
 * @return {Promise<Object>} Prepared text and wa.me URL.
 */
export async function buildWhatsAppMessage(
  db: Firestore,
  uid: string,
  raw: unknown,
  now = Date.now(),
): Promise<Record<string, unknown>> {
  const input = parseInput(raw);
  const tripRef = db.collection("trips").doc(input.tripId);
  const bookingRef = tripRef.collection("bookings").doc(input.bookingId);
  const eventRef = bookingRef.collection("events")
    .doc("whatsapp_" + input.requestId);

  return db.runTransaction(async (tx) => {
    const [staffSnap, prevSnap, bookingSnap, tripSnap, companySnap] =
      await tx.getAll(db.collection("staff").doc(uid), eventRef, bookingRef,
        tripRef, db.collection("settings").doc("company"));
    const staff = staffSnap.data();
    const isOwner = staff?.active === true && staff?.role === "owner";
    const allowed = isOwner || (hasPermission(staff, "viewBookings") &&
      SEND_PERMS.some((p) => hasPermission(staff, p)));
    if (!allowed || !staff) {
      throw new HttpsError("permission-denied",
        "You do not have permission to send passenger messages.");
    }
    if (prevSnap.exists) return {alreadyPrepared: true};
    const booking = bookingSnap.data();
    if (!booking || !belongsHere(booking) ||
        booking.tripId !== input.tripId) {
      throw new HttpsError("not-found", "Booking not found.");
    }
    const waNumber = providerNumber(booking.phone);
    if (!isSriLankanMobile(waNumber) || !waNumber) {
      throw new HttpsError("failed-precondition",
        "A Sri Lankan mobile number (07X) is needed to send on WhatsApp.");
    }
    const needsPayments = input.kind === "payment_received" ||
      (input.kind === "auto" && Boolean(input.paymentId));
    const needsRefunds = input.kind === "refund_recorded";
    const [paySnap, refSnap] = await Promise.all([
      needsPayments ? tx.get(bookingRef.collection("payments")) : null,
      needsRefunds ? tx.get(bookingRef.collection("refunds")) : null,
    ]);
    const payments = paySnap ?
      paySnap.docs.map((d) => ({id: d.id, ...d.data()})) : [];
    const refunds = refSnap ?
      refSnap.docs.map((d) => ({id: d.id, ...d.data()})) : [];

    const companyData = companySnap.data() ?? {};
    const companyName = typeof companyData.businessName === "string" &&
        companyData.businessName.trim() ?
      companyData.businessName.trim() : "ANR Travels";
    const companyPhone = typeof companyData.phone === "string" ?
      companyData.phone.trim() : "";

    const trip = tripSnap.data();
    const {base} = linkBase(process.env.CUSTOMER_LINK_BASE_URL,
      demoData() ? "simulated" : "production");
    const token = base ? newToken() : null;
    const link = base && token ? linkFor(base, token) : null;

    const {resolvedKind, text, focusPaymentId} = formatMessage({
      kind: input.kind,
      bookingId: input.bookingId,
      booking,
      trip,
      company: companyName,
      phone: companyPhone,
      link,
      now,
      payments,
      refunds,
      paymentId: input.paymentId,
    });

    let expiresAt: Timestamp | null = null;
    if (token) {
      const end = trip?.arrivalAt instanceof Timestamp ?
        trip.arrivalAt.toMillis() : trip?.departureAt instanceof Timestamp ?
          trip.departureAt.toMillis() : null;
      expiresAt = Timestamp.fromMillis(linkExpiry(now, end));
      tx.create(db.collection("customer_links").doc(tokenHash(token)), {
        tripId: input.tripId,
        bookingId: input.bookingId,
        bookingKey: `${input.tripId}/${input.bookingId}`,
        source: "whatsapp",
        focusPaymentId,
        createdBy: uid,
        createdAt: Timestamp.fromMillis(now),
        expiresAt,
        revokedAt: null,
        testOnly: demoData(),
      });
    }

    tx.create(eventRef, {
      ...eventBase({actorUid: uid, staff, tripId: input.tripId,
        bookingId: input.bookingId, passengerName: booking.passengerName}),
      action: "whatsapp_message_prepared",
      messageKind: resolvedKind,
      recipientMasked: maskPhone(booking.phone),
      ...(expiresAt ? {expiresAt} : {}),
    });

    const whatsappUrl = `https://wa.me/${waNumber}?text=` +
      encodeURIComponent(text);
    return {
      alreadyPrepared: false,
      kind: resolvedKind,
      text,
      whatsappUrl,
      phoneMasked: maskPhone(booking.phone),
      expiresAtMs: expiresAt ? expiresAt.toMillis() : null,
    };
  });
}

export const prepareWhatsAppMessage = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 30,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  return buildWhatsAppMessage(getFirestore(), uid, request.data, Date.now());
});

