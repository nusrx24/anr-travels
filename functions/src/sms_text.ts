// Customer text messages (SMS): wording, formatting and length estimates.
// Pure functions, unit tested.

export type SmsKind = "booking_confirmed" | "payment_received" |
  "booking_cancelled" | "seats_cancelled" | "refund_recorded" |
  "booking_updated" | "seats_changed";

export const NOTIFICATION_CHANNELS = ["sms", "whatsapp", "both"] as const;
export type NotificationChannel = typeof NOTIFICATION_CHANNELS[number];

/**
 * Validate an optional passenger notification channel ("sms" default).
 * @param {unknown} raw Untrusted payload value.
 * @return {NotificationChannel} Normalized channel.
 */
export function parseNotificationChannel(raw: unknown): NotificationChannel {
  if (raw === undefined || raw === null) return "sms";
  if (typeof raw === "string" &&
      (NOTIFICATION_CHANNELS as readonly string[]).includes(raw)) {
    return raw as NotificationChannel;
  }
  throw new Error(
    "Choose a valid notification method (SMS, WhatsApp, or both).");
}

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

/**
 * Whether every code point fits inside the GSM 03.38 default/extension table.
 * @param {string} s Text to inspect.
 * @return {boolean} True when GSM-7 safe.
 */
function isGsm7(s: string): boolean {
  for (const ch of Array.from(s)) {
    if (!GSM_BASIC.has(ch) && !GSM_EXTENDED.has(ch)) return false;
  }
  return true;
}

/**
 * Convert a Timestamp-like object or numeric epoch value into finite ms.
 * @param {unknown} v Raw Timestamp or number.
 * @return {number|null} Epoch milliseconds, or null when missing/invalid.
 */
function tsMs(v: unknown): number | null {
  if (typeof v === "number" && Number.isFinite(v)) return v;
  if (v && typeof v === "object" &&
      typeof (v as {toMillis?: unknown}).toMillis === "function") {
    const ms = (v as {toMillis: () => number}).toMillis();
    return Number.isFinite(ms) ? ms : null;
  }
  return null;
}

const ARRIVAL_REMINDER = "Please arrive 15 mins before departure.";

/**
 * "2026-12-12" in Sri Lankan calendar time (UTC+05:30).
 * @param {number} ms Instant.
 * @return {string} ISO calendar date.
 */
export function sriLankaIsoDate(ms: number): string {
  const d = new Date(ms + SRI_LANKA_OFFSET_MS);
  const y = d.getUTCFullYear();
  const m = String(d.getUTCMonth() + 1).padStart(2, "0");
  const day = String(d.getUTCDate()).padStart(2, "0");
  return `${y}-${m}-${day}`;
}

/**
 * "11:55 PM" in Sri Lankan time (UTC+05:30).
 * @param {number} ms Instant.
 * @return {string} 12-hour clock time.
 */
export function sriLankaClockTime(ms: number): string {
  const d = new Date(ms + SRI_LANKA_OFFSET_MS);
  const h = d.getUTCHours();
  return `${h % 12 === 0 ? 12 : h % 12}:` +
    `${String(d.getUTCMinutes()).padStart(2, "0")} ${h < 12 ? "AM" : "PM"}`;
}

type Layout = {
  title: string;
  subhead?: string;
  refLine: string;
  routeName?: string;
  busLine?: string;
  dateLine?: string;
  origin?: string;
  depClock?: string;
  depDate?: string;
  depFallback?: string;
  boardingPoint?: string;
  boardingTimeLabel?: string;
  destination?: string;
  arrClock?: string;
  dropOffPoint?: string;
  seatsLine: string;
  moneyLines: string[];
  conductorPhone?: string | null;
  reminder?: string;
  /** Optional block (earlier payments), dropped first if too long. */
  extra?: string[];
  linkLabel: string;
  link?: string | null;
  footer: string[];
};

type Fit = {
  subhead: boolean;
  routeMax: number | null;
  standMax: number | null;
  asciiPlacesOnly: boolean;
  bus: boolean;
  arrival: boolean;
  conductor: boolean;
  reminder: boolean;
  extra: boolean;
  footer: boolean;
};

