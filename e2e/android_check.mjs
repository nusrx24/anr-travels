// Checks the ANDROID app on a real Android emulator (or USB phone) with
// adb: taps, typing, the system Back button, the keyboard, system bars, a
// small screen, opening the customer page/receipt in the phone's browser,
// and printing/sharing. Runs against the ISOLATED demo-check emulators
// (firebase.demo-check.json, a throwaway copy of .\demo-data); `adb
// reverse` maps the phone's 127.0.0.1 ports to them.
//
//   node android_check.mjs            (device: emulator-5554)
// Screenshots: e2e/screenshots/android/*.png
import {execFileSync} from "node:child_process";
import {mkdirSync} from "node:fs";
import {join} from "node:path";
import {fileURLToPath} from "node:url";
import {createRequire} from "node:module";

const here = fileURLToPath(new URL(".", import.meta.url));
const shots = join(here, "screenshots", "android");
mkdirSync(shots, {recursive: true});
const ADB = process.env.ADB ||
  "C:/Users/Nusair/AppData/Local/Android/Sdk/platform-tools/adb.exe";
const DEVICE = process.env.ANDROID_SERIAL || "emulator-5554";
const PKG = "com.example.anr_travels";

const adb = (...args) => execFileSync(ADB, ["-s", DEVICE, ...args],
  {encoding: "utf8", maxBuffer: 64 << 20, stdio: ["ignore", "pipe", "pipe"]});
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// Admin SDK against the ISOLATED emulators only.
process.env.FIRESTORE_EMULATOR_HOST = "127.0.0.1:8186";
process.env.FIREBASE_AUTH_EMULATOR_HOST = "127.0.0.1:9199";
const require = createRequire(join(here, "..", "functions", "package.json"));
const {initializeApp} = require("firebase-admin/app");
const {getAuth} = require("firebase-admin/auth");
const {getFirestore} = require("firebase-admin/firestore");
initializeApp({projectId: "demo-anr-travels"});
const db = getFirestore();

/** The phone's 127.0.0.1 → this computer's isolated demo-check ports. */
function reversePorts() {
  adb("reverse", "--remove-all");
  for (const [phone, host] of [[9099, 9199], [8085, 8186], [5001, 5101],
    [5000, 5050]]) {
    adb("reverse", `tcp:${phone}`, `tcp:${host}`);
  }
}

