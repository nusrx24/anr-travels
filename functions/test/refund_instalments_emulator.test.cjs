// Refund instalments against an isolated emulator (`npm run test:emulator`).
// Calls callable handlers via .run() with real Firestore transactions.
const test = require('node:test');
const assert = require('node:assert/strict');
const host = process.env.FIRESTORE_EMULATOR_HOST || '';
if (!/^(127\.0\.0\.1|localhost):\d+$/.test(host) ||
    process.env.GCLOUD_PROJECT !== 'demo-anr-travels') {
  throw new Error('Use a local demo-anr-travels Firestore emulator only.');
}
process.env.FUNCTIONS_EMULATOR = 'true';
// Only a placeholder for the emulator guard; the test runner's own value wins.
process.env.FIREBASE_AUTH_EMULATOR_HOST ||= '127.0.0.1:9399';
const {Timestamp, getFirestore} = require('firebase-admin/firestore');
const {bookSeats, cancelBooking, recordPayment, recordRefund}
  = require('../lib/index.js');
const db = getFirestore();
const suffix = Date.now().toString(36);
const owner = 'inst_owner_' + suffix;
const call = (fn, data, uid = owner) => fn.run({data, auth: {uid}});
let seq = 0;

async function outcome(promise) {
  try {
    await promise;
    return 'ok';
  } catch (e) {
    return e.code || String(e);
  }
}

/** Booking of 2 seats (Rs. 3,200), `paid` received, then cancelled. */
async function cancelled(paid = 320000, {cancel = true} = {}) {
  const tripId = 'inst_' + suffix + '_' + (++seq);
  const trip = db.collection('trips').doc(tripId);
  await db.collection('staff').doc(owner)
    .set({active: true, role: 'owner', name: 'Owner Test'});
  await trip.set({status: 'open', testOnly: true, seatNumbers: [1, 2, 3],
    seatCount: 3, fareMinor: 160000,
    departureAt: Timestamp.fromMillis(Date.now() + 86400000)});
  await call(bookSeats, {tripId, requestId: 'orig', passengerName: 'Orig',
    phone: '0771234567', seats: [1, 2]});
  if (paid) {
    await call(recordPayment, {tripId, bookingId: 'orig', amountMinor: paid,
      expectedPaidMinor: 0, method: 'cash', reference: ''});
  }
  if (cancel) {
    await call(cancelBooking, {tripId, bookingId: 'orig', reason: 'Test',
      expectedPaidMinor: paid});
  }
  const booking = trip.collection('bookings').doc('orig');
  const refund = (requestId, amountMinor, expectedRefundedMinor,
    extra = {}) => call(recordRefund, {tripId, bookingId: 'orig', requestId,
    amountMinor, expectedRefundedMinor, kind: 'part', method: 'cash',
    reference: '', confirmedReturned: true, ...extra});
  const state = async () => (await booking.get()).data();
  const entries = async () => (await booking.collection('refunds').get())
    .docs.map((d) => ({id: d.id, ...d.data()}));
  return {tripId, trip, booking, refund, state, entries};
}

test('Part, part, then the remaining balance; every instalment is kept',
  async () => {
    const f = await cancelled();
    let r = await f.refund('r1', 100000, 0);
    assert.equal(r.refundStatus, 'partially_refunded');
    assert.equal(r.remainingMinor, 220000);
    let b = await f.state();
    assert.equal(b.refundedMinor, 100000);
    assert.equal(b.refundStatus, 'partially_refunded');

    await f.refund('r2', 20000, 100000, {method: 'bank', reference: 'BOC9'});
    r = await f.refund('r3', 200000, 120000, {kind: 'full_balance'});
    assert.equal(r.refundStatus, 'refunded');
    b = await f.state();
    assert.equal(b.refundedMinor, 320000);
    assert.equal(b.refundStatus, 'refunded');
    // Entitlement and money received are untouched.
    assert.equal(b.refundDueMinor, 320000);
    assert.equal(b.paidMinor, 320000);
    assert.equal((await f.booking.collection('payments').get()).size, 1);

    const list = (await f.entries()).sort((a, c) =>
      a.previousRefundedMinor - c.previousRefundedMinor);
    assert.deepEqual(list.map((e) => [e.id, e.amountMinor, e.method]),
      [['r1', 100000, 'cash'], ['r2', 20000, 'bank'], ['r3', 200000, 'cash']]);
    assert.equal(list[1].reference, 'BOC9');
    assert.equal(list[0].recordedBy, owner);
    assert.equal(list[0].recordedByName, 'Owner Test');
    assert.ok(list[0].recordedAt instanceof Timestamp);
    const events = await f.booking.collection('events').get();
    assert.equal(events.docs.filter((d) =>
      d.get('action') === 'refund_recorded').length, 3);
    // Nothing more can be recorded.
    assert.equal(await outcome(f.refund('r4', 1, 320000)),
      'failed-precondition');
  });

