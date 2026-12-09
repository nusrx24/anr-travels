// Checks the ANDROID app on a real Android emulator (or USB phone) with
// adb: taps, typing, the system Back button, the keyboard, system bars, a
// small screen, opening the customer page/receipt in the phone's browser,
// and printing/sharing. Runs against the ISOLATED demo-check emulators
// (firebase.demo-check.json, a throwaway copy of .\demo-data); `adb
// reverse` maps the phone's 127.0.0.1 ports to them.
//
//   node android_check.mjs            (device: ANDROID_SERIAL or emulator-5554)
// Screenshots: e2e/screenshots/android/*.png
import {join} from "node:path";
import {fileURLToPath} from "node:url";
import {createRequire} from "node:module";
import {adb, back, find, launchFresh, nodes, otherAppInFront, scrollFind,
  scrollTap, screenshotsIn, shotTo, sleep, tap, tapInCard, typeInto}
  from "./adb_device.mjs";

const here = fileURLToPath(new URL(".", import.meta.url));
const shots = screenshotsIn("android");

// Admin SDK against the ISOLATED emulators only.
process.env.FIRESTORE_EMULATOR_HOST = "127.0.0.1:8186";
process.env.FIREBASE_AUTH_EMULATOR_HOST = "127.0.0.1:9199";
const require = createRequire(join(here, "..", "functions", "package.json"));
const {initializeApp} = require("firebase-admin/app");
const {getAuth} = require("firebase-admin/auth");
const {getFirestore} = require("firebase-admin/firestore");
initializeApp({projectId: "demo-anr-travels"});
const db = getFirestore();

const shot = (name) => shotTo(shots, name);

const results = [];
async function check(name, fn) {
  try {
    await fn();
    shot(name);
    results.push(["PASS", name]);
    console.log("PASS", name);
  } catch (e) {
    try {
      shot("FAILED-" + name);
    } catch {
      // ignore
    }
    results.push(["FAIL", name, e.message]);
    console.log("FAIL", name, "-", e.message);
    throw e;
  }
}

