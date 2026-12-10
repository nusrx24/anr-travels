// Rehearses the 10-minute CUSTOMER DEMONSTRATION click by click in Chrome,
// on a throwaway copy of .\demo-data (isolated e2e emulators, nothing is
// exported). Screenshots: e2e/screenshots/demo-*.png.
//
// Build the demo app first (from anr_travels):
//   flutter build web -o build/web_demo_check --no-web-resources-cdn
//     --dart-define=USE_FIREBASE_EMULATORS=true --dart-define=DEMO_MODE=true
//     --dart-define=AUTH_EMULATOR_PORT=9199
//     --dart-define=FIRESTORE_EMULATOR_PORT=8186
//     --dart-define=FUNCTIONS_EMULATOR_PORT=5101
//     --dart-define=ENABLE_SEMANTICS=true
// Then: cd e2e; npm run demo-rehearsal
import http from "node:http";
import {readFile, mkdir} from "node:fs/promises";
import {extname, join, normalize} from "node:path";
import {fileURLToPath} from "node:url";
import {chromium, webkit} from "playwright-core";
import {auth, db, newPassword, FUNCTIONS_URL} from "./common.mjs";

const here = fileURLToPath(new URL(".", import.meta.url));
const webRoot = join(here, "..", "build", "web_demo_check");
const shots = join(here, "screenshots");
const PORT = 7412;
const types = {".html": "text/html", ".js": "text/javascript",
  ".mjs": "text/javascript", ".json": "application/json",
  ".wasm": "application/wasm", ".css": "text/css", ".png": "image/png",
  ".otf": "font/otf", ".ttf": "font/ttf", ".ico": "image/x-icon"};
const server = http.createServer(async (req, res) => {
  const path = normalize(decodeURIComponent(req.url.split("?")[0]))
    .replace(/^([/\\])+/, "");
  const file = join(webRoot, path === "" ? "index.html" : path);
  if (!file.startsWith(webRoot)) return res.writeHead(403).end();
  try {
    res.writeHead(200, {"Content-Type": types[extname(file)] ||
      "application/octet-stream"}).end(await readFile(file));
  } catch {
    res.writeHead(200, {"Content-Type": "text/html"})
      .end(await readFile(join(webRoot, "index.html")));
  }
});
await new Promise((r) => server.listen(PORT, "127.0.0.1", r));
await mkdir(shots, {recursive: true});

// This copy of the demo data is thrown away afterwards: give the demo
// owner a random password for this run only (never shown or saved).
const password = newPassword();
const owner = await auth.getUserByEmail("owner@anr-demo.test");
await auth.updateUser(owner.uid, {password});

// REHEARSAL_BROWSER=webkit: the same steps in Safari's engine (a first
// pass for the owner's iPhone; the iPhone itself is checked by hand).
const browser = process.env.REHEARSAL_BROWSER === "webkit" ?
  await webkit.launch({headless: true}) :
  await chromium.launch({channel: "chrome", headless: true});
const context = await browser.newContext({viewport: {width: 1280,
  height: 1000}});
