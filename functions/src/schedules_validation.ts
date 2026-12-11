// Pure validation and Sri Lankan date/time math for recurring schedule
// templates (service_templates) and trip draft generation.
// No Firebase imports so unit tests run directly in Node.

export const SL_OFFSET_MS = (5 * 60 + 30) * 60 * 1000;
const DAY_MS = 86400000;
const ID = /^[A-Za-z0-9_-]{1,128}$/;

export const MAX_GENERATE_DAYS = 31;
export const MAX_DURATION_MINUTES = 72 * 60;
export const MAX_FARE_MINOR = 100000000;

export type ValidScheduleInput = {
  templateId: string | null;
  name: string;
  routeId: string;
  busId: string;
  /** ISO weekdays: 1 = Monday .. 7 = Sunday, sorted unique. */
  daysOfWeek: number[];
  /** Minutes after Sri Lankan midnight (0..1439). */
  departureMinutes: number;
  /** Duration in minutes (15..4320); may cross midnight. */
  durationMinutes: number;
  fareMinor: number;
  active: boolean;
};

/**
 * Validate a schedule template create/update payload.
 * @param {unknown} raw Request payload.
 * @return {ValidScheduleInput} Normalized template fields.
 */
export function validateScheduleTemplate(raw: unknown): ValidScheduleInput {
  const d = (raw && typeof raw === "object" ? raw : {}) as
    Record<string, unknown>;
  let templateId: string | null = null;
  if (d.templateId !== undefined && d.templateId !== null &&
      d.templateId !== "") {
    if (typeof d.templateId !== "string" || !ID.test(d.templateId)) {
      throw new Error("Invalid schedule ID.");
    }
    templateId = d.templateId;
  }
  const name = typeof d.name === "string" ? d.name.trim() : "";
  if (!name || name.length > 100) {
    throw new Error("Enter a schedule name (1–100 characters).");
  }
  if (typeof d.routeId !== "string" || !ID.test(d.routeId)) {
    throw new Error("Choose a route.");
  }
  if (typeof d.busId !== "string" || !ID.test(d.busId)) {
    throw new Error("Choose a default bus.");
  }
  if (!Array.isArray(d.daysOfWeek) || d.daysOfWeek.length === 0) {
    throw new Error("Choose at least one operating day.");
  }
  const daySet = new Set<number>();
  for (const day of d.daysOfWeek) {
    if (!Number.isInteger(day) || Number(day) < 1 || Number(day) > 7) {
      throw new Error("Operating days must be Monday (1) to Sunday (7).");
    }
    daySet.add(Number(day));
  }
  const daysOfWeek = [...daySet].sort((a, b) => a - b);
  if (!Number.isInteger(d.departureMinutes) ||
      Number(d.departureMinutes) < 0 || Number(d.departureMinutes) > 1439) {
    throw new Error("Enter a valid departure time.");
  }
  if (!Number.isInteger(d.durationMinutes) ||
      Number(d.durationMinutes) < 15 ||
      Number(d.durationMinutes) > MAX_DURATION_MINUTES) {
    throw new Error("Trip duration must be between 15 minutes and 72 hours.");
  }
  if (!Number.isSafeInteger(d.fareMinor) || Number(d.fareMinor) <= 0 ||
      Number(d.fareMinor) > MAX_FARE_MINOR) {
    throw new Error("Enter a valid fare per seat.");
  }
  const active = d.active === undefined ? true : Boolean(d.active);
  return {
    templateId,
    name,
    routeId: d.routeId,
    busId: d.busId,
    daysOfWeek,
    departureMinutes: Number(d.departureMinutes),
    durationMinutes: Number(d.durationMinutes),
    fareMinor: Number(d.fareMinor),
    active,
  };
}

/**
 * Parse a Sri Lankan calendar day "YYYY-MM-DD" to UTC ms at 00:00 +05:30.
 * @param {unknown} day Calendar day.
 * @return {number} UTC milliseconds.
 */
export function parseSriLankaDay(day: unknown): number {
  const m = typeof day === "string" ?
    /^(\d{4})-(\d{2})-(\d{2})$/.exec(day) : null;
  if (!m) throw new Error("Use dates like 2026-12-15.");
  const utc = Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3]));
  if (new Date(utc).toISOString().slice(0, 10) !== day) {
    throw new Error("That date does not exist.");
  }
  return utc - SL_OFFSET_MS;
}

/**
 * ISO weekday (1 = Monday .. 7 = Sunday) for a Sri Lankan calendar day.
 * @param {string} day "YYYY-MM-DD".
 * @return {number} 1..7.
 */
export function isoWeekday(day: string): number {
  const [y, mo, d] = day.split("-").map(Number);
  const jsDay = new Date(Date.UTC(y, mo - 1, d)).getUTCDay();
  return jsDay === 0 ? 7 : jsDay;
}

/**
 * Planned trip instances for a schedule template over [fromDay, toDay].
 * Skips non-matching weekdays and departures already at or before nowMs.
 * Uses deterministic draft ID `sched_{templateId}_{YYYY-MM-DD}` so repeated
 * generation never creates duplicate trips.
 * @param {Object} params Schedule and range details.
 * @return {Array<Object>} Planned trip instances.
 */
export function planScheduleTrips(params: {
  templateId: string;
  daysOfWeek: number[];
  departureMinutes: number;
  durationMinutes: number;
  fromDay: unknown;
  toDay: unknown;
  nowMs: number;
}): Array<{
  day: string;
  draftId: string;
  departureMs: number;
  arrivalMs: number;
}> {
  const startDayMs = parseSriLankaDay(params.fromDay);
  const endDayMs = parseSriLankaDay(params.toDay);
  if (endDayMs < startDayMs) {
    throw new Error("The end date is before the start date.");
  }
  const dayCount = Math.round((endDayMs - startDayMs) / DAY_MS) + 1;
  if (dayCount > MAX_GENERATE_DAYS) {
    throw new Error(
      `Generate at most ${MAX_GENERATE_DAYS} days at a time.`);
  }
  const allowed = new Set(params.daysOfWeek);
  const out: Array<{
    day: string;
    draftId: string;
    departureMs: number;
    arrivalMs: number;
  }> = [];
  for (let i = 0; i < dayCount; i++) {
    const midnightMs = startDayMs + i * DAY_MS;
    const day = new Date(midnightMs + SL_OFFSET_MS).toISOString().slice(0, 10);
    if (!allowed.has(isoWeekday(day))) continue;
    const departureMs = midnightMs + params.departureMinutes * 60000;
    if (departureMs <= params.nowMs) continue;
    const arrivalMs = departureMs + params.durationMinutes * 60000;
    out.push({
      day,
      draftId: `sched_${params.templateId}_${day}`,
      departureMs,
      arrivalMs,
    });
  }
  return out;
}

