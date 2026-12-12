// Customer text messages (SMS): wording, formatting and length estimates.
// Pure functions, unit tested. No links are included: public ticket links
// are not built.

export type SmsKind = "booking_confirmed" | "payment_received" |
  "booking_cancelled" | "seats_cancelled" | "refund_recorded" |
  "booking_updated" | "seats_changed";

const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug",
  "Sep", "Oct", "Nov", "Dec"];
const SRI_LANKA_OFFSET_MS = 330 * 60000;

// Notify.lk FAQ: "You can send up to 621 characters in a SMS (268 for
// unicode contents)."
export const MAX_GSM_CHARS = 621;
export const MAX_UNICODE_CHARS = 268;

/**
 * "Rs. 3,200.00", the same format as the app.
 * @param {number} minor Amount in cents.
 * @return {string} Formatted amount.
 */
export function formatRupees(minor: number): string {
  const abs = Math.abs(minor);
  const rupees = Math.floor(abs / 100).toString()
    .replace(/\B(?=(\d{3})+(?!\d))/g, ",");
  return `${minor < 0 ? "-" : ""}Rs. ${rupees}.` +
    String(abs % 100).padStart(2, "0");
}

/**
 * "8 Dec 2026, 10:00 PM" in Sri Lankan time (UTC+05:30, no daylight saving).
 * @param {number} ms Instant.
 * @return {string} Formatted time.
 */
export function sriLankaTime(ms: number): string {
  const d = new Date(ms + SRI_LANKA_OFFSET_MS);
  const h = d.getUTCHours();
  return `${d.getUTCDate()} ${MONTHS[d.getUTCMonth()]} ` +
    `${d.getUTCFullYear()}, ${h % 12 === 0 ? 12 : h % 12}:` +
    `${String(d.getUTCMinutes()).padStart(2, "0")} ${h < 12 ? "AM" : "PM"}`;
}

/**
 * "Seat 05", "Seats 01 and 02", "Seats 01, 02 and 55"; or "12 seats".
 * @param {number[]} seats Seat numbers.
 * @param {boolean} countOnly Use the short form.
 * @return {string} Seat text.
 */
export function seatText(seats: number[], countOnly = false): string {
  if (countOnly && seats.length > 1) return `${seats.length} seats`;
  const list = seats.map((n) => String(n).padStart(2, "0"));
  if (list.length === 1) return `Seat ${list[0]}`;
  return `Seats ${list.slice(0, -1).join(", ")} and ${list[list.length - 1]}`;
}

/**
 * Replace typographic characters that would force the (more expensive)
 * Unicode encoding with plain equivalents; collapse spaces. Letters in any
 * language are kept as they are.
 * @param {string} s Saved text (names, routes).
 * @return {string} Cleaned text.
 */
export function plainText(s: string): string {
  return s
    .replace(/\s*[→⟶➔➜]\s*/g, " to ")
    .replace(/[‘’‚′]/g, "'")
    .replace(/[“”„″]/g, "\"")
    .replace(/[–—−]/g, "-")
    .replace(/…/g, "...")
    .split("").map((ch) => invisible(ch.charCodeAt(0)) ? " " : ch).join("")
    .replace(/\s+/g, " ")
    .trim();
}

/**
 * Control characters, zero-width characters and line/paragraph separators.
 * @param {number} code UTF-16 code unit.
 * @return {boolean} Whether to replace it with a space.
 */
function invisible(code: number): boolean {
  return code < 0x20 || code === 0x7f || (code >= 0x200b && code <= 0x200f) ||
    code === 0x2028 || code === 0x2029;
}

// GSM 03.38 default alphabet and its extension table (2 septets each).
const GSM_BASIC = new Set(Array.from(
  "@£$¥èéùìòÇ\nØø\rÅåΔ_ΦΓΛΩΠΨΣΘΞÆæßÉ !\"#¤%&'()*+,-./0123456789:;<=>?" +
  "¡ABCDEFGHIJKLMNOPQRSTUVWXYZÄÖÑÜ§¿abcdefghijklmnopqrstuvwxyzäöñüà"));
