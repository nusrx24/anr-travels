// Partial seat cancellation and the "Full balance" payment check, against
// an isolated Firestore emulator only: `npm run test:emulator`. Calls the
// real handlers with real transactions.
const test = require('node:test');
const assert = require('node:assert/strict');
const host = process.env.FIRESTORE_EMULATOR_HOST || '';
if (!/^(127\.0\.0\.1|localhost):\d+$/.test(host)) {
  throw new Error('Local FIRESTORE_EMULATOR_HOST is required.');
}
if (process.env.GCLOUD_PROJECT !== 'demo-anr-travels') {
  throw new Error('Use the isolated demo-anr-travels test project only.');
}
process.env.FUNCTIONS_EMULATOR = 'true';
process.env.FIREBASE_AUTH_EMULATOR_HOST ||= '127.0.0.1:9399';
const {Timestamp, getFirestore} = require('firebase-admin/firestore');
const {bookSeats, cancelSeats, cancelBooking, recordPayment, recordRefund}
  = require('../lib/index.js');
const {tripLine} = require('../lib/reports.js');
const db = getFirestore();
const suffix = Date.now().toString(36);
let seq = 0;
const owner = 'seats_owner_' + suffix;
const call = (fn, data, uid = owner) => fn.run({data, auth: {uid}});
const FARE = 100000; // Rs. 1,000.00 per seat

async function outcome(promise) {
  try {
    await promise;
    return 'ok';
  } catch (e) {
    return e.code || String(e);
  }
}

async function openTrip() {
  const tripId = 'seats_' + suffix + '_' + (++seq);
  await db.collection('staff').doc(owner).set({active: true, role: 'owner'});
  const trip = db.collection('trips').doc(tripId);
  const seats = [1, 2, 3, 4, 5, 6, 7, 8];
  await trip.set({status: 'open', testOnly: true,
    departureAt: Timestamp.fromMillis(Date.now() + 24 * 3600000),
    seatNumbers: seats, seatCount: seats.length, fareMinor: FARE,
    route: {name: 'Eravur → Colombo'}});
  return {tripId, trip};
}
/** A booking of `seats`, with `paid` received (one cash payment). */
async function booked(t, id, seats, paid = 0, seatGenders) {
  await call(bookSeats, {tripId: t.tripId, requestId: id, seats,
    passengerName: 'Passenger ' + id, phone: '0771234567',
    ...(seatGenders ? {seatGenders} : {})});
  if (paid > 0) {
    await call(recordPayment, {tripId: t.tripId, bookingId: id,
      amountMinor: paid, expectedPaidMinor: 0, method: 'cash',
      reference: ''});
  }
  return t.trip.collection('bookings').doc(id);
}
const get = async (ref) => (await ref.get()).data();
const held = async (trip) => Object.fromEntries((await trip
  .collection('seat_reservations').get()).docs
  .map((d) => [d.id, d.get('bookingId')]));
async function cancel(t, id, seats, requestId, extra = {}) {
  const b = await get(t.trip.collection('bookings').doc(id));
  return call(cancelSeats, {tripId: t.tripId, bookingId: id,
    requestId: requestId ?? 'r' + (++seq), seats,
    expectedSeats: b.seats, expectedPaidMinor: b.paidMinor,
    reason: 'Two passengers cannot travel', ...extra});
}
async function refund(t, id, amountMinor, kind = 'part') {
  const b = await get(t.trip.collection('bookings').doc(id));
  return call(recordRefund, {tripId: t.tripId, bookingId: id,
    requestId: 'rf' + (++seq), amountMinor,
    expectedRefundedMinor: b.refundedMinor ?? 0, kind, method: 'cash',
    reference: '', confirmedReturned: true});
}

