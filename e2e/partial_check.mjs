// Partial seat cancellation and the "Full balance" shortcut ON THE PHONE
// (adb), against the ISOLATED demo-check emulators (a throwaway copy of
// .\demo-data; simulated SMS). Uses tomorrow's 19:30 Eravur → Colombo trip
// (seven free seats in a row).
//   - 5 seats, Rs. 6,400 received → cancel 2 on the phone: review summary,
//     only those seats released, Rs. 1,600 refundable (confirmed policy);
//   - only cancelled seats can be booked again;
//   - "Full balance" fills the balance; another staff member's payment
//     meanwhile → nothing recorded, the new balance shown for review.
//
//   ..\scripts\android-check.ps1 -Check partial -Device <serial>
// Screenshots: e2e/screenshots/partial/*.png
import {join} from "node:path";
import {randomBytes} from "node:crypto";
import {fileURLToPath} from "node:url";
import {createRequire} from "node:module";
import {adb, back, find, launchFresh, nodes, screen, scrollFind, scrollTap,
  screenshotsIn,
  shotTo, sleep, swipe, tap, tapInCard, typeInto} from "./adb_device.mjs";

const here = fileURLToPath(new URL(".", import.meta.url));
const shots = screenshotsIn("partial");
process.env.FIRESTORE_EMULATOR_HOST = "127.0.0.1:8186";
process.env.FIREBASE_AUTH_EMULATOR_HOST = "127.0.0.1:9199";
const require = createRequire(join(here, "..", "functions", "package.json"));
const {initializeApp} = require("firebase-admin/app");
const {getAuth} = require("firebase-admin/auth");
const {getFirestore} = require("firebase-admin/firestore");
initializeApp({projectId: "demo-anr-travels"});
const db = getFirestore();
const auth = getAuth();
const SL = 5.5 * 3600000;
const FUNCTIONS = "http://127.0.0.1:5101/demo-anr-travels/us-central1";

/** Sign in like the app does (Auth emulator REST) for staff calls. */
async function token(email, password) {
  const r = await fetch("http://127.0.0.1:9199/identitytoolkit.googleapis." +
    "com/v1/accounts:signInWithPassword?key=demo-api-key", {method: "POST",
    headers: {"Content-Type": "application/json"},
    body: JSON.stringify({email, password, returnSecureToken: true})});
  return (await r.json()).idToken;
}
/** Call a server action as another staff member (another device). */
async function callAs(idToken, name, data) {
  const r = await fetch(`${FUNCTIONS}/${name}`, {method: "POST",
    headers: {"Content-Type": "application/json",
      "Authorization": "Bearer " + idToken},
    body: JSON.stringify({data})});
  const body = await r.json();
  if (body.error) {
    const e = new Error(body.error.message);
    e.status = body.error.status;
    throw e;
  }
  return body.result;
}
async function waitFor(fn, what, timeout = 30000) {
  const end = Date.now() + timeout;
  for (;;) {
    if (await fn()) return;
    if (Date.now() > end) throw new Error("Timed out: " + what);
    await sleep(500);
  }
}
const booking = async (trip, id) => (await db.collection("trips").doc(trip)
  .collection("bookings").doc(id).get()).data();

const results = [];
async function check(name, fn) {
  try {
    await fn();
    shotTo(shots, name);
    results.push(["PASS", name]);
    console.log("PASS", name);
  } catch (e) {
    try {
      shotTo(shots, "FAILED-" + name);
    } catch {
      // ignore
    }
    results.push(["FAIL", name, e.message.split("\n")[0]]);
    console.log("FAIL", name, "-", e.message.split("\n")[0]);
    throw e;
  }
}
/** The "Record payment received" BUTTON (the heading above it has the same
 *  words): the match below the "Full balance" button. */
