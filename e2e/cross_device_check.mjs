// TWO devices, ONE set of demo data. The Android app (emulator or USB
// phone, via adb) and the desktop app in Chrome (Playwright) are signed in
// at the same time as two different staff members, against the ISOLATED
// demo-check emulators (firebase.demo-check.json: a throwaway copy of
// .\demo-data; the desktop app is build/web_demo_check, served by the
// hosting emulator on 5050). Checks that:
//   - both devices show the same trip and the same free seats;
//   - a seat booked on one device turns "booked" on the other WITHOUT
//     pressing Refresh, in both directions, with its M/F marker (passenger
//     gender, staff information); older bookings show no marker;
//   - a seat someone is still selecting is removed from their selection
//     when it is booked elsewhere;
//   - pressing Confirm on both devices at the same moment books the seat
//     ONCE (the server decides; the other device is told "Not booked");
//   - a cancellation frees the seat on the other device, and rebooking it
//     never shows the previous passenger's marker.
//
//   ..\scripts\android-check.ps1 -Check cross-device [-Device <serial>]
// Screenshots: e2e/screenshots/cross-device/*.png
import {join} from "node:path";
import {randomBytes} from "node:crypto";
import {fileURLToPath} from "node:url";
import {createRequire} from "node:module";
import {chromium} from "playwright-core";
import {webApp} from "./web_app.mjs";
import {adb, adbAsync, back, find, launchFresh, scrollFind, scrollTap,
  screenshotsIn, shotTo, sleep, swipe, tap, tapInCard, typeInto}
  from "./adb_device.mjs";

const here = fileURLToPath(new URL(".", import.meta.url));
const shots = screenshotsIn("cross-device");

// Admin SDK against the ISOLATED emulators only.
process.env.FIRESTORE_EMULATOR_HOST = "127.0.0.1:8186";
process.env.FIREBASE_AUTH_EMULATOR_HOST = "127.0.0.1:9199";
const require = createRequire(join(here, "..", "functions", "package.json"));
const {initializeApp} = require("firebase-admin/app");
const {getAuth} = require("firebase-admin/auth");
const {getFirestore} = require("firebase-admin/firestore");
initializeApp({projectId: "demo-anr-travels"});
const db = getFirestore();
const auth = getAuth();

// ---- the desktop app in Chrome ----
const browser = await chromium.launch({channel: "chrome", headless: true});
const page = await (await browser.newContext({viewport: {width: 1280,
  height: 1000}})).newPage();
const web = webApp(page);
const button = (name) => page.getByRole("button", {name, exact: true})
  .first();
async function click(name) {
  await button(name).waitFor({timeout: 20000});
  await page.waitForTimeout(500);
  await button(name).click();
}
/** Click where the button is drawn, like a person with a mouse. */
async function mouseClick(name) {
  await button(name).waitFor({timeout: 20000});
  await page.waitForTimeout(500);
  const b = await button(name).boundingBox();
  await page.mouse.click(b.x + b.width / 2, b.y + b.height / 2);
  await page.waitForTimeout(600);
}
async function type(label, value) {
  const box = page.getByRole("textbox", {name: label}).first();
  await box.waitFor({timeout: 20000});
  for (const delay of [30, 80, 150]) {
    await page.waitForTimeout(300);
    await box.focus();
    await page.waitForTimeout(200);
    await page.keyboard.press("Control+A");
    await page.keyboard.press("Backspace");
    await page.keyboard.type(value, {delay});
    const actual = await page.evaluate(() => document.activeElement?.value);
    if (actual === value) return;
  }
  throw new Error(`Could not type into "${label}".`);
}
/** Everything a person can read on the desktop page. */
const desktopText = () => page.evaluate(() => {
  const parts = [document.body.innerText];
  for (const el of document.querySelectorAll("[aria-label]")) {
    parts.push(el.getAttribute("aria-label"));
  }
  return parts.join("\n");
});
async function see(pattern, timeout = 30000) {
  const source = pattern instanceof RegExp ? pattern.source :
    pattern.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  await page.waitForFunction((src) => {
    const parts = [document.body.innerText];
    for (const el of document.querySelectorAll("[aria-label]")) {
      parts.push(el.getAttribute("aria-label"));
    }
    return new RegExp(src).test(parts.join("\n"));
  }, source, {timeout});
}
/** Back to the seat map at the top of the page (the form is below it). */
async function desktopTop() {
  const size = page.viewportSize();
  await page.mouse.move(size.width / 2, size.height / 2);
  await page.mouse.wheel(0, -5000);
  await page.waitForTimeout(1200);
}
/** Book one seat on the laptop; `gender` "Male"/"Female" (optional). */
async function desktopBook(seat, name, phone, gender) {
  await desktopTop();
  await mouseClick(`Seat ${seat}, available`);
  if (gender) await web.clickWithin(`Passenger gender for seat ${seat}`, gender);
  await type("Passenger name", name);
  await type("Phone number", phone);
  await click("Confirm booking");
  await see(new RegExp(`Booking confirmed for ${name}`));
}

