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
import {createHash} from "node:crypto";
import {readFile, mkdir, writeFile} from "node:fs/promises";
import {extname, join, normalize} from "node:path";
import {fileURLToPath} from "node:url";
import {chromium} from "playwright-core";
import {db, auth, createStaff, seedTripDraft, newPassword, Timestamp,
  searchFields, signIn, callHttp}
  from "./common.mjs";

const here = fileURLToPath(new URL(".", import.meta.url));
const webRoot = join(here, "..", "build", "web_e2e");
const shots = join(here, "screenshots");
const PORT = 7411;
const types = {".html": "text/html", ".js": "text/javascript",
  ".mjs": "text/javascript", ".json": "application/json",
  ".wasm": "application/wasm", ".css": "text/css", ".png": "image/png",
  ".otf": "font/otf", ".ttf": "font/ttf", ".ico": "image/x-icon"};

const pdfjsRoot = join(here, "node_modules", "pdfjs-dist", "build");
const pdfDir = join(here, "screenshots", "pdf");
// Draws page 1 of /__pdf/<file> with pdf.js so it can be screenshotted.
const pdfViewer = (file) => `<!doctype html><meta charset="utf-8">
<body style="margin:0;background:#888">
<canvas id="c" style="display:block;margin:10px auto;background:#fff"></canvas>
<script type="module">
import * as pdfjs from "/__pdfjs/pdf.min.mjs";
pdfjs.GlobalWorkerOptions.workerSrc = "/__pdfjs/pdf.worker.min.mjs";
const doc = await pdfjs.getDocument({url: "/__pdf/${file}"}).promise;
const page = await doc.getPage(1);
const viewport = page.getViewport({scale: 1.6});
const canvas = document.getElementById("c");
canvas.width = viewport.width; canvas.height = viewport.height;
await page.render({canvasContext: canvas.getContext("2d"), viewport}).promise;
window.pdfInfo = {pages: doc.numPages, width: viewport.width,
  height: viewport.height};
</script></body>`;

