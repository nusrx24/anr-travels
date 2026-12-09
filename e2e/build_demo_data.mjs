// Builds the CUSTOMER DEMONSTRATION dataset on the isolated e2e emulators
// (never your working data). Run through scripts/demo-build.ps1, which
// exports the result to .\demo-data. Text messages are SIMULATED.
//
// Logins: owner@anr-demo.test (owner) and clerk@anr-demo.test (booking
// clerk). The password comes from DEMO_PASSWORD (typed hidden in the
// wrapper); without it a random one is used and never shown.
import {readFile} from "node:fs/promises";
import {randomBytes} from "node:crypto";
import {db, auth, signIn, callHttp, Timestamp, newPassword}
  from "./common.mjs";

if (process.env.DEMO_BUILD !== "1") {
  throw new Error("Run through scripts/demo-build.ps1.");
}
const password = process.env.DEMO_PASSWORD || newPassword();
if (password.length < 8) throw new Error("Use at least 8 characters.");
// -KeepLogins: the same two logins (same user IDs) as the current
// demo-data; the wrapper puts their saved sign-in details back after the
// export, so the password stays the one typed at the last full build.
const kept = process.env.DEMO_KEEP_LOGINS ? JSON.parse(await readFile(
  process.env.DEMO_KEEP_LOGINS, "utf8")).users ?? [] : null;
const keptUid = (email) => kept?.find((u) => u.email === email)?.localId;
if (kept && !(keptUid("owner@anr-demo.test") &&
    keptUid("clerk@anr-demo.test"))) {
  throw new Error("The current demo-data has no demo logins to keep.");
}
const withUid = (email) => keptUid(email) ? {uid: keptUid(email)} : {};

const ownerUid = (await auth.createUser({...withUid("owner@anr-demo.test"),
  email: "owner@anr-demo.test", password})).uid;
await db.collection("staff").doc(ownerUid).set({active: true,
  role: "owner", name: "ANR Owner (demo)", email: "owner@anr-demo.test"});
const owner = await signIn("owner@anr-demo.test", password);
if ((await callHttp("smsSettingsStatus", {}, owner)).mode !== "simulated") {
  throw new Error("Text messages must be SIMULATED for the demo data.");
}

// Booking clerk: makes bookings and takes payments only.
const clerkUid = (await auth.createUser({...withUid("clerk@anr-demo.test"),
  email: "clerk@anr-demo.test", password,
  displayName: "Booking Clerk (demo)"})).uid;
await db.collection("staff").doc(clerkUid).set({active: true,
  role: "coworker", name: "Booking Clerk (demo)",
  email: "clerk@anr-demo.test", revision: 1,
  permissions: {viewBookings: true, createBookings: true,
    recordPayments: true}});
const clerk = await signIn("clerk@anr-demo.test", password);

// Company details as in Settings → Company (logo supplied by ANR).
const logo = await readFile(new URL("../branding/anr_logo_settings.jpg",
  import.meta.url));
await db.collection("settings").doc("company").set({
  businessName: "ANR Travels", phone: "077 93 93 967 / 076 01 62 610",
  address: "CITY OF ERAVUR", footer: "",
  logoDataUrl: "data:image/jpeg;base64," + logo.toString("base64"),
  updatedBy: ownerUid, updatedAt: Timestamp.now()});

// Two sample coaches, 45 seats each (2 + 2 rows, back row of 5).
const cells = [];
for (let r = 0; r < 10; r++) {
  cells.push(4 * r + 1, 4 * r + 2, 0, 4 * r + 3, 4 * r + 4, 0);
}
cells.push(41, 42, 43, 44, 45, 0);
const now = Timestamp.now();
for (const [busId, registration, name] of [
  ["DEMO1", "DEMO-1", "Sample coach 1 (demo)"],
  ["DEMO2", "DEMO-2", "Sample coach 2 (demo)"]]) {
  await db.collection("buses").doc(busId).set({registration, name,
    isAc: true, seatCount: 45, createdBy: ownerUid, createdAt: now});
  await db.collection("bus_layout_drafts").doc(busId).set({status: "draft",
    columns: 6, revision: 1, seatCount: 45, cells, updatedBy: ownerUid,
    updatedAt: now});
}
const routes = [
  {id: "demo_eravur_colombo", name: "Eravur → Colombo",
    stops: ["Eravur", "Colombo"], busId: "DEMO1", utcHour: 14, utcMin: 0},
  {id: "demo_colombo_eravur", name: "Colombo → Eravur",
    stops: ["Colombo", "Eravur"], busId: "DEMO2", utcHour: 15, utcMin: 30},
];
for (const r of routes) {
  await db.collection("routes").doc(r.id).set({name: r.name, stops: r.stops,
    active: true, createdBy: ownerUid, createdAt: now});
}