test('5 seats → cancel 2 → 3 stay reserved; history and SMS record it',
  async () => {
    const t = await openTrip();
    const ref = await booked(t, 'five', [1, 2, 3, 4, 5], 0,
      {1: 'female', 4: 'male'});
    const r = await cancel(t, 'five', [2, 4], 'req1');
    assert.deepEqual(r.seatsKept, [1, 3, 5]);
    const b = await get(ref);
    assert.equal(b.status, 'confirmed');
    assert.deepEqual(b.seats, [1, 3, 5]);
    assert.deepEqual(b.cancelledSeats, [2, 4]);
    assert.deepEqual(b.originalSeats, [1, 2, 3, 4, 5]);
    assert.equal(b.totalMinor, 3 * FARE);
    assert.equal(b.originalTotalMinor, 5 * FARE);
    assert.equal(b.paymentStatus, 'unpaid');
    assert.equal(b.refundDueMinor, undefined);
    // Per-seat passenger details are kept (never rewritten).
    assert.equal(b.seatGenders['1'], 'female');
    assert.equal(b.seatGenders['4'], 'male');
    assert.deepEqual(await held(t.trip), {1: 'five', 3: 'five', 5: 'five'});
    const ev = await get(ref.collection('events').doc('seats_cancelled_req1'));
    assert.equal(ev.action, 'seats_cancelled');
    assert.equal(ev.actorUid, owner);
    assert.equal(ev.reason, 'Two passengers cannot travel');
    assert.deepEqual(ev.seats, [2, 4]);
    assert.equal(ev.totalMinorBefore, 5 * FARE);
    assert.equal(ev.totalMinorAfter, 3 * FARE);
    assert.equal(ev.refundPolicy, 'retain-against-remaining-v1');
    assert.ok(ev.at || ev.createdAt);
    const sms = await get(db.collection('message_outbox')
      .doc(`${t.tripId}~five~seats_cancelled_req1`));
    assert.equal(sms.kind, 'seats_cancelled');
    assert.match(sms.text, /Seats Cancelled: 02, 04/);
    assert.match(sms.text, /Seats Still Booked: 01, 03, 05/);
    assert.match(sms.text, /New Booking Total: Rs\. 3,000\.00/);
    assert.ok(!/female|male|gender/i.test(sms.text));
  });

test('Only the cancelled seats can be rebooked', async () => {
  const t = await openTrip();
  await booked(t, 'keep', [1, 2, 3, 4, 5]);
  await cancel(t, 'keep', [4, 5]);
  const book = (id, seats) => call(bookSeats, {tripId: t.tripId,
    requestId: id, seats, passengerName: 'New ' + id, phone: '0771234568'});
  assert.equal(await outcome(book('n1', [3])), 'already-exists');
  assert.equal(await outcome(book('n2', [4])), 'ok');
  assert.deepEqual(await held(t.trip),
    {1: 'keep', 2: 'keep', 3: 'keep', 4: 'n2'});
});

test('Unpaid, partly paid and fully paid (confirmed policy)', async () => {
  const t = await openTrip();
  // Unpaid: the total falls; nothing is refundable.
  const unpaid = await booked(t, 'u', [1, 2, 3, 4, 5]);
  await cancel(t, 'u', [1, 2]);
  let b = await get(unpaid);
  assert.equal(b.totalMinor, 3 * FARE);
  assert.equal(b.paymentStatus, 'unpaid');
  // Partly paid, still below the new total: the balance falls only.
  const t2 = await openTrip();
  const low = await booked(t2, 'low', [1, 2, 3, 4, 5], 2 * FARE);
  await cancel(t2, 'low', [4, 5]);
  b = await get(low);
  assert.equal(b.totalMinor, 3 * FARE);
  assert.equal(b.paymentStatus, 'partial');
  assert.equal(b.refundDueMinor, undefined);
});

test('Partly and fully paid above the new total: only the excess is due',
  async () => {
    const t = await openTrip();
    const part = await booked(t, 'p', [1, 2, 3, 4, 5], 4 * FARE);
    await cancel(t, 'p', [4, 5]);
    let b = await get(part);
    assert.equal(b.totalMinor, 3 * FARE);
    assert.equal(b.paidMinor, 4 * FARE); // receipts never reduced
    assert.equal(b.paymentStatus, 'paid');
    assert.equal(b.refundDueMinor, FARE);
    assert.equal(b.refundStatus, 'pending');
    // Nothing is owed now, so no further payment is accepted.
    assert.equal(await outcome(call(recordPayment, {tripId: t.tripId,
      bookingId: 'p', amountMinor: 100, expectedPaidMinor: 4 * FARE,
      method: 'cash', reference: ''})), 'failed-precondition');
    const t2 = await openTrip();
    const full = await booked(t2, 'f', [1, 2, 3, 4, 5], 5 * FARE);
    await cancel(t2, 'f', [1, 2]);
    b = await get(full);
    assert.equal(b.refundDueMinor, 2 * FARE);
    assert.equal((await full.collection('payments').get()).size, 1);
  });