const server = http.createServer(async (req, res) => {
  const path = normalize(decodeURIComponent(req.url.split("?")[0]))
    .replace(/^([/\\])+/, "");
  const extra = /^__pdfview\.html$/.test(path) ? "view" :
    path.startsWith("__pdfjs") ? join(pdfjsRoot, path.slice(8)) :
      path.startsWith("__pdf") ? join(pdfDir, path.slice(6)) : null;
  if (extra === "view") {
    const file = new URL(req.url, "http://x").searchParams.get("f");
    return res.writeHead(200, {"Content-Type": "text/html"})
      .end(pdfViewer(encodeURIComponent(file)));
  }
  if (extra) {
    try {
      return res.writeHead(200, {"Content-Type": types[extname(extra)] ||
        "application/pdf"}).end(await readFile(extra));
    } catch {
      return res.writeHead(404).end();
    }
  }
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
await mkdir(pdfDir, {recursive: true});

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
const consoleErrors = [];
/** A separate browser session (own sign-in), like a second computer. */
async function newSession(viewport = {width: 1280, height: 1000}) {
  const p = await browser.newPage({viewport});
  p.on("console", (m) => {
    if (m.type() === "error") consoleErrors.push(m.text());
  });
  return p;
}
const ownerPage = await newSession();
// All helpers act on `page`; switch it to act as another person.
let page = ownerPage;
let step = 0;
const passed = [];

async function startApp(url = `http://127.0.0.1:${PORT}/`) {
  await page.goto(url);
  // ENABLE_SEMANTICS normally exposes the accessibility tree; if Flutter
  // still shows its "Enable accessibility" placeholder, press it.
  for (let i = 0; i < 20; i++) {
    if (await page.getByRole("textbox", {name: "Email"}).count() ||
        await page.getByRole("textbox", {name: "New password"}).count()) {
      break;
    }
    const placeholder = page.locator("flt-semantics-placeholder");
    if (await placeholder.count()) {
      await placeholder.first().click({force: true}).catch(() => {});
    }
    await page.waitForTimeout(500);
  }
}

async function snap(name) {
  await page.screenshot({path: join(shots,
    `${String(++step).padStart(2, "0")}-${name}.png`)});
}
// Exact names: e.g. "Search" must not match the "Clear search" button.
const button = (name) => page.getByRole("button", {name, exact: true})
  .first();
/** Segmented buttons, chips and list rows: exact text, or a RegExp for
 *  rows whose label combines several lines (e.g. /^Ravi Coworker/). */
async function chip(label) {
  const opts = label instanceof RegExp ? {} : {exact: true};
  const el = page.getByText(label, opts)
    .or(page.getByLabel(label, opts)).first();
  await el.waitFor({timeout: 20000});
  await page.waitForTimeout(500);
  await el.click();
}
/** A main navigation destination; Flutter names them e.g. "Trips Tab 2 of 4"
 *  (wide side rail) — phones use a bottom bar whose label may be just the
 *  name. */
const navTab = (name) => {
  const label = new RegExp(`^${name}(\\s+Tab \\d of \\d)?$`);
  return page.getByText(label).or(page.getByLabel(label)).first();
};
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
// ANR's two booking numbers (Settings → Company). Each number may use
// non-breaking spaces so it never wraps in the middle.
const BOOKING_NUMBERS =
  /Bookings: 077\s93\s93\s967 \/ 076\s01\s62\s610/;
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
/** Scroll the page (lazy lists build rows only when near the screen) until
 *  text matching `pattern` exists, then wait for it. */
async function scrollUntil(pattern, dy = 600) {
  const size = page.viewportSize();
  await page.mouse.move(size.width / 2, size.height / 2);
  const found = () => page.getByText(pattern).or(page.getByLabel(pattern))
    .first().count();
  for (let i = 0; i < 12; i++) {
    if (await found()) break;
    await page.mouse.wheel(0, dy);
    await page.waitForTimeout(400);
  }
  await see(pattern);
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
  await startApp();

  await check("sign-in", async () => {
    await type("Email", email);
    await type("Password", password);
    await click("Sign in");
    await see(/Good (morning|afternoon|evening)/);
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
    await click("Seat 01, available");
    await click("Seat 55, available");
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
    await click("Seat 01, available");
    await type("Passenger name", "Next Passenger");
    await type("Phone number", "0779998888");
    await click("Confirm booking");
    await see(/Booking confirmed for Next Passenger/);
  });

  await check("record-refund", async () => {
    await see(/1 active, 1 cancelled/);
    // The cancelled booking is listed last (below the fold).
    await scrollUntil("Payments & record refund");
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
    await scrollUntil(/7 of 8 seats available/, -600);
  });

  await check("booking-activity-history", async () => {
    // Fathima's cancelled booking: open its details, then its history.
    await page.getByRole("button", {name: "Payments & refund", exact: true})
      .last().click();
    await see("Fathima Rizna");
    await click("Activity history");
    await see("E2E Owner recorded a cash refund of Rs. 2,200.00");
    await see("Refund complete: nothing more owed");
    await see("E2E Owner recorded a cash refund of Rs. 1,000.00");
    await see("Refund remaining: Rs. 2,200.00");
    await see("E2E Owner cancelled this booking");
    await see("Reason: Passenger changed plans");
    await see("Seats 01 and 55 released");
    await see("Refund owed: Rs. 3,200.00 (everything received, no fee)");
    await see("E2E Owner recorded a cash payment of Rs. 3,200.00");
    await see("E2E Owner created this booking");
    await see("(Sri Lankan time)");
    await see(/Staff ID: \w+/);
    await page.goBack(); // → booking details
  });

  // ---- Phase F: text messages (SIMULATED provider; nothing is sent) ----
  await check("booking-text-messages", async () => {
    await scrollUntil("Text messages (5)");
    // One per event: confirmation, payment, cancellation and two refunds.
    await see(/Booking confirmation · Simulated \(not sent\)/);
    await see(/Payment received · Simulated \(not sent\)/);
    await see(/Cancellation notice · Simulated \(not sent\)/);
    await see(/Refund recorded · Simulated \(not sent\)/);
    await see("To +94 77 *** 4567");
    await see("Simulated only: no text message was sent to the passenger.");
    await chip(/^Cancellation notice · Simulated/);
    await see("Refund Owed: Rs. 3,200.00 (not yet returned)");
    await see(/\d SMS parts? \(estimate; standard text, \d+ characters\)/);
    await click("Close");
  });

  // ---- Customer confirmation link (owner creates one to share) ----
  let fathimaLink = null;
  await check("owner-creates-customer-link", async () => {
    await scrollUntil("Create a link to share…");
    await click("Create a link to share…");
    await see("Share privately with the passenger");
    await see(/Anyone with this link can see this booking/);
    const pattern = new RegExp("http://127\\.0\\.0\\.1:\\d+/demo-anr-travels/" +
      "us-central1/customerPage/#[A-Za-z0-9_-]{22}");
    await see(pattern);
    fathimaLink = (await page.evaluate(() => [document.body.innerText,
      ...[...document.querySelectorAll("[aria-label]")]
        .map((e) => e.getAttribute("aria-label"))].join("\n")))
      .match(pattern)[0];
    await click("Done");
    await scrollUntil("Text messages (5)", -600);
  });

  await check("resend-latest-message-with-warning", async () => {
    await chip(/^Refund recorded · Simulated/); // newest first
    await see("Refund complete: nothing more owed");
    await click("Send again…");
    await see("Send this message again?");
    await see(/may already have this message and may receive another copy/);
    await chip(/^I understand the passenger may get another copy/);
    await click("Send again");
    await see("Queued again. Its status appears in the list.");
    await see(/Refund recorded \(resent copy\) · Simulated \(not sent\)/);
    await see("Resend asked by E2E Owner");
    await scrollUntil("Activity history", -600);
    await click("Activity history");
    await see("E2E Owner asked to send the refund recorded text message " +
      "again");
    await page.goBack();
    await page.goBack();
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

  // ---- Coworker accounts and permissions ----
  const coworkerEmail = `ravi-${tag}@e2e.test`;
  // Letters and numbers, as the "Set your password" page requires.
  const coworkerPassword = "Rv" + newPassword() + "7";
  let setupLink = "";

  await check("owner-adds-coworker", async () => {
    for (let i = 0; i < 4 && await navTab("More").count() === 0; i++) {
      await page.goBack();
      await page.waitForTimeout(800);
    }
    await navTab("More").click();
    await chip("Staff & Permissions");
    await see("New coworkers start with no permissions");
    await click("Add coworker");
    await type("Name", "Ravi Coworker");
    await type("Email", coworkerEmail);
    await click("Create account");
    await see("Setup link for Ravi Coworker");
    await see("No email has been sent");
    setupLink = await page.evaluate(() => [
      ...[...document.querySelectorAll("input, textarea")].map((e) => e.value),
      ...[...document.querySelectorAll("[aria-label]")]
        .map((e) => e.getAttribute("aria-label")),
      document.body.innerText,
    ].join("\n").match(/http\S*oobCode=\S+/)?.[0] || "");
    if (!setupLink) throw new Error("Setup link not shown.");
    await click("Done");
    await see("Ravi Coworker");
    await see("No permissions yet");
    await see("added Ravi Coworker (no permissions)");
  });

  // The coworker's own browser (a separate session, like their phone).
  const coworkerPage = await newSession();
  await check("coworker-opens-setup-link", async () => {
    page = coworkerPage;
    await startApp(setupLink);
    await see("Set your password");
    await see(`Choose the password for ${coworkerEmail}.`);
    // The one-time code is removed from the address bar at once.
    if (page.url().includes("oobCode")) {
      throw new Error("Setup code still in the address bar: " + page.url());
    }
  });

  await check("coworker-sets-password-on-anr-page", async () => {
    await type("New password", coworkerPassword);
    await type("Confirm password", coworkerPassword + "x");
    await click("Set password");
    await see("The two passwords do not match.");
    await type("Confirm password", coworkerPassword);
    await click("Set password");
    await see("Password set");
    await see(`You can now sign in with ${coworkerEmail}`);
    await click("Go to sign in");
    await see("Staff sign in");
  });

  await check("used-setup-link-is-refused", async () => {
    await startApp(setupLink);
    await see("This setup link is not valid or has already been used.");
    await startApp(`http://127.0.0.1:${PORT}/?mode=resetPassword&oobCode=fake`);
    await see("This setup link is not valid or has already been used.");
    page = ownerPage;
  });

  await check("owner-grants-create-bookings-only", async () => {
    await chip(/^Ravi Coworker/);
    await see("Staff access");
    await chip(/^Create bookings/); // also turns on "View trips and bookings"
    await click("Save changes");
    await see("Saved.");
    await page.goBack();
    await see("View trips and bookings, Create bookings");
    await see("changed Ravi Coworker: + View trips and bookings, " +
      "+ Create bookings");
  });

  // (coworkerPage was opened for the setup link above.)
  await check("coworker-signs-in-with-limited-access", async () => {
    page = coworkerPage;
    await startApp();
    await type("Email", coworkerEmail);
    await type("Password", coworkerPassword);
    await click("Sign in");
    await see("Signed in as Ravi Coworker (coworker). You can: view trips " +
      "and bookings, create bookings.");
    await navTab("Trips").click();
    await click("View opened trip");
    await click("Passenger bookings");
    await see("New booking");
    await see("You do not have permission to cancel bookings. Ask the owner.");
  });

  await check("coworker-books-but-cannot-take-payment", async () => {
    await click("Seat 03, available");
    await type("Passenger name", "Coworker Passenger");
    await type("Phone number", "0776665555");
    await click("Confirm booking");
    await see(/Booking confirmed for Coworker Passenger/);
    await click("Payments & refund");
    await see("Not available: You do not have permission to record customer payments. Ask the owner.");
  });

  await check("owner-disables-coworker-open-screen-locks", async () => {
    page = ownerPage;
    await chip(/^Ravi Coworker/);
    await chip(/^Access enabled/);
    await click("Save changes");
    await see("Saved.");
    page = coworkerPage;
    // No reload: the open screen closes and access is refused.
    await see("Account inactive");
    await see("Your staff access has been disabled");
    page = ownerPage;
    await page.goBack();
    await see("turned access OFF for Ravi Coworker");
  });

  await check("owner-activity-history", async () => {
    await page.goBack(); // Staff list → main screen
    await navTab("More").click();
    await chip("Activity History");
    await see("Booking activity by all staff");
    // The disabled coworker's earlier action is still listed, by name.
    await see("Ravi Coworker created this booking");
    await see("Booking: Coworker Passenger");
    await see("E2E Owner recorded a cash refund of Rs. 1,000.00");
    await click("Open booking");
    await see("Booking details & payments");
    await page.goBack();
  });

  // ---- Phase E: reports ----
  await check("owner-cash-report", async () => {
    await page.goBack(); // Activity history → main screen
    await navTab("More").click();
    await chip("Reports");
    await see("Basis: PAYMENT AND REFUND DATES");
    // Today: Fathima paid Rs. 3,200 and was refunded 1,000 + 2,200.
    await see("Received (1 payments)");
    await see("Returned (2 refunds)");
    await see("Net collected (received − returned)");
    await see("This is not profit");
    const text = await page.evaluate(() => document.body.innerText);
    if (!/Received \(1 payments\)\s*Rs\. 3,200\.00/.test(text) ||
        !/Returned \(2 refunds\)\s*Rs\. 3,200\.00/.test(text) ||
        !/Net collected \(received − returned\)\s*Rs\. 0\.00/.test(text)) {
      throw new Error("Unexpected cash totals:\n" + text.slice(0, 800));
    }
  });

  await check("owner-trip-report", async () => {
    await chip("Trips");
    await see("Basis: TRIP DEPARTURE DATES");
    await see("Totals for all 2 trips");
    const text = await page.evaluate(() => document.body.innerText);
    for (const pattern of [/Confirmed bookings\s*3/,
      /Cancelled bookings \(shown separately\)\s*1/,
      /Refunds returned\s*Rs\. 3,200\.00/,
      /Refunds still owed to customers\s*Rs\. 0\.00/,
      // Next + Coworker (Rs. 1,600 each, unpaid) + Legacy (Rs. 1,500).
      /Customers still owe \(confirmed only\)\s*Rs\. 4,700\.00/]) {
      if (!pattern.test(text)) {
        throw new Error(`Missing ${pattern}:\n` + text.slice(0, 1200));
      }
    }
    await page.goBack();
  });

  // ---- Phase D: booking confirmation ----
  await check("owner-sets-company-details", async () => {
    await navTab("More").click();
    await chip("Settings");
    await see("Printed on booking confirmations");
    await type("Phone number", "077 93 93 967 / 076 01 62 610");
    await type("Address", "CITY OF ERAVUR");
    await click("Save company details");
    await see("Saved. New confirmations use these details.");
    await page.goBack();
  });

  await check("unpaid-booking-confirmation-and-pdf", async () => {
    await navTab("More").click();
    await chip("Activity History");
    await see("Ravi Coworker created this booking");
    await page.getByRole("button", {name: "Open booking", exact: true})
      .first().click(); // Coworker Passenger: confirmed, nothing paid
    await click("Booking confirmation");
    await see("Reference:");
    await see("CONFIRMED");
    await see("Coworker Passenger");
    await see(BOOKING_NUMBERS);
    await see("CITY OF ERAVUR");
    await see("This is a booking confirmation, not a payment receipt. " +
      "Balance due: Rs. 1,600.00.");
    const [download] = await Promise.all([
      page.waitForEvent("download", {timeout: 30000}),
      click("Download PDF"),
    ]);
    const pdf = await readFile(await download.path());
    if (pdf.subarray(0, 4).toString() !== "%PDF" || pdf.length < 5000) {
      throw new Error(`Not a usable PDF (${pdf.length} bytes).`);
    }
    if (!/^ANR-booking-\w{6}\.pdf$/.test(download.suggestedFilename())) {
      throw new Error("Unexpected file name " + download.suggestedFilename());
    }
    await page.goBack();
    await page.goBack();
  });

  await check("cancelled-booking-confirmation", async () => {
    await see("E2E Owner recorded a cash refund of Rs. 2,200.00");
    // Fathima's cancelled, fully refunded booking.
    await page.getByRole("button", {name: "Open booking", exact: true})
      .nth(1).click();
    await click("Booking confirmation");
    await see("CANCELLED");
    await see("This booking was cancelled and is not valid for travel.");
    await see("Refunded in full: Rs. 3,200.00");
    const shown = await page.evaluate(() => document.body.innerText + " " +
      [...document.querySelectorAll("[aria-label]")]
        .map((e) => e.getAttribute("aria-label")).join(" "));
    if (shown.includes("Passenger changed plans")) {
      throw new Error("The internal cancellation reason is on the ticket.");
    }
    await snap("cancelled-ticket");
    await page.goBack();
    await page.goBack();
  });

  // ---- Phase E: bus maintenance ----
  await check("owner-marks-bus-unavailable-with-acknowledgement", async () => {
    await page.goBack(); // Activity history → main screen
    await navTab("More").click();
    await chip("Buses & Seats");
    await click("Maintenance & availability");
    await see("Maintenance: available now");
    await see("This records maintenance availability only.");
    await click("Mark unavailable");
    await chip(/^Until returned to service/);
    await type("Reason", "Brake repair");
    await click("Record");
    // The open trip with 2 confirmed bookings must be acknowledged first.
    await see("1 open trip(s) affected");
    await see("2 confirmed booking(s)");
    await see(/NOT cancelled, refunded or moved/);
    await chip(/^I understand and want to record this/);
    await click("Record and flag trips");
    await see("Maintenance: UNAVAILABLE now — Brake repair.");
    await see("1 trip(s) need attention: new bookings paused.");
  });

  await check("held-trip-pauses-new-bookings-only", async () => {
    await page.goBack();
    await page.goBack();
    await navTab("Trips").click();
    await see(/NEEDS ATTENTION: Bus marked unavailable \(maintenance\)/);
    await click("View opened trip");
    await click("Passenger bookings");
    await see(/Bus marked unavailable \(maintenance\): Brake repair\. New bookings are paused/);
    if (await button("Confirm booking").count()) {
      throw new Error("The booking form is still offered during maintenance.");
    }
    // Cancelling existing bookings is still possible.
    if (!await button("Cancel booking").isEnabled()) {
      throw new Error("Cancellation should stay available.");
    }
    await page.goBack();
    await page.goBack();
  });

  await check("bus-returned-to-service", async () => {
    await navTab("More").click();
    await chip("Buses & Seats");
    await click("Maintenance & availability");
    await click("Return to service now");
    await type("Note (optional)", "Brakes replaced");
    await click("Return to service");
    await see("Maintenance: available now");
    await see(/returned the bus to service .*Note: Brakes replaced/);
    await see(/E2E Owner recorded it/);
    await page.goBack();
    await page.goBack();
  });

  await check("owner-text-message-queue", async () => {
    await navTab("More").click();
    await chip("Text Messages");
    await see("Mode: Simulated: nothing is sent to passengers");
    // The list depends on the private functions/.secret.local (masked if
    // set); the mode guard keeps automated runs simulated either way.
    await see(/Approved test numbers: (none|\+94 \d\d \*\*\* \d{4})/);
    await see(/Notify.lk does not report delivery/);
    await see(/Simulated \(not sent\)/);
    await click("Process due messages now");
    await see(/Checked \d+ due message\(s\)/);
    await chip("Failed");
    await see("No messages.");
    await chip("Accepted");
    await see(/Booking [A-Z0-9_-]{6}\b/);
    await page.goBack();
  });

  // ---- Phone-sized screen (390 x 844) ----
  // A fresh session at phone size (resizing a running page leaves Flutter's
  // accessibility positions stale, which only affects automation).
  const phonePage = await newSession({width: 390, height: 844});
  await check("phone-sign-in", async () => {
    page = phonePage;
    await startApp();
    await type("Email", email);
    await type("Password", password);
    await click("Sign in");
    await see(/Good (morning|afternoon|evening)/);
  });

  await check("phone-bookings-tab", async () => {
    await navTab("Bookings").click();
    await chip("All (active first)");
    await see(/Showing 4 bookings/);
    // Cancelled history is below the active bookings: scroll like a person.
    await page.mouse.move(195, 500);
    for (let i = 0; i < 8; i++) {
      if (await text("Cancelled history").count()) break;
      await page.mouse.wheel(0, 600);
      await page.waitForTimeout(400);
    }
    await see("Cancelled history");
    await see("Fathima Rizna");
  });

  await check("phone-refund-details", async () => {
    // Fathima's card (cancelled history) is the last one: scroll to it.
    await page.mouse.move(195, 500);
    for (let i = 0; i < 3; i++) {
      await page.mouse.wheel(0, 600);
      await page.waitForTimeout(400);
    }
    await page.getByRole("button", {name: "Details & payments", exact: true})
      .last().click();
    await see("Fathima Rizna");
    await see("Remaining refund due");
    await see("Refunded");
    await snap("phone-booking-details");
    await click("Refund history");
    await see("Refunds returned (2)");
    await snap("phone-refund-history");
    await page.goBack();
    await scrollUntil(/Text messages \(\d+\)/);
    await see(/Refund recorded \(resent copy\)/);
    await snap("phone-booking-text-messages");
    await page.goBack();
  });

  await check("phone-text-message-queue", async () => {
    await navTab("More").click();
    await chip("Text Messages");
    await see("Mode: Simulated: nothing is sent to passengers");
    await see(/Simulated \(not sent\)/);
    await snap("phone-text-message-queue");
    await chip(/^Refund recorded \(resent copy\)/);
    await see(/\d SMS parts? \(estimate/);
    await snap("phone-text-message-details");
    await click("Close");
    await page.goBack();
  });

  await check("phone-activity-history", async () => {
    await navTab("More").click();
    await chip("Activity History");
    await see(/Showing \d+ events/);
    await page.goBack();
  });

  await check("phone-reports", async () => {
    await navTab("More").click();
    await chip("Reports");
    await see("Basis: PAYMENT AND REFUND DATES");
    await see("Net collected (received − returned)");
    await chip("Trips");
    await see("Basis: TRIP DEPARTURE DATES");
    await see(/Totals for all \d+ trips/);
    await snap("phone-trip-report");
    await page.goBack();
  });

  await check("phone-maintenance", async () => {
    await navTab("More").click();
    await chip("Buses & Seats");
    await click("Maintenance & availability");
    await see("Maintenance: available now");
    await see("Brake repair · Returned to service");
    await snap("phone-maintenance-history");
    await page.goBack();
    await page.goBack();
  });

  await check("phone-set-password-page", async () => {
    // A fresh staff login and setup code (as the owner's app would issue).
    const phoneEmail = `phone-${tag}@e2e.test`;
    await createStaff(phoneEmail, undefined,
      {active: true, role: "coworker", name: "Phone Coworker"});
    const raw = await auth.generatePasswordResetLink(phoneEmail);
    const code = new URL(raw).searchParams.get("oobCode");
    const setupPage = await newSession({width: 390, height: 844});
    page = setupPage;
    await startApp(`http://127.0.0.1:${PORT}/?mode=resetPassword&oobCode=` +
      encodeURIComponent(code));
    await see("Set your password");
    await type("New password", "Phone2026x");
    await type("Confirm password", "Phone2026x");
    await snap("phone-set-password-form");
    await click("Set password");
    await see("Password set");
    await click("Go to sign in");
    await see("Staff sign in");
    page = phonePage;
  });

  await check("phone-staff-screen", async () => {
    await navTab("More").click();
    await chip("Staff & Permissions");
    await see("Staff change history");
    await see("turned access OFF for Ravi Coworker");
  });

  // ---- Customer page (no sign-in), on a phone ----
  const customerPage = await newSession({width: 390, height: 844});
  const hosts = new Set();
  customerPage.on("request", (r) => hosts.add(new URL(r.url()).host));
  await check("customer-page-cancelled-and-refunded", async () => {
    page = customerPage;
    if (!fathimaLink) throw new Error("No customer link was created.");
    await page.goto(fathimaLink);
    await see("CANCELLED");
    await see(/This booking was cancelled and is not valid for travel/);
    await see(/Seats \(released\)\s*01\s+55/i);
    await see("Seats (released) 01 and 55"); // what a screen reader hears
    await see(/Booking reference\s*\w{6}/i);
    await see("Fathima Rizna");
    await see("+94 77 *** 4567");
    await see("Refunded in full");
    await see(/Rs\. 1,000\.00 returned \(Cash\)/);
    await see(/Print receipt \w{6}-P1/);
    await see(BOOKING_NUMBERS);
    await see("CITY OF ERAVUR");
    const shown = await page.evaluate(() => document.body.innerText);
    for (const secret of ["Passenger changed plans", "E2E Owner",
      "+94771234567", "0771234567"]) {
      if (shown.includes(secret)) throw new Error("Page shows " + secret);
    }
    await snap("customer-page-phone");
    // Print view of the confirmation, then of a payment receipt.
    await page.evaluate(() => document.getElementById("confirmation")
      .classList.add("printing"));
    await page.emulateMedia({media: "print"});
    await see("CANCELLED: not valid for travel");
    await see(/Generated .* \(Sri Lankan time\)\. This is a snapshot/);
    await snap("customer-page-print-confirmation");
    const pdf = await page.pdf({format: "A5", printBackground: true});
    if (pdf.subarray(0, 4).toString() !== "%PDF" || pdf.length < 3000) {
      throw new Error("No usable PDF");
    }
    await writeFile(join(shots, "customer-confirmation.pdf"), pdf);
    await page.evaluate(() => {
      document.getElementById("confirmation").classList.remove("printing");
      document.getElementById("receipt-0").classList.add("printing");
    });
    await see("PAYMENT RECEIPT");
    await see(/Amount received\s*Rs\. 3,200\.00/);
    await snap("customer-page-print-receipt");
    await page.emulateMedia({media: "screen"});
    const foreign = [...hosts].filter((h) => !/^127\.0\.0\.1:\d+$/.test(h));
    if (foreign.length) throw new Error("Third-party requests: " + foreign);
  });

  await check("customer-page-shows-updates-after-opening", async () => {
    const next = (await db.collectionGroup("bookings")
      .where("passengerName", "==", "Next Passenger").get()).docs[0];
    const ownerToken = await signIn(email, password);
    const made = await callHttp("createCustomerLink", {
      tripId: next.get("tripId"), bookingId: next.id,
      requestId: "ui" + tag}, ownerToken);
    await page.goto(fathimaLink.replace(/#.*$/, "#" + made.token));
    await see("CONFIRMED");
    await see("No payment received yet");
    await callHttp("recordPayment", {tripId: next.get("tripId"),
      bookingId: next.id, amountMinor: 50000,
      expectedPaidMinor: next.get("paidMinor"), method: "cash",
      reference: ""}, ownerToken);
    await page.getByRole("button", {name: "Refresh"}).click();
    await see("Partly paid");
    await see(/Rs\. 500\.00 \(Cash\)/);
    await snap("customer-page-after-payment");
    await page.goto(fathimaLink.replace(/#.*$/, "#not-a-real-link"));
    await see("Link not valid");
    await page.goto(fathimaLink.replace(/#.*$/, "#" + "A".repeat(22)));
    await see("Link not valid");
    page = phonePage;
  });

  await check("customer-page-short-link-asks-for-phone-digits", async () => {
    page = customerPage;
    const next = (await db.collectionGroup("bookings")
      .where("passengerName", "==", "Next Passenger").get()).docs[0];
    const ownerToken = await signIn(email, password);
    const made = await callHttp("createCustomerLink", {
      tripId: next.get("tripId"), bookingId: next.id,
      requestId: "sl" + tag}, ownerToken);
    // As if this link had been sent as a short link.
    await db.collection("customer_links").doc(createHash("sha256")
      .update(made.token).digest("hex")).update({verify: "phone_last4"});
    await page.goto(fathimaLink.replace(/#.*$/, "#" + made.token));
    await see("Confirm it is you");
    await snap("customer-page-phone-digits");
    const shown = await page.evaluate(() => document.body.innerText);
    if (shown.includes("Next Passenger")) {
      throw new Error("Booking shown before the digits were entered.");
    }
    await page.fill("#last4", "0000");
    await page.click("button[type=submit]");
    await see(/Those digits do not match\. Attempts left: 4\./);
    await page.fill("#last4", "8888"); // 0779998888
    await page.click("button[type=submit]");
    await see("Next Passenger");
    await see("CONFIRMED");
    page = phonePage;
  });

  // ---- Booking confirmation PDFs: rendered and inspected visually ----
  const pdfTrip = db.collection("trips").doc("e2e_pdf_" + tag);
  const pdfDeparture = Timestamp.fromMillis(Date.now() + 72 * 3600000);
  await pdfTrip.set({status: "open", testOnly: true, fareMinor: 150000,
    seatCount: 40, departureAt: pdfDeparture,
    seatNumbers: Array.from({length: 40}, (_, i) => i + 1),
    route: {name: "Eravur → Colombo Fort (via Batticaloa, Polonnaruwa, " +
      "Dambulla and Kurunegala)", stops: ["Eravur", "Batticaloa",
      "Polonnaruwa", "Dambulla", "Kurunegala", "Colombo Fort"]},
    bus: {registration: "NC-4521", name: "ANR Express", isAc: true}});
  const pdfCases = [
    {id: "pdfTamilManySeats", name: "சுரேஷ் குமார் செல்வராஜா",
      seats: Array.from({length: 20}, (_, i) => i + 1), paid: 1000000,
      status: "confirmed"},
    {id: "pdfSinhalaLongName",
      name: "නිමල් ප්‍රසන්න ජයසූරිය මුදියන්සේලාගේ පෙරේරා", seats: [33],
      paid: 150000, status: "confirmed"},
    {id: "pdfLongLatinCancelled", name: "Mohamed Abdul Rahman Kareem " +
      "Nizamudeen Fathima Rizna Ismail Lebbe Marikar", seats: [38, 39],
    paid: 300000, status: "cancelled", refunded: 100000},
  ];
  await mkdir(pdfDir, {recursive: true});
  for (const c of pdfCases) {
    const total = c.seats.length * 150000;
    await pdfTrip.collection("bookings").doc(c.id).set({
      tripId: pdfTrip.id, passengerName: c.name, phone: "+94771234567",
      seats: c.seats, status: c.status, totalMinor: total, paidMinor: c.paid,
      paymentStatus: c.paid === total ? "paid" : "partial", testOnly: true,
      ...(c.status === "cancelled" ? {refundDueMinor: c.paid,
        refundedMinor: c.refunded, refundStatus: "partially_refunded",
        cancellationReason: "INTERNAL NOTE: do not print",
        cancelledAt: Timestamp.now()} : {}),
      ...searchFields(c.id, c.name, "+94771234567", pdfDeparture),
    });
  }
  if (process.env.E2E_LOGO_FILE) {
    // The supplied logo through the same Settings field; phone and address
    // left blank (as in the real settings until ANR provides them).
    const bytes = await readFile(process.env.E2E_LOGO_FILE);
    const type = bytes[0] === 0xff ? "jpeg" : bytes[0] === 0x89 ? "png" :
      "webp";
    await db.collection("settings").doc("company").set({
      businessName: "ANR Travels", phone: "", address: "", footer: "",
      logoDataUrl: `data:image/${type};base64,` + bytes.toString("base64"),
      updatedBy: "e2e", updatedAt: Timestamp.now()});
  }
  page = ownerPage;
  for (const c of pdfCases) {
    await check("pdf-" + c.id, async () => {
      await navTab("Bookings").click();
      await chip("All (active first)");
      await chip("Reference");
      await type("Booking reference", c.id);
      await click("Search");
      await see(/Showing 1 booking/);
      // "Details & record refund" when a refund is still owed.
      await page.waitForTimeout(500);
      await page.getByRole("button",
        {name: /^Details & (payments|record refund)$/}).first().click();
      await click("Booking confirmation");
      await see("Reference:");
      await page.waitForTimeout(2000); // fallback fonts for Tamil/Sinhala
      await snap("ticket-screen-" + c.id);
      const [download] = await Promise.all([
        page.waitForEvent("download", {timeout: 30000}),
        click("Download PDF"),
      ]);
      await download.saveAs(join(pdfDir, c.id + ".pdf"));
      const viewer = await browser.newPage(
        {viewport: {width: 760, height: 1100}});
      const viewerErrors = [];
      viewer.on("pageerror", (e) => viewerErrors.push(e.message));
      viewer.on("console", (m) => {
        if (m.type() === "error") viewerErrors.push(m.text());
      });
      await viewer.goto(`http://127.0.0.1:${PORT}/__pdfview.html?f=` +
        `${c.id}.pdf`);
      await viewer.waitForFunction(() => window.pdfInfo, null,
        {timeout: 30000}).catch((e) => {
        throw new Error("PDF viewer failed: " + viewerErrors.join(" | ") +
          " " + e.message);
      });
      const info = await viewer.evaluate(() => window.pdfInfo);
      await viewer.screenshot({path: join(shots, `pdf-${c.id}.png`)});
      // Black-and-white printing.
      await viewer.evaluate(() => {
        document.getElementById("c").style.filter = "grayscale(1)";
      });
      await viewer.screenshot({path: join(shots, `pdf-${c.id}-bw.png`)});
      await viewer.close();
      if (info.pages !== 1) {
        throw new Error(`Expected one A5 page, got ${info.pages}.`);
      }
      await page.goBack();
      await page.goBack();
    });
  }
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