/**
 * Render one candidate message layout. Never truncates core booking
 * reference, seat numbers, financial totals, or links.
 * @param {Layout} l Structured message sections.
 * @param {Fit} o Section visibility and max lengths for this tier.
 * @return {string} Formatted message text.
 */
function render(l: Layout, o: Fit): string {
  const safePlace = (s: string | undefined, max: number): string => {
    if (!s) return "";
    if (o.asciiPlacesOnly && !isGsm7(s)) return "";
    return clip(s, max);
  };
  const lines: string[] = [l.title];
  if (o.subhead && l.subhead && (!o.asciiPlacesOnly || isGsm7(l.subhead))) {
    lines.push(l.subhead);
  }
  lines.push(l.refLine);
  if (o.routeMax !== null && l.routeName &&
      (!o.asciiPlacesOnly || isGsm7(l.routeName))) {
    lines.push(`Route: ${clip(l.routeName, o.routeMax)}`);
  }
  if (o.bus && l.busLine && (!o.asciiPlacesOnly || isGsm7(l.busLine))) {
    lines.push(l.busLine);
  }
  if (l.dateLine) lines.push(l.dateLine);
  if (l.depClock) {
    const depPlace = safePlace(l.origin, 35);
    const depWhen = l.depDate ? `${l.depDate} ${l.depClock}` : l.depClock;
    lines.push(`Departure: ${depPlace ? `${depPlace} @ ` : ""}${depWhen}`);
  } else if (l.depFallback) {
    lines.push(l.depFallback);
  }
  if (o.standMax !== null && (l.boardingPoint || l.boardingTimeLabel)) {
    const bp = safePlace(l.boardingPoint, o.standMax);
    if (bp && l.boardingTimeLabel) {
      lines.push(`Boarding: ${bp} @ ${l.boardingTimeLabel}`);
    } else if (bp) {
      lines.push(`Boarding: ${bp}`);
    } else if (l.boardingTimeLabel) {
      lines.push(`Est. Boarding: ${l.boardingTimeLabel}`);
    }
  }
  if (o.arrival && l.arrClock) {
    const arrPlace = safePlace(l.destination, 35);
    lines.push(`Arrival: ${arrPlace ? `${arrPlace} @ ` : ""}${l.arrClock}`);
  }
  if (o.standMax !== null && l.dropOffPoint) {
    const dp = safePlace(l.dropOffPoint, o.standMax);
    if (dp) lines.push(`Drop-off: ${dp}`);
  }
  lines.push(l.seatsLine, ...l.moneyLines);
  if (o.conductor && l.conductorPhone) {
    lines.push("Conductor No:", l.conductorPhone);
  }
  if (o.reminder && l.reminder) lines.push(l.reminder);
  if (o.extra && l.extra) lines.push(...l.extra);
  if (l.link) lines.push(l.linkLabel, l.link);
  if (o.footer && l.footer.length) lines.push("", ...l.footer);
  return lines.join("\n");
}

/**
 * The fullest rendering within the provider's limit. Only optional context,
 * decorations, or non-GSM route/stand names are trimmed so core facts,
 * financial totals, and links are never cut.
 * @param {Layout} l Message parts.
 * @return {string} Message text.
 */
