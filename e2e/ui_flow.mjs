// Drives the real Flutter web app in Chrome against the ISOLATED e2e
// emulators: sign-in → open trip → book → pay → cancel → refund → search.
//
// Build first (from anr_travels):
//   flutter build web -o build/web_e2e --no-web-resources-cdn
//     --dart-define=USE_FIREBASE_EMULATORS=true
//     --dart-define=AUTH_EMULATOR_PORT=9199
//     --dart-define=FIRESTORE_EMULATOR_PORT=8186
//     --dart-define=FUNCTIONS_EMULATOR_PORT=5101
//     --dart-define=ENABLE_SEMANTICS=true
// Then: cd e2e; npm run ui
import http from "node:http";
import {readFile, mkdir, writeFile} from "node:fs/promises";
import {extname, join, normalize} from "node:path";
import {fileURLToPath} from "node:url";
import {chromium} from "playwright-core";
import {db, createStaff, seedTripDraft, newPassword, Timestamp}
  from "./common.mjs";

const here = fileURLToPath(new URL(".", import.meta.url));
const webRoot = join(here, "..", "build", "web_e2e");
const shots = join(here, "screenshots");
const PORT = 7411;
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
    const body = await readFile(file);
    res.writeHead(200, {"Content-Type": types[extname(file)] ||
      "application/octet-stream"}).end(body);
  } catch {
    res.writeHead(200, {"Content-Type": "text/html"})
      .end(await readFile(join(webRoot, "index.html")));
  }
});
await new Promise((r) => server.listen(PORT, "127.0.0.1", r));
await mkdir(shots, {recursive: true});

const tag = Date.now().toString(36);
const email = `ui-owner-${tag}@e2e.test`;
const password = newPassword();
await createStaff(email, password,
  {active: true, role: "owner", name: "E2E Owner"});
const trip = await seedTripDraft("ui" + tag);
// An opened trip with a booking in the OLD format (no search fields), as if
// made before booking search existed. The backfill must make it searchable.
const legacyTrip = db.collection("trips").doc("e2e_legacy_" + tag);
await legacyTrip.set({
  status: "open", testOnly: true, fareMinor: 150000, seatCount: 4,
  seatNumbers: [1, 2, 3, 4], departureAt: Timestamp.fromMillis(
    Date.now() + 50 * 3600000),
  route: {name: "Eravur → Kandy (legacy)", stops: ["Eravur", "Kandy"]},
  bus: {registration: "LEGACY1", name: "Legacy", isAc: false},
  layout: {columns: 6, cells: [1, 2, 0, 3, 4, 0], seatCount: 4, revision: 1},
});
await legacyTrip.collection("bookings").doc("legacyBooking01").set({
  tripId: "e2e_legacy_" + tag, passengerName: "Legacy Passenger",
  phone: "+94775550000", seats: [2], status: "confirmed", totalMinor: 150000,
  paidMinor: 0, paymentStatus: "unpaid", testOnly: true, fingerprint: "old",
});
await legacyTrip.collection("seat_reservations").doc("2")
  .set({seatNumber: 2, bookingId: "legacyBooking01", testOnly: true});

const browser = await chromium.launch({channel: "chrome", headless: true});
const page = await browser.newPage({viewport: {width: 1280, height: 1000}});
const consoleErrors = [];
page.on("console", (m) => {
  if (m.type() === "error") consoleErrors.push(m.text());
});
let step = 0;
const passed = [];

async function snap(name) {
  await page.screenshot({path: join(shots,
    `${String(++step).padStart(2, "0")}-${name}.png`)});
}
// Exact names: e.g. "Search" must not match the "Clear search" button.
const button = (name) => page.getByRole("button", {name, exact: true})
  .first();
/** Segmented buttons and filter chips, matched by their exact text. */
async function chip(label) {
  const el = page.getByText(label, {exact: true})
    .or(page.getByLabel(label, {exact: true})).first();
  await el.waitFor({timeout: 20000});
  await page.waitForTimeout(500);
  await el.click();
}
/** A main navigation destination; Flutter names them e.g. "Trips Tab 2 of 4". */
const navTab = (name) => page.getByText(
  new RegExp(`^${name}\\s+Tab \\d of \\d$`)).first();