test('Repeated partial cancellations count refunds already returned',
  async () => {
    const t = await openTrip();
    const ref = await booked(t, 'r', [1, 2, 3, 4, 5], 5 * FARE);
    await cancel(t, 'r', [1, 2]); // due 2,000
    await refund(t, 'r', 150000); // 1,500 returned
    let b = await get(ref);
    assert.equal(b.refundStatus, 'partially_refunded');
    await cancel(t, 'r', [3]); // total 2,000 → due 3,000
    b = await get(ref);
    assert.equal(b.refundDueMinor, 3 * FARE);
    assert.equal(b.refundedMinor, 150000);
    assert.equal(b.refundStatus, 'partially_refunded');
    await refund(t, 'r', 150000, 'full_balance');
    b = await get(ref);
    assert.equal(b.refundStatus, 'refunded');
    assert.equal(b.refundedMinor, 3 * FARE);
    // The last two seats: the existing full cancellation. Everything
    // received is due back; what was already returned stays counted.
    await call(cancelBooking, {tripId: t.tripId, bookingId: 'r',
      reason: 'Trip cancelled by passenger', expectedPaidMinor: 5 * FARE});
    b = await get(ref);
    assert.equal(b.status, 'cancelled');
    assert.equal(b.refundDueMinor, 5 * FARE);
    assert.equal(b.refundedMinor, 3 * FARE);
    assert.equal(b.refundStatus, 'partially_refunded');
    assert.deepEqual(await held(t.trip), {});
    await refund(t, 'r', 2 * FARE, 'full_balance');
    b = await get(ref);
    assert.equal(b.refundStatus, 'refunded');
    // No receipt is ever deleted or rewritten.
    assert.equal((await ref.collection('payments').get()).size, 1);
    assert.equal((await ref.collection('refunds').get()).size, 3);
    const msg = await get(db.collection('message_outbox')
      .doc(`${t.tripId}~r~cancelled`));
    assert.match(msg.text, /Already Returned: Rs\. 3,000\.00/);
    assert.match(msg.text, /Refund Owed: Rs\. 2,000\.00/);
  });

test('A payment and a seat cancellation at once never both use old figures',
  async () => {
    const t = await openTrip();
    const ref = await booked(t, 'race', [1, 2, 3, 4, 5]);
    const results = await Promise.allSettled([
      call(recordPayment, {tripId: t.tripId, bookingId: 'race',
        amountMinor: 5 * FARE, expectedPaidMinor: 0, method: 'cash',
        reference: ''}),
      cancel(t, 'race', [1, 2]),
    ]);
    assert.equal(results.filter((r) => r.status === 'fulfilled').length, 1);
    const b = await get(ref);
    if (results[0].status === 'fulfilled') {
      assert.equal(b.paidMinor, 5 * FARE);
      assert.equal(b.cancelledSeats, undefined);
    } else {
      assert.equal(b.paidMinor, 0);
      assert.deepEqual(b.seats, [3, 4, 5]);
    }
  });

test('Cancelling a seat while someone rebooks it: one clean result',
  async () => {
    const t = await openTrip();
    await booked(t, 'a', [1, 2, 3]);
    const b = await get(t.trip.collection('bookings').doc('a'));
    const results = await Promise.allSettled([
      call(cancelSeats, {tripId: t.tripId, bookingId: 'a', requestId: 'c1',
        seats: [3], expectedSeats: b.seats, expectedPaidMinor: 0,
        reason: 'Changed plans'}),
      call(bookSeats, {tripId: t.tripId, requestId: 'b', seats: [3],
        passengerName: 'B', phone: '0771234569'}),
    ]);
    assert.equal(results[0].status, 'fulfilled');
    const seats = await held(t.trip);
    assert.equal(seats[1], 'a');
    assert.equal(seats[2], 'a');
    assert.equal(seats[3], results[1].status === 'fulfilled' ? 'b' :
      undefined);
  });

