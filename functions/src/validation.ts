export type Layout = {
  columns: number;
  cells: number[];
  seatCount: number;
  revision: number;
};

export type Assignment = {
  departureMs: number;
  arrivalMs: number;
};

export const TURNAROUND_MINUTES = 30;

/**
 * Validate the saved layout before it becomes a trip snapshot.
 * @param {Object} input Saved draft.
 * @param {unknown} capacity Bus capacity.
 * @param {unknown} expectedRevision Revision the owner reviewed.
 * @return {Layout} Validated layout copy.
 */
export function validateLayout(
  input: Record<string, unknown>,
  capacity: unknown,
  expectedRevision: unknown,
): Layout {
  if (!Number.isInteger(capacity) || Number(capacity) < 1 ||
      Number(capacity) > 100) {
    throw new Error("The bus seat count must be from 1 to 100.");
  }
  if (input.status !== "draft" || input.columns !== 6 ||
      !Number.isInteger(input.revision) || Number(input.revision) < 1) {
    throw new Error("Save a valid seat-layout draft first.");
  }
  if (input.revision !== expectedRevision) {
    throw new Error("The layout changed. Reload and review it again.");
  }
  const cells = input.cells;
  if (!Array.isArray(cells) || cells.length < 6 || cells.length > 180 ||
      cells.length % 6 !== 0 || cells.some((n) =>
    !Number.isInteger(n) || n < 0 || n > 999)) {
    throw new Error("The seat layout contains invalid positions or numbers.");
  }
  const seats = cells.filter((n) => n > 0);
  if (new Set(seats).size !== seats.length) {
    throw new Error("Seat numbers must be unique.");
  }
  if (seats.length !== capacity || input.seatCount !== capacity) {
    throw new Error("The layout seat count must match the bus profile.");
  }
  return {
    columns: 6,
    cells: [...cells],
    seatCount: Number(capacity),
    revision: Number(input.revision),
  };
}

/**
 * Check a future departure, arrival, and exact fare in minor units.
 * @param {number} departureMs Departure UTC milliseconds.
 * @param {number} arrivalMs Arrival UTC milliseconds.
 * @param {unknown} fareMinor Fare in minor currency units.
 * @param {number} nowMs Server clock.
 * @return {void} Throws when invalid.
 */
export function validateTrip(
  departureMs: number,
  arrivalMs: number,
  fareMinor: unknown,
  nowMs: number,
): void {
  if (!Number.isFinite(departureMs) || !Number.isFinite(arrivalMs) ||
      departureMs <= nowMs || arrivalMs <= departureMs) {
    throw new Error("Choose a future departure and a later arrival.");
  }
  if (!Number.isInteger(fareMinor) || Number(fareMinor) <= 0 ||
      Number(fareMinor) > 100000000) {
    throw new Error("The trip fare is invalid.");
  }
}

/**
 * A fixed 30-minute buffer is used for this local-test stage.
 * @param {Assignment} a Proposed assignment.
 * @param {Assignment} b Existing assignment.
 * @return {boolean} Whether the assignments conflict.
 */
export function conflicts(a: Assignment, b: Assignment): boolean {
  const buffer = TURNAROUND_MINUTES * 60 * 1000;
  return a.departureMs < b.arrivalMs + buffer &&
    a.arrivalMs + buffer > b.departureMs;
}