// Sample trips for the next 7 days: 7:30 PM Eravur → Colombo and 9:00 PM
// Colombo → Eravur (Sri Lankan time), Rs. 1,600 a seat (sample fare).
const trips = {};
for (const r of routes) {
  trips[r.id] = [];
  const first = new Date();
  first.setUTCHours(r.utcHour, r.utcMin, 0, 0);
  while (first.getTime() < Date.now() + 2 * 3600000) {
    first.setUTCDate(first.getUTCDate() + 1);
  }
  for (let d = 0; d < 7; d++) {
    const dep = new Date(first.getTime() + d * 86400000);
    const tripId = `demo_${r.id.slice(5)}_${dep.toISOString().slice(0, 10)}`;
    await db.collection("trip_drafts").doc(tripId).set({routeId: r.id,
      busId: r.busId, status: "draft", fareMinor: 160000,
      departureAt: Timestamp.fromDate(dep),
      arrivalAt: Timestamp.fromMillis(dep.getTime() + 7 * 3600000),
      createdBy: ownerUid, createdAt: now});
    await callHttp("openTrip", {tripId, layoutRevision: 1,
      confirmedLayout: true, confirmedAvailability: true}, owner);
    trips[r.id].push(tripId);
  }
}

// A few earlier bookings on the next departures, so the seat map looks
// lived-in (sample names and numbers).
const book = (tripId, requestId, passengerName, phone, seats) =>
  callHttp("bookSeats", {tripId, requestId, passengerName, phone, seats},
    clerk);
const pay = (tripId, bookingId, amountMinor, expectedPaidMinor, method) =>
  callHttp("recordPayment", {tripId, bookingId, amountMinor,
    expectedPaidMinor, method,
    reference: method === "bank" ? "DEMO-BANK-01" : ""}, clerk);
// Booking IDs like the app makes (random), so references look normal.
const id = {};
for (const k of ["b1", "b2", "b3", "b4", "b5"]) {
  id[k] = randomBytes(10).toString("hex");
}
const ec = trips.demo_eravur_colombo[0];
const ce = trips.demo_colombo_eravur[0];
await book(ec, id.b1, "Mohamed Rizwan", "0770000101", [1, 2]);
await pay(ec, id.b1, 320000, 0, "cash");
await book(ec, id.b2, "Sithy Fareena", "0770000102", [5, 6, 7]);
await pay(ec, id.b2, 200000, 0, "bank");
await book(ec, id.b3, "Kumar Perera", "0770000103", [12]);
await book(ec, id.b4, "சுரேஷ் குமார்", "0770000104", [21, 22]);
await pay(ec, id.b4, 320000, 0, "cash");
await book(ce, id.b5, "Nimal Perera", "0770000105", [3, 4]);

// Let the simulated text messages settle before the data is saved.
for (let i = 0; i < 80; i++) {
  const open = (await db.collection("message_outbox")
    .where("status", "in", ["queued", "processing"]).get()).size;
  if (open === 0) break;
  await new Promise((r) => setTimeout(r, 250));
}
// Export from THESE isolated emulators (hub 4411). Not --export-on-exit:
// that can find your working emulators' hub instead.
const exportDir = process.env.DEMO_EXPORT_DIR;
if (!exportDir) throw new Error("DEMO_EXPORT_DIR is not set.");
const res = await fetch("http://127.0.0.1:4411/_admin/export", {
  method: "POST", headers: {"Content-Type": "application/json"},
  body: JSON.stringify({path: exportDir, initiatedBy: "demo-build"})});
if (!res.ok) throw new Error("Export failed: HTTP " + res.status);
console.log("DEMO DATA READY: 2 sample coaches, 14 trips (7 days each " +
  "way), 5 sample bookings; logins owner@anr-demo.test and " +
  "clerk@anr-demo.test.");
