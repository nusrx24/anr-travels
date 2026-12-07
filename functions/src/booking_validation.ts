export type BookingInput = {
  tripId: string;
  requestId: string;
  passengerName: string;
  phone: string;
  seats: number[];
};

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
  return {
    tripId: d.tripId,
    requestId: d.requestId,
    passengerName: d.passengerName.trim(),
    phone: phone.startsWith("0") ? "+94" + phone.slice(1) : phone,
    seats: [...d.seats].sort((a, b) => a - b),
  };
}
