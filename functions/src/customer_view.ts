// What a passenger sees on the customer confirmation page. Built ONLY from
// an allow-list of customer-facing values, as display strings. Never
// included: the full phone number, cancellation reasons, internal notes,
// staff names or IDs, bank/payment references, audit history, document IDs.
// Pure function; unit tested.
import {formatRupees, maskPhone, sriLankaTime} from "./sms_text";
import {formatLocalPhone} from "./bus_crew";

export type Money = {amountMinor: number; method: unknown; atMs: number | null};

export type ViewInput = {
  nowMs: number;
  linkExpiresMs: number;
  company: Record<string, unknown> | undefined;
  bookingId: string;
  booking: Record<string, unknown>;
  trip: Record<string, unknown> | undefined;
  departureMs: number | null;
  arrivalMs: number | null;
  boardingTimeMs?: number | null;
  payments: (Money & {balanceAfterMinor: number | null; id?: string})[];
  refunds: Money[];
  /** The payment a payment-SMS link was sent for (opened first). */
  focusPaymentId?: string | null;
};

const str = (v: unknown, max = 200): string =>
  typeof v === "string" ? v.trim().slice(0, max) : "";
const int = (v: unknown): number => Number.isSafeInteger(v) ? Number(v) : 0;
const time = (ms: number | null): string | null =>
  ms === null ? null : sriLankaTime(ms);
const DAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug",
  "Sep", "Oct", "Nov", "Dec"];

/**
 * "Wed, 10 Dec 2026" and "10:00 PM" in Sri Lankan time.
 * @param {number|null} ms Instant.
 * @return {Object|null} Date and time.
 */
function dateAndTime(ms: number | null): {date: string; time: string} | null {
  if (ms === null) return null;
  const d = new Date(ms + 330 * 60000);
  const h = d.getUTCHours();
  return {
    date: `${DAYS[d.getUTCDay()]}, ${d.getUTCDate()} ` +
      `${MONTHS[d.getUTCMonth()]} ${d.getUTCFullYear()}`,
    time: `${h % 12 === 0 ? 12 : h % 12}:` +
      `${String(d.getUTCMinutes()).padStart(2, "0")} ${h < 12 ? "AM" : "PM"}`,
  };
}

// Optional company logo (settings/company.logoDataUrl): a small embedded
// image only, so the page still loads nothing from anywhere else.
const LOGO = /^data:image\/(png|jpeg|webp);base64,[A-Za-z0-9+/=]+$/;
const logo = (v: unknown): string | null =>
  typeof v === "string" && v.length <= 210000 && LOGO.test(v) ? v : null;

const method = (m: unknown): string =>
  m === "cash" ? "Cash" : m === "bank" ? "Bank transfer" : "Recorded";

/**
 * "01", "01 and 02", "01, 02 and 55".
 * @param {unknown} seats Seat numbers.
 * @return {string} Seat list.
 */
function seatList(seats: unknown): string {
  const list = Array.isArray(seats) ?
    seats.filter((n) => Number.isInteger(n))
      .map((n) => String(n).padStart(2, "0")) : [];
  if (list.length <= 1) return list[0] ?? "Not recorded";
  return `${list.slice(0, -1).join(", ")} and ${list[list.length - 1]}`;
}

/**
 * The customer page's data.
 * @param {ViewInput} v Saved records (times already in milliseconds).
 * @return {Object} Display values only.
 */
