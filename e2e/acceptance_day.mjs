// LOCAL ACCEPTANCE REHEARSAL: one working day on THROWAWAY emulators
// (firebase.e2e.json; your working emulator data is never touched).
// Run: cd e2e; npm run acceptance
// Real sign-ins and the same HTTP calls the app makes. Text messages must be
// SIMULATED (checked first). Saves preview screenshots of customer pages and
// documents in e2e/screenshots/ and a report in acceptance-report.txt.
import {writeFile, mkdir, readFile} from "node:fs/promises";
import {renderPdf} from "./pdf_preview.mjs";
import {randomBytes} from "node:crypto";
import {join, dirname} from "node:path";
import {fileURLToPath} from "node:url";
import {chromium} from "playwright-core";
import {db, createStaff, signIn, callHttp, seedTripDraft, newPassword,
  usePasswordSetupCode, Timestamp, FUNCTIONS_URL} from "./common.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const shots = join(here, "screenshots");
await mkdir(shots, {recursive: true});
const tag = Date.now().toString(36);
const report = [];
// Random booking IDs, like the app's (each has its own short reference).
const rid = () => randomBytes(15).toString("base64url").replace(/[-_]/g, "x");
let failed = false;

/**
 * Run one rehearsal step and record PASS/FAIL (stops at the first failure).
 * @param {string} name Step.
 * @param {Function} fn Work.
 */
async function step(name, fn) {
  try {
    const note = await fn();
    report.push(`PASS  ${name}${note ? ` — ${note}` : ""}`);
    console.log(`PASS  ${name}${note ? ` — ${note}` : ""}`);
  } catch (e) {
    report.push(`FAIL  ${name} — ${e.message}`);
    console.log(`FAIL  ${name} — ${e.message}`);
    failed = true;
    throw e;
  }
}
const expect = (ok, what) => {
  if (!ok) throw new Error(what);
};
const refused = async (promise, status, what) => {
  try {
    await promise;
  } catch (e) {
    if (e.status === status) return;
    throw new Error(`${what}: expected ${status}, got ${e.status} ${e.message}`);
  }
  throw new Error(`${what}: was allowed`);
};
const slDay = (ms) => new Date(ms + 330 * 60000).toISOString().slice(0, 10);
const rs = (minor) => `Rs. ${(minor / 100).toLocaleString("en-US",
  {minimumFractionDigits: 2})}`;

let owner;
let clerk;
let clerkUid;
const A = {};
const B = {};
const ids = {};
const book = (trip, id, name, phone, seats, token = clerk) =>
  callHttp("bookSeats", {tripId: trip.tripId, requestId: id,
    passengerName: name, phone, seats}, token);
const pay = (trip, id, amountMinor, expectedPaidMinor, method, token = clerk) =>
  callHttp("recordPayment", {tripId: trip.tripId, bookingId: id, amountMinor,
    expectedPaidMinor, method, reference: method === "bank" ? "BANK-REF" : ""},
  token);
const booking = async (trip, id) => (await db.collection("trips")
  .doc(trip.tripId).collection("bookings").doc(id).get()).data();
const seatOwner = async (trip, seat) => (await db.collection("trips")
  .doc(trip.tripId).collection("seat_reservations").doc(String(seat))
  .get()).get("bookingId") ?? null;

