// Customer text messages (SMS): wording, formatting and length estimates.
// Pure functions, unit tested. No links are included: public ticket links
// are not built.

export type SmsKind =
  "booking_confirmed" | "booking_cancelled" | "refund_recorded";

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
 * Use the first candidate that fits the provider's limit (together with
 * the link, which is never shortened), else a clipped last candidate.
 * @param {string[]} candidates Messages, preferred first.
 * @param {string|null|undefined} link Customer link, kept whole at the end.
 * @return {string} Chosen message.
 */
function firstThatFits(candidates: string[], link?: string | null): string {
  const tail = link ? ` Details: ${link}` : "";
  for (const c of candidates) {
    if (withinProviderLimit(c + tail)) return c + tail;
  }
  const last = candidates[candidates.length - 1];
  const max = smsLength(last + tail).encoding === "gsm7" ?
    MAX_GSM_CHARS : MAX_UNICODE_CHARS;
  return clip(last, max - Array.from(tail).length) + tail;
}

export type TripFacts = {
  company: string;
  ref: string;
  routeName: string;
  departureMs: number | null;
  seats: number[];
  /** Customer page link (or one containing LINK_MARK), or none. */
  link?: string | null;
};

/**
 * "Eravur to Colombo, 8 Dec 2026, 10:00 PM".
 * @param {TripFacts} f Facts.
 * @param {number} routeMax Longest route name to use.
 * @return {string} Trip text.
 */
function tripText(f: TripFacts, routeMax: number): string {
  const route = clip(plainText(f.routeName) || "your trip", routeMax);
  return f.departureMs === null ? route :
    `${route}, ${sriLankaTime(f.departureMs)}`;
}

/**
 * Booking confirmed: one message for the whole booking, all seats. Says
 * clearly whether money has been received; it is not a payment receipt.
 * @param {Object} f Facts saved with the booking.
 * @return {string} Message text.
 */
export function confirmedText(f: TripFacts & {
  passengerName: string; totalMinor: number; paidMinor: number;
}): string {
  const company = clip(plainText(f.company) || "ANR Travels", 40);
  const money = f.paidMinor <= 0 ?
    `Total ${formatRupees(f.totalMinor)}. No payment received yet.` :
    f.paidMinor >= f.totalMinor ?
      `Total ${formatRupees(f.totalMinor)}, received in full.` :
      `Total ${formatRupees(f.totalMinor)}. Received ` +
        `${formatRupees(f.paidMinor)}, balance ` +
        `${formatRupees(f.totalMinor - f.paidMinor)}.`;
  const build = (name: boolean, countOnly: boolean, routeMax: number) =>
    `${company}: Booking ${f.ref} confirmed` +
    (name ? ` for ${clip(plainText(f.passengerName), 60)}` : "") +
    `. ${tripText(f, routeMax)}. ` +
    `${seatText(f.seats, countOnly)}. ${money}`;
  // A name in Tamil or Sinhala switches the whole SMS to Unicode (about
  // twice the parts). The name is on the customer page, so leave it out of
  // the SMS when it is the only reason for Unicode.
  const nameForcesUnicode = smsLength(build(true, false, 100)).encoding ===
    "unicode" && smsLength(build(false, false, 100)).encoding === "gsm7";
  return firstThatFits([...(nameForcesUnicode ? [] :
    [build(true, false, 100)]), build(false, false, 100),
  build(false, true, 100), build(false, true, 30)], f.link);
}

/**
 * Booking cancelled: states the refund OWED (not yet returned).
 * @param {Object} f Facts at cancellation.
 * @return {string} Message text.
 */
export function cancelledText(f: TripFacts & {refundOwedMinor: number}):
  string {
  const company = clip(plainText(f.company) || "ANR Travels", 40);
  const refund = f.refundOwedMinor > 0 ?
    `Refund owed to you: ${formatRupees(f.refundOwedMinor)} ` +
      "(not yet returned)." :
    "No payment was received, so no refund is due.";
  const build = (countOnly: boolean, routeMax: number) =>
    `${company}: Booking ${f.ref} is cancelled ` +
    `(${tripText(f, routeMax)}; ${seatText(f.seats, countOnly)}). ${refund}`;
  return firstThatFits([build(false, 100), build(true, 100), build(true, 30)],
    f.link);
}

/**
 * Refund recorded: the amount staff recorded as RETURNED, and what is
 * still owed afterwards.
 * @param {Object} f Facts of this refund instalment.
 * @return {string} Message text.
 */
export function refundText(f: {
  company: string; ref: string; amountMinor: number; method: string;
  recordedAtMs: number; remainingMinor: number; link?: string | null;
}): string {
  const company = clip(plainText(f.company) || "ANR Travels", 40);
  const how = f.method === "bank" ? "by bank transfer" :
    f.method === "cash" ? "in cash" : "";
  return firstThatFits([`${company}: Refund of ` +
    `${formatRupees(f.amountMinor)} for booking ${f.ref} recorded as ` +
    `returned to you${how ? " " + how : ""} on ` +
    `${sriLankaTime(f.recordedAtMs)}. ` +
    (f.remainingMinor > 0 ?
      `Still owed: ${formatRupees(f.remainingMinor)}.` :
      "Your refund is complete.")], f.link);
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