const GSM_EXTENDED = new Set(Array.from("^{}\\[~]|€\f"));

export type SmsLength = {
  encoding: "gsm7" | "unicode";
  /** Characters as counted for the limit (GSM septets / UTF-16 units). */
  units: number;
  /** Estimated SMS parts. The provider may count differently. */
  segments: number;
};

/**
 * Estimate how a message is encoded and how many SMS parts it needs.
 * Standard: 160 per single SMS, 153 per part. Unicode (e.g. Tamil or
 * Sinhala): 70 per single SMS, 67 per part.
 * @param {string} text Message.
 * @return {SmsLength} Estimate.
 */
export function smsLength(text: string): SmsLength {
  let septets = 0;
  for (const ch of Array.from(text)) {
    if (GSM_BASIC.has(ch)) {
      septets += 1;
    } else if (GSM_EXTENDED.has(ch)) {
      septets += 2;
    } else {
      const units = text.length;
      return {encoding: "unicode", units,
        segments: units <= 70 ? 1 : Math.ceil(units / 67)};
    }
  }
  return {encoding: "gsm7", units: septets,
    segments: septets <= 160 ? 1 : Math.ceil(septets / 153)};
}

/**
 * Whether the provider accepts this length (Notify.lk FAQ limits).
 * @param {string} text Message.
 * @return {boolean} Within the limit.
 */
export function withinProviderLimit(text: string): boolean {
  const len = smsLength(text);
  return len.units <= (len.encoding === "gsm7" ?
    MAX_GSM_CHARS : MAX_UNICODE_CHARS);
}

/**
 * Shortens [value] to at most [max] characters (whole code points).
 * @param {string} value Text.
 * @param {number} max Maximum length.
 * @return {string} Shortened text.
 */
function clip(value: string, max: number): string {
  const chars = Array.from(value);
  return chars.length <= max ? value : chars.slice(0, max - 1).join("") + ".";
}

/**
 * "8 Dec 2026" (Sri Lankan date).
 * @param {number} ms Instant.
 * @return {string} Date.
 */
export function sriLankaDate(ms: number): string {
  const d = new Date(ms + SRI_LANKA_OFFSET_MS);
  return `${d.getUTCDate()} ${MONTHS[d.getUTCMonth()]} ${d.getUTCFullYear()}`;
}

/**
 * "01, 02, 55" (every seat, zero-padded like the tickets).
 * @param {number[]} seats Seat numbers.
 * @return {string} Seat list.
 */
export function seatList(seats: number[]): string {
  return seats.map((n) => String(n).padStart(2, "0")).join(", ");
}

/**
 * "CASH", "BANK TRANSFER".
 * @param {string} method Saved method.
 * @return {string} Label.
 */
function methodLabel(method: string): string {
  return method === "cash" ? "CASH" : method === "bank" ? "BANK TRANSFER" :
    "OTHER";
}

const RULE = "------------------------------";

type Layout = {
  title: string;
  /** Fact lines; a "Route: " line may be shortened or left out if needed. */
  facts: string[];
  /** Optional block (earlier payments), dropped first if too long. */
  extra?: string[];
  linkLabel: string;
  link?: string | null;
  footer: string[];
};

type Fit = {rules: boolean; extra: boolean; footer: boolean;
  routeMax: number | null};

/**
 * One rendering of a message: lines joined by newlines; the link alone on
 * its own line.
 * @param {Layout} l Message parts.
 * @param {Fit} o What to include.
 * @return {string} Text.
 */
function render(l: Layout, o: Fit): string {
  const facts = l.facts.flatMap((line) => !line.startsWith("Route: ") ?
    [line] : o.routeMax === null ? [] :
      [`Route: ${clip(line.slice(7), o.routeMax)}`]);
  const lines = [l.title, ...(o.rules ? [RULE] : []), ...facts,
    ...(o.extra && l.extra ? l.extra : []), ...(o.rules ? [RULE] : [])];
  if (l.link) lines.push(l.linkLabel, l.link);
  if (o.footer && l.footer.length) lines.push("", ...l.footer);
  return lines.join("\n");
}