export function customerView(v: ViewInput): Record<string, unknown> {
  const b = v.booking;
  const trip = v.trip ?? {};
  const route = (trip.route && typeof trip.route === "object" ?
    trip.route : {}) as Record<string, unknown>;
  const bus = (trip.bus && typeof trip.bus === "object" ?
    trip.bus : {}) as Record<string, unknown>;
  const ref = v.bookingId.slice(-6).toUpperCase();
  const cancelled = b.status === "cancelled";
  const total = int(b.totalMinor);
  const paid = int(b.paidMinor);
  const seats = Array.isArray(b.seats) ? b.seats.length : 0;
  const due = int(b.refundDueMinor);
  const returned = int(b.refundedMinor);
  const payments = [...v.payments]
    .sort((x, y) => (x.atMs ?? 0) - (y.atMs ?? 0));
  const refunds = [...v.refunds].sort((x, y) => (x.atMs ?? 0) - (y.atMs ?? 0));
  const company = v.company ?? {};
  const dep = dateAndTime(v.departureMs);
  const arr = dateAndTime(v.arrivalMs);
  // The fare saved with the booking (a later trip fare change never
  // changes what this passenger pays).
  const fare = Number.isSafeInteger(b.fareMinor) ? Number(b.fareMinor) :
    Number.isSafeInteger(trip.fareMinor) ? Number(trip.fareMinor) : null;
  // Some seats cancelled earlier (the booking itself may still be valid).
  const cancelledSeats = Array.isArray(b.cancelledSeats) ?
    b.cancelledSeats.filter((n) => Number.isInteger(n)) : [];
  const partial = !cancelled && cancelledSeats.length > 0;
  const refundBlock = {
    owedTotal: formatRupees(due),
    returned: formatRupees(returned),
    stillOwed: formatRupees(Math.max(0, due - returned)),
    state: due <= 0 ? "No refund due (nothing was paid)" :
      returned >= due ? "Refunded in full" :
        returned > 0 ? "Partly refunded" : "Refund owed (not yet returned)",
  };
  return {
    company: {
      name: str(company.businessName, 100) || "ANR Travels",
      phone: str(company.phone, 120),
      address: str(company.address),
      footer: str(company.footer, 300),
      logo: logo(company.logoDataUrl),
    },
    departureDate: dep?.date ?? null,
    departureTime: dep?.time ?? null,
    arrivalTime: arr ? (arr.date === dep?.date ? arr.time :
      `${arr.time}, ${arr.date}`) : null,
    seatNumbers: Array.isArray(b.seats) ? b.seats
      .filter((n) => Number.isInteger(n))
      .map((n) => String(n).padStart(2, "0")) : [],
    fareDetail: fare === null ? null :
      `${formatRupees(fare)} × ${seats} seat${seats === 1 ? "" : "s"}`,
    reference: ref,
    status: cancelled ? "CANCELLED" : "CONFIRMED",
    cancelled,
    passengerName: str(b.passengerName, 100),
    phoneMasked: maskPhone(b.phone),
    route: str(route.name, 100) || "Route not recorded",
    stops: Array.isArray(route.stops) ?
      route.stops.filter((s) => typeof s === "string").join(" → ") : "",
    bus: [str(bus.registration, 40),
      typeof bus.isAc === "boolean" ? (bus.isAc ? "AC" : "Non-AC") : ""]
      .filter((s) => s).join(" · "),
    conductorPhone: formatLocalPhone(bus.conductorPhone),
    departure: time(v.departureMs) ?? "Not recorded",
    arrival: time(v.arrivalMs),
    boardingPoint: str(b.boardingPoint, 100) || null,
    boardingTime: time(v.boardingTimeMs ?? null),
    dropOffPoint: str(b.dropOffPoint, 100) || null,
    seats: seatList(b.seats),
    seatCount: seats,
    seatsNote: cancelled ?
      "These seats were released when the booking was cancelled." : null,
    cancelledSeats: cancelledSeats.length ? seatList(cancelledSeats) : null,
    partial,
    originalTotal: partial && Number.isSafeInteger(b.originalTotalMinor) ?
      formatRupees(Number(b.originalTotalMinor)) : null,
    fare: fare === null ? null : `${formatRupees(fare)} per seat`,
    total: formatRupees(total),
    received: formatRupees(paid),
    balance: cancelled ? null : formatRupees(Math.max(0, total - paid)),
    paymentState: cancelled ? "Cancelled: no balance is due" :
      paid <= 0 ? "No payment received yet" :
        paid >= total ? "Fully paid" : "Partly paid",
    // Fully cancelled, or money due back on cancelled seats.
    refund: cancelled || (partial && due > 0) ? refundBlock : null,
    payments: payments.map((p, i) => ({
      receiptNo: `${ref}-P${i + 1}`,
      date: time(p.atMs) ?? "Not recorded",
      amount: formatRupees(p.amountMinor),
      method: method(p.method),
      balanceAfter: p.balanceAfterMinor === null ? null :
        formatRupees(p.balanceAfterMinor),
    })),
    refunds: refunds.map((r) => ({
      date: time(r.atMs) ?? "Not recorded",
      amount: formatRupees(r.amountMinor),
      method: method(r.method),
    })),
    // Receipt number of the payment this link was sent for (no IDs).
    focusReceipt: (() => {
      const i = payments.findIndex((p) => v.focusPaymentId &&
        p.id === v.focusPaymentId);
      return i < 0 ? null : `${ref}-P${i + 1}`;
    })(),
    generatedAt: sriLankaTime(v.nowMs),
    linkExpires: sriLankaTime(v.linkExpiresMs),
  };
}