function fit(l: Layout): string {
  const options: Fit[] = [
    {subhead: true, routeMax: 100, standMax: 45, asciiPlacesOnly: false,
      bus: true, arrival: true, conductor: true, reminder: true, extra: true,
      footer: true},
    {subhead: true, routeMax: 100, standMax: 45, asciiPlacesOnly: false,
      bus: true, arrival: true, conductor: true, reminder: true, extra: false,
      footer: true},
    {subhead: true, routeMax: 100, standMax: 45, asciiPlacesOnly: false,
      bus: true, arrival: true, conductor: true, reminder: false, extra: false,
      footer: false},
    {subhead: false, routeMax: 30, standMax: 25, asciiPlacesOnly: false,
      bus: true, arrival: true, conductor: true, reminder: false, extra: false,
      footer: false},
    {subhead: false, routeMax: null, standMax: 25, asciiPlacesOnly: true,
      bus: true, arrival: true, conductor: true, reminder: false, extra: false,
      footer: false},
    {subhead: false, routeMax: null, standMax: null, asciiPlacesOnly: true,
      bus: false, arrival: false, conductor: false, reminder: false,
      extra: false, footer: false},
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
  /** First stop on the route (falls back to splitting routeName). */
  origin?: string | null;
  /** Last stop on the route (falls back to splitting routeName). */
  destination?: string | null;
  /** Expected arrival timestamp at destination. */
  arrivalMs?: number | null;
  /** Assigned bus registration number (from trip bus snapshot). */
  busRegistration?: string | null;
  /** Air conditioning flag (from trip bus snapshot). */
  busIsAc?: boolean | null;
  /** Local-format conductor phone (from trip bus snapshot). */
  conductorPhone?: string | null;
  /** Optional boarding stand / staging place. */
  boardingPoint?: string | null;
  /** Optional estimated time the bus passes the boarding stand. */
  boardingTimeMs?: number | null;
  /** Optional drop-off stand. */
  dropOffPoint?: string | null;
  /** Customer page link (or one containing LINK_MARK), or none. */
  link?: string | null;
  /** Booking hotlines from Settings -> Company (left out when blank). */
  bookingsPhone?: string;
};

/**
 * Extract SMS-safe route, schedule, bus, and conductor facts from a saved trip
 * document (and optional booking stand details) in one shared helper.
 * @param {Record<string, unknown>|undefined|null} trip Trip snapshot.
 * @param {Record<string, unknown>|undefined|null} [booking] Optional booking.
 * @return {Object} Reusable TripFacts subset.
 */
export function tripSmsDetails(
  trip: Record<string, unknown> | undefined | null,
  booking?: Record<string, unknown> | undefined | null,
): Pick<TripFacts, "routeName" | "departureMs" | "arrivalMs" | "origin" |
  "destination" | "busRegistration" | "busIsAc" | "conductorPhone" |
  "boardingPoint" | "boardingTimeMs" | "dropOffPoint"> {
  const t = trip ?? {};
  const route = t.route && typeof t.route === "object" ?
    t.route as Record<string, unknown> : {};
  const bus = t.bus && typeof t.bus === "object" ?
    t.bus as Record<string, unknown> : {};
  const stops = Array.isArray(route.stops) ?
    route.stops.filter((s): s is string => typeof s === "string" &&
      s.trim().length > 0).map((s) => s.trim()) : [];
  const b = booking ?? undefined;
  return {
    routeName: typeof route.name === "string" ? route.name : "",
    departureMs: tsMs(t.departureAt),
    arrivalMs: tsMs(t.arrivalAt),
    origin: stops.length >= 2 ? stops[0] : null,
    destination: stops.length >= 2 ? stops[stops.length - 1] : null,
    busRegistration: typeof bus.registration === "string" ?
      bus.registration : null,
    busIsAc: typeof bus.isAc === "boolean" ? bus.isAc : null,
    conductorPhone: formatLocalPhone(bus.conductorPhone),
    ...(b ? {
      boardingPoint: typeof b.boardingPoint === "string" ?
        b.boardingPoint : null,
      boardingTimeMs: tsMs(b.boardingTimeAt),
      dropOffPoint: typeof b.dropOffPoint === "string" ?
        b.dropOffPoint : null,
    } : {}),
  };
}

/**
 * Hotline footer block: when a trip message includes the bus conductor's
 * number, labels company hotlines as the fallback if the conductor cannot be
 * reached; otherwise uses "Hotlines:". Omitted cleanly when blank.
 * @param {string} [phone] Company booking hotlines, or blank.
 * @param {boolean} [hasConductor] Whether Conductor No is shown in this SMS.
 * @return {string[]} Footer lines.
 */
function footerLines(phone?: string, hasConductor = false): string[] {
  const raw = (phone ?? "").trim();
  if (!raw) return [];
  const parts = raw.split(/[/\r\n]+/)
    .map((s) => clip(plainText(s), 35))
    .filter((s) => s.length > 0);
  if (!parts.length) return [];
  return [
    hasConductor ? "If conductor unreachable, call ANR:" : "Hotlines:",
    ...parts.slice(0, 4),
  ];
}

/**
 * Resolve trip/route endpoints when explicit stops were not provided.
 * @param {string} routeName Cleaned route name.
 * @param {string|null|undefined} origin Explicit origin stop.
 * @param {string|null|undefined} destination Explicit destination stop.
 * @return {Object} Origin and destination labels.
 */
function routeEndpoints(
  routeName: string,
  origin?: string | null,
  destination?: string | null,
): {origin: string; destination: string} {
  let o = plainText(origin ?? "");
  let d = plainText(destination ?? "");
  if (!o || !d) {
    const parts = routeName.split(/\s+to\s+/i).map((p) => p.trim())
      .filter((p) => p.length > 0);
    if (parts.length >= 2) {
      if (!o) o = parts[0];
      if (!d) d = parts[parts.length - 1];
    }
  }
  return {origin: o, destination: d};
}

type BuiltTrip = {
  company: string;
  base: Omit<Layout, "title" | "subhead" | "moneyLines" | "linkLabel" |
    "link" | "extra" | "reminder">;
};

/**
 * Shared structured trip facts: route, bus, date, departure/boarding stands,
 * arrival/drop-off stands, seats, conductor, and hotline footer.
 * @param {TripFacts} f Trip and passenger details.
 * @param {string} seatsLabel Seat header label ("Seat No", "New Seats", etc.).
 * @return {BuiltTrip} Company name and structured Layout fields.
 */
function buildTrip(f: TripFacts, seatsLabel: string): BuiltTrip {
  const company = clip(plainText(f.company) || "ANR Travels", 40);
  const routeName = plainText(f.routeName);
  const {origin, destination} = routeEndpoints(
    routeName, f.origin, f.destination);
  const reg = clip(plainText(f.busRegistration ?? ""), 30);
  const ac = typeof f.busIsAc === "boolean" ?
    (f.busIsAc ? " (AC)" : " (Non-AC)") : "";
  const busLine = reg ? `Bus: ${reg}${ac}` : undefined;

  const depMs = typeof f.departureMs === "number" &&
    Number.isFinite(f.departureMs) ? f.departureMs : null;
  const rawBoardMs = typeof f.boardingTimeMs === "number" &&
    Number.isFinite(f.boardingTimeMs) ? f.boardingTimeMs : null;
  const arrMs = typeof f.arrivalMs === "number" &&
    Number.isFinite(f.arrivalMs) ? f.arrivalMs : null;

  // Passenger's actual boarding date in Asia/Colombo (midnight-safe).
  const effDateMs = rawBoardMs ?? depMs;
  const effIsoDate = effDateMs !== null ? sriLankaIsoDate(effDateMs) : null;
  const depIsoDate = depMs !== null ? sriLankaIsoDate(depMs) : null;

  const boardingRaw = plainText(f.boardingPoint ?? "");
  const dropRaw = plainText(f.dropOffPoint ?? "");
  const sameAsOrigin = Boolean(boardingRaw && origin &&
    boardingRaw.toLowerCase() === origin.toLowerCase());
  const sameDepTime = rawBoardMs !== null && depMs !== null &&
    rawBoardMs === depMs;
  const customBoarding = Boolean(
    (boardingRaw && !sameAsOrigin) ||
    (rawBoardMs !== null && !sameDepTime) ||
    (boardingRaw && sameAsOrigin && rawBoardMs !== null && !sameDepTime),
  );
  const sameAsDest = Boolean(dropRaw && destination &&
    dropRaw.toLowerCase() === destination.toLowerCase() && arrMs !== null);
  const conductor = plainText(formatLocalPhone(f.conductorPhone) ?? "");

  return {
    company,
    base: {
      refLine: `Ref: ${f.ref}`,
      routeName: routeName || undefined,
      busLine,
      dateLine: effIsoDate ? `Date: ${effIsoDate}` : undefined,
      origin: origin || undefined,
      depClock: depMs !== null ? sriLankaClockTime(depMs) : undefined,
      depDate: effIsoDate && depIsoDate && depIsoDate !== effIsoDate ?
        depIsoDate : undefined,
      depFallback: depMs === null ? "Departure: Not recorded" : undefined,
      boardingPoint: customBoarding && boardingRaw ? boardingRaw : undefined,
      boardingTimeLabel: customBoarding && rawBoardMs !== null ?
        `Est. ${sriLankaClockTime(rawBoardMs)}` : undefined,
      destination: destination || undefined,
      arrClock: arrMs !== null ? sriLankaClockTime(arrMs) : undefined,
      dropOffPoint: dropRaw && !sameAsDest ? dropRaw : undefined,
      seatsLine: `${seatsLabel}: ${seatList(f.seats)}`,
      conductorPhone: conductor || undefined,
      footer: footerLines(f.bookingsPhone, Boolean(conductor)),
    },
  };
}

/**
 * Confirmation of booking (no money claimed as received yet - never looks like
 * a payment receipt).
 * @param {Object} f Facts at confirmation.
 * @return {string} Message text.
 */
export function confirmedText(f: TripFacts & {
  totalMinor: number; paidMinor: number;
}): string {
  const t = buildTrip(f, "Seat No");
  return fit({
    ...t.base,
    title: "Booking Confirmed!",
    subhead: `Thank you for choosing ${t.company}`,
    moneyLines: [
      `Booking Total: ${formatRupees(f.totalMinor)}`,
      `Amount Paid: ${formatRupees(f.paidMinor)}`,
      `Balance Due: ${formatRupees(Math.max(0, f.totalMinor - f.paidMinor))}`,
    ],
    reminder: ARRIVAL_REMINDER,
    linkLabel: "View your booking:",
    link: f.link,
  });
}

export type EarlierPayment = {atMs: number; amountMinor: number;
  method: string};

/**
 * Receipt for one recorded payment: shows THIS payment, the booking's
 * total, everything received so far (including this payment) and the
 * balance still due - all as at the moment of this payment.
 * @param {Object} f Facts captured with the payment.
 * @return {string} Message text.
 */
export function paymentText(f: TripFacts & {
  amountMinor: number; method: string; receivedAtMs: number;
  totalMinor: number; totalReceivedMinor: number;
  earlier?: EarlierPayment[];
}): string {
  const t = buildTrip(f, "Seat No");
  const earlier = (f.earlier ?? []).slice(0, 3);
  return fit({
    ...t.base,
    title: "Payment Received!",
    subhead: `Thank you for choosing ${t.company}`,
    moneyLines: [
      `Amount Received: ${formatRupees(f.amountMinor)}`,
      `Paid On: ${sriLankaDate(f.receivedAtMs)}`,
      `Method: ${methodLabel(f.method)}`,
      `Booking Total: ${formatRupees(f.totalMinor)}`,
      `Total Received: ${formatRupees(f.totalReceivedMinor)}`,
      `Balance Due: ${formatRupees(Math.max(0,
        f.totalMinor - f.totalReceivedMinor))}`,
    ],
    extra: earlier.length ? ["Earlier payments:", ...earlier.map((p) =>
      `${sriLankaDate(p.atMs)}: ${formatRupees(p.amountMinor)} ` +
      methodLabel(p.method))] : undefined,
    linkLabel: "View your receipt:",
    link: f.link,
  });
}

/**
 * Booking cancelled: seats released and the refund OWED (not yet
 * returned).
 * @param {Object} f Facts at cancellation.
 * @return {string} Message text.
 */
export function cancelledText(f: TripFacts & {paidMinor: number;
  refundOwedMinor: number; refundedMinor?: number}): string {
  const t = buildTrip(f, "Seats Released");
  const returned = f.refundedMinor ?? 0;
  return fit({
    ...t.base,
    conductorPhone: undefined,
    footer: footerLines(f.bookingsPhone, false),
    title: "Booking Cancelled",
    subhead: t.company,
    moneyLines: [
      `Amount Paid: ${formatRupees(f.paidMinor)}`,
      ...(returned > 0 ?
        [`Already Returned: ${formatRupees(returned)}`] : []),
      f.refundOwedMinor > 0 ?
        `Refund Owed: ${formatRupees(f.refundOwedMinor)} (not yet returned)` :
        returned > 0 ? "Refund: nothing more owed" :
          "Refund: none due (nothing was paid)",
    ],
    linkLabel: "View your booking:",
    link: f.link,
  });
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
  const t = buildTrip(f, "Seats Cancelled");
  return fit({
    ...t.base,
    title: "Seats Cancelled",
    subhead: t.company,
    moneyLines: [
      `Seats Still Booked: ${seatList(f.seatsKept)}`,
      `New Booking Total: ${formatRupees(f.totalMinor)}`,
      `Amount Paid: ${formatRupees(f.paidMinor)}`,
      f.refundOwedMinor > 0 ?
        `Refund Owed: ${formatRupees(f.refundOwedMinor)} (not yet returned)` :
        `Balance Due: ${formatRupees(f.balanceMinor)}`,
    ],
    reminder: ARRIVAL_REMINDER,
    linkLabel: "View your booking:",
    link: f.link,
  });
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
  return fit({
    title: "Refund Recorded",
    subhead: company,
    refLine: `Ref: ${f.ref}`,
    seatsLine: `Refund Returned: ${formatRupees(f.amountMinor)}`,
    moneyLines: [
      `Date: ${sriLankaDate(f.recordedAtMs)}`,
      `Method: ${methodLabel(f.method)}`,
      `Total Returned: ${formatRupees(f.totalReturnedMinor)}`,
      f.remainingMinor > 0 ?
        `Refund Still Owed: ${formatRupees(f.remainingMinor)}` :
        "Refund complete: nothing more owed",
    ],
    linkLabel: "View your booking:",
    link: f.link,
    footer: footerLines(f.bookingsPhone),
  });
}

/**
 * Booking details updated (e.g. boarding stand or estimated time changed).
 * @param {Object} f Updated booking facts.
 * @return {string} Message text.
 */
export function bookingUpdatedText(f: TripFacts & {
  totalMinor: number; paidMinor: number;
}): string {
  const t = buildTrip(f, "Seat No");
  return fit({
    ...t.base,
    title: "Booking Updated",
    subhead: t.company,
    moneyLines: [
      `Booking Total: ${formatRupees(f.totalMinor)}`,
      `Amount Paid: ${formatRupees(f.paidMinor)}`,
      `Balance Due: ${formatRupees(Math.max(0, f.totalMinor - f.paidMinor))}`,
    ],
    reminder: ARRIVAL_REMINDER,
    linkLabel: "View your updated booking:",
    link: f.link,
  });
}

/**
 * Seats changed on the same trip.
 * @param {Object} f Old and new seat numbers plus trip facts.
 * @return {string} Message text.
 */
export function seatsChangedText(f: TripFacts & {oldSeats: number[]}): string {
  const t = buildTrip(f, "New Seats");
  return fit({
    ...t.base,
    title: "Seats Updated",
    subhead: t.company,
    moneyLines: [`Previous Seats: ${seatList(f.oldSeats)}`],
    reminder: ARRIVAL_REMINDER,
    linkLabel: "View your updated booking:",
    link: f.link,
  });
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

/**
 * Format `+94778775252` as local `0778775252` for passenger display.
 * @param {unknown} raw Stored phone value.
 * @return {string|null} Local phone string, or null when absent.
 */
export function formatLocalPhone(raw: unknown): string | null {
  if (typeof raw !== "string") return null;
  const trimmed = raw.trim();
  if (!trimmed) return null;
  if (trimmed.startsWith("+94") && trimmed.length === 12) {
    return "0" + trimmed.slice(3);
  }
  return trimmed;
}
