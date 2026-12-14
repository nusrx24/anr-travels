import type {NotificationChannel} from "./sms_text";

/** Passenger gender per seat: information for staff only. */
export const SEAT_GENDERS = ["male", "female", "unspecified"] as const;
export type SeatGender = typeof SEAT_GENDERS[number];

export type BookingInput = {
  tripId: string;
  requestId: string;
  passengerName: string;
  phone: string;
  seats: number[];
  /** Every booked seat (as a string key) → its gender. */
  seatGenders: Record<string, SeatGender>;
  /** Optional boarding stand / staging place (1..100 chars). */
  boardingPoint?: string;
  /** Optional estimated time the bus passes the boarding stand (epoch ms). */
  boardingTimeMs?: number;
  /** Optional drop-off / alighting stand (1..100 chars). */
  dropOffPoint?: string;
  /** Optional staff-only notes (1..300 chars; never shown to customers). */
  notes?: string;
  /** Customer message channel ("sms" default, "whatsapp", or "both"). */
  notificationChannel?: NotificationChannel;
};

/**
 * Optional trimmed string field with max length.
 * @param {unknown} raw Untrusted value.
 * @param {number} max Maximum length.
 * @param {string} label Human label for errors.
 * @return {string|undefined} Trimmed text or undefined when omitted/blank.
 */
function optionalText(raw: unknown, max: number,
  label: string): string | undefined {
  if (raw === undefined || raw === null) return undefined;
  if (typeof raw !== "string") {
    throw new Error(`${label} must be text.`);
  }
  const trimmed = raw.trim();
  if (!trimmed) return undefined;
  if (trimmed.length > max) {
    throw new Error(`${label} must be at most ${max} characters.`);
  }
  return trimmed;
}

/**
 * Optional estimated boarding time in milliseconds since epoch.
 * @param {unknown} raw Untrusted value.
 * @return {number|undefined} Milliseconds or undefined when omitted.
 */
function optionalBoardingTime(raw: unknown): number | undefined {
  if (raw === undefined || raw === null) return undefined;
  if (typeof raw !== "number" || !Number.isSafeInteger(raw) || raw <= 0) {
    throw new Error("Estimated boarding time is invalid.");
  }
  return raw;
}

/**
 * Gender for each seat. Optional; a seat left out is "unspecified".
 * @param {unknown} input Untrusted {seatNumber: gender} map.
 * @param {number[]} seats The validated seat numbers.
 * @return {Record<string, SeatGender>} One entry for every seat.
 */
function validateSeatGenders(input: unknown,
  seats: number[]): Record<string, SeatGender> {
  if (input !== undefined && input !== null &&
      (typeof input !== "object" || Array.isArray(input))) {
    throw new Error("Passenger gender must be given per seat.");
  }
  const given = (input ?? {}) as Record<string, unknown>;
  const keys = Object.keys(given);
  if (keys.length > seats.length ||
      keys.some((k) => !/^[1-9][0-9]{0,2}$/.test(k) ||
        !seats.includes(Number(k)))) {
    throw new Error("Passenger gender was given for a seat that is not " +
      "in this booking.");
  }
  const out: Record<string, SeatGender> = {};
  for (const n of seats) {
    const value = given[String(n)] ?? "unspecified";
    if (!SEAT_GENDERS.includes(value as SeatGender)) {
      throw new Error("Passenger gender must be Male, Female or " +
        "Not specified.");
    }
    out[String(n)] = value as SeatGender;
  }
  return out;
}

/**
 * Normalize and validate a booking request.
 * @param {unknown} input Untrusted callable data.
 * @return {BookingInput} Validated data.
 */
export function validateBooking(input: unknown): BookingInput {
  if (!input || typeof input !== "object") {
    throw new Error("Enter the passenger details and select seats.");
  }
  const d = input as Record<string, unknown>;
  const id = /^[A-Za-z0-9_-]{1,128}$/;
  if (typeof d.tripId !== "string" || !id.test(d.tripId) ||
      typeof d.requestId !== "string" || !id.test(d.requestId)) {
    throw new Error("Invalid trip or request reference.");
  }
  if (typeof d.passengerName !== "string" ||
      !d.passengerName.trim() || d.passengerName.trim().length > 100) {
    throw new Error("Enter a passenger name of 1 to 100 characters.");
  }
  const phone = typeof d.phone === "string" ?
    d.phone.replace(/[\s()-]/g, "") : "";
  if (!/^(?:0[0-9]{9}|\+94[0-9]{9})$/.test(phone)) {
    throw new Error(
      "Use a Sri Lankan phone number: 0XXXXXXXXX or +94XXXXXXXXX.");
  }
  if (!Array.isArray(d.seats) || d.seats.length < 1 ||
      d.seats.length > 100 ||
      d.seats.some((n) => !Number.isInteger(n) || n < 1 || n > 999) ||
      new Set(d.seats).size !== d.seats.length) {
    throw new Error("Choose unique, valid seat numbers.");
  }
  const seats = [...d.seats].sort((a, b) => a - b);
  const boardingPoint = optionalText(d.boardingPoint, 100, "Boarding stand");
  const boardingTimeMs = optionalBoardingTime(d.boardingTimeMs);
  const dropOffPoint = optionalText(d.dropOffPoint, 100, "Drop-off stand");
  const notes = optionalText(d.notes, 300, "Notes");
  const rawCh = d.notificationChannel;
  if (rawCh !== undefined && rawCh !== null &&
      rawCh !== "sms" && rawCh !== "whatsapp" && rawCh !== "both") {
    throw new Error(
      "Choose a valid notification method (SMS, WhatsApp, or both).");
  }
  const ch = (rawCh ?? "sms") as NotificationChannel;
  return {
    tripId: d.tripId,
    requestId: d.requestId,
    passengerName: d.passengerName.trim(),
    phone: phone.startsWith("0") ? "+94" + phone.slice(1) : phone,
    seats,
    seatGenders: validateSeatGenders(d.seatGenders, seats),
    ...(boardingPoint ? {boardingPoint} : {}),
    ...(boardingTimeMs !== undefined ? {boardingTimeMs} : {}),
    ...(dropOffPoint ? {dropOffPoint} : {}),
    ...(notes ? {notes} : {}),
    ...(ch !== "sms" ? {notificationChannel: ch} : {}),
  };
}