test('Full refund in one step', async () => {
  const f = await cancelled();
  await f.refund('all', 320000, 0, {kind: 'full_balance'});
  const b = await f.state();
  assert.equal(b.refundStatus, 'refunded');
  assert.equal((await f.entries()).length, 1);
});

test('An advance-paid booking is refunded only the advance', async () => {
  const f = await cancelled(50000);
  assert.equal((await f.state()).refundDueMinor, 50000);
  assert.equal(await outcome(f.refund('big', 50001, 0)),
    'failed-precondition');
  await f.refund('adv', 20000, 0);
  await f.refund('rest', 30000, 20000, {kind: 'full_balance'});
  const b = await f.state();
  assert.equal(b.refundStatus, 'refunded');
  assert.equal(b.totalMinor, 320000);
  assert.equal(b.paidMinor, 50000);
});

test('Zero, negative, fractional and excessive amounts record nothing',
  async () => {
    const f = await cancelled();
    for (const amount of [0, -100, 10.5]) {
      assert.equal(await outcome(f.refund('bad', amount, 0)),
        'invalid-argument', String(amount));
    }
    assert.equal(await outcome(f.refund('bad', 320001, 0)),
      'failed-precondition');
    assert.equal((await f.entries()).length, 0);
    assert.equal((await f.state()).refundedMinor, 0);
  });

test('Active and unpaid-cancelled bookings have no refund to record',
  async () => {
    const active = await cancelled(50000, {cancel: false});
    assert.equal(await outcome(active.refund('x', 100, 0)),
      'failed-precondition');
    const unpaid = await cancelled(0);
    assert.equal((await unpaid.state()).refundStatus, 'not_required');
    assert.equal(await outcome(unpaid.refund('x', 100, 0)),
      'failed-precondition');
  });

test('A retried request (lost response) is recorded only once', async () => {
  const f = await cancelled();
  const first = await f.refund('lost', 100000, 0);
  const retry = await f.refund('lost', 100000, 0);
  assert.equal(first.alreadyRecorded, false);
  assert.equal(retry.alreadyRecorded, true);
  assert.equal((await f.entries()).length, 1);
  assert.equal((await f.state()).refundedMinor, 100000);
});

test('Reusing a request ID with different details is rejected', async () => {
  const f = await cancelled();
  await f.refund('same', 100000, 0);
  assert.equal(await outcome(f.refund('same', 200000, 0)), 'already-exists');
  assert.equal(await outcome(f.refund('same', 100000, 0,
    {method: 'bank', reference: 'X'})), 'already-exists');
  assert.equal((await f.state()).refundedMinor, 100000);
});

test('Concurrent refunds never exceed the remaining balance', async () => {
  const f = await cancelled();
  const results = await Promise.allSettled([
    f.refund('a', 200000, 0), f.refund('b', 200000, 0),
    f.refund('c', 320000, 0, {kind: 'full_balance'}),
  ]);
  assert.equal(results.filter((r) => r.status === 'fulfilled').length, 1);
  const b = await f.state();
  const entries = await f.entries();
  assert.equal(entries.length, 1);
  assert.equal(b.refundedMinor, entries[0].amountMinor);
  assert.ok(b.refundedMinor <= b.refundDueMinor);
});

test('A stale "Return full balance" asks for a fresh review', async () => {
  const f = await cancelled();
  // Staff A reviews: Rs. 3,200 remaining. Staff B returns Rs. 1,000 first.
  await f.refund('staffB', 100000, 0);
  assert.equal(await outcome(f.refund('staffA', 320000, 0,
    {kind: 'full_balance'})), 'failed-precondition');
  assert.equal((await f.state()).refundedMinor, 100000);
  // After refreshing, A records the real remaining balance.
  await f.refund('staffA2', 220000, 100000, {kind: 'full_balance'});
  assert.equal((await f.state()).refundStatus, 'refunded');
});