// ---- the Android app ----
async function phoneTop() {
  for (let i = 0; i < 4; i++) {
    swipe("down");
    await sleep(700);
  }
  await sleep(1200);
}
/** Scroll seat `n` into view (in any state), then wait for `label`
 *  ("Seat 09, booked") — the change made on the other device. */
async function phoneSeat(n, label, timeout = 20000) {
  await scrollFind(new RegExp(`^Seat ${n},`));
  await find(label, timeout);
}
/** Seat, optional gender, name, phone (keyboard "next" moves from name
 *  to phone). */
async function phoneFill(seat, name, phone, gender) {
  await phoneTop();
  await scrollTap(`Seat ${seat}, available`);
  await find(`Seat ${seat}, selected`);
  if (gender) {
    await tapInCard(new RegExp(`^Passenger gender for seat ${seat}`), gender);
  }
  await scrollTap(/^Passenger name/);
  adb("shell", "input", "text", name.replace(/ /g, "%s"));
  await sleep(600);
  adb("shell", "input", "keyevent", "KEYCODE_ENTER"); // → Phone number
  await sleep(800);
  adb("shell", "input", "text", phone);
  await sleep(800);
  await back(); // closes the keyboard only
}

const trip = {};
/** Active bookings holding `seat` on the demo trip (server truth). */
async function holders(seat) {
  const all = await db.collection("trips").doc(trip.id).collection("bookings")
    .where("status", "==", "confirmed").get();
  return all.docs.filter((d) => d.get("seats").includes(seat));
}
async function waitFor(fn, what, timeout = 30000) {
  const end = Date.now() + timeout;
  for (;;) {
    if (await fn()) return;
    if (Date.now() > end) throw new Error("Timed out: " + what);
    await sleep(500);
  }
}

const results = [];
async function check(name, fn) {
  try {
    await fn();
    shotTo(shots, name + "-phone");
    await page.screenshot({path: join(shots, name + "-laptop.png")});
    results.push(["PASS", name]);
    console.log("PASS", name);
  } catch (e) {
    try {
      shotTo(shots, "FAILED-" + name + "-phone");
      await page.screenshot({path: join(shots, "FAILED-" + name +
        "-laptop.png")});
    } catch {
      // ignore
    }
    results.push(["FAIL", name, e.message.split("\n")[0]]);
    console.log("FAIL", name, "-", e.message.split("\n")[0]);
    throw e;
  }
}