const text = (pattern) => page.getByText(pattern).first();
async function click(name) {
  await button(name).waitFor({timeout: 20000});
  // Let Flutter finish re-laying out (e.g. a list refresh) before clicking,
  // so the click cannot land on a control that has just moved.
  await page.waitForTimeout(500);
  await button(name).click();
}
async function type(label, value) {
  const box = page.getByRole("textbox", {name: label}).first();
  await box.waitFor({timeout: 20000});
  // Real keystrokes (Flutter ignores programmatic fills on some fields),
  // then read the field back: headless typing occasionally drops a key.
  let actual;
  for (const delay of [30, 80, 150]) {
    await page.waitForTimeout(300);
    await box.click();
    await page.waitForTimeout(200);
    await page.keyboard.press("Control+A");
    await page.keyboard.press("Backspace");
    if (value) await page.keyboard.type(value, {delay});
    actual = await page.evaluate(() =>
      document.activeElement && "value" in document.activeElement ?
        document.activeElement.value : null);
    if (actual === value) return;
  }
  throw new Error(`Could not type into "${label}" (field holds ${actual}).`);
}
/** Waits until text matching `pattern` is exposed anywhere on the page:
 *  visible text, accessibility labels or (selectable-text) input values. */
async function see(pattern, timeout = 30000) {
  const source = pattern instanceof RegExp ? pattern.source :
    pattern.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const flags = pattern instanceof RegExp ? pattern.flags : "";
  await page.waitForFunction(([src, flg]) => {
    const parts = [document.body.innerText];
    for (const el of document.querySelectorAll("[aria-label]")) {
      parts.push(el.getAttribute("aria-label"));
    }
    for (const el of document.querySelectorAll("input, textarea")) {
      parts.push(el.value);
    }
    return new RegExp(src, flg).test(parts.join("\n"));
  }, [source, flags], {timeout});
}
async function check(name, fn) {
  try {
    await fn();
    await snap(name);
    passed.push(name);
    console.log("PASS", name);
  } catch (e) {
    await snap("FAILED-" + name).catch(() => {});
    const exposed = await page.evaluate(() => [document.body.innerText,
      ...[...document.querySelectorAll("[aria-label]")]
        .map((el) => "[label] " + el.getAttribute("aria-label")),
      ...[...document.querySelectorAll("input, textarea")]
        .map((el) => "[value] " + el.value)].join("\n")).catch(() => "");
    await writeFile(join(shots, `FAILED-${name}.txt`), exposed);
    console.log("FAIL", name, "\n", e.message.split("\n")[0]);
    throw e;
  }
}

