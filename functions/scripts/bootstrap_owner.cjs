#!/usr/bin/env node
// One-time creation of the FIRST owner of a new project (Phase G).
//
//   node scripts/bootstrap_owner.cjs --project <id> --email <email>
//        --name "<name>" [--confirm-project <id>]
//
// - Local emulator (FIRESTORE_EMULATOR_HOST and FIREBASE_AUTH_EMULATOR_HOST
//   set): runs against the emulators only.
// - A real project: also needs --confirm-project with the SAME project ID,
//   and Google credentials of someone allowed to administer it. Do NOT run
//   it against a real project without the owner's explicit approval.
// - Refuses if any active owner already exists: all other staff are then
//   added in the app.
// - No password is accepted or stored. It prints a one-time password setup
//   link for the new owner; share it privately. Build first: npm run build.
const {initializeApp} = require("firebase-admin/app");
const {getAuth} = require("firebase-admin/auth");
const {FieldValue, getFirestore} = require("firebase-admin/firestore");
const {noPermissions, validateEmail, validateName} =
  require("../lib/permissions.js");

/**
 * Parse --key value pairs.
 * @param {string[]} argv Arguments.
 * @return {Object} Options.
 */
function options(argv) {
  const out = {};
  for (let i = 0; i < argv.length; i += 2) {
    if (!argv[i].startsWith("--") || argv[i + 1] === undefined) {
      throw new Error(`Unexpected argument "${argv[i]}".`);
    }
    out[argv[i].slice(2)] = argv[i + 1];
  }
  return out;
}

/**
 * Stop with a message (exit code 1).
 * @param {string} message Explanation.
 */
function refuse(message) {
  console.error("Refused: " + message);
  process.exit(1);
}

(async () => {
  let o;
  try {
    o = options(process.argv.slice(2));
  } catch (e) {
    refuse(e.message);
  }
  const project = o.project;
  if (!project || !/^[a-z0-9-]{4,40}$/.test(project)) {
    refuse("give --project <project ID>.");
  }
  const emulator = !!process.env.FIRESTORE_EMULATOR_HOST &&
    !!process.env.FIREBASE_AUTH_EMULATOR_HOST;
  if (!emulator && (process.env.FIRESTORE_EMULATOR_HOST ||
      process.env.FIREBASE_AUTH_EMULATOR_HOST)) {
    refuse("set BOTH emulator hosts, or neither.");
  }
  if (!emulator && o["confirm-project"] !== project) {
    refuse(`this would change the REAL project "${project}". Repeat its ID ` +
      "with --confirm-project, only with the owner's approval.");
  }
  let email;
  let name;
  try {
    email = validateEmail(o.email);
    name = validateName(o.name);
  } catch (e) {
    refuse(e.message);
  }
  initializeApp({projectId: project});
  const db = getFirestore();
  const auth = getAuth();
  const owners = await db.collection("staff").where("role", "==", "owner")
    .where("active", "==", true).limit(1).get();
  if (!owners.empty) {
    refuse("an active owner already exists. Add other staff in the app.");
  }
  try {
    await auth.getUserByEmail(email);
    refuse("this email already has a login.");
  } catch (e) {
    if (e?.code !== "auth/user-not-found") throw e;
  }
  const user = await auth.createUser({email, displayName: name,
    emailVerified: false, disabled: false});
  const staffRef = db.collection("staff").doc(user.uid);
  await db.runTransaction(async (tx) => {
    const again = await tx.get(db.collection("staff")
      .where("role", "==", "owner").where("active", "==", true).limit(1));
    if (!again.empty) throw new Error("An owner was created meanwhile.");
    const now = FieldValue.serverTimestamp();
    const profile = {role: "owner", active: true,
      permissions: noPermissions()};
    tx.create(staffRef, {...profile, name, email, revision: 1,
      createdBy: "bootstrap", createdAt: now});
    tx.create(db.collection("activity_logs")
      .doc("staff_created_" + user.uid), {
      category: "staff", action: "staff_created", targetUid: user.uid,
      targetName: name, email, after: profile, actorUid: "bootstrap",
      actorName: "Owner bootstrap script", at: now});
  });
  const link = await auth.generatePasswordResetLink(email);
  console.log(`Owner created: ${name} <${email}> (staff ID ${user.uid}).`);
  console.log("One-time password setup link (share privately; it is not " +
    "stored):");
  console.log(link);
  process.exit(0);
})().catch((e) => {
  console.error("Failed: " + (e instanceof Error ? e.message : String(e)));
  process.exit(1);
});
