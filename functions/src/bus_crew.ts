const CREW_PHONE = /^(?:0[0-9]{9}|\+94[0-9]{9})$/;

export type NormalizedCrew = {
  driverName: string;
  driverPhone: string;
  conductorName: string;
  conductorPhone: string;
};

/**
 * Optional trimmed crew name up to 100 characters.
 * @param {unknown} raw Untrusted value.
 * @param {string} label Human field label for errors.
 * @return {string} Trimmed string, empty when omitted or blank.
 */
export function optionalCrewName(raw: unknown, label: string): string {
  if (raw === undefined || raw === null) return "";
  if (typeof raw !== "string") {
    throw new Error(`${label} must be text.`);
  }
  const trimmed = raw.trim();
  if (trimmed.length > 100) {
    throw new Error(`${label} must be at most 100 characters.`);
  }
  return trimmed;
}

/**
 * Optional Sri Lankan mobile or landline in `0XXXXXXXXX` or `+94XXXXXXXXX`.
 * @param {unknown} raw Untrusted value.
 * @param {string} label Human field label for errors.
 * @return {string} Normalized phone number, or empty when omitted or blank.
 */
export function optionalCrewPhone(raw: unknown, label: string): string {
  if (raw === undefined || raw === null) return "";
  if (typeof raw !== "string") {
    throw new Error(`${label} must be text.`);
  }
  const stripped = raw.replace(/[\s()-]/g, "").trim();
  if (!stripped) return "";
  if (!CREW_PHONE.test(stripped)) {
    throw new Error(
      `${label} must be a Sri Lankan number: 0XXXXXXXXX or +94XXXXXXXXX.`);
  }
  return stripped;
}

/**
 * Validate driver and conductor profile fields from a client payload.
 * @param {unknown} input Object carrying driver/conductor fields.
 * @return {NormalizedCrew} Normalized fields (empty string when cleared).
 */
export function parseCrewFields(input: unknown): NormalizedCrew {
  if (!input || typeof input !== "object" || Array.isArray(input)) {
    throw new Error("Enter driver and conductor details.");
  }
  const d = input as Record<string, unknown>;
  return {
    driverName: optionalCrewName(d.driverName, "Driver name"),
    driverPhone: optionalCrewPhone(d.driverPhone, "Driver phone"),
    conductorName: optionalCrewName(d.conductorName, "Conductor name"),
    conductorPhone: optionalCrewPhone(d.conductorPhone, "Conductor number"),
  };
}

/**
 * Extract saved crew defaults from a bus document, or apply a validated
 * override, omitting empty values for compact trip snapshots.
 * @param {Record<string, unknown>} bus Bus document.
 * @param {NormalizedCrew} [override] Optional explicit crew assignment.
 * @return {Partial<NormalizedCrew>} Snapshot fields for `trip.bus`.
 */
export function busCrewSnapshot(
  bus: Record<string, unknown>,
  override?: NormalizedCrew,
): Partial<NormalizedCrew> {
  const src = override ?? {
    driverName: typeof bus.driverName === "string" ? bus.driverName.trim() : "",
    driverPhone: typeof bus.driverPhone === "string" ?
      bus.driverPhone.trim() : "",
    conductorName: typeof bus.conductorName === "string" ?
      bus.conductorName.trim() : "",
    conductorPhone: typeof bus.conductorPhone === "string" ?
      bus.conductorPhone.trim() : "",
  };
  return {
    ...(src.driverName ? {driverName: src.driverName} : {}),
    ...(src.driverPhone ? {driverPhone: src.driverPhone} : {}),
    ...(src.conductorName ? {conductorName: src.conductorName} : {}),
    ...(src.conductorPhone ? {conductorPhone: src.conductorPhone} : {}),
  };
}

export {formatLocalPhone} from "./sms_text";

