import {getAuth} from "firebase-admin/auth";
import {FieldValue, getFirestore} from "firebase-admin/firestore";
import {onCall, HttpsError} from "firebase-functions/v2/https";
import {logger} from "firebase-functions";
import {assertEnabledEnvironment, requireActiveOwner, requireSignedIn}
  from "./guards";
import {noPermissions, validateEmail, validateName, validatePermissions}
  from "./permissions";

const ID = /^[A-Za-z0-9_-]{1,100}$/;

/**
 * A one-time password-setup code (Firebase password-reset action code) for
 * an existing login. The app turns it into a link to its own "Set your
 * password" page. The code is a secret: it is returned only to the owner
 * and never logged or stored.
 * @param {string} email The login's email.
 * @return {Promise<string>} Setup code.
 */
async function passwordSetupCode(email: string): Promise<string> {
  const link = await getAuth().generatePasswordResetLink(email);
  const code = new URL(link).searchParams.get("oobCode");
  if (!code) throw new HttpsError("internal", "Could not create a setup link.");
  return code;
}

/**
 * Error code from the Admin SDK, e.g. "auth/user-not-found".
 * @param {unknown} e Caught error.
 * @return {string} Code or "".
 */
function authCode(e: unknown): string {
  return e && typeof e === "object" && "code" in e ?
    String((e as {code: unknown}).code) : "";
}

/**
 * Owner creates a coworker login. Safe to retry with the same request ID:
 * the Auth UID is derived from it, so a retry can never create a second
 * account. The account has NO password; the owner receives a one-time
 * password-setup link to give to the coworker. No email is sent.
 * The new staff profile has no permissions until the owner assigns them.
 */
export const createStaffAccount = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
}, async (request) => {
  assertEnabledEnvironment();
  const actorUid = requireSignedIn(request);
  const d = request.data || {};
  let name: string;
  let email: string;
  try {
    if (typeof d.requestId !== "string" || !ID.test(d.requestId)) {
      throw new Error("Invalid request reference.");
    }
    name = validateName(d.name);
    email = validateEmail(d.email);
  } catch (e) {
    throw new HttpsError("invalid-argument",
      e instanceof Error ? e.message : "Invalid staff details.");
  }
  const requestId: string = d.requestId;
  const uid = "staff_" + requestId;
  const fingerprint = JSON.stringify({actorUid, name, email});
  const db = getFirestore();
  const auth = getAuth();
  const provisionRef = db.collection("staff_provisioning").doc(requestId);
  const staffRef = db.collection("staff").doc(uid);

  // 1. Claim the request ID (or recognise a retry).
  await db.runTransaction(async (tx) => {
    await requireActiveOwner(tx, db, actorUid);
    const existing = await tx.get(provisionRef);
    if (existing.exists) {
      if (existing.get("fingerprint") !== fingerprint) {
        throw new HttpsError("already-exists",
          "This request was already used for different details.");
      }
      return;
    }
    tx.create(provisionRef, {
      uid, email, name, status: "creating", fingerprint,
      createdBy: actorUid, createdAt: FieldValue.serverTimestamp(),
    });
  });

  // 2. The Auth login, outside the transaction (Auth is a separate service).
  let alreadyCreated = false;
  try {
    const user = await auth.getUser(uid);
    if (user.email !== email) {
      throw new HttpsError("internal", "Account details do not match.");
    }
    alreadyCreated = true;
  } catch (e) {
    if (e instanceof HttpsError) throw e;
    if (authCode(e) !== "auth/user-not-found") throw e;
    try {
      await auth.createUser({uid, email, displayName: name,
        emailVerified: false, disabled: false});
    } catch (createError) {
      if (authCode(createError) === "auth/email-already-exists") {
        await provisionRef.update({status: "email_in_use"});
        throw new HttpsError("already-exists",
          "This email already has a login. Use a different email, or ask " +
          "the developer to link the existing login.");
      }
      throw createError;
    }
  }

  // 3. The staff profile (no permissions) and the audit entry.
  await db.runTransaction(async (tx) => {
    const actor = await requireActiveOwner(tx, db, actorUid);
    const staff = await tx.get(staffRef);
    if (!staff.exists) {
      const now = FieldValue.serverTimestamp();
      const profile = {role: "coworker", active: true,
        permissions: noPermissions()};
      tx.create(staffRef, {
        ...profile, name, email, revision: 1,
        createdBy: actorUid, createdAt: now,
      });
      tx.create(db.collection("activity_logs").doc("staff_created_" + uid), {
        category: "staff", action: "staff_created", targetUid: uid,
        targetName: name, email, after: profile, actorUid,
        actorName: typeof actor.name === "string" ? actor.name : null,
        at: now,
      });
    }
    tx.update(provisionRef, {status: "done",
      completedAt: FieldValue.serverTimestamp()});
  });

  // 4. A one-time code for the coworker to choose their own password.
  // Returned only to the owner; never logged or stored.
  const setupCode = await passwordSetupCode(email);
  logger.info("Staff account provisioned",
    {targetUid: uid, actorUid, alreadyCreated});
  return {uid, setupCode, alreadyCreated};
});

