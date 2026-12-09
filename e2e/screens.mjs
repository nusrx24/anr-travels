// Screenshots of the main staff screens on the PHONE (adb) and the DESKTOP
// (Chrome, 1280×900), for before/after comparisons of the design. Runs on
// the ISOLATED demo-check emulators (a throwaway copy of .\demo-data):
// sign in → Trips → the first Eravur → Colombo trip → "Book seats" → two
// seats with passenger genders and the form filled → booking confirmed →
// booking details.
//
//   ..\scripts\android-check.ps1 -Check screens -Label after [-Device <serial>]
//   SCREENS_ONLY=desktop (or phone) runs one side only.
// Screenshots: e2e/screenshots/<label>/{phone,desktop}/*.png
import {join} from "node:path";
import {randomBytes} from "node:crypto";
import {fileURLToPath} from "node:url";
import {createRequire} from "node:module";
import {chromium} from "playwright-core";
import {adb, back, find, launchFresh, scrollFind, scrollTap, screenshotsIn,
  shotTo, sleep, swipe, tap, tapInCard, typeInto} from "./adb_device.mjs";
import {webApp} from "./web_app.mjs";

const label = process.argv[2] || "screens";
const only = process.env.SCREENS_ONLY || "";
const here = fileURLToPath(new URL(".", import.meta.url));
const phoneShots = screenshotsIn(join(label, "phone"));
const deskShots = screenshotsIn(join(label, "desktop"));

process.env.FIRESTORE_EMULATOR_HOST = "127.0.0.1:8186";
process.env.FIREBASE_AUTH_EMULATOR_HOST = "127.0.0.1:9199";
const require = createRequire(join(here, "..", "functions", "package.json"));
const {initializeApp} = require("firebase-admin/app");
const {getAuth} = require("firebase-admin/auth");
initializeApp({projectId: "demo-anr-travels"});
const auth = getAuth();

const browser = await chromium.launch({channel: "chrome", headless: true});
const page = await (await browser.newContext({viewport: {width: 1280,
  height: 900}})).newPage();
const web = webApp(page);
const deskShot = (name, fullPage = false) => page.screenshot({
  path: join(deskShots, name + ".png"), fullPage});
const phoneShot = (name) => shotTo(phoneShots, name);

let code = 0;
try {
  const password = randomBytes(12).toString("hex");
  const owner = await auth.getUserByEmail("owner@anr-demo.test");
  await auth.updateUser(owner.uid, {password});

  if (only !== "desktop") {
    launchFresh();
    await find("Staff sign in", 90000);
    phoneShot("01-sign-in");
    await typeInto(/^Email/, "owner@anr-demo.test");
    await typeInto(/^Password/, password);
    adb("shell", "input", "keyevent", "KEYCODE_ENTER");
    await find(/^Good (morning|afternoon|evening)/, 60000);
    phoneShot("02-home");
    await tap(/^Trips/);
    await find(/Eravur → Colombo/);
    await sleep(1500);
    phoneShot("03-trips");
    await tapInCard(/^Eravur → Colombo/, "Book seats");
    await find(/Seat 09, available/, 30000);
    await sleep(1000);
    phoneShot("04-seat-map");
    await scrollTap(/^Seat 09, available/);
    await scrollTap(/^Seat 10, available/);
    await scrollFind(/^Passenger gender for seat 10/);
    await tapInCard(/^Passenger gender for seat 09/, "Female");
    await tapInCard(/^Passenger gender for seat 10/, "Male");
    phoneShot("05-seats-and-genders");
    await scrollTap(/^Passenger name/);
    adb("shell", "input", "text", "Ayesha%sFernando");
    adb("shell", "input", "keyevent", "KEYCODE_ENTER");
    await sleep(600);
    adb("shell", "input", "text", "0775550123");
    await sleep(800);
    phoneShot("06-form-keyboard");
    await back(); // keyboard
    await scrollFind("Confirm booking");
    phoneShot("07-ready-to-confirm");
    await scrollTap("Confirm booking");
    await scrollFind(/Booking confirmed for Ayesha Fernando/, {tries: 4});
    phoneShot("08-booked");
    for (let i = 0; i < 5; i++) {
      swipe("down");
      await sleep(700);
    }
    await sleep(1000);
    await find(/^Seat 09, booked, female passenger/, 20000);
    phoneShot("09-seat-markers");
    await scrollTap("Payments & refund");
    await find("Booking details & payments");
    await sleep(1000);
    phoneShot("10-booking-details");
    swipe("up");
    await sleep(1500);
    phoneShot("11-booking-details-lower");
  }

  if (only !== "phone") {
    await web.signIn("http://127.0.0.1:5050/", "owner@anr-demo.test",
      password);
    await deskShot("02-home");
    await web.tab("Trips").click();
    await web.see("Eravur → Colombo");
    await page.waitForTimeout(1500);
    await deskShot("03-trips");
    await web.clickWithin("Eravur → Colombo", "Book seats");
    await web.see(/Seat 11, available/);
    await page.waitForTimeout(1200);
    await deskShot("04-seat-map");
    await web.mouseClick("Seat 11, available");
    await web.mouseClick("Seat 13, available");
    await web.clickWithin("Passenger gender for seat 11", "Male");
    await web.clickWithin("Passenger gender for seat 13", "Female");
    await web.type("Passenger name", "Kumar Selvam");
    await web.type("Phone number", "0775550145");
    await page.waitForTimeout(800);
    await deskShot("05-seats-genders-form");
    await web.click("Confirm booking");
    await web.see(/Booking confirmed for Kumar Selvam/);
    await web.see(/Seat 11, booked, male passenger/);
    await page.waitForTimeout(800);
    await deskShot("06-booked");
    // The newest booking is the first card, below the seat map.
    await web.scrollToButton("Payments & refund");
    await page.waitForTimeout(800);
    await deskShot("06b-booking-cards");
    await web.clickWithin("Kumar Selvam", "Payments & refund");
    await web.see("Booking details & payments");
    await web.see("Passenger gender: Seat 11: Male · Seat 13: Female");
    await page.waitForTimeout(1200);
    await deskShot("07-booking-details");
  }
  console.log(`SCREENS: saved to e2e/screenshots/${label}`);
} catch (e) {
  code = 1;
  console.log("ERROR", e.message.split("\n")[0]);
  try {
    if (only !== "desktop") phoneShot("FAILED");
    await deskShot("FAILED");
  } catch {
    // ignore
  }
} finally {
  await browser.close().catch(() => {});
}
process.exit(code);