test('A retry after a lost response changes nothing', async () => {
  const t = await openTrip();
  const ref = await booked(t, 'retry', [1, 2, 3, 4]);
  const first = await cancel(t, 'retry', [2], 'same');
  const before = await get(ref);
  // The same request again (as after a lost response).
  const again = await call(cancelSeats, {tripId: t.tripId,
    bookingId: 'retry', requestId: 'same', seats: [2],
    expectedSeats: [1, 2, 3, 4], expectedPaidMinor: 0,
    reason: 'Two passengers cannot travel'});
  assert.equal(first.alreadyCancelled, false);
  assert.equal(again.alreadyCancelled, true);
  assert.deepEqual(again.seatsKept, [1, 3, 4]);
  assert.deepEqual(await get(ref), before);
  // The same request reference with other seats is refused.
  assert.equal(await outcome(call(cancelSeats, {tripId: t.tripId,
    bookingId: 'retry', requestId: 'same', seats: [3],
    expectedSeats: [1, 3, 4], expectedPaidMinor: 0,
    reason: 'Two passengers cannot travel'})), 'already-exists');
  // A new request made from an old screen (seats changed) is refused.
  assert.equal(await outcome(call(cancelSeats, {tripId: t.tripId,
    bookingId: 'retry', requestId: 'other', seats: [3],
    expectedSeats: [1, 2, 3, 4], expectedPaidMinor: 0,
    reason: 'Old screen'})), 'failed-precondition');
});

test('Every remaining seat uses full cancellation; permission enforced',
  async () => {
    const t = await openTrip();
    await booked(t, 'all', [1, 2]);
    assert.equal(await outcome(cancel(t, 'all', [1, 2])),
      'failed-precondition');
    const clerk = 'seats_clerk_' + suffix;
    await db.collection('staff').doc(clerk).set({active: true,
      role: 'coworker', permissions: {viewBookings: true,
        createBookings: true, recordPayments: true}});
    const b = await get(t.trip.collection('bookings').doc('all'));
    assert.equal(await outcome(call(cancelSeats, {tripId: t.tripId,
      bookingId: 'all', requestId: 'x', seats: [1], expectedSeats: b.seats,
      expectedPaidMinor: 0, reason: 'No permission'}, clerk)),
    'permission-denied');
    assert.deepEqual(await held(t.trip), {1: 'all', 2: 'all'});
  });

test('Full balance: the server rechecks the exact current balance',
  async () => {
    const t = await openTrip();
    await booked(t, 'fb', [1, 2, 3, 4, 5]);
    const pay = (amountMinor, expectedPaidMinor, extra = {}) =>
      call(recordPayment, {tripId: t.tripId, bookingId: 'fb', amountMinor,
        expectedPaidMinor, method: 'cash', reference: '',
        fullBalance: true, ...extra});
    // Seats cancelled after staff filled in "Full balance — Rs. 5,000".
    await cancel(t, 'fb', [4, 5]);
    assert.equal(await outcome(pay(5 * FARE, 0)), 'failed-precondition');
    // Another staff member records Rs. 1,000 meanwhile.
    await call(recordPayment, {tripId: t.tripId, bookingId: 'fb',
      amountMinor: FARE, expectedPaidMinor: 0, method: 'cash',
      reference: ''});
    // Refused by the existing duplicate-payment protection (a payment was
    // already recorded from the balance this staff member saw).
    assert.equal(await outcome(pay(3 * FARE, 0)), 'already-exists');
    // After refreshing: the exact balance is accepted once.
    const ok = await pay(2 * FARE, FARE);
    assert.equal(ok.alreadyRecorded, false);
    const retry = await pay(2 * FARE, FARE);
    assert.equal(retry.alreadyRecorded, true);
    const b = await get(t.trip.collection('bookings').doc('fb'));
    assert.equal(b.paidMinor, 3 * FARE);
    assert.equal(b.paymentStatus, 'paid');
  });

test('Trip report: still owed and refunds due on cancelled seats',
  async () => {
    const t = await openTrip();
    await booked(t, 'paid', [1, 2, 3, 4, 5], 5 * FARE);
    await cancel(t, 'paid', [4, 5]); // 2,000 due back
    await booked(t, 'owes', [6, 7]); // 2,000 still owed
    const line = await tripLine(t.trip, 8);
    assert.equal(line.occupiedSeats, 5);
    assert.equal(line.activeValueMinor, 5 * FARE);
    assert.equal(line.outstandingMinor, 2 * FARE);
    assert.equal(line.refundLiabilityMinor, 2 * FARE);
    assert.equal(line.receivedMinor, 5 * FARE);
  });

test.after(async () => {
  await db.terminate();
});
