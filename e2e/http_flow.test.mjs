// Callables over real HTTP with real Auth-emulator ID tokens.
// Run: cd e2e; npm run http
import test from "node:test";
import assert from "node:assert/strict";
import {db, createStaff, signIn, callHttp, seedTripDraft, newPassword}
  from "./common.mjs";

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

test("Disabling a staff profile blocks the next request", async () => {
  const email = `coworker-${tag}@e2e.test`;
  const uid = await createStaff(email, password, {active: true, role: "owner"});
  const token = await signIn(email, password);
  await db.collection("staff").doc(uid).update({active: false});
  await assert.rejects(callHttp("bookSeats", {tripId: trip.tripId,
    requestId: "blocked_" + tag, passengerName: "Blocked",
    phone: "0771112255", seats: [2]}, token), {status: "PERMISSION_DENIED"});
});

test.after(async () => {
  await db.terminate();
});