let code = 0;
try {
  const password = "Demo" + Math.random().toString(36).slice(2, 12);
  const owner = await getAuth().getUserByEmail("owner@anr-demo.test");
  await getAuth().updateUser(owner.uid, {password});
  launchFresh();

  await check("a10-sign-in-screen", async () => {
    await find("Staff sign in", 90000);
  });
  await check("a11-keyboard-open", async () => {
    await typeInto(/^Email/, "owner@anr-demo.test");
    // The keyboard is up: the Sign in button must still be reachable.
    await find("Sign in");
  });
  await check("a12-signed-in", async () => {
    await typeInto(/^Password/, password);
    adb("shell", "input", "keyevent", "KEYCODE_ENTER");
    await find(/^Good (morning|afternoon|evening)/, 60000);
  });
  await check("a13-trips", async () => {
    await tap(/^Trips/);
    await find("Eravur → Colombo");
    await tapInCard("Eravur → Colombo", "View opened trip");
    await scrollTap("Passenger bookings");
    await find(/37 of 45 seats available/);
  });
  await check("a14-seats-selected", async () => {
    await tap("Seat 03, available");
    await tap("Seat 04, available");
    await tap("Seat 08, available");
    await find("Seat 03, selected");
  });
  await check("a14b-genders-per-seat", async () => {
    // Mixed genders in one booking, each chosen on its own seat's row.
    await scrollFind(/^Passenger gender for seat 08/);
    await tapInCard(/^Passenger gender for seat 03/, "Female");
    await tapInCard(/^Passenger gender for seat 04/, "Male");
    await tapInCard(/^Passenger gender for seat 08/, "Female");
  });
  await check("a14c-remove-and-reselect-seat", async () => {
    // Remove seat 04 and choose it again: seats 03 and 08 keep their
    // values and 04 starts again at "Not specified" (checked when saved).
    await scrollTap("Seat 04, selected", {dir: "down"});
    await tap("Seat 04, available");
    await find("Seat 04, selected");
  });
  await check("a15-form-with-keyboard", async () => {
    await scrollTap(/^Passenger name/);
    adb("shell", "input", "text", "Ayesha%sFernando");
    await sleep(600);
    // The keyboard's "next" key moves on to the phone number.
    adb("shell", "input", "keyevent", "KEYCODE_ENTER");
    await sleep(800);
    adb("shell", "input", "text", "0775550123");
    await sleep(800);
  });
  await check("a16-booked", async () => {
    await back(); // closes the keyboard only
    await scrollTap("Confirm booking");
    await find(/Booking confirmed for Ayesha Fernando/, 60000);
    const b = (await db.collectionGroup("bookings")
      .where("passengerName", "==", "Ayesha Fernando").get()).docs[0];
    if (b.get("seats").join(",") !== "3,4,8") {
      throw new Error("Saved seats " + b.get("seats"));
    }
    const genders = JSON.stringify(b.get("seatGenders"));
    if (genders !== JSON.stringify({3: "female", 4: "unspecified",
      8: "female"})) {
      throw new Error("Saved genders " + genders);
    }
  });
  await check("a17-booking-details", async () => {
    await scrollTap("Payments & refund");
    await find("Booking details & payments");
    await find(/Passenger gender: Seat 03: Female · Seat 04: Not specified · Seat 08: Female/);
    await find(/Balance still to collect: Rs\. 4,800\.00/);
  });
  await check("a18-partial-payment", async () => {
    await scrollTap(/^Amount received/);
    adb("shell", "input", "text", "1000");
    await back(); // keyboard
    await scrollTap("Record payment received", {last: true});
    await tap("Record payment");
    await sleep(3000);
    // The confirmation is below the form on a phone.
    await scrollFind(/Payment saved/);
    const b = (await db.collectionGroup("bookings")
      .where("passengerName", "==", "Ayesha Fernando").get()).docs[0];
    if (b.get("paidMinor") !== 100000) {
      throw new Error("Saved payment " + b.get("paidMinor"));
    }
  });
  await check("a19-payment-sms", async () => {
    await scrollTap(/^Payment received · Simulated/);
    await find(/Thank you for your payment!/);
  });
  await check("a20-receipt-opens-in-browser", async () => {
    await tap("Open test customer page");
    // The phone's browser (Chrome or another default) opens the link from
    // the SMS (127.0.0.1:5000 → demo-check).
    await sleep(8000);
    if (!otherAppInFront()) throw new Error("The browser did not open");
    // The receipt itself must appear, not just a loading page.
    await find(/your payment/i, 60000);
    await find(/Rs\. 1,000\.00/, 20000);
    // Passenger gender is staff information: never on the customer page.
    if (nodes().some((n) => /gender|female|\bmale\b/i.test(n.label))) {
      throw new Error("The customer page shows passenger gender");
    }
  });
  await check("a21-back-to-app", async () => {
    await back();
    await sleep(1500);
    await find(/Booking details & payments|Payment received/, 20000);
  });
  await check("a22-back-navigation", async () => {
    await back(); // close message sheet if open
    await back(); // booking details → seat map
    await find(/Passenger bookings|Bookings on this trip/, 20000);
  });
  await check("a23-confirmation-print-share", async () => {
    await scrollTap("Payments & refund");
    await scrollTap("Booking confirmation");
    await find(/Reference/, 30000);
    await tap("Download PDF");
    await sleep(5000); // Android share sheet
  });
  await check("a24-share-sheet-back", async () => {
    await back();
    await find(/Reference/, 20000);
  });
  await check("a25-print-dialog", async () => {
    await tap("Print");
    await sleep(6000); // Android print dialog
    const top = adb("shell", "dumpsys", "activity", "activities");
    if (!/printspooler/i.test(top)) {
      throw new Error("The print dialog did not open");
    }
    await back();
  });
  await check("a26-small-screen", async () => {
    adb("shell", "wm", "size", "720x1280");
    await sleep(3000);
    await back();
    await find(/Booking details & payments|Passenger bookings/, 20000);
  });
} catch (e) {
  code = 1;
  // A failed step has already been reported; anything else is shown here.
  if (!results.some((r) => r[0] === "FAIL")) console.log("ERROR", e.message);
} finally {
  try {
    adb("shell", "wm", "size", "reset");
  } catch {
    // ignore
  }
}
console.log(results.map((r) => r.join(" ")).join("\n"));
process.exit(code);