/**
 * The fullest rendering within the provider's limit. Only decoration, the
 * optional block and the route name can be shortened: amounts, references
 * and the link are never cut.
 * @param {Layout} l Message parts.
 * @return {string} Message text.
 */
function fit(l: Layout): string {
  const options: Fit[] = [
    {rules: true, extra: true, footer: true, routeMax: 100},
    {rules: true, extra: false, footer: true, routeMax: 100},
    {rules: false, extra: false, footer: false, routeMax: 100},
    {rules: false, extra: false, footer: false, routeMax: 30},
    {rules: false, extra: false, footer: false, routeMax: null},
  ];
  let text = "";
  for (const o of options) {
    text = render(l, o);
    if (withinProviderLimit(text)) return text;
  }
  return text;
}

export type TripFacts = {
  company: string;
  ref: string;
  routeName: string;
  departureMs: number | null;
  seats: number[];
  /** Optional boarding stand / staging place. */
  boardingPoint?: string | null;
  /** Optional estimated time the bus passes the boarding stand. */
  boardingTimeMs?: number | null;
  /** Optional drop-off stand. */
  dropOffPoint?: string | null;
  /** Customer page link (or one containing LINK_MARK), or none. */
  link?: string | null;
  /** Booking numbers from Settings → Company (left out when blank). */
  bookingsPhone?: string;
};

/**
 * Closing lines: "Bookings: <numbers>" (only when the company phone is
 * set; never invented) and the thank-you line.
 * @param {string} company Company name as shown.
 * @param {string} phone Company booking numbers, or blank.
 * @return {string[]} Footer lines.
 */
function footerLines(company: string, phone?: string): string[] {
  const short = company.replace(/\s+travels$/i, "") || company;
  const numbers = clip(plainText(phone ?? ""), 40);
  return [...(numbers ? [`Bookings: ${numbers}`] : []),
    `Thank you for travelling with ${short}!`];
}

/**
 * Company name and the shared trip lines.
 * @param {TripFacts} f Facts.
 * @param {string} seatsLabel "Seats" or "Seats released".
 * @return {Object} Company name, footer lines and trip lines.
 */
function tripLines(f: TripFacts, seatsLabel: string):
  {company: string; footer: string[]; lines: string[]} {
  const company = clip(plainText(f.company) || "ANR Travels", 40);
  const boarding = clip(plainText(f.boardingPoint ?? ""), 45);
  const dropOff = clip(plainText(f.dropOffPoint ?? ""), 45);
  const boardingTime = typeof f.boardingTimeMs === "number" &&
    Number.isFinite(f.boardingTimeMs) ? sriLankaTime(f.boardingTimeMs) : null;
  const boardingLine = boarding ?
    `Boarding: ${boarding}${boardingTime ? ` (Est. ${boardingTime})` : ""}` :
    boardingTime ? `Est. Boarding: ${boardingTime}` : null;
  return {
    company,
    footer: footerLines(company, f.bookingsPhone),
    lines: [company, `Booking: ${f.ref}`,
      `Route: ${plainText(f.routeName) || "Not recorded"}`,
      `Departure: ${f.departureMs === null ? "Not recorded" :
        sriLankaTime(f.departureMs)}`,
      ...(boardingLine ? [boardingLine] : []),
      ...(dropOff ? [`Drop-off: ${dropOff}`] : []),
      `${seatsLabel}: ${seatList(f.seats)}`],
  };
}

/**
 * Booking confirmed: the whole booking, all seats. Not a payment receipt:
 * it states what has been paid so far (usually nothing).
 * @param {Object} f Facts saved with the booking.
 * @return {string} Message text.
 */
