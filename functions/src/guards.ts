import {getApp} from "firebase-admin/app";
import {Firestore, Transaction} from "firebase-admin/firestore";
import {HttpsError} from "firebase-functions/v2/https";

export const DEMO_PROJECT_ID = "demo-anr-travels";

/**
 * Refuse to run anywhere except the local demo emulator.
 * Production support is a separate, reviewed change (see Phase G).
 * @return {void} Throws outside the emulator.
 */
export function assertLocalDemo(): void {
  const projectId = getApp().options.projectId || process.env.GCLOUD_PROJECT;
  if (process.env.FUNCTIONS_EMULATOR !== "true" ||
      projectId !== DEMO_PROJECT_ID ||
      !process.env.FIRESTORE_EMULATOR_HOST ||
      !process.env.FIREBASE_AUTH_EMULATOR_HOST) {
    throw new HttpsError("failed-precondition", "Local demo testing only.");
  }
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
