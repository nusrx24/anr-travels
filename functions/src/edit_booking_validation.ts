import {SEAT_GENDERS, SeatGender} from "./booking_validation";

const ID = /^[A-Za-z0-9_-]{1,128}$/;

export type MarkBoardedInput = {
  tripId: string;
  bookingId: string;
  boarded: boolean;
};

export type UpdateBookingDetailsInput = {
  tripId: string;
  bookingId: string;
  requestId: string;
  passengerName: string;
  phone: string;
  boardingPoint?: string;
  boardingTimeMs?: number;
  dropOffPoint?: string;
  notes?: string;
  notifyCustomer: boolean;
};

export type ChangeSeatsInput = {
  tripId: string;
  bookingId: string;
  requestId: string;
  expectedSeats: number[];
  newSeats: number[];
  seatGenders: Record<string, SeatGender>;
};

/**
 * Optional trimmed text with max length.
 * @param {unknown} raw Untrusted input.
 * @param {number} max Max characters.
 * @param {string} label Human label.
 * @return {string|undefined} Trimmed value or undefined.
 */
function optText(raw: unknown, max: number, label: string): string | undefined {
  if (raw === undefined || raw === null) return undefined;
  if (typeof raw !== "string") throw new Error(`${label} must be text.`);
  const t = raw.trim();
  if (!t) return undefined;
  if (t.length > max) {
    throw new Error(`${label} must be at most ${max} characters.`);
  }
  return t;
}

/**
 * Validate a sorted unique list of seat numbers.
 * @param {unknown} raw Untrusted value.
 * @param {string} label Human label.
 * @return {number[]} Sorted seat numbers.
 */
function validSeats(raw: unknown, label: string): number[] {
  if (!Array.isArray(raw) || raw.length < 1 || raw.length > 100 ||
      raw.some((n) => !Number.isInteger(n) || n < 1 || n > 999) ||
      new Set(raw).size !== raw.length) {
    throw new Error(`Choose unique, valid ${label}.`);
  }
  return [...raw].sort((a, b) => a - b);
}

/**
 * Validate a markBoarded request.
 * @param {unknown} input Untrusted callable payload.
 * @return {MarkBoardedInput} Validated input.
 */
export function validateMarkBoarded(input: unknown): MarkBoardedInput {
  if (!input || typeof input !== "object") {
    throw new Error("Invalid boarding request.");
  }
  const d = input as Record<string, unknown>;
  if (typeof d.tripId !== "string" || !ID.test(d.tripId) ||
      typeof d.bookingId !== "string" || !ID.test(d.bookingId)) {
    throw new Error("Invalid trip or booking reference.");
  }
  if (typeof d.boarded !== "boolean") {
    throw new Error("Specify whether the passenger has boarded.");
  }
  return {tripId: d.tripId, bookingId: d.bookingId, boarded: d.boarded};
}

/**
 * Validate an updateBookingDetails request.
 * @param {unknown} input Untrusted callable payload.
 * @return {UpdateBookingDetailsInput} Validated input.
 */
export function validateUpdateBookingDetails(
  input: unknown,
): UpdateBookingDetailsInput {
  if (!input || typeof input !== "object") {
    throw new Error("Enter the updated passenger details.");
  }
  const d = input as Record<string, unknown>;
  if (typeof d.tripId !== "string" || !ID.test(d.tripId) ||
      typeof d.bookingId !== "string" || !ID.test(d.bookingId) ||
      typeof d.requestId !== "string" || !ID.test(d.requestId)) {
    throw new Error("Invalid trip, booking, or request reference.");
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
  let boardingTimeMs: number | undefined;
  if (d.boardingTimeMs !== undefined && d.boardingTimeMs !== null) {
    if (typeof d.boardingTimeMs !== "number" ||
        !Number.isSafeInteger(d.boardingTimeMs) || d.boardingTimeMs <= 0) {
      throw new Error("Estimated boarding time is invalid.");
    }
    boardingTimeMs = d.boardingTimeMs;
  }
  const boardingPoint = optText(d.boardingPoint, 100, "Boarding stand");
  const dropOffPoint = optText(d.dropOffPoint, 100, "Drop-off stand");
  const notes = optText(d.notes, 300, "Notes");
  return {
    tripId: d.tripId,
    bookingId: d.bookingId,
    requestId: d.requestId,
    passengerName: d.passengerName.trim(),
    phone: phone.startsWith("0") ? "+94" + phone.slice(1) : phone,
    ...(boardingPoint ? {boardingPoint} : {}),
    ...(boardingTimeMs !== undefined ? {boardingTimeMs} : {}),
    ...(dropOffPoint ? {dropOffPoint} : {}),
    ...(notes ? {notes} : {}),
    notifyCustomer: d.notifyCustomer === true,
  };
}

/**
 * Validate a changeBookingSeats request (same seat count, atomic swap).
 * @param {unknown} input Untrusted callable payload.
 * @return {ChangeSeatsInput} Validated input.
 */
export function validateChangeSeats(input: unknown): ChangeSeatsInput {
  if (!input || typeof input !== "object") {
    throw new Error("Choose the replacement seats.");
  }
  const d = input as Record<string, unknown>;
  if (typeof d.tripId !== "string" || !ID.test(d.tripId) ||
      typeof d.bookingId !== "string" || !ID.test(d.bookingId) ||
      typeof d.requestId !== "string" || !ID.test(d.requestId)) {
    throw new Error("Invalid trip, booking, or request reference.");
  }
  const expectedSeats = validSeats(d.expectedSeats, "current seats");
  const newSeats = validSeats(d.newSeats, "new seats");
  if (newSeats.length !== expectedSeats.length) {
    throw new Error(
      "Choose the same number of replacement seats. To reduce seats, " +
      "use Cancel seats instead.");
  }
  if (newSeats.every((n, i) => n === expectedSeats[i])) {
    throw new Error("Choose at least one different seat.");
  }
  const given = (d.seatGenders && typeof d.seatGenders === "object" &&
    !Array.isArray(d.seatGenders)) ?
    d.seatGenders as Record<string, unknown> : {};
  const seatGenders: Record<string, SeatGender> = {};
  for (const n of newSeats) {
    const val = given[String(n)] ?? "unspecified";
    if (!SEAT_GENDERS.includes(val as SeatGender)) {
      throw new Error("Passenger gender must be Male, Female or " +
        "Not specified.");
    }
    seatGenders[String(n)] = val as SeatGender;
  }
  return {
    tripId: d.tripId,
    bookingId: d.bookingId,
    requestId: d.requestId,
    expectedSeats,
    newSeats,
    seatGenders,
  };
}

