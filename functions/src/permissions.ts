// Staff permissions. Owners have every permission and are the only ones who
// can manage staff or run maintenance such as the search update. A coworker
// has exactly the permissions the owner assigned (none when created).
//
// Keep in sync with lib/staff/staff_access.dart and firestore.rules.

export const PERMISSIONS = [
  "viewBookings", "createBookings", "cancelBookings", "recordPayments",
  "recordRefunds", "manageFleet", "viewReports", "resendMessages",
] as const;

export type Permission = typeof PERMISSIONS[number];
export type PermissionSet = Record<Permission, boolean>;

/**
 * A permission is usable only together with these. Cancelling does NOT
 * include recording refunds: a cancellation creates refund liability; a
 * person allowed to record refunds handles the money returned.
 */
export const REQUIRES: Record<Permission, Permission[]> = {
  viewBookings: [],
  createBookings: ["viewBookings"],
  cancelBookings: ["viewBookings"],
  recordPayments: ["viewBookings"],
  recordRefunds: ["viewBookings"],
  manageFleet: [],
  viewReports: ["viewBookings"],
  resendMessages: ["viewBookings"],
};

export const LABELS: Record<Permission, string> = {
  viewBookings: "view trips and bookings",
  createBookings: "create bookings",
  cancelBookings: "cancel bookings",
  recordPayments: "record customer payments",
  recordRefunds: "record refunds",
  manageFleet: "manage buses, routes and trips",
  viewReports: "view reports",
  resendMessages: "resend customer text messages (SMS)",
};

/** @return {PermissionSet} Every permission off. */
export function noPermissions(): PermissionSet {
  return Object.fromEntries(PERMISSIONS.map((p) => [p, false])) as
    PermissionSet;
}

/**
 * Whether a staff profile may use a permission right now.
 * @param {Object|undefined} staff Saved staff profile.
 * @param {Permission} permission Permission needed.
 * @return {boolean} True when allowed.
 */
export function hasPermission(
  staff: Record<string, unknown> | undefined, permission: Permission,
): boolean {
  if (!staff || staff.active !== true) return false;
  if (staff.role === "owner") return true;
  if (staff.role !== "coworker") return false;
  const granted = staff.permissions;
  if (!granted || typeof granted !== "object") return false;
  const p = granted as Record<string, unknown>;
  return p[permission] === true &&
    REQUIRES[permission].every((needed) => p[needed] === true);
}

/**
 * Validate a permission set chosen by the owner. Unknown names, non-boolean
 * values and missing dependencies are rejected (not silently fixed).
 * @param {unknown} input Untrusted value.
 * @return {PermissionSet} Complete set; missing names are false.
 */
export function validatePermissions(input: unknown): PermissionSet {
  if (!input || typeof input !== "object" || Array.isArray(input)) {
    throw new Error("Choose the coworker's permissions.");
  }
  const d = input as Record<string, unknown>;
  const result = noPermissions();
  for (const [key, value] of Object.entries(d)) {
    if (!(PERMISSIONS as readonly string[]).includes(key)) {
      throw new Error(`Unknown permission "${key}".`);
    }
    if (typeof value !== "boolean") {
      throw new Error(`Permission "${key}" must be on or off.`);
    }
    result[key as Permission] = value;
  }
  for (const p of PERMISSIONS) {
    for (const needed of REQUIRES[p]) {
      if (result[p] && !result[needed]) {
        throw new Error(`"${LABELS[p]}" also needs "${LABELS[needed]}".`);
      }
    }
  }
  return result;
}

/**
 * Normalise and validate a staff email address.
 * @param {unknown} value Untrusted value.
 * @return {string} Lowercase, trimmed email.
 */
export function validateEmail(value: unknown): string {
  const email = typeof value === "string" ? value.trim().toLowerCase() : "";
  if (email.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
    throw new Error("Enter a valid email address.");
  }
  return email;
}

/**
 * Validate a staff member's display name.
 * @param {unknown} value Untrusted value.
 * @return {string} Trimmed name.
 */
export function validateName(value: unknown): string {
  const name = typeof value === "string" ?
    value.replace(/\s+/g, " ").trim() : "";
  if (!name || name.length > 100) {
    throw new Error("Enter a name of 1 to 100 characters.");
  }
  return name;
}
