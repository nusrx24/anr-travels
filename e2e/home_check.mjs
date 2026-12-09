// Checks the live HOMEPAGE on the phone (adb) and the desktop (Chrome)
// against the ISOLATED demo-check emulators (a throwaway copy of
// .\demo-data). Expected figures are computed from the database with the
// homepage's own rules, so the check works at any time of day:
//   - today's bookings/seats, money received, balances still owed;
//   - the next departure and its free seats;
//   - Book seats → Trips, Find booking → Bookings, a departure's Book →
//     its seat map, the attention item → the trip; Home reloads after a
//     booking made from it;
//   - a booking clerk sees no money totals; desktop shows the same figures.
//
//   ..\scripts\android-check.ps1 -Check home -Device <serial>
// Screenshots: e2e/screenshots/home/*.png
import {join} from "node:path";
import {randomBytes} from "node:crypto";
import {fileURLToPath} from "node:url";
import {createRequire} from "node:module";
import {chromium} from "playwright-core";
import {adb, back, find, launchFresh, nodes, scrollFind, scrollTap,
  screenshotsIn, shotTo, sleep, swipe, tap, tapInCard, typeInto}
  from "./adb_device.mjs";
import {webApp} from "./web_app.mjs";

const here = fileURLToPath(new URL(".", import.meta.url));
const shots = screenshotsIn("home");
process.env.FIRESTORE_EMULATOR_HOST = "127.0.0.1:8186";
process.env.FIREBASE_AUTH_EMULATOR_HOST = "127.0.0.1:9199";
const require = createRequire(join(here, "..", "functions", "package.json"));
const {initializeApp} = require("firebase-admin/app");
const {getAuth} = require("firebase-admin/auth");
const {getFirestore, Timestamp} = require("firebase-admin/firestore");
initializeApp({projectId: "demo-anr-travels"});
const db = getFirestore();
const auth = getAuth();

const SL = 5.5 * 3600000;
const money = (minor) => "Rs. " + (minor / 100).toLocaleString("en-US",
  {minimumFractionDigits: 2, maximumFractionDigits: 2});
const clock = (ms) => new Date(ms + SL).toISOString().slice(11, 16);
const esc = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");

/** What the homepage should show now (same rules as the app). */
async function expected() {
  const now = Date.now();
  const day = new Date(now + SL).toISOString().slice(0, 10);
  const start = Date.parse(day + "T00:00:00Z") - SL;
  const today = (await db.collectionGroup("bookings")
    .where("departureDay", "==", day).where("status", "==", "confirmed")
    .get()).docs.filter((d) => d.get("testOnly") === true);
  const owed = today.filter((d) => d.get("totalMinor") > d.get("paidMinor") &&
    d.get("departureAt").toMillis() > now);
  let received = 0;
  for (const p of (await db.collectionGroup("payments")
    .where("recordedAt", ">=", Timestamp.fromMillis(start))
    .where("recordedAt", "<", Timestamp.fromMillis(start + 86400000))
    .get()).docs) received += p.get("amountMinor");
  const open = (await db.collection("trip_drafts")
    .where("status", "==", "open").get()).docs
    .filter((d) => d.get("departureAt").toMillis() > now)
    .sort((a, b) => a.get("departureAt").toMillis() -
      b.get("departureAt").toMillis());
  let next = null;
  if (open.length) {
    const trip = await db.collection("trips").doc(open[0].id).get();
    const held = (await trip.ref.collection("seat_reservations").get()).size;
    const dep = trip.get("departureAt").toMillis();
    next = {id: trip.id, route: trip.get("route").name, clock: clock(dep),
      today: new Date(dep + SL).toISOString().slice(0, 10) === day,
      free: trip.get("seatCount") - held, total: trip.get("seatCount")};
  }
  return {bookings: today.length,
    seats: today.reduce((n, d) => n + d.get("seats").length, 0),
    owed: owed.length,
    owedMinor: owed.reduce((n, d) => n + d.get("totalMinor") -
      d.get("paidMinor"), 0),
    received, next};
}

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
async function phoneTop() {
  for (let i = 0; i < 4; i++) {
    swipe("down");
    await sleep(700);
  }
  await sleep(1000);
}
async function signIn(email, password) {
  await find("Staff sign in", 90000);
  await typeInto(/^Email/, email);
  await typeInto(/^Password/, password);
  adb("shell", "input", "keyevent", "KEYCODE_ENTER");
  await find(/^Good (morning|afternoon|evening)/, 60000);
  await sleep(3000); // the homepage loads its figures
}
/** The homepage figures match the database. */
async function homeShows(e, {owner}) {
  await phoneTop();
  await scrollFind(new RegExp(`^Bookings\\n${e.bookings}\\n${e.seats} ` +
    "seats on today's departures"));
  if (owner) {
    await scrollFind(new RegExp(`^Received\\n${esc(money(e.received))}`));
  } else {
    if (nodes().some((n) => /^Received\n/.test(n.label))) {
      throw new Error("A clerk sees money totals");
    }
    await scrollFind(/Money totals are shown to staff who can view reports/);
  }
  if (e.owed > 0) {
    await scrollFind(new RegExp(`${e.owed} balances? to collect before ` +
      `today's departures\\n${esc(money(e.owedMinor))}`));
  }
}

