// Callables over real HTTP with real Auth-emulator ID tokens.
// Run: cd e2e; npm run http
import test from "node:test";
import assert from "node:assert/strict";
import {db, createStaff, signIn, callHttp, seedTripDraft, newPassword,
  usePasswordSetupCode, FUNCTIONS_URL} from "./common.mjs";

const tag = Date.now().toString(36);
const password = newPassword();
let ownerToken;
let trip;

test.before(async () => {
  await createStaff(`owner-${tag}@e2e.test`, password,
    {active: true, role: "owner"});
  ownerToken = await signIn(`owner-${tag}@e2e.test`, password);
  trip = await seedTripDraft("http" + tag);
});

// LIMITATION: the Functions EMULATOR skips ID-token signature checks, so an
// unsigned token naming a real UID is accepted here. Production verifies
// signatures; forged/expired-token rejection must be checked on staging
// (see IMPLEMENTATION_PLAN.md, Phase G).
test("Requests without a usable sign-in token are rejected", async () => {
  const booking = {tripId: trip.tripId, requestId: "anon_" + tag,
    passengerName: "Anon", phone: "0771112200", seats: [3]};
  await assert.rejects(callHttp("bookSeats", booking),
    {status: "UNAUTHENTICATED"});
  await assert.rejects(callHttp("bookSeats", booking, "forged.token.value"),
    {status: "UNAUTHENTICATED"});
});

test("A signed-in user without a staff profile is refused", async () => {
  await createStaff(`nobody-${tag}@e2e.test`, password);
  const token = await signIn(`nobody-${tag}@e2e.test`, password);
  await assert.rejects(callHttp("openTrip", {tripId: trip.tripId,
    layoutRevision: 1, confirmedLayout: true, confirmedAvailability: true},
  token), {status: "PERMISSION_DENIED"});
});

test("Owner flow over HTTP: open → book → pay → cancel → rebook → refund",
  async () => {
    const opened = await callHttp("openTrip", {tripId: trip.tripId,
      layoutRevision: 1, confirmedLayout: true, confirmedAvailability: true},
    ownerToken);
    assert.equal(opened.status, "open");
    const booked = await callHttp("bookSeats", {tripId: trip.tripId,
      requestId: "http_" + tag, passengerName: "Http Passenger",
      phone: "0771112233", seats: [1, 55]}, ownerToken);
    assert.equal(booked.totalMinor, 320000);
    await callHttp("recordPayment", {tripId: trip.tripId,
      bookingId: "http_" + tag, amountMinor: 320000, expectedPaidMinor: 0,
      method: "bank", reference: "BOC-1"}, ownerToken);
    const cancelled = await callHttp("cancelBooking", {tripId: trip.tripId,
      bookingId: "http_" + tag, reason: "HTTP test",
      expectedPaidMinor: 320000}, ownerToken);
    assert.equal(cancelled.refundDueMinor, 320000);
    await callHttp("bookSeats", {tripId: trip.tripId, requestId: "next_" + tag,
      passengerName: "Next", phone: "0771112244", seats: [1, 55]}, ownerToken);
    await callHttp("recordRefund", {tripId: trip.tripId,
      bookingId: "http_" + tag, expectedRefundMinor: 320000, method: "cash",
      reference: "", confirmedReturned: true}, ownerToken);

    const tripRef = db.collection("trips").doc(trip.tripId);
    const b = (await tripRef.collection("bookings").doc("http_" + tag).get())
      .data();
    assert.equal(b.paidMinor, 320000);
    assert.equal(b.refundStatus, "refunded");
    const seats = await tripRef.collection("seat_reservations").get();
    assert.deepEqual(seats.docs.map((d) => d.get("bookingId")),
      ["next_" + tag, "next_" + tag]);
  });

/**
 * Wait until a message settles (the emulator's trigger sends it after the
 * business transaction commits).
 * @param {string} id Message ID.
 * @return {Promise<Object>} Message data.
 */
async function settled(id) {
  for (let i = 0; i < 60; i++) {
    const m = (await db.collection("message_outbox").doc(id).get()).data();
    if (m && !["queued", "processing"].includes(m.status)) return m;
    await new Promise((r) => setTimeout(r, 250));
  }
  throw new Error("Message did not settle: " + id);
}