export function confirmedText(f: TripFacts & {
  totalMinor: number; paidMinor: number;
}): string {
  const t = tripLines(f, "Seats");
  return fit({title: "Booking confirmed!", facts: [...t.lines,
    `Booking Total: ${formatRupees(f.totalMinor)}`,
    `Amount Paid: ${formatRupees(f.paidMinor)}`,
    `Balance Due: ${formatRupees(Math.max(0, f.totalMinor - f.paidMinor))}`],
  linkLabel: "View your booking:", link: f.link,
  footer: t.footer});
}

export type EarlierPayment = {atMs: number; amountMinor: number;
  method: string};

/**
 * Payment received: THIS payment's amount, date and method, the booking
 * total, everything received so far (including this payment) and the
 * balance still due — all as at the moment of this payment.
 * @param {Object} f Facts captured with the payment.
 * @return {string} Message text.
 */
export function paymentText(f: TripFacts & {
  amountMinor: number; method: string; receivedAtMs: number;
  totalMinor: number; totalReceivedMinor: number;
  earlier?: EarlierPayment[];
}): string {
  const t = tripLines(f, "Seats");
  const earlier = (f.earlier ?? []).slice(0, 3);
  return fit({title: "Thank you for your payment!", facts: [...t.lines,
    `Amount Received: ${formatRupees(f.amountMinor)}`,
    `Date: ${sriLankaDate(f.receivedAtMs)}`,
    `Method: ${methodLabel(f.method)}`,
    `Booking Total: ${formatRupees(f.totalMinor)}`,
    `Total Received: ${formatRupees(f.totalReceivedMinor)}`,
    `Balance Due: ${formatRupees(Math.max(0,
      f.totalMinor - f.totalReceivedMinor))}`],
  extra: earlier.length ? ["Earlier payments:", ...earlier.map((p) =>
    `${sriLankaDate(p.atMs)}: ${formatRupees(p.amountMinor)} ` +
    methodLabel(p.method))] : undefined,
  linkLabel: "View your receipt:", link: f.link, footer: t.footer});
}

/**
 * Booking cancelled: seats released and the refund OWED (not yet
 * returned).
 * @param {Object} f Facts at cancellation.
 * @return {string} Message text.
 */
export function cancelledText(f: TripFacts & {paidMinor: number;
  refundOwedMinor: number; refundedMinor?: number}): string {
  const t = tripLines(f, "Seats released");
  const returned = f.refundedMinor ?? 0;
  return fit({title: "Booking cancelled", facts: [...t.lines,
    `Amount Paid: ${formatRupees(f.paidMinor)}`,
    // Refunds already returned earlier (after some seats were cancelled).
    ...(returned > 0 ? [`Already Returned: ${formatRupees(returned)}`] : []),
    f.refundOwedMinor > 0 ?
      `Refund Owed: ${formatRupees(f.refundOwedMinor)} (not yet returned)` :
      returned > 0 ? "Refund: nothing more owed" :
        "Refund: none due (nothing was paid)"],
  linkLabel: "View your booking:", link: f.link, footer: t.footer});
}

/**
 * Some seats cancelled (the booking stays confirmed): the seats released,
 * the seats still booked, the revised total and what is now owed either
 * way. Never mentions passenger gender.
 * @param {Object} f Facts at this change.
 * @return {string} Message text.
 */
export function seatsCancelledText(f: TripFacts & {seatsKept: number[];
  totalMinor: number; paidMinor: number; balanceMinor: number;
  refundOwedMinor: number}): string {
  const t = tripLines(f, "Seats Cancelled");
  return fit({title: "Seats cancelled", facts: [...t.lines,
    `Seats Still Booked: ${seatList(f.seatsKept)}`,
    `New Booking Total: ${formatRupees(f.totalMinor)}`,
    `Amount Paid: ${formatRupees(f.paidMinor)}`,
    f.refundOwedMinor > 0 ?
      `Refund Owed: ${formatRupees(f.refundOwedMinor)} (not yet returned)` :
      `Balance Due: ${formatRupees(f.balanceMinor)}`],
  linkLabel: "View your booking:", link: f.link, footer: t.footer});
}