/** Accessibility nodes on screen: text/desc, bounds centre. */
function nodes() {
  let xml;
  try {
    adb("shell", "rm", "-f", "/sdcard/anr_ui.xml");
    adb("shell", "uiautomator", "dump", "/sdcard/anr_ui.xml");
    xml = adb("shell", "cat", "/sdcard/anr_ui.xml");
  } catch {
    return []; // screen still changing (e.g. splash); try again
  }
  const out = [];
  const attr = (node, name) => (new RegExp(` ${name}="([^"]*)"`)
    .exec(node) || [])[1] || "";
  for (const node of xml.match(/<node [^>]*>/g) || []) {
    const label = (attr(node, "text") || attr(node, "content-desc") ||
      attr(node, "hint")).replace(/&#10;/g, "\n").replace(/&amp;/g, "&")
      .replace(/&quot;/g, "\"");
    const m = /\[(\d+),(\d+)\]\[(\d+),(\d+)\]/.exec(attr(node, "bounds"));
    if (!label || !m) continue;
    out.push({label, x: (+m[1] + +m[3]) / 2, y: (+m[2] + +m[4]) / 2,
      top: +m[2], bottom: +m[4]});
  }
  return out;
}
const matches = (n, what) => what instanceof RegExp ? what.test(n.label) :
  n.label === what || n.label.split("\n")[0] === what;
async function find(what, timeout = 30000) {
  const end = Date.now() + timeout;
  for (;;) {
    const hit = nodes().find((n) => matches(n, what));
    if (hit) return hit;
    if (Date.now() > end) throw new Error("Not on screen: " + what);
    await sleep(1000);
  }
}
async function tap(what) {
  const n = await find(what);
  adb("shell", "input", "tap", String(Math.round(n.x)),
    String(Math.round(n.y)));
  await sleep(1200);
}
/** Scroll (swipe up) until `what` is on screen, then tap it. */
async function scrollTap(what, {last = false, tries = 10} = {}) {
  for (let i = 0; i < tries; i++) {
    // last: a button below a heading with the same words.
    const all = nodes().filter((n) => matches(n, what));
    const hit = last ? all.pop() : all[0];
    if (hit && hit.bottom < 2330 && hit.top > 360) {
      adb("shell", "input", "tap", String(Math.round(hit.x)),
        String(Math.round(hit.y)));
      await sleep(1200);
      return;
    }
    adb("shell", "input", "swipe", "540", "1700", "540", "900", "400");
    await sleep(900);
  }
  throw new Error("Could not scroll to: " + what);
}
async function typeInto(what, text) {
  await tap(what);
  // `input text` needs spaces as %s.
  adb("shell", "input", "text", text.replace(/ /g, "%s"));
  await sleep(800);
}
function shot(name) {
  adb("shell", "screencap", "-p", "/sdcard/anr_shot.png");
  adb("pull", "/sdcard/anr_shot.png", join(shots, name + ".png"));
}
const back = async () => {
  adb("shell", "input", "keyevent", "KEYCODE_BACK");
  await sleep(1500);
};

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
  reversePorts();
  adb("shell", "wm", "size", "reset");
  adb("shell", "am", "force-stop", PKG);
  adb("shell", "pm", "clear", PKG);
  adb("shell", "monkey", "-p", PKG, "-c",
    "android.intent.category.LAUNCHER", "1");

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
    await find(/Welcome to ANR/, 60000);
  });
  await check("a13-trips", async () => {
    await tap(/^Trips/);
    await find("Eravur → Colombo");
    await tap("View opened trip");
    await scrollTap("Passenger bookings");
    await find(/37 of 45 seats available/);
  });
  await check("a14-seats-selected", async () => {
    await tap("Seat 03, available");
    await tap("Seat 04, available");
    await find("Seat 03, selected");
  });
  await check("a15-form-with-keyboard", async () => {
    await scrollTap(/^Passenger name/);
    adb("shell", "input", "text", "Ayesha%sFernando");
    await sleep(600);
    await tap(/^Phone number/);
    adb("shell", "input", "text", "0775550123");
    await sleep(800);
  });
  await check("a16-booked", async () => {
    await back(); // closes the keyboard only
    await scrollTap("Confirm booking");
    await find(/Booking confirmed for Ayesha Fernando/, 60000);
    const b = (await db.collectionGroup("bookings")
      .where("passengerName", "==", "Ayesha Fernando").get()).docs[0];
    if (b.get("seats").join(",") !== "3,4") {
      throw new Error("Saved seats " + b.get("seats"));
    }
  });
  await check("a17-booking-details", async () => {
    await scrollTap("Payments & refund");
    await find("Booking details & payments");
    await find(/Balance still to collect: Rs\. 3,200\.00/);
  });
  await check("a18-partial-payment", async () => {
    await scrollTap(/^Amount received/);
    adb("shell", "input", "text", "1000");
    await back(); // keyboard
    await scrollTap("Record payment received", {last: true});
    await tap("Record payment");
    await find(/Payment saved/, 60000);
  });
  await check("a19-payment-sms", async () => {
    await scrollTap(/^Payment received · Simulated/);
    await find(/Thank you for your payment!/);
  });
  await check("a20-receipt-opens-in-browser", async () => {
    await tap("Open test customer page");
    // Chrome opens the link from the SMS (127.0.0.1:5000 → demo-check).
    await sleep(8000);
    const top = adb("shell", "dumpsys", "activity", "activities");
    if (!/com\.android\.chrome|org\.chromium/.test(top)) {
      throw new Error("The browser did not open");
    }
    // The receipt itself must appear, not just a loading page.
    await find(/your payment/i, 60000);
    await find(/Rs\. 1,000\.00/, 20000);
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
} catch {
  code = 1;
} finally {
  try {
    adb("shell", "wm", "size", "reset");
  } catch {
    // ignore
  }
}
console.log(results.map((r) => r.join(" ")).join("\n"));
process.exit(code);