let code = 0;
try {
  // This copy of the demo data is thrown away afterwards: random passwords
  // for this run only (never shown or saved).
  const password = randomBytes(12).toString("hex");
  for (const email of ["owner@anr-demo.test", "clerk@anr-demo.test"]) {
    await auth.updateUser((await auth.getUserByEmail(email)).uid, {password});
  }
  launchFresh();

  await check("x01-both-signed-in", async () => {
    // Phone: the booking clerk. Laptop: the owner.
    await find("Staff sign in", 90000);
    await typeInto(/^Email/, "clerk@anr-demo.test");
    await typeInto(/^Password/, password);
    adb("shell", "input", "keyevent", "KEYCODE_ENTER");
    await page.goto("http://127.0.0.1:5050/");
    for (let i = 0; i < 20; i++) {
      if (await page.getByRole("textbox", {name: "Email"}).count()) break;
      const ph = page.locator("flt-semantics-placeholder");
      if (await ph.count()) await ph.first().click({force: true})
        .catch(() => {});
      await page.waitForTimeout(500);
    }
    await type("Email", "owner@anr-demo.test");
    await type("Password", password);
    await click("Sign in");
    await see(/Good (morning|afternoon|evening)/);
    await find(/^Good (morning|afternoon|evening)/, 60000);
  });

  await check("x02-same-trip-same-seats", async () => {
    await tap(/^Trips/);
    await find("Eravur → Colombo");
    await tapInCard("Eravur → Colombo", "Book seats");
    await find(/37 of 45 seats available/, 30000);
    // A booking made before gender existed: no marker.
    await phoneSeat("05", "Seat 05, booked");
    await web.tab("Trips").click();
    await see("Eravur → Colombo");
    await web.clickWithin("Eravur → Colombo", "Book seats");
    await see(/37 of 45 seats available/);
    // The same departure on both screens.
    const departs = /Departs [^)\n]*\)/;
    const onPhone = departs.exec((await find(/(^|\n)Departs /)).label)[0];
    const onLaptop = departs.exec(await desktopText())?.[0];
    if (onPhone !== onLaptop) {
      throw new Error(`Different trips: "${onPhone}" / "${onLaptop}"`);
    }
  });

  await check("x03-laptop-books-phone-sees-it", async () => {
    await desktopBook("09", "Laptop Customer", "0775550109", "Female");
    trip.id = (await db.collectionGroup("bookings")
      .where("passengerName", "==", "Laptop Customer").get()).docs[0]
      .ref.parent.parent.id;
    // No Refresh pressed on the phone; the F marker comes with the seat.
    await phoneSeat("09", "Seat 09, booked, female passenger");
    await phoneTop(); // the count is in the header
    await find(/36 of 45 seats available/, 10000);
  });

  await check("x04-phone-books-laptop-sees-it", async () => {
    await phoneFill("10", "Phone Customer", "0775550110", "Male");
    await scrollTap("Confirm booking");
    // Let the server answer first; the message is just below the button.
    await waitFor(async () => (await holders(10)).length > 0, "seat 10");
    await sleep(1500);
    await scrollFind(/Booking confirmed for Phone Customer/, {tries: 4});
    const saved = await holders(10);
    if (saved.length !== 1 || saved[0].get("passengerName") !==
        "Phone Customer" || saved[0].get("phone") !== "+94775550110") {
      throw new Error("Seat 10 saved as " + JSON.stringify(saved.map((d) =>
        [d.get("passengerName"), d.get("phone")])));
    }
    await desktopTop();
    await see("Seat 10, booked, male passenger", 20000);
    await see(/35 of 45 seats available/, 10000);
  });

  await check("x05-seat-taken-while-selecting", async () => {
    await phoneTop();
    await scrollTap("Seat 11, available");
    await find("Seat 11, selected");
    await desktopBook("11", "Laptop Second", "0775550111");
    await phoneSeat("11", "Seat 11, booked");
    await scrollFind(/Seat 11 has just been booked elsewhere/, {tries: 6});
    await scrollFind(/^Selected seats: none/, {tries: 4, dir: "down"});
  });

  await check("x06-same-seat-same-moment", async () => {
    await phoneFill("13", "Race Phone", "0775550113");
    const phoneButton = await scrollFind("Confirm booking");
    await desktopTop();
    await mouseClick("Seat 13, available");
    await type("Passenger name", "Race Laptop");
    await type("Phone number", "0775550123");
    await button("Confirm booking").scrollIntoViewIfNeeded();
    await page.waitForTimeout(800);
    const b = await button("Confirm booking").boundingBox();
    // adb needs ~0.2 s to start a tap: give the laptop the same delay.
    await Promise.all([
      adbAsync("shell", "input", "tap", String(Math.round(phoneButton.x)),
        String(Math.round(phoneButton.y))),
      sleep(200).then(() => page.mouse.click(b.x + b.width / 2,
        b.y + b.height / 2)),
    ]);
    await waitFor(async () => (await holders(13)).length > 0, "seat 13");
    await sleep(8000); // both answers are in
    const won = await holders(13);
    const raced = (await db.collection("trips").doc(trip.id)
      .collection("bookings").where("passengerName", "in",
        ["Race Phone", "Race Laptop"]).get()).size;
    const seat = await db.collection("trips").doc(trip.id)
      .collection("seat_reservations").doc("13").get();
    if (won.length !== 1 || raced !== 1 ||
        seat.get("bookingId") !== won[0].id) {
      throw new Error(`Seat 13: ${won.length} active bookings, ${raced} ` +
        "saved in the race");
    }
    const winner = won[0].get("passengerName");
    trip.raceWinner = winner;
    // The other device says so (server answer or live update).
    const refused = /Not booked: One or more selected seats are already booked|Seat 13 has just been booked elsewhere|Select seats, enter a name/;
    if (winner === "Race Phone") {
      await see(refused, 20000);
    } else {
      await scrollFind(refused, {tries: 4});
    }
    await phoneTop();
    await phoneSeat("13", "Seat 13, booked");
    console.log(`  same moment: "${winner}" got seat 13; the other ` +
      "device was refused");
  });

  await check("x07-cancel-frees-seat-on-phone", async () => {
    // The newest active booking (seat 13) is the first card on the laptop.
    const race = (await holders(13))[0];
    await desktopTop();
    for (let i = 0; i < 20; i++) {
      const box = await button("Cancel booking").boundingBox({timeout: 1000})
        .catch(() => null);
      if (box && box.y > 80 && box.y + box.height < 970) break;
      await page.mouse.wheel(0, 400);
      await page.waitForTimeout(500);
    }
    await click("Cancel booking");
    await see(/Cancel this entire booking\?/);
    await type("Cancellation reason (required)", "Customer cannot travel");
    await click("Cancel entire booking");
    await waitFor(async () => (await race.ref.get()).get("status") ===
      "cancelled", "cancellation");
    await phoneTop();
    await phoneSeat("13", "Seat 13, available");
    await phoneTop(); // the count is in the header
    await find(/34 of 45 seats available/, 10000);
  });

  await check("x08-cancel-rebook-clears-marker", async () => {
    // Cancel the female passenger's booking (seat 09) on the laptop; the
    // phone rebooks seat 09 without a gender: no old marker may remain.
    const first = (await holders(9))[0];
    await web.clickInCard("Laptop Customer", "Cancel booking");
    await see(/Cancel this entire booking\?/);
    await type("Cancellation reason (required)", "Changed plans");
    await click("Cancel entire booking");
    await waitFor(async () => (await first.ref.get()).get("status") ===
      "cancelled", "cancellation");
    await phoneTop();
    await phoneSeat("09", "Seat 09, available");
    await phoneFill("09", "Rebook Customer", "0775550190");
    await scrollTap("Confirm booking");
    await waitFor(async () => (await holders(9)).length > 0, "seat 09");
    await sleep(1500);
    await scrollFind(/Booking confirmed for Rebook Customer/, {tries: 4});
    await desktopTop();
    await see(/Seat 09, booked(?:\n|$)/, 20000);
    if (/Seat 09, booked, (fe)?male/.test(await desktopText())) {
      throw new Error("The cancelled passenger's marker is still shown");
    }
    await phoneTop();
    await phoneSeat("09", "Seat 09, booked");
  });

  await check("x09-server-records-consistent", async () => {
    const ref = db.collection("trips").doc(trip.id);
    const seats = (await ref.collection("seat_reservations").get()).docs;
    const active = (await ref.collection("bookings")
      .where("status", "==", "confirmed").get()).docs;
    const owner = new Map();
    for (const b of active) {
      for (const s of b.get("seats")) {
        if (owner.has(s)) throw new Error(`Seat ${s} sold twice`);
        owner.set(s, b.id);
      }
    }
    if (seats.length !== owner.size || seats.some((s) =>
      owner.get(s.get("seatNumber")) !== s.get("bookingId"))) {
      throw new Error("Seat locks and active bookings disagree");
    }
    if (seats.length !== 11) throw new Error(`${seats.length} seats held`);
    // Each seat lock carries its own passenger's gender (or none).
    const gender = (n) => seats.find((s) => s.id === String(n))?.get("gender");
    if (gender(9) !== "unspecified" || gender(10) !== "male" ||
        gender(5) !== undefined) {
      throw new Error(`Seat genders 09=${gender(9)} 10=${gender(10)} ` +
        `05=${gender(5)}`);
    }
  });
} catch (e) {
  code = 1;
  // A failed step has already been reported; anything else is shown here.
  if (!results.some((r) => r[0] === "FAIL")) console.log("ERROR", e.message);
} finally {
  await browser.close().catch(() => {});
}
console.log(results.map((r) => r.join(" ")).join("\n"));
process.exit(code);