test("Text messages: queued with the change, sent after commit by the " +
  "SIMULATED provider; resend and owner tools are permission-checked",
async () => {
  const id = "sms_" + tag;
  await callHttp("bookSeats", {tripId: trip.tripId, requestId: id,
    passengerName: "Sms Passenger", phone: "0771119876", seats: [5, 6]},
  ownerToken);
  const key = (event) => `${trip.tripId}~${id}~${event}`;
  const confirmed = await settled(key("confirmed"));
  assert.equal(confirmed.status, "accepted");
  assert.equal(confirmed.provider, "simulated");
  assert.match(confirmed.providerRef, /^SIM-/);
  assert.match(confirmed.text, /\nSeats: 05, 06\n/);
  await callHttp("cancelBooking", {tripId: trip.tripId, bookingId: id,
    reason: "SMS test", expectedPaidMinor: 0}, ownerToken);
  assert.equal((await settled(key("cancelled"))).status, "accepted");
  const all = await db.collection("message_outbox")
    .where("bookingKey", "==", `${trip.tripId}/${id}`).get();
  assert.equal(all.size, 2);

  // Owner-only tools and settings; nothing secret in the answer.
  const status = await callHttp("smsSettingsStatus", {}, ownerToken);
  assert.equal(status.mode, "simulated");
  assert.equal(status.deliveryReports, false);
  assert.doesNotMatch(JSON.stringify(status), /api_?key|not-set|user_?id/i);
  const swept = await callHttp("processMessageQueue", {}, ownerToken);
  assert.equal(typeof swept.tried, "number");
  const email = `viewer-${tag}@e2e.test`;
  await createStaff(email, password, {active: true, role: "coworker",
    permissions: {viewBookings: true}});
  const viewer = await signIn(email, password);
  for (const name of ["smsSettingsStatus", "processMessageQueue",
    "checkSmsAccount"]) {
    await assert.rejects(callHttp(name, {}, viewer),
      {status: "PERMISSION_DENIED"});
  }
  const resend = {messageId: key("cancelled"), requestId: "rs" + tag,
    confirmDuplicate: true};
  await assert.rejects(callHttp("resendMessage", resend, viewer),
    {status: "PERMISSION_DENIED"});
  await assert.rejects(callHttp("resendMessage", {...resend,
    messageId: key("confirmed")}, ownerToken),
  {status: "FAILED_PRECONDITION"}); // the booking is cancelled
  const copy = await callHttp("resendMessage", resend, ownerToken);
  const sent = await settled(copy.messageId);
  assert.equal(sent.status, "accepted");
  assert.equal(sent.resendOf, key("cancelled"));
  // Clients can never write the queue directly (rules), only read it.
});

test("Customer page over real HTTP: private headers, no token in the page, " +
  "current details, revocation and request limits", async () => {
  const id = "link_" + tag;
  await callHttp("bookSeats", {tripId: trip.tripId, requestId: id,
    passengerName: "Link Passenger", phone: "0771119900", seats: [7]},
  ownerToken);
  const made = await callHttp("createCustomerLink", {tripId: trip.tripId,
    bookingId: id, requestId: "cl" + tag}, ownerToken);
  assert.match(made.token, /^[A-Za-z0-9_-]{22}$/);
  const pageUrl = `${FUNCTIONS_URL}/customerPage/`;
  const page = await fetch(pageUrl);
  assert.equal(page.status, 200);
  const html = await page.text();
  assert.doesNotMatch(html, new RegExp(made.token));
  assert.match(page.headers.get("cache-control"), /no-store/);
  assert.match(page.headers.get("x-robots-tag"), /noindex/);
  assert.equal(page.headers.get("referrer-policy"), "no-referrer");
  assert.match(page.headers.get("content-security-policy"),
    /default-src 'none'; script-src 'nonce-[^']+'/);
  assert.doesNotMatch(html, /<script[^>]+src=|googletagmanager|analytics/i);
  const ask = (token) => fetch(pageUrl, {method: "POST",
    headers: {"Content-Type": "application/json"},
    body: JSON.stringify({token})});
  let r = await ask(made.token);
  assert.equal(r.status, 200);
  assert.match(r.headers.get("cache-control"), /no-store/);
  let v = await r.json();
  assert.equal(v.status, "CONFIRMED");
  assert.equal(v.paymentState, "No payment received yet");
  assert.equal(v.phoneMasked, "+94 77 *** 9900");
  await callHttp("recordPayment", {tripId: trip.tripId, bookingId: id,
    amountMinor: 50000, expectedPaidMinor: 0, method: "bank",
    reference: "PRIVATE-REF-9"}, ownerToken);
  v = await (await ask(made.token)).json();
  assert.equal(v.paymentState, "Partly paid");
  assert.doesNotMatch(JSON.stringify(v),
    /PRIVATE-REF|0771119900|owner-|@e2e\.test|recordedBy/);
  for (const bad of ["", "nope", "A".repeat(22)]) {
    const x = await ask(bad);
    assert.equal(x.status, 404);
    assert.deepEqual(await x.json(), {error: "invalid_link"});
  }
  await callHttp("revokeCustomerLinks", {tripId: trip.tripId, bookingId: id,
    requestId: "rv" + tag}, ownerToken);
  assert.equal((await ask(made.token)).status, 404);
  // Request limit (per client, per minute).
  let limited = false;
  for (let i = 0; i < 25 && !limited; i++) {
    limited = (await ask("B".repeat(22))).status === 429;
  }
  assert.equal(limited, true);
});