let code = 0;
const browser = await chromium.launch({channel: "chrome", headless: true});
try {
  const password = randomBytes(12).toString("hex");
  for (const email of ["owner@anr-demo.test", "clerk@anr-demo.test"]) {
    await auth.updateUser((await auth.getUserByEmail(email)).uid, {password});
  }
  launchFresh();
  let e = await expected();

  await check("h01-owner-home-figures", async () => {
    await signIn("owner@anr-demo.test", password);
    await homeShows(e, {owner: true});
  });

  await check("h02-next-departure", async () => {
    if (!e.next) throw new Error("No open trip in the demo data");
    await scrollFind(new RegExp(`^${e.next.clock}\\n` +
      `${e.next.today ? "Today" : "(Tomorrow|\\w{3}, \\d+ \\w{3})"}\\n` +
      `${esc(e.next.route)}\\n.*\\n${e.next.free} of ${e.next.total} ` +
      "seats free"));
  });

  await check("h03-book-from-home-then-home-updates", async () => {
    // The departure's "Book" opens its seat map; a booking made there
    // shows on Home when coming back.
    const card = new RegExp(`^${e.next.clock}\\n.*\\n${esc(e.next.route)}`);
    await tapInCard(card, "Book");
    await find(/(^|\n)Departs /, 30000);
    const held = new Set((await db.collection("trips").doc(e.next.id)
      .collection("seat_reservations").get()).docs.map((d) => d.id));
    const layout = (await db.collection("trips").doc(e.next.id).get())
      .get("layout").cells.filter((n) => n > 0 && !held.has(String(n)));
    const seat = String(layout[0]).padStart(2, "0");
    await scrollTap(`Seat ${seat}, available`);
    await scrollTap(/^Passenger name/);
    adb("shell", "input", "text", "Home%sCheck");
    adb("shell", "input", "keyevent", "KEYCODE_ENTER");
    await sleep(600);
    adb("shell", "input", "text", "0775550177");
    await back(); // keyboard
    await scrollTap("Confirm booking");
    for (let i = 0; i < 40; i++) {
      if ((await db.collectionGroup("bookings")
        .where("passengerName", "==", "Home Check").get()).size) break;
      await sleep(500);
    }
    await sleep(1500);
    await back(); // seat map → Home (reloads)
    await sleep(3000);
    const before = e;
    e = await expected();
    if (before.next.today && e.bookings !== before.bookings + 1) {
      throw new Error(`Expected ${before.bookings + 1} bookings, ` +
        `database has ${e.bookings}`);
    }
    await homeShows(e, {owner: true});
  });

  await check("h04-attention-opens-trip", async () => {
    if (e.owed === 0) return; // nothing owed today
    await scrollTap(/balances? to collect before today's departures/);
    await find(/(^|\n)Departs /, 30000);
    await back();
    await phoneTop(); // Home keeps its scroll position
    await find(/^Good (morning|afternoon|evening)/, 20000);
  });

  await check("h05-book-seats-opens-trips", async () => {
    await phoneTop();
    await tap("Book seats");
    await find(/Upcoming trips first, soonest at the top/, 20000);
    await tap(/^Home\nTab 1 of 4/);
    await phoneTop(); // Home keeps its scroll position
    await find(/^Good (morning|afternoon|evening)/, 20000);
  });

  await check("h06-find-booking-opens-bookings", async () => {
    await phoneTop();
    await tap("Find booking");
    await find("Refund pending", 20000);
    await tap(/^Home\nTab 1 of 4/);
    await phoneTop(); // Home keeps its scroll position
    await find(/^Good (morning|afternoon|evening)/, 20000);
  });

  await check("h07-clerk-home-without-money", async () => {
    await phoneTop();
    await tap("Sign out");
    await signIn("clerk@anr-demo.test", password);
    await homeShows(await expected(), {owner: false});
    await phoneTop();
  });

  await check("h08-desktop-same-figures", async () => {
    const page = await (await browser.newContext({viewport: {width: 1440,
      height: 1000}})).newPage();
    const web = webApp(page);
    await web.signIn("http://127.0.0.1:5050/", "owner@anr-demo.test",
      password);
    const now = await expected();
    await web.see(new RegExp(`Bookings\\s+${now.bookings}\\s+${now.seats} ` +
      "seats on today's departures"));
    await web.see(new RegExp(`Received\\s+${esc(money(now.received))}`));
    await page.waitForTimeout(1500);
    await page.screenshot({path: join(shots, "h08-desktop-home.png")});
  });
} catch (err) {
  code = 1;
  if (!results.some((r) => r[0] === "FAIL")) console.log("ERROR", err.message);
} finally {
  await browser.close().catch(() => {});
}
console.log(results.map((r) => r.join(" ")).join("\n"));
process.exit(code);