let exitCode = 0;
try {
  await page.goto(`http://127.0.0.1:${PORT}/`);
  // ENABLE_SEMANTICS normally exposes the accessibility tree; if Flutter
  // still shows its "Enable accessibility" placeholder, press it.
  for (let i = 0; i < 20; i++) {
    if (await page.getByRole("textbox", {name: "Email"}).count()) break;
    const placeholder = page.locator("flt-semantics-placeholder");
    if (await placeholder.count()) {
      await placeholder.first().click({force: true}).catch(() => {});
    }
    await page.waitForTimeout(500);
  }

  await check("sign-in", async () => {
    await type("Email", email);
    await type("Password", password);
    await click("Sign in");
    await see("Welcome to ANR");
  });

  await check("open-trip-from-review", async () => {
    await navTab("Trips").click();
    await click("Review and open bookings");
    await page.getByRole("checkbox").nth(0).click();
    await page.getByRole("checkbox").nth(1).click();
    await click("Open bookings — local test");
    await click("Passenger bookings");
    await see(/of 8 seats available/);
  });

  await check("book-two-seats", async () => {
    await click("01");
    await click("55");
    await type("Passenger name", "Fathima Rizna");
    await type("Phone number", "077 123 4567");
    await click("Confirm booking");
    await see(/Booking confirmed for Fathima Rizna/);
    await see(/6 of 8 seats available/);
  });

  await check("record-full-payment", async () => {
    await click("Payments & refund");
    await see("Balance still to collect: Rs. 3,200.00");
    await type("Amount received (Rs.)", "3200");
    await click("Record payment received");
    await click("Record payment");
    await see(/Payment saved/);
    await see("Fully paid", 10000);
    await see(/This booking is fully paid/);
    await page.goBack();
  });

  await check("cancel-paid-booking", async () => {
    await click("Cancel booking");
    await see(/Full refund due: Rs. 3,200.00/);
    await type("Cancellation reason (required)", "Passenger changed plans");
    await click("Cancel entire booking");
    await see(/Refund pending: return Rs. 3,200.00/);
    await see(/8 of 8 seats available/);
  });

  await check("rebook-released-seat", async () => {
    await click("01");
    await type("Passenger name", "Next Passenger");
    await type("Phone number", "0779998888");
    await click("Confirm booking");
    await see(/Booking confirmed for Next Passenger/);
  });

  await check("record-refund", async () => {
    await see(/1 active, 1 cancelled/);
    await click("Payments & record refund");
    await see("Fathima Rizna");
    await see("Remaining refund due");
    // Return part: opens the review dialog; nothing is recorded yet.
    await click("Return part");
    await see("Return part of the refund");
    await type("Amount returned (Rs.)", "1000");
    await see(/Will record Rs. 1,000.00 returned by cash/);
    await page.getByRole("checkbox").first().click();
    await click("Record Rs. 1,000.00 returned");
    await see(/Recorded Rs. 1,000.00 returned. Partially refunded: Rs. 1,000.00 returned, Rs. 2,200.00 still to return/);
    await see("Partially refunded");
  });

  await check("record-refund-full-balance", async () => {
    // Return full balance: prefilled with the remaining Rs. 2,200.00.
    await click("Return full balance");
    await see("Return the full remaining balance");
    await see(/Will record Rs. 2,200.00 returned by cash. Still to return after this: Rs. 0.00/);
    await page.getByRole("checkbox").first().click();
    await click("Record Rs. 2,200.00 returned");
    await see(/Refunded in full: Rs. 3,200.00/);
    await see("Refunds returned (2)");
    await see(/Rs. 2,200.00 returned · Cash/);
    await see(/Rs. 1,000.00 returned · Cash/);
    await see("Recorded by: E2E Owner");
    await page.goBack();
    await page.goBack();
    await see(/Refunded in full: Rs. 3,200.00/);
    await see(/7 of 8 seats available/);
  });

  await check("bookings-tab-search", async () => {
    // Go back only until the main navigation is showing again.
    for (let i = 0; i < 4 && await navTab("Bookings").count() === 0; i++) {
      await page.goBack();
      await page.waitForTimeout(800);
    }
    await navTab("Bookings").click();
    await see(/Showing 1 active booking/);
    await see("Next Passenger");
  });

  await check("search-update-finds-old-booking", async () => {
    await see("Older bookings are not searchable yet");
    await click("Update search");
    await see(/Search is up to date\. Checked \d+ trips; updated 1 older/);
    await see(/Showing 2 active bookings/);
    await see("Legacy Passenger");
    await see(/Eravur → Kandy \(legacy\)/);
  });

  await check("search-by-phone", async () => {
    await chip("Phone");
    await type("Phone number", "077 999 8888");
    await click("Search");
    await see(/Showing 1 active booking$/m);
    await see("Next Passenger");
  });

  await check("search-by-name-all-view-active-first", async () => {
    await chip("Name");
    await type("Passenger name", "rizna");
    await click("Search");
    await see(/No active bookings match/);
    await chip("All (active first)");
    await see("Cancelled history");
    await see("Fathima Rizna");
    await see(/Refunded in full: Rs. 3,200.00/);
  });

  await check("refund-pending-filter-empty-after-refund", async () => {
    await type("Passenger name", "");
    await chip("Refund pending");
    await see(/No refund-pending bookings yet/);
  });

  await check("open-details-from-result", async () => {
    await chip("Active");
    await chip("Reference");
    await type("Booking reference", "legacyBooking01");
    await click("Search");
    await see(/Showing 1 active booking$/m);
    await click("Details & payments");
    await see("Booking details & payments");
    await see("Legacy Passenger");
    await see("Balance still to collect: Rs. 1,500.00");
  });
} catch {
  exitCode = 1;
} finally {
  console.log(`\n${passed.length} UI checks passed: ${passed.join(", ")}`);
  if (consoleErrors.length) {
    console.log("Browser console errors:\n" + consoleErrors.join("\n"));
  }
  console.log("Screenshots: " + shots);
  await browser.close();
  server.close();
  await db.terminate();
  process.exit(exitCode);
}