let page = await context.newPage();
const staffPage = page;
const passed = [];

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
async function chip(label) {
  const opts = label instanceof RegExp ? {} : {exact: true};
  const el = page.getByText(label, opts).or(page.getByLabel(label, opts))
    .first();
  await el.waitFor({timeout: 20000});
  await page.waitForTimeout(500);
  await el.click();
}
const navTab = (name) => {
  const label = new RegExp(`^${name}(\\s+Tab \\d of \\d)?$`);
  return page.getByText(label).or(page.getByLabel(label)).first();
};
async function type(label, value) {
  const box = page.getByRole("textbox", {name: label}).first();
  await box.waitFor({timeout: 20000});
  for (const delay of [30, 80, 150]) {
    await page.waitForTimeout(300);
    // Focus, not a pointer click: a click at a stale position could land
    // on a seat button after the page scrolled.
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
async function see(pattern, timeout = 30000) {
  const source = pattern instanceof RegExp ? pattern.source :
    pattern.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  await page.waitForFunction(([src, flg]) => {
    const parts = [document.body.innerText];
    for (const el of document.querySelectorAll("[aria-label]")) {
      parts.push(el.getAttribute("aria-label"));
    }
    for (const el of document.querySelectorAll("input, textarea")) {
      parts.push(el.value);
    }
    return new RegExp(src, flg).test(parts.join("\n"));
  }, [source, pattern instanceof RegExp ? pattern.flags : ""], {timeout});
}
async function scrollUntil(pattern, dy = 600) {
  const size = page.viewportSize();
  await page.mouse.move(size.width / 2, size.height / 2);
  for (let i = 0; i < 15; i++) {
    if (await page.getByText(pattern).or(page.getByLabel(pattern)).first()
      .count()) break;
    await page.mouse.wheel(0, dy);
    await page.waitForTimeout(400);
  }
  await see(pattern);
}
/** Scroll down until a BUTTON with this exact name can be clicked. */
async function scrollToButton(name) {
  const size = page.viewportSize();
  await page.mouse.move(size.width / 2, size.height / 2);
  for (let i = 0; i < 20; i++) {
    const b = page.getByRole("button", {name, exact: true}).first();
    const box = await b.boundingBox({timeout: 1000}).catch(() => null);
    if (box && box.y > 80 && box.y + box.height < size.height - 30) return;
    await page.mouse.wheel(0, 400);
    await page.waitForTimeout(500);
  }
}
let n = 0;
async function step(name, fn) {
  try {
    await fn();
    await page.screenshot({path: join(shots,
      `demo-${String(++n).padStart(2, "0")}-${name}.png`)});
    passed.push(name);
    console.log("PASS", name);
  } catch (e) {
    await page.screenshot({path: join(shots, `demo-FAILED-${name}.png`)})
      .catch(() => {});
    console.log("FAIL", name, "\n", e.message.split("\n")[0]);
    throw e;
  }
}
/** "Open test customer page" opens a new tab with the SMS's own link;
 *  here the emulator's page is reached directly (no hosting emulator). */
async function openCustomerPage(name, phone = false) {
  const [popup] = await Promise.all([context.waitForEvent("page"),
    click("Open test customer page")]);
  await popup.waitForLoadState().catch(() => {});
  const token = popup.url().split("#")[1];
  if (!/^[A-Za-z0-9_-]{22}$/.test(token ?? "")) {
    throw new Error("No customer link in " + popup.url());
  }
  if (phone) await popup.setViewportSize({width: 390, height: 844});
  await popup.goto(`${FUNCTIONS_URL}/customerPage/#${token}`);
  page = popup;
  return async () => {
    await popup.close();
    page = staffPage;
  };
}

let exitCode = 0;
try {
  await page.goto(`http://127.0.0.1:${PORT}/`);
  for (let i = 0; i < 20; i++) {
    if (await page.getByRole("textbox", {name: "Email"}).count()) break;
    const ph = page.locator("flt-semantics-placeholder");
    if (await ph.count()) await ph.first().click({force: true}).catch(() => {});
    await page.waitForTimeout(500);
  }

  await step("sign-in", async () => {
    await type("Email", "owner@anr-demo.test");
    await type("Password", password);
    await click("Sign in");
    await see(/Good (morning|afternoon|evening)/);
  });

  await step("choose-trip", async () => {
    await navTab("Trips").click();
    await see("Eravur → Colombo");
    await click("View opened trip");
    await click("Passenger bookings");
    await see(/37 of 45 seats available/);
  });

  await step("select-seats-and-book", async () => {
    // Seats first, while the page has not scrolled (the test reads seat
    // positions from the accessibility layer, which lags a scroll).
    await mouseClick("Seat 03, available");
    await mouseClick("Seat 04, available");
    await type("Passenger name", "Ayesha Fernando");
    await type("Phone number", "0775550123");
    await click("Confirm booking");
    await see(/Booking confirmed for Ayesha Fernando/);
    // The seats saved must be exactly the seats clicked.
    const saved = (await db.collectionGroup("bookings")
      .where("passengerName", "==", "Ayesha Fernando").get()).docs[0];
    if (saved.get("seats").join(",") !== "3,4") {
      throw new Error("Saved seats " + saved.get("seats") + ", clicked 03, 04");
    }
  });

  await step("open-booking-details", async () => {
    await scrollToButton("Payments & refund");
    await page.getByRole("button", {name: "Payments & refund", exact: true})
      .first().click();
    await see("Booking details & payments");
    await see("Ayesha Fernando");
    await see("Balance still to collect: Rs. 3,200.00");
  });

  await step("preview-simulated-sms", async () => {
    await scrollUntil("Text messages (1)");
    await chip(/^Booking confirmation · Simulated/);
    await see("Booking confirmed!");
    await see("Bookings: 077 93 93 967 / 076 01 62 610");
    await see("Simulated only: no text message was sent to the passenger.");
  });

  await step("customer-page-from-sms", async () => {
    const back = await openCustomerPage("confirmation", true);
    await see("DEMONSTRATION");
    await see("CONFIRMED");
    await see("Ayesha Fernando");
    await see(/Bookings: 077 93 93 967 \/ 076 01 62 610/);
    await see("CITY OF ERAVUR");
    await page.screenshot({path: join(shots, "demo-customer-page-phone.png"),
      fullPage: true});
    await back();
    await click("Close");
  });

  await step("record-partial-payment", async () => {
    await scrollUntil("Amount received (Rs.)", -600);
    await type("Amount received (Rs.)", "1000");
    await click("Record payment received");
    await click("Record payment");
    await see(/Payment saved/);
    await see("Balance still to collect: Rs. 2,200.00");
  });

  await step("receipt-on-customer-page", async () => {
    await scrollUntil("Text messages (2)");
    await chip(/^Payment received · Simulated/);
    await see("Thank you for your payment!");
    const back = await openCustomerPage("payment", true);
    await see(/your payment/i);
    await see("Rs. 1,000.00");
    await see(/Balance after this payment: Rs\. 2,200\.00/);
    await page.screenshot({path: join(shots, "demo-receipt-phone.png"),
      fullPage: true});
    await back();
    await click("Close");
  });

  await step("record-full-payment", async () => {
    await scrollUntil("Amount received (Rs.)", -600);
    await type("Amount received (Rs.)", "2200");
    await click("Record payment received");
    await click("Record payment");
    await see(/Payment saved/);
    await see("Fully paid", 10000);
    await page.goBack();
  });

  await step("cancel-and-release-seats", async () => {
    await scrollToButton("Cancel booking");
    await page.getByRole("button", {name: "Cancel booking", exact: true})
      .first().click();
    await see(/Full refund due: Rs. 3,200.00/);
    await type("Cancellation reason (required)", "Customer cannot travel");
    await click("Cancel entire booking");
    await see(/Refund pending: return Rs. 3,200.00/);
    // Seats 3 and 4 are free again (8 sample seats remain booked).
    const trip = (await db.collectionGroup("bookings")
      .where("passengerName", "==", "Ayesha Fernando").get()).docs[0]
      .ref.parent.parent;
    const held = (await trip.collection("seat_reservations").get()).docs
      .map((d) => d.id);
    if (held.includes("3") || held.includes("4") || held.length !== 8) {
      throw new Error("Seats still held: " + held.join(","));
    }
  });

  await step("record-refund", async () => {
    // Bookings tab → Refund pending: the passenger who is owed money.
    for (let i = 0; i < 4 && await navTab("Bookings").count() === 0; i++) {
      await page.goBack();
      await page.waitForTimeout(800);
    }
    await navTab("Bookings").click();
    await chip("Refund pending");
    await see("Ayesha Fernando");
    await click("Details & record refund");
    await see("Ayesha Fernando");
    await click("Return full balance");
    await page.getByRole("checkbox").first().click();
    await click("Record Rs. 3,200.00 returned");
    await see(/Refunded in full: Rs. 3,200.00/);
    await page.goBack();
  });

  await step("staff-activity", async () => {
    for (let i = 0; i < 4 && await navTab("More").count() === 0; i++) {
      await page.goBack();
      await page.waitForTimeout(800);
    }
    await navTab("More").click();
    await chip("Activity History");
    await see("Booking activity by all staff");
    await see("ANR Owner (demo) cancelled this booking");
    await page.goBack();
  });

  await step("daily-totals", async () => {
    await navTab("More").click();
    await chip("Reports");
    await see("Basis: PAYMENT AND REFUND DATES");
    await see(/Received \(\d+ payments\)/);
    await see("Net collected (received − returned)");
  });
  console.log(`DEMO REHEARSAL: ${passed.length} steps passed`);
} catch {
  exitCode = 1;
} finally {
  await browser.close();
  server.close();
}
process.exit(exitCode);