/**
 * Owner issues a fresh password-setup code for an existing, active staff
 * member (e.g. a lost link or forgotten password). No new account is
 * created and permissions are untouched. The audit entry records who issued
 * it, never the code. Earlier codes stay usable until used or expired.
 */
export const issueStaffSetupLink = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
}, async (request) => {
  assertEnabledEnvironment();
  const actorUid = requireSignedIn(request);
  const targetUid = request.data?.uid;
  if (typeof targetUid !== "string" ||
      !/^[A-Za-z0-9_-]{1,128}$/.test(targetUid)) {
    throw new HttpsError("invalid-argument", "Choose a staff member.");
  }
  const db = getFirestore();
  const targetRef = db.collection("staff").doc(targetUid);
  let email = "";
  await db.runTransaction(async (tx) => {
    // Owner check first: nobody else learns anything from this function.
    const actor = await requireActiveOwner(tx, db, actorUid);
    if (targetUid === actorUid) {
      throw new HttpsError("failed-precondition",
        "Use your own sign-in to change your password.");
    }
    const target = (await tx.get(targetRef)).data();
    if (!target) throw new HttpsError("not-found", "Staff member not found.");
    if (target.active !== true) {
      throw new HttpsError("failed-precondition",
        "Turn this person's access on before sending a setup link.");
    }
    // The email comes from the login itself, never from the request.
    let user;
    try {
      user = await getAuth().getUser(targetUid);
    } catch {
      throw new HttpsError("not-found", "This person has no login.");
    }
    if (!user.email) {
      throw new HttpsError("failed-precondition", "This login has no email.");
    }
    email = user.email;
    tx.create(db.collection("activity_logs").doc(), {
      category: "staff", action: "staff_setup_link_issued", targetUid,
      targetName: target.name ?? null, actorUid,
      actorName: typeof actor.name === "string" ? actor.name : null,
      at: FieldValue.serverTimestamp(),
    });
  });
  const setupCode = await passwordSetupCode(email);
  logger.info("Staff setup link issued", {targetUid, actorUid});
  return {setupCode};
});

/**
 * Owner changes a staff member's role, access or permissions.
 * - An owner cannot change their own role or access.
 * - At least one active owner must always remain.
 * - `expectedRevision` rejects edits made from an out-of-date screen.
 * - `requestId` makes a retried request return the earlier result.
 * Disabling also disables the Auth login and revokes its sessions; the
 * staff profile check blocks protected actions immediately regardless.
 */
