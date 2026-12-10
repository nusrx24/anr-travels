import {getApp} from "firebase-admin/app";
import {Firestore, Transaction} from "firebase-admin/firestore";
import {HttpsError} from "firebase-functions/v2/https";
import {hasPermission, LABELS, Permission} from "./permissions";
import {appEnvironment, productionAllowed, stagingAllowed}
  from "./environment";

export const DEMO_PROJECT_ID = "demo-anr-travels";

/**
 * Whether this is the approved staging project (environment.ts).
 * @return {boolean} True only there.
 */
export function isStaging(): boolean {
  return stagingAllowed(process.env,
    getApp().options.projectId || process.env.GCLOUD_PROJECT);
}

/**
 * Whether this is ANR's real project, deployed (environment.ts).
 * @return {boolean} True only there.
 */
export function isProduction(): boolean {
  return productionAllowed(process.env,
    getApp().options.projectId || process.env.GCLOUD_PROJECT);
}

/**
 * Where the app's server functions may run: the local demo emulator, the
 * one approved staging project, or ANR's real project.
 * @return {boolean} True when enabled here.
 */
export function isEnabledEnvironment(): boolean {
  return isLocalDemo() || isStaging() || isProduction();
}

/**
 * Refuse to run anywhere except the local demo emulator, the approved
 * staging project and ANR's real project.
 * @return {void} Throws elsewhere.
 */
export function assertEnabledEnvironment(): void {
  if (isStaging() || isProduction()) return;
  assertLocalDemo();
}

/**
 * Refuse to run anywhere except the local demo emulator (local-only
 * tools such as the simulated inbox and the search backfill).
 * @return {void} Throws outside the emulator.
 */
export function assertLocalDemo(): void {
  if (appEnvironment() !== "demo") {
    throw new HttpsError("failed-precondition",
      "Available on the local demo only.");
  }
  if (!isLocalDemo()) {
    throw new HttpsError("failed-precondition", "Local demo testing only.");
  }
}

/**
 * Whether this is the local demo emulator (for background work, which
 * must quietly do nothing elsewhere).
 * @return {boolean} True on the local demo emulator.
 */
export function isLocalDemo(): boolean {
  const projectId = getApp().options.projectId || process.env.GCLOUD_PROJECT;
  return appEnvironment() === "demo" &&
    process.env.FUNCTIONS_EMULATOR === "true" &&
    projectId === DEMO_PROJECT_ID &&
    !!process.env.FIRESTORE_EMULATOR_HOST &&
    !!process.env.FIREBASE_AUTH_EMULATOR_HOST;
}

/**
 * Return the caller's Auth UID or reject signed-out requests.
 * @param {Object} request Callable request.
 * @return {string} Auth UID.
 */
export function requireSignedIn(
  request: {auth?: {uid: string}},
): string {
  // A malformed token can yield an auth object without a usable UID (seen on
  // the emulator). Reject it cleanly instead of failing later.
  const uid = request.auth?.uid;
  if (typeof uid !== "string" || !/^[A-Za-z0-9_-]{1,128}$/.test(uid)) {
    throw new HttpsError("unauthenticated", "Please sign in again.");
  }
  return uid;
}

/**
 * Require an active owner for work that is not a single transaction
 * (e.g. batched maintenance). Checked at the start of every call.
 * @param {Firestore} db Firestore instance.
 * @param {string} uid Caller's Auth UID.
 * @return {Promise<void>} Throws when access is denied.
 */
export async function assertActiveOwner(
  db: Firestore, uid: string,
): Promise<void> {
  const staff = await db.collection("staff").doc(uid).get();
  if (!staff.exists || staff.get("active") !== true ||
      staff.get("role") !== "owner") {
    throw new HttpsError("permission-denied", "An active owner is required.");
  }
}

/**
 * Require a permission for read-only work outside a transaction (reports).
 * The staff profile is read fresh on every call.
 * @param {Firestore} db Firestore instance.
 * @param {string} uid Caller's Auth UID.
 * @param {Permission} permission Permission needed.
 * @return {Promise<Object>} The staff profile. Throws when not allowed.
 */
export async function assertPermission(
  db: Firestore, uid: string, permission: Permission,
): Promise<Record<string, unknown>> {
  const staff = (await db.collection("staff").doc(uid).get()).data();
  if (!staff || staff.active !== true) {
    throw new HttpsError("permission-denied",
      "Your staff access is not active. Ask the owner.");
  }
  if (!hasPermission(staff, permission)) {
    throw new HttpsError("permission-denied",
      `You do not have permission to ${LABELS[permission]}. Ask the owner.`);
  }
  return staff;
}

/**
 * Re-read the caller's staff profile inside the transaction (so a retried
 * transaction, a retried request and an already-open screen all see the
 * latest access) and require one specific permission plus its dependencies.
 * @param {Transaction} tx Current transaction (before any write).
 * @param {Firestore} db Firestore instance.
 * @param {string} uid Caller's Auth UID (= staff document ID).
 * @param {Permission} permission The operation's own permission.
 * @return {Promise<Object>} The staff profile. Throws when not allowed.
 */
export async function requirePermission(
  tx: Transaction, db: Firestore, uid: string, permission: Permission,
): Promise<Record<string, unknown>> {
  const staff = (await tx.get(db.collection("staff").doc(uid))).data();
  if (!staff || staff.active !== true) {
    throw new HttpsError("permission-denied",
      "Your staff access is not active. Ask the owner.");
  }
  if (!hasPermission(staff, permission)) {
    throw new HttpsError("permission-denied",
      `You do not have permission to ${LABELS[permission]}. Ask the owner.`);
  }
  return staff;
}

/**
 * Re-read the caller's staff profile inside the transaction, so a retried
 * transaction always sees the latest access, and require an active owner.
 * @param {Transaction} tx Current transaction (before any write).
 * @param {Firestore} db Firestore instance.
 * @param {string} uid Caller's Auth UID (= staff document ID).
 * @return {Promise<Object>} The staff profile. Throws when access is denied.
 */
export async function requireActiveOwner(
  tx: Transaction, db: Firestore, uid: string,
): Promise<Record<string, unknown>> {
  const staff = await tx.get(db.collection("staff").doc(uid));
  if (!staff.exists || staff.get("active") !== true ||
      staff.get("role") !== "owner") {
    throw new HttpsError("permission-denied", "An active owner is required.");
  }
  return staff.data() as Record<string, unknown>;
}