try {
  await step("Text messages are SIMULATED (nothing can be sent)", async () => {
    const pw = newPassword();
    await createStaff(`owner-${tag}@acceptance.test`, pw,
      {active: true, role: "owner", name: "Owner (rehearsal)"});
    owner = await signIn(`owner-${tag}@acceptance.test`, pw);
    const s = await callHttp("smsSettingsStatus", {}, owner);
    expect(s.mode === "simulated", "SMS mode is " + s.mode);
    return "mode simulated";
  });

  await step("ANR company details from Settings (logo if supplied)",
    async () => {
      let logo = null;
      if (process.env.ACCEPTANCE_LOGO_FILE) {
        const bytes = await readFile(process.env.ACCEPTANCE_LOGO_FILE);
        expect(bytes.length <= 150000, "logo over 150 KB");
        const type = bytes[0] === 0xff ? "jpeg" : bytes[0] === 0x89 ? "png" :
          "webp";
        logo = `data:image/${type};base64,` + bytes.toString("base64");
      }
      // Same fields as Settings → Company; the footer is left blank.
      await db.collection("settings").doc("company").set({
        businessName: "ANR Travels", phone: "077 93 93 967 / 076 01 62 610",
        address: "CITY OF ERAVUR", footer: "",
        ...(logo ? {logoDataUrl: logo} : {}),
        updatedBy: "acceptance", updatedAt: Timestamp.now()});
      return logo ? "with the supplied logo" : "no logo file supplied";
    });

  await step("Owner opens two trips", async () => {
    Object.assign(A, await seedTripDraft("acca" + tag, 30));
    Object.assign(B, await seedTripDraft("accb" + tag, 54));
    for (const t of [A, B]) {
      const r = await callHttp("openTrip", {tripId: t.tripId,
        layoutRevision: 1, confirmedLayout: true,
        confirmedAvailability: true}, owner);
      expect(r.status === "open", "trip not open");
    }
    return "trip A (main) and trip B (maintenance)";
  });

  await step("Owner adds a coworker who sets their own password and gets " +
    "only booking and payment permissions", async () => {
    const email = `clerk-${tag}@acceptance.test`;
    const made = await callHttp("createStaffAccount", {requestId: "c" + tag,
      name: "Clerk (rehearsal)", email}, owner);
    clerkUid = made.uid;
    const pw = newPassword();
    await usePasswordSetupCode(made.setupCode, pw);
    clerk = await signIn(email, pw);
    await refused(book(A, "early", "Too Early", "0771000000", [7]),
      "PERMISSION_DENIED", "booking before permissions");
    await callHttp("updateStaffAccess", {requestId: "g" + tag, uid: clerkUid,
      role: "coworker", active: true, expectedRevision: 1, permissions: {
        viewBookings: true, createBookings: true, recordPayments: true}},
    owner);
    clerk = await signIn(email, pw);
  });

  await step("Coworker makes bookings (incl. Tamil and Sinhala names)",
    async () => {
      ids.kumar = rid();
      ids.fathima = rid();
      ids.tamil = rid();
      ids.sinhala = rid();
      await book(A, ids.kumar, "Kumar Perera", "0771234511", [1, 2]);
      await book(A, ids.fathima, "Fathima Rizna", "0771234512", [3]);
      await book(A, ids.tamil, "சுரேஷ் குமார்", "0771234513", [4]);
      await book(A, ids.sinhala, "නිමල් ප්‍රසන්න පෙරේරා", "0771234514", [5]);
      return "4 bookings, 5 seats";
    });

  await step("Partial and full payments", async () => {
    await pay(A, ids.kumar, 100000, 0, "cash");
    await pay(A, ids.kumar, 220000, 100000, "bank");
    await pay(A, ids.fathima, 50000, 0, "cash");
    const k = await booking(A, ids.kumar);
    expect(k.paymentStatus === "paid" && k.paidMinor === 320000,
      "Kumar not fully paid");
    await refused(pay(A, ids.fathima, 120000, 50000, "cash"),
      "FAILED_PRECONDITION", "overpayment");
    return "Kumar paid in full (2 receipts); Fathima Rs. 500 of 1,600";
  });

  await step("Coworker cannot cancel, refund, manage buses or see reports",
    async () => {
      await refused(callHttp("cancelBooking", {tripId: A.tripId,
        bookingId: ids.fathima, reason: "x", expectedPaidMinor: 50000},
      clerk), "PERMISSION_DENIED", "cancel");
      await refused(callHttp("recordRefund", {tripId: A.tripId,
        bookingId: ids.fathima, requestId: "x", amountMinor: 1,
        expectedRefundedMinor: 0, kind: "part", confirmedReturned: true,
        method: "cash", reference: ""}, clerk), "PERMISSION_DENIED",
      "refund");
      await refused(callHttp("setBusMaintenance", {requestId: "x" + tag,
        busId: B.busId, reason: "x", startAtMs: Date.now(),
        endAtMs: Date.now() + 3600000}, clerk), "PERMISSION_DENIED",
      "maintenance");
      await refused(callHttp("cashReport", {fromDay: slDay(Date.now()),
        toDay: slDay(Date.now())}, clerk), "PERMISSION_DENIED", "reports");
    });

  await step("Owner cancels; the seat is free at once and is rebooked",
    async () => {
      await callHttp("cancelBooking", {tripId: A.tripId,
        bookingId: ids.fathima, reason: "Passenger changed plans",
        expectedPaidMinor: 50000}, owner);
      expect(await seatOwner(A, 3) === null, "seat 3 not released");
      ids.rizna = rid();
      await book(A, ids.rizna, "Rizna Ismail", "0771234515", [3]);
      expect(await seatOwner(A, 3) === ids.rizna, "seat 3 not rebooked");
      return "seat 03 released and rebooked by another passenger";
    });

  await step("Partial then full refund; the new booking is untouched",
    async () => {
      await callHttp("recordRefund", {tripId: A.tripId,
        bookingId: ids.fathima, requestId: "r1" + tag, amountMinor: 20000,
        expectedRefundedMinor: 0, kind: "part", confirmedReturned: true,
        method: "cash", reference: ""}, owner);
      await callHttp("recordRefund", {tripId: A.tripId,
        bookingId: ids.fathima, requestId: "r2" + tag, amountMinor: 30000,
        expectedRefundedMinor: 20000, kind: "full_balance",
        confirmedReturned: true, method: "bank", reference: "REF-9"}, owner);
      const f = await booking(A, ids.fathima);
      expect(f.refundStatus === "refunded" && f.refundedMinor === 50000,
        "refund not complete");
      const r = await booking(A, ids.rizna);
      expect(r.status === "confirmed" && r.paidMinor === 0 &&
        await seatOwner(A, 3) === ids.rizna, "new booking affected");
      return "Rs. 200 + Rs. 300 returned; seat 03 still Rizna's";
    });

  await step("Payments after departure and after arrival", async () => {
    // The day moves on: the trip has departed and arrived.
    await db.collection("trips").doc(A.tripId).update({
      departureAt: Timestamp.fromMillis(Date.now() - 9 * 3600000),
      arrivalAt: Timestamp.fromMillis(Date.now() - 2 * 3600000)});
    await pay(A, ids.rizna, 160000, 0, "cash");
    await pay(A, ids.sinhala, 80000, 0, "bank");
    await refused(pay(A, ids.fathima, 100, 50000, "cash"),
      "FAILED_PRECONDITION", "payment on a cancelled booking");
    await refused(book(A, "late_" + tag, "Late", "0771119999", [6]),
      "FAILED_PRECONDITION", "booking after departure");
    return "Rizna paid in full, Nimal Rs. 800; cancelled booking refused";
  });

  let messages;
  await step("Automatic SMS: one per event, simulated, with the private link",
    async () => {
      for (let i = 0; i < 80; i++) {
        messages = (await db.collection("message_outbox").get()).docs
          .map((d) => ({id: d.id, ...d.data()}))
          .filter((m) => m.tripId === A.tripId);
        if (messages.every((m) => !["queued", "processing"]
          .includes(m.status))) break;
        await new Promise((r) => setTimeout(r, 250));
      }
      const kinds = messages.reduce((n, m) => ({...n,
        [m.kind]: (n[m.kind] ?? 0) + 1}), {});
      expect(kinds.booking_confirmed === 5 && kinds.payment_received === 5 &&
        kinds.booking_cancelled === 1 && kinds.refund_recorded === 2,
      "message counts " + JSON.stringify(kinds));
      const odd = messages.filter((m) => m.status !== "accepted" ||
        m.provider !== "simulated" || m.testApprovedAt);
      expect(odd.length === 0, "not sent: " + odd.map((m) =>
        `${m.kind} for ${Object.keys(ids).find((k) => ids[k] === m.bookingId)}: ${m.status} ` +
        `(${m.statusReason})`).join("; "));
      const withLink = messages.filter((m) => m.linkState === "created");
      return `${messages.length} messages (5 confirmations, 5 payments, ` +
        `1 cancellation, 2 refunds), all simulated, ${withLink.length} ` +
        "with a link";
    });

  const pageFor = async (messageId, bookingId) => {
    try {
      const {url} = await callHttp("openSimulatedCustomerPage",
        {messageId}, owner);
      return `${FUNCTIONS_URL}/customerPage/#${url.split("#")[1]}`;
    } catch {
      // No link address configured: use the owner's fallback link.
      const made = await callHttp("createCustomerLink", {tripId: A.tripId,
        bookingId, requestId: "l" + bookingId}, owner);
      return `${FUNCTIONS_URL}/customerPage/#${made.token}`;
    }
  };
  const ask = async (url) => (await fetch(url.replace(/#.*$/, ""), {
    method: "POST", headers: {"Content-Type": "application/json"},
    body: JSON.stringify({token: url.split("#")[1]})})).json();
  const pages = {};
  await step("Customer links show the CURRENT details (same link after " +
    "every payment, cancellation and refund)", async () => {
    const msg = (id, kind) => messages.find((m) => m.bookingId === id &&
      m.kind === kind && !m.resendOf).id;
    pages.kumar = await pageFor(msg(ids.kumar, "booking_confirmed"),
      ids.kumar);
    pages.fathima = await pageFor(msg(ids.fathima, "booking_confirmed"),
      ids.fathima);
    pages.tamil = await pageFor(msg(ids.tamil, "booking_confirmed"),
      ids.tamil);
    pages.sinhala = await pageFor(msg(ids.sinhala, "booking_confirmed"),
      ids.sinhala);
    const k = await ask(pages.kumar);
    expect(k.paymentState === "Fully paid" && k.payments.length === 2,
      "Kumar page");
    const f = await ask(pages.fathima);
    expect(f.status === "CANCELLED" && f.refund.state === "Refunded in full" &&
      f.refunds.length === 2 && !JSON.stringify(f).includes("changed plans"),
    "Fathima page");
    const n = await ask(pages.sinhala);
    expect(n.paymentState === "Partly paid" && n.balance === "Rs. 800.00",
      "Nimal page");
    return "confirmation links opened after later changes show them";
  });

  await step("Reports reconcile with payment and refund receipts",
    async () => {
      const today = slDay(Date.now());
      const cash = await callHttp("cashReport", {fromDay: today,
        toDay: today}, owner);
      const t = cash.totals;
      let paid = 0;
      let returned = 0;
      for (const id of Object.values(ids)) {
        const ref = db.collection("trips").doc(A.tripId).collection("bookings")
          .doc(id);
        for (const p of (await ref.collection("payments").get()).docs) {
          paid += p.get("amountMinor");
        }
        for (const r of (await ref.collection("refunds").get()).docs) {
          returned += r.get("amountMinor");
        }
      }
      expect(t.receivedMinor === paid && paid === 610000,
        `received ${t.receivedMinor} vs receipts ${paid}`);
      expect(t.returnedMinor === returned && returned === 50000,
        `returned ${t.returnedMinor} vs receipts ${returned}`);
      expect(t.netMinor === 560000, "net " + t.netMinor);
      expect(t.receivedCashMinor === 310000 && t.receivedBankMinor === 300000,
        "cash/bank split");
      const trips = await callHttp("tripReport", {
        fromDay: slDay(Date.now() - 2 * 86400000), toDay: today,
        tripId: A.tripId}, owner);
      const x = trips.totals;
      expect(x.confirmedBookings === 4 && x.cancelledBookings === 1 &&
        x.occupiedSeats === 5 && x.activeValueMinor === 800000 &&
        x.outstandingMinor === 240000 && x.receivedMinor === 610000 &&
        x.refundsReturnedMinor === 50000 && x.refundLiabilityMinor === 0,
      "trip report " + JSON.stringify(x));
      return `cash: received ${rs(t.receivedMinor)} (cash ` +
        `${rs(t.receivedCashMinor)}, bank ${rs(t.receivedBankMinor)}), ` +
        `returned ${rs(t.returnedMinor)}, net ${rs(t.netMinor)}; trip: ` +
        `4 confirmed, 1 cancelled, still owed ${rs(x.outstandingMinor)}`;
    });

  await step("Maintenance pauses new bookings on the affected trip only",
    async () => {
      await book(B, "b1_" + tag, "Trip B Passenger", "0771234516", [1]);
      const dep = (await db.collection("trips").doc(B.tripId).get())
        .get("departureAt").toMillis();
      const block = {requestId: "m" + tag, busId: B.busId,
        reason: "Brake repair", startAtMs: Date.now(),
        endAtMs: dep + 10 * 3600000};
      const first = await callHttp("setBusMaintenance", block, owner);
      expect(first.needsAcknowledgement === true &&
        first.affected[0].confirmedBookings === 1, "no acknowledgement asked");
      await callHttp("setBusMaintenance", {...block,
        acknowledgedTripIds: [B.tripId]}, owner);
      await refused(book(B, "b2_" + tag, "Paused", "0771234517", [2]),
        "FAILED_PRECONDITION", "booking during maintenance");
      expect((await booking(B, "b1_" + tag)).status === "confirmed",
        "existing booking changed");
      await callHttp("resolveBusMaintenance", {requestId: "rm" + tag,
        blockId: "m" + tag, note: "Brakes replaced"}, owner);
      await book(B, "b3_" + tag, "After Repair", "0771234518", [2]);
      return "booking refused while unavailable; existing booking kept; " +
        "allowed again after return to service";
    });

  await step("A disabled coworker is refused at once", async () => {
    await callHttp("updateStaffAccess", {requestId: "d" + tag, uid: clerkUid,
      role: "coworker", active: false, expectedRevision: 2, permissions: {
        viewBookings: true, createBookings: true, recordPayments: true}},
    owner);
    await refused(book(B, "b4_" + tag, "Blocked", "0771234519", [3]),
      "PERMISSION_DENIED", "disabled coworker booking");
  });

  await step("SMS wording and length (simulated texts)", async () => {
    const show = ([title, m]) => [`  --- ${title} [${m.segments} SMS ` +
      `part(s), ${m.encoding === "unicode" ? "Unicode" : "standard"}, ` +
      `${m.units} characters] ---`,
    ...m.text.replace("@@CUSTOMERLINKTOKEN@@@", "[private link]")
      .split("\n").map((line) => "  " + line)];
    const pick = (kind, id) => messages.filter((m) => m.kind === kind &&
      (!id || m.bookingId === id) && !m.resendOf);
    // Earlier payment/refund first (more is still due or owed after it).
    const byBalance = (list, done) => [...list].sort((a, b) =>
      Number(a.text.includes(done)) - Number(b.text.includes(done)));
    const [partPay, finalPay] = byBalance(pick("payment_received", ids.kumar),
      "Balance Due: Rs. 0.00");
    const [partRefund, finalRefund] = byBalance(pick("refund_recorded"),
      "Refund complete");
    expect(/Amount Received: Rs\. 1,000\.00\n[^]*Total Received: Rs\. 1,000\.00\nBalance Due: Rs\. 2,200\.00/
      .test(partPay?.text) &&
      /Amount Received: Rs\. 2,200\.00\n[^]*Total Received: Rs\. 3,200\.00\nBalance Due: Rs\. 0\.00/
        .test(finalPay?.text), "payment SMS amounts");
    expect(/Refund Returned: Rs\. 200\.00\n[^]*Refund Still Owed: Rs\. 300\.00/
      .test(partRefund?.text) && /Refund Returned: Rs\. 300\.00\n[^]*Total Returned: Rs\. 500\.00\nRefund complete/
      .test(finalRefund?.text), "refund SMS amounts");
    report.push("", "SMS previews:", ...[
      ["Unpaid booking", pick("booking_confirmed", ids.kumar)[0]],
      ["Partial payment", partPay], ["Final payment", finalPay],
      ["Tamil passenger (name stays on the customer page)",
        pick("booking_confirmed", ids.tamil)[0]],
      ["Cancellation, refund pending", pick("booking_cancelled")[0]],
      ["Partial refund", partRefund], ["Final refund", finalRefund],
    ].flatMap(show), "");
    return "7 previews in the report; amounts checked";
  });

  await step("Preview screenshots of customer pages and documents",
    async () => {
      const browser = await chromium.launch({channel: "chrome",
        headless: true});
      const shoot = async (url, name, viewport, doc) => {
        const p = await browser.newPage({viewport});
        await p.goto(url);
        await p.getByText(/Booking reference/i).first().waitFor();
        if (doc) {
          await p.evaluate((id) => document.getElementById(id)
            .classList.add("printing"), doc);
          await p.emulateMedia({media: "print"});
        }
        if (c0.logo) {
          // Every logo copy (page and documents) decoded and drawable.
          await p.waitForFunction(() => {
            const imgs = [...document.images];
            return imgs.length >= 2 &&
              imgs.every((i) => i.complete && i.naturalWidth > 0);
          }, null, {timeout: 30000});
        }
        await p.screenshot({path: join(shots, `preview-${name}.png`),
          fullPage: true});
        if (doc) {
          // The ACTUAL PDF, as printing produces it, rendered back to images
          // in colour and in grayscale.
          const pdf = join(shots, `preview-${name}.pdf`);
          await p.pdf({path: pdf, format: "A5", printBackground: true});
          const pages = await renderPdf(browser, pdf,
            join(shots, `preview-${name}-pdf`));
          expect(pages === 1, `${name}: ${pages} pages`);
        }
        await p.close();
      };
      const c0 = {logo: !!process.env.ACCEPTANCE_LOGO_FILE};
      const phone = {width: 390, height: 844};
      await shoot(pages.kumar, "phone-paid", phone);
      await shoot(pages.sinhala, "phone-partly-paid-sinhala", phone);
      await shoot(pages.tamil, "phone-unpaid-tamil", phone);
      await shoot(pages.fathima, "phone-cancelled-refunded", phone);
      await shoot(pages.kumar, "desktop-paid", {width: 1100, height: 900});
      await shoot(pages.kumar, "print-confirmation", phone, "confirmation");
      await shoot(pages.kumar, "print-receipt", phone, "receipt-1");
      await shoot(pages.fathima, "print-cancelled", phone, "confirmation");
      await browser.close();
      return "saved in e2e/screenshots/preview-*.png; each document also " +
        "as an A5 PDF rendered in colour and grayscale (one page each)";
    });
} catch {
  // Recorded above.
}
await writeFile(join(shots, "acceptance-report.txt"), report.join("\n"));
console.log(failed ? "\nACCEPTANCE REHEARSAL: FAILED" :
  "\nACCEPTANCE REHEARSAL: ALL STEPS PASSED");
await db.terminate();
process.exit(failed ? 1 : 0);