export const updateStaffAccess = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
}, async (request) => {
  assertEnabledEnvironment();
  const actorUid = requireSignedIn(request);
  const d = request.data || {};
  let permissions;
  try {
    if (typeof d.requestId !== "string" || !ID.test(d.requestId) ||
        typeof d.uid !== "string" || !/^[A-Za-z0-9_-]{1,128}$/.test(d.uid) ||
        (d.role !== "owner" && d.role !== "coworker") ||
        typeof d.active !== "boolean" ||
        !Number.isSafeInteger(d.expectedRevision) || d.expectedRevision < 0) {
      throw new Error("Invalid staff change.");
    }
    permissions = validatePermissions(d.permissions);
  } catch (e) {
    throw new HttpsError("invalid-argument",
      e instanceof Error ? e.message : "Invalid staff change.");
  }
  const targetUid: string = d.uid;
  if (targetUid === actorUid) {
    throw new HttpsError("permission-denied",
      "You cannot change your own role or access. Ask another owner.");
  }
  const after = {role: d.role as string, active: d.active as boolean,
    permissions};
  const fingerprint = JSON.stringify({actorUid, targetUid, ...after,
    expectedRevision: d.expectedRevision});
  const db = getFirestore();
  const targetRef = db.collection("staff").doc(targetUid);
  const logRef = db.collection("activity_logs").doc("staff_" + d.requestId);

  const result = await db.runTransaction(async (tx) => {
    const actor = await requireActiveOwner(tx, db, actorUid);
    const previous = await tx.get(logRef);
    if (previous.exists) {
      if (previous.get("fingerprint") !== fingerprint) {
        throw new HttpsError("already-exists",
          "This request was already used for a different change.");
      }
      return {changed: true, alreadyApplied: true,
        revision: previous.get("revisionAfter"), activeChanged: false};
    }
    const target = await tx.get(targetRef);
    if (!target.exists) {
      throw new HttpsError("not-found", "Staff member not found.");
    }
    const current = target.data() as Record<string, unknown>;
    const revision = Number.isSafeInteger(current.revision) ?
      Number(current.revision) : 0;
    if (revision !== d.expectedRevision) {
      throw new HttpsError("failed-precondition",
        "Someone else changed this staff member. Reload and try again.");
    }
    const owners = await tx.get(db.collection("staff")
      .where("role", "==", "owner").where("active", "==", true));
    const remainingOwners = owners.docs.filter((o) => o.id !== targetUid)
      .length + (after.role === "owner" && after.active ? 1 : 0);
    if (remainingOwners < 1) {
      throw new HttpsError("failed-precondition",
        "At least one active owner must remain.");
    }
    const before = {role: current.role, active: current.active,
      permissions: current.permissions ?? null};
    const now = FieldValue.serverTimestamp();
    tx.update(targetRef, {...after, revision: revision + 1,
      updatedBy: actorUid, updatedAt: now});
    const activeChanged = current.active !== after.active;
    tx.create(logRef, {
      category: "staff",
      action: activeChanged ?
        (after.active ? "staff_enabled" : "staff_disabled") :
        "staff_access_changed",
      targetUid, targetName: current.name ?? null, before, after,
      actorUid, actorName: typeof actor.name === "string" ? actor.name : null,
      at: now, fingerprint, revisionAfter: revision + 1,
    });
    return {changed: true, alreadyApplied: false, revision: revision + 1,
      activeChanged};
  });

  // Auth login state follows the staff profile. A failure here is reported;
  // protected actions are already blocked by the profile itself.
  let loginUpdated = true;
  if (result.activeChanged) {
    try {
      await getAuth().updateUser(targetUid, {disabled: !after.active});
      if (!after.active) await getAuth().revokeRefreshTokens(targetUid);
    } catch (e) {
      loginUpdated = authCode(e) === "auth/user-not-found";
      logger.warn("Staff login state not updated",
        {targetUid, code: authCode(e)});
    }
  }
  return {revision: result.revision, alreadyApplied: result.alreadyApplied,
    loginUpdated};
});