async function tapRecordButton() {
  for (let i = 0; i < 8; i++) {
    const all = nodes();
    const {h, dp} = screen();
    const fb = all.find((n) => n.label.startsWith("Full balance —"));
    const found = all.filter((n) => n.label === "Record payment received" &&
      n.top > 137 * dp && n.bottom < h - 12 * dp);
    const button = fb ? found.find((n) => n.top > fb.bottom) : found.pop();
    if (button) {
      adb("shell", "input", "tap", String(Math.round(button.x)),
        String(Math.round(button.y)));
      await sleep(1200);
      return;
    }
    swipe("up");
    await sleep(1500);
  }
  throw new Error("No Record payment received button");
}
async function phoneTop() {
  for (let i = 0; i < 4; i++) {
    swipe("down");
    await sleep(700);
  }
  await sleep(1000);
}

let code = 0;
try {
  const password = randomBytes(12).toString("hex");
  for (const email of ["owner@anr-demo.test", "clerk@anr-demo.test"]) {
    await auth.updateUser((await auth.getUserByEmail(email)).uid, {password});
  }
  const clerk = await token("clerk@anr-demo.test", password);
  // Tomorrow's 19:30 Eravur → Colombo trip.
  const tomorrow = new Date(Date.now() + SL + 86400000).toISOString()
    .slice(0, 10);
  const trip = (await db.collection("trips").where("status", "==", "open")
    .get()).docs.find((d) => d.get("route")?.name === "Eravur → Colombo" &&
    new Date(d.get("departureAt").toMillis() + SL).toISOString()
      .slice(0, 16) === tomorrow + "T19:30");
  if (!trip) throw new Error("No 19:30 Eravur → Colombo trip tomorrow");
  const tripId = trip.id;
  const fare = trip.get("fareMinor");
  // Seven free seats in a row: after a late-evening rebuild, tomorrow's trip
  // is the first one and already has the sample bookings.
  const taken = (await trip.ref.collection("seat_reservations").get()).docs
    .map((d) => Number(d.id));
  let first = 1;
  while ([0, 1, 2, 3, 4, 5, 6].some((i) => taken.includes(first + i))) first++;
  const seats = [0, 1, 2, 3, 4, 5, 6].map((i) => first + i);
  const kept = seats.slice(0, 3);
  const cancelled = seats.slice(3, 5);
  const label = (n) => "Seat " + String(n).padStart(2, "0");
  // Another device makes the bookings (5 seats, part paid; 2 seats unpaid).
  await callAs(clerk, "bookSeats", {tripId, requestId: "partialCheck",
    seats: seats.slice(0, 5), passengerName: "Partial Check",
    phone: "0775550161", seatGenders: {[seats[0]]: "female"}});
  await callAs(clerk, "recordPayment", {tripId, bookingId: "partialCheck",
    amountMinor: 4 * fare, expectedPaidMinor: 0, method: "cash",
    reference: ""});
  await callAs(clerk, "bookSeats", {tripId, requestId: "balanceCheck",
    seats: seats.slice(5), passengerName: "Balance Check",
    phone: "0775550162"});

  launchFresh();
  await check("p01-owner-opens-tomorrows-trip", async () => {
    await find("Staff sign in", 90000);
    await typeInto(/^Email/, "owner@anr-demo.test");
    await typeInto(/^Password/, password);
    adb("shell", "input", "keyevent", "KEYCODE_ENTER");
    await find(/^Good (morning|afternoon|evening)/, 60000);
    await sleep(3000);
    await tapInCard(/^19:30\nTomorrow\nEravur → Colombo/, "Book");
    await find(/(^|\n)Departs /, 30000);
  });

  await check("p02-cancel-seats-dialog", async () => {
    await scrollFind(/^Partial Check/);
    await tapInCard(/^Partial Check/, "Cancel seats…");
    await find("Cancel some seats", 20000);
    await tap(label(cancelled[0]));
    await tap(label(cancelled[1]));
    await typeInto(/^Cancellation reason/, "Two passengers cannot travel");
    await back(); // keyboard
  });

  await check("p03-review-summary", async () => {
    await tap("Review");
    await find("Cancel 2 seats?", 20000);
    await find(new RegExp("Booking total\\nRs\\. 8,000\\.00 → " +
      "Rs\\. 4,800\\.00"));
    await find(/Refund due on cancelled seats\nRs\. 1,600\.00/);
    await find(/Refund rule \(confirmed by ANR\)/);
  });

  await check("p04-two-seats-released-three-kept", async () => {
    await tap("Cancel 2 seats");
    await waitFor(async () => (await booking(tripId, "partialCheck"))
      ?.cancelledSeats?.length === 2, "seats cancelled");
    const b = await booking(tripId, "partialCheck");
    if (b.seats.join(",") !== kept.join(",") || b.totalMinor !== 3 * fare ||
        b.refundDueMinor !== fare || b.paidMinor !== 4 * fare ||
        b.seatGenders[String(seats[0])] !== "female") {
      throw new Error("Saved " + JSON.stringify({seats: b.seats,
        total: b.totalMinor, due: b.refundDueMinor}));
    }
    const numeric = (list) => [...list].sort((x, y) => x - y).join(",");
    const held = (await trip.ref.collection("seat_reservations").get()).docs
      .map((d) => Number(d.id));
    if (numeric(held) !== numeric([...taken, ...kept, ...seats.slice(5)])) {
      throw new Error("Held " + numeric(held));
    }
    // The booking card first, then up to the seat map (a long page on a
    // phone with large text).
    await scrollFind(new RegExp(`Cancelled seats ${cancelled[0]}, ` +
      `${cancelled[1]} \\(released\\)`));
    await scrollFind(new RegExp(`^${label(cancelled[0])}, available`),
      {dir: "down", tries: 15});
  });

  await check("p05-only-cancelled-seats-rebookable", async () => {
    const tryBook = (id, seats) => callAs(clerk, "bookSeats", {tripId,
      requestId: id, seats, passengerName: "Rebook " + id,
      phone: "0775550163"}).then(() => "ok", (e) => e.status);
    if (await tryBook("kept", [kept[2]]) !== "ALREADY_EXISTS") {
      throw new Error("A kept seat was booked again");
    }
    if (await tryBook("freed", [cancelled[0]]) !== "ok") {
      throw new Error("A cancelled seat could not be booked");
    }
  });

  await check("p06-refund-due-on-booking-details", async () => {
    await scrollFind(/^Partial Check/);
    await tapInCard(/^Partial Check/, "Payments & record refund");
    await find("Booking details & payments", 20000);
    await scrollFind(/^Refund due on cancelled seats$/);
    await scrollFind("Return full balance");
    await back();
  });

  await check("p07-full-balance-fills-amount", async () => {
    await phoneTop();
    await scrollFind(/^Balance Check/);
    await tapInCard(/^Balance Check/, "Payments & refund");
    await find("Booking details & payments", 20000);
    await scrollTap("Full balance — Rs. 3,200.00");
    await find(/^3200\.00$/, 10000);
  });

  await check("p08-changed-balance-asks-for-review", async () => {
    // Another staff member records Rs. 1,000 meanwhile.
    await callAs(clerk, "recordPayment", {tripId, bookingId: "balanceCheck",
      amountMinor: 100000, expectedPaidMinor: 0, method: "cash",
      reference: ""});
    await tapRecordButton();
    await tap("Record payment");
    await scrollFind(/balance changed from Rs\. 3,200\.00 to Rs\. 2,200\.00/);
    const b = await booking(tripId, "balanceCheck");
    if (b.paidMinor !== 100000) throw new Error("Paid " + b.paidMinor);
  });

  await check("p09-new-full-balance-recorded-once", async () => {
    await scrollTap("Full balance — Rs. 2,200.00");
    await tapRecordButton();
    await tap("Record payment");
    await waitFor(async () => (await booking(tripId, "balanceCheck"))
      .paidMinor === 2 * fare, "full balance recorded");
    const b = await booking(tripId, "balanceCheck");
    if (b.paymentStatus !== "paid" ||
        (await trip.ref.collection("bookings").doc("balanceCheck")
          .collection("payments").get()).size !== 2) {
      throw new Error("Saved " + b.paidMinor + " " + b.paymentStatus);
    }
    await scrollFind(/Payment saved/);
  });
} catch (e) {
  code = 1;
  if (!results.some((r) => r[0] === "FAIL")) console.log("ERROR", e.message);
}
console.log(results.map((r) => r.join(" ")).join("\n"));
process.exit(code);