/**
 * Refund recorded: the amount RETURNED this time, everything returned so
 * far and what is still owed.
 * @param {Object} f Facts of this refund instalment.
 * @return {string} Message text.
 */
export function refundText(f: {
  company: string; ref: string; amountMinor: number; method: string;
  recordedAtMs: number; totalReturnedMinor: number; remainingMinor: number;
  link?: string | null; bookingsPhone?: string;
}): string {
  const company = clip(plainText(f.company) || "ANR Travels", 40);
  return fit({title: "Refund recorded", facts: [company,
    `Booking: ${f.ref}`,
    `Refund Returned: ${formatRupees(f.amountMinor)}`,
    `Date: ${sriLankaDate(f.recordedAtMs)}`,
    `Method: ${methodLabel(f.method)}`,
    `Total Returned: ${formatRupees(f.totalReturnedMinor)}`,
    f.remainingMinor > 0 ?
      `Refund Still Owed: ${formatRupees(f.remainingMinor)}` :
      "Refund complete: nothing more owed"],
  linkLabel: "View your booking:", link: f.link,
  footer: footerLines(company, f.bookingsPhone)});
}

/**
 * Booking details updated (e.g. boarding stand or estimated time changed).
 * @param {Object} f Updated booking facts.
 * @return {string} Message text.
 */
export function bookingUpdatedText(f: TripFacts & {
  totalMinor: number; paidMinor: number;
}): string {
  const t = tripLines(f, "Seats");
  return fit({title: "Booking updated", facts: [...t.lines,
    `Booking Total: ${formatRupees(f.totalMinor)}`,
    `Amount Paid: ${formatRupees(f.paidMinor)}`,
    `Balance Due: ${formatRupees(Math.max(0, f.totalMinor - f.paidMinor))}`],
  linkLabel: "View your updated booking:", link: f.link,
  footer: t.footer});
}

/**
 * Seats changed on the same trip.
 * @param {Object} f Old and new seat numbers plus trip facts.
 * @return {string} Message text.
 */
export function seatsChangedText(f: TripFacts & {oldSeats: number[]}): string {
  const t = tripLines(f, "New Seats");
  return fit({title: "Seats updated", facts: [...t.lines,
    `Previous Seats: ${seatList(f.oldSeats)}`],
  linkLabel: "View your updated booking:", link: f.link,
  footer: t.footer});
}

/**
 * "+94771234567" → "94771234567" (Notify.lk format 9471XXXXXXX), or null.
 * @param {unknown} phone Saved phone number.
 * @return {string|null} Provider number.
 */
export function providerNumber(phone: unknown): string | null {
  if (typeof phone !== "string") return null;
  const digits = phone.replace(/[\s()-]/g, "");
  if (/^\+94\d{9}$/.test(digits)) return digits.slice(1);
  if (/^0\d{9}$/.test(digits)) return "94" + digits.slice(1);
  if (/^94\d{9}$/.test(digits)) return digits;
  return null;
}

/**
 * Sri Lankan mobile numbers start 947 (landlines cannot receive SMS).
 * @param {string|null} number Provider number.
 * @return {boolean} Whether it is a mobile number.
 */
export function isSriLankanMobile(number: string | null): boolean {
  return number !== null && /^947\d{8}$/.test(number);
}

/**
 * "+94 77 *** 4567": enough to recognise, not to misuse (same as the app).
 * @param {unknown} phone Phone number.
 * @return {string} Masked number.
 */
export function maskPhone(phone: unknown): string {
  const digits = typeof phone === "string" ? phone.replace(/\D/g, "") : "";
  if (digits.length < 7) return "***";
  const local = digits.startsWith("94") ? digits.slice(2) : digits;
  return `${digits.startsWith("94") ? "+94 " : ""}${local.slice(0, 2)} *** ` +
    local.slice(-4);
}