test("Disabling a staff profile blocks the next request", async () => {
  const email = `coworker-${tag}@e2e.test`;
  const uid = await createStaff(email, password, {active: true, role: "owner"});
  const token = await signIn(email, password);
  await db.collection("staff").doc(uid).update({active: false});
  await assert.rejects(callHttp("bookSeats", {tripId: trip.tripId,
    requestId: "blocked_" + tag, passengerName: "Blocked",
    phone: "0771112255", seats: [2]}, token), {status: "PERMISSION_DENIED"});
});

test("Owner provisions a coworker over HTTP; the coworker sets a password " +
  "with the link and can do only what was assigned", async () => {
  const email = `ravi-${tag}@e2e.test`;
  const requestId = "prov" + tag;
  const created = await callHttp("createStaffAccount",
    {requestId, name: "Ravi", email}, ownerToken);
  // A retried request returns the same account, never a second one.
  const again = await callHttp("createStaffAccount",
    {requestId, name: "Ravi", email}, ownerToken);
  assert.equal(again.uid, created.uid);
  assert.equal(again.alreadyCreated, true);
  // No password yet: signing in fails until the link is used.
  const coworkerPassword = newPassword();
  await assert.rejects(signIn(email, coworkerPassword));
  await usePasswordSetupCode(created.setupCode, coworkerPassword);
  const token = await signIn(email, coworkerPassword);

  // New coworker: no permissions at all.
  const booking = (id, seats) => ({tripId: trip.tripId, requestId: id,
    passengerName: "Coworker Booking", phone: "0771113344", seats});
  await assert.rejects(callHttp("bookSeats", booking("cw1_" + tag, [3]),
    token), {status: "PERMISSION_DENIED"});

  await callHttp("updateStaffAccess", {requestId: "grant" + tag,
    uid: created.uid, role: "coworker", active: true, expectedRevision: 1,
    permissions: {viewBookings: true, createBookings: true}}, ownerToken);
  await callHttp("bookSeats", booking("cw2_" + tag, [3]), token);
  // Allowed to book, not to cancel or to manage staff.
  await assert.rejects(callHttp("cancelBooking", {tripId: trip.tripId,
    bookingId: "cw2_" + tag, reason: "x", expectedPaidMinor: 0}, token),
  {status: "PERMISSION_DENIED"});
  await assert.rejects(callHttp("createStaffAccount", {requestId: "x" + tag,
    name: "X", email: `x-${tag}@e2e.test`}, token),
  {status: "PERMISSION_DENIED"});

  // Forgotten password: the owner issues a fresh link for the same login.
  const fresh = await callHttp("issueStaffSetupLink", {uid: created.uid},
    ownerToken);
  const secondPassword = newPassword();
  await usePasswordSetupCode(fresh.setupCode, secondPassword);
  await assert.rejects(signIn(email, coworkerPassword));
  const token2 = await signIn(email, secondPassword);
  await callHttp("bookSeats", booking("cw2b_" + tag, [4]), token2);
  await assert.rejects(callHttp("issueStaffSetupLink", {uid: created.uid},
    token2), {status: "PERMISSION_DENIED"});

  const off = await callHttp("updateStaffAccess", {requestId: "off" + tag,
    uid: created.uid, role: "coworker", active: false, expectedRevision: 2,
    permissions: {viewBookings: true, createBookings: true}}, ownerToken);
  assert.equal(off.loginUpdated, true);
  // The token issued before disabling is refused by every protected action.
  await assert.rejects(callHttp("bookSeats", booking("cw3_" + tag, [2]),
    token2), {status: "PERMISSION_DENIED"});
  await assert.rejects(signIn(email, secondPassword));
});

test.after(async () => {
  await db.terminate();
});
