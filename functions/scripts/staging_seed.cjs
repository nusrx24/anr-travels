#!/usr/bin/env node
// Fresh test records for the STAGING project (controlled online test):
// company details with the ANR logo, one test bus with a small layout,
// one route and one trip draft. The owner then opens the trip in the app
// (Trips → review → Open), makes the test booking and records payments.
//
//   node scripts/staging_seed.cjs --project <id> --confirm-project <id>
//
// - Run only with the owner's approval: it changes a real project.
// - Refuses the production project, demo projects and emulators, and
//   refuses unless the first owner already exists (bootstrap_owner.cjs).
// - Never copies local emulator data: everything here is new and marked
//   as staging test records. Safe to re-run (same IDs, no duplicates).
// - Needs Google credentials (gcloud auth application-default login).
const {readFileSync} = require("node:fs");
const {join} = require("node:path");
const {initializeApp} = require("firebase-admin/app");
const {Timestamp, getFirestore} = require("firebase-admin/firestore");

const PRODUCTION = "anrbus-bd70a";
const args = process.argv.slice(2);
const opt = (name) => {
  const i = args.indexOf("--" + name);
  return i >= 0 ? args[i + 1] : undefined;
};

/**
 * Stop with a message (exit code 1).
 * @param {string} message Explanation.
 */
function refuse(message) {
  console.error("Refused: " + message);
  process.exit(1);
}

(async () => {
  const project = opt("project");
  if (!project || !/^[a-z][a-z0-9-]{4,29}$/.test(project) ||
      project === PRODUCTION || project.startsWith("demo-")) {
    refuse("give --project <staging project ID> (never production).");
  }
  if (opt("confirm-project") !== project) {
    refuse("repeat the same ID with --confirm-project.");
  }
  if (process.env.FIRESTORE_EMULATOR_HOST ||
      process.env.FIREBASE_AUTH_EMULATOR_HOST) {
    refuse("emulator settings are present; this script is for staging.");
  }
  initializeApp({projectId: project});
  const db = getFirestore();
  const owners = await db.collection("staff").where("role", "==", "owner")
    .where("active", "==", true).limit(1).get();
  if (owners.empty) refuse("create the first owner first.");
  const owner = owners.docs[0].id;
  const now = Timestamp.now();

  const logo = readFileSync(join(__dirname, "..", "..", "branding",
    "anr_logo_settings.jpg"));
  if (logo.length > 150000 || logo[0] !== 0xff) refuse("logo file invalid.");
  // Same fields and limits as Settings → Company (firestore.rules).
  await db.collection("settings").doc("company").set({
    businessName: "ANR Travels", phone: "077 93 93 967 / 076 01 62 610",
    address: "CITY OF ERAVUR", footer: "",
    logoDataUrl: "data:image/jpeg;base64," + logo.toString("base64"),
    updatedBy: owner, updatedAt: now});

  // Same shapes as the app's bus, layout, route and trip screens.
  const busId = "STGTEST1";
  await db.collection("buses").doc(busId).set({registration: "STG-TEST-1",
    name: "Staging test coach", isAc: true, seatCount: 8,
    createdBy: owner, createdAt: now});
  await db.collection("bus_layout_drafts").doc(busId).set({status: "draft",
    columns: 6, revision: 1, seatCount: 8,
    cells: [1, 2, 0, 3, 4, 0, 5, 6, 0, 7, 8, 0],
    updatedBy: owner, updatedAt: now});
  const routeId = "stg_route_eravur_colombo";
  await db.collection("routes").doc(routeId).set({
    name: "Eravur → Colombo", stops: ["Eravur", "Colombo"], active: true,
    createdBy: owner, createdAt: now});
  // Departs in 3 days at 7:30 PM Sri Lankan time (14:00 UTC).
  const dep = new Date(Date.now() + 3 * 86400000);
  dep.setUTCHours(14, 0, 0, 0);
  const tripId = "stg_trip_" + dep.toISOString().slice(0, 10);
  await db.collection("trip_drafts").doc(tripId).set({routeId, busId,
    status: "draft", fareMinor: 100000,
    departureAt: Timestamp.fromDate(dep),
    arrivalAt: Timestamp.fromMillis(dep.getTime() + 7 * 3600000),
    createdBy: owner, createdAt: now});
  console.log(`Staging test records ready in ${project}: company details ` +
    `and logo, bus ${busId} (8 seats), route "Eravur → Colombo", trip ` +
    `draft ${tripId} (Rs. 1,000 per seat). Open it in the app: Trips.`);
  process.exit(0);
})().catch((e) => {
  console.error("Failed: " + (e instanceof Error ? e.message : String(e)));
  process.exit(1);
});