test('Earlier full_refund records stay valid and are not duplicated',
  async () => {
    // A booking refunded by the earlier version (fixed full_refund entry).
    const f = await cancelled();
    const legacy = {tripId: f.tripId, bookingId: 'orig',
      expectedRefundMinor: 320000, method: 'cash', reference: '',
      confirmedReturned: true};
    await call(recordRefund, legacy);
    let b = await f.state();
    assert.equal(b.refundStatus, 'refunded');
    assert.deepEqual((await f.entries()).map((e) => e.id), ['full_refund']);
    // An unconfirmed request saved by the old app can be retried safely.
    assert.equal((await call(recordRefund, legacy)).alreadyRecorded, true);
    assert.equal(await outcome(f.refund('more', 1, 320000)),
      'failed-precondition');
    b = await f.state();
    assert.equal(b.refundedMinor, 320000);
    assert.equal((await f.entries()).length, 1);

    // A document written exactly as the earlier code wrote it.
    const g = await cancelled();
    await g.booking.collection('refunds').doc('full_refund').set({
      amountMinor: 320000, method: 'cash', reference: '', currency: 'LKR',
      recordedBy: owner, recordedAt: Timestamp.now(), testOnly: true,
      fingerprint: 'old'});
    await g.booking.update({refundedMinor: 320000, refundStatus: 'refunded'});
    assert.equal(await outcome(g.refund('x', 1, 320000)),
      'failed-precondition');
    assert.equal((await g.entries()).length, 1);
  });

test('A pending refund from before instalments works with the new flow',
  async () => {
    const f = await cancelled();
    // Pending state exactly as the earlier cancellation wrote it.
    const b = await f.state();
    assert.equal(b.refundStatus, 'pending');
    assert.equal(b.refundedMinor, 0);
    await f.refund('p1', 120000, 0);
    await f.refund('p2', 200000, 120000, {kind: 'full_balance'});
    assert.equal((await f.state()).refundStatus, 'refunded');
  });

test('"Refund pending" search includes partially refunded bookings',
  async () => {
    const tripId = 'inst_search_' + suffix;
    const trip = db.collection('trips').doc(tripId);
    await db.collection('staff').doc(owner)
      .set({active: true, role: 'owner', name: 'Owner Test'});
    await trip.set({status: 'open', testOnly: true, seatNumbers: [1, 2, 3],
      seatCount: 3, fareMinor: 100000,
      departureAt: Timestamp.fromMillis(Date.now() + 86400000)});
    for (const [id, seat] of [['pend', 1], ['part', 2], ['done', 3]]) {
      await call(bookSeats, {tripId, requestId: id, passengerName: id,
        phone: '0771234567', seats: [seat]});
      await call(recordPayment, {tripId, bookingId: id, amountMinor: 100000,
        expectedPaidMinor: 0, method: 'cash', reference: ''});
      await call(cancelBooking, {tripId, bookingId: id, reason: 'x',
        expectedPaidMinor: 100000});
    }
    const pay = (id, requestId, amount, prev, kind = 'part') =>
      call(recordRefund, {tripId, bookingId: id, requestId,
        amountMinor: amount, expectedRefundedMinor: prev, kind,
        method: 'cash', reference: '', confirmedReturned: true});
    await pay('part', 'p1', 40000, 0);
    await pay('done', 'd1', 100000, 0, 'full_balance');
    const snap = await db.collectionGroup('bookings')
      .where('refundStatus', 'in', ['pending', 'partially_refunded'])
      .where('tripId', '==', tripId)
      .orderBy('departureAt', 'desc').get();
    assert.deepEqual(snap.docs.map((d) => d.id).sort(), ['part', 'pend']);
  });

test('Cancel → rebook → several refunds never touch the new seats',
  async () => {
    const f = await cancelled();
    await call(bookSeats, {tripId: f.tripId, requestId: 'next',
      passengerName: 'Next', phone: '0771234568', seats: [1, 2]});
    await f.refund('i1', 100000, 0);
    await f.refund('i1', 100000, 0); // retried
    await f.refund('i2', 220000, 100000, {kind: 'full_balance'});
    await call(cancelBooking, {tripId: f.tripId, bookingId: 'orig',
      reason: 'Repeat', expectedPaidMinor: 320000}); // old retry
    const seats = await f.trip.collection('seat_reservations').get();
    assert.deepEqual(seats.docs.map((d) => [d.id, d.get('bookingId')]).sort(),
      [['1', 'next'], ['2', 'next']]);
    const next = (await f.trip.collection('bookings').doc('next').get())
      .data();
    assert.equal(next.status, 'confirmed');
    assert.equal(next.paidMinor, 0);
  });

test.after(async () => {
  await db.terminate();
});
