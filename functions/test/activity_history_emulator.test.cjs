// Booking activity history against isolated emulators (`npm run test:emulator`).
const test = require('node:test');
const assert = require('node:assert/strict');
const host = process.env.FIRESTORE_EMULATOR_HOST || '';
if (!/^(127\.0\.0\.1|localhost):\d+$/.test(host) ||
    process.env.GCLOUD_PROJECT !== 'demo-anr-travels') {
  throw new Error('Use a local demo-anr-travels Firestore emulator only.');
}
process.env.FUNCTIONS_EMULATOR = 'true';
process.env.FIREBASE_AUTH_EMULATOR_HOST ||= '127.0.0.1:9399';
const {Timestamp, getFirestore} = require('firebase-admin/firestore');
const fns = require('../lib/index.js');
const db = getFirestore();
const s = Date.now().toString(36);
const call = (fn, data, uid) => fn.run({data, auth: {uid}});
const PERMS = ['viewBookings', 'createBookings', 'cancelBookings',
  'recordPayments', 'recordRefunds', 'manageFleet', 'viewReports'];
let seq = 0;

async function staff(name, granted, role = 'coworker') {
  const uid = `hist_${name.toLowerCase()}_${s}`;
  await db.collection('staff').doc(uid).set({role, active: true, name,
    permissions: Object.fromEntries(PERMS.map((p) =>
      [p, granted.includes(p)]))});
  return uid;
}
async function trip() {
  const tripId = 'hist_trip_' + s + '_' + (++seq);
  await db.collection('trips').doc(tripId).set({status: 'open',
    testOnly: true, seatNumbers: [1, 2, 3, 4], seatCount: 4,
    fareMinor: 160000,
    departureAt: Timestamp.fromMillis(Date.now() + 86400000)});
  return tripId;
}
const events = async (tripId, bookingId) => Object.fromEntries(
  (await db.collection('trips').doc(tripId).collection('bookings')
    .doc(bookingId).collection('events').get())
    .docs.map((d) => [d.id, d.data()]));

let people;
test.before(async () => {
  people = {
    ela: await staff('Ela', ['viewBookings', 'createBookings']),
    kamal: await staff('Kamal', ['viewBookings', 'cancelBookings']),
    ravi: await staff('Ravi', ['viewBookings', 'recordPayments',
      'recordRefunds']),
    owner: await staff('Nusair', [], 'owner'),
  };
});

test('Each action is recorded once, by the right person, with details',
  async () => {
    const tripId = await trip();
    const {ela, kamal, ravi, owner} = people;
    await call(fns.bookSeats, {tripId, requestId: 'b1', passengerName:
      'Fathima', phone: '0771234567', seats: [2, 1]}, ela);
    await call(fns.recordPayment, {tripId, bookingId: 'b1',
      amountMinor: 320000, expectedPaidMinor: 0, method: 'bank',
      reference: 'BOC-7'}, ravi);
    await call(fns.cancelBooking, {tripId, bookingId: 'b1',
      reason: 'Passenger changed plans', expectedPaidMinor: 320000}, kamal);
    await call(fns.recordRefund, {tripId, bookingId: 'b1', requestId: 'r1',
      amountMinor: 100000, expectedRefundedMinor: 0, kind: 'part',
      method: 'cash', reference: '', confirmedReturned: true}, ravi);
    await call(fns.recordRefund, {tripId, bookingId: 'b1', requestId: 'r2',
      amountMinor: 220000, expectedRefundedMinor: 100000,
      kind: 'full_balance', method: 'cash', reference: 'R2',
      confirmedReturned: true}, owner);

    const e = await events(tripId, 'b1');
    assert.deepEqual(Object.keys(e).sort(),
      ['cancelled', 'created', 'received_0', 'refund_r1', 'refund_r2']);
    for (const ev of Object.values(e)) {
      assert.equal(ev.category, 'booking');
      assert.equal(ev.tripId, tripId);
      assert.equal(ev.bookingId, 'b1');
      assert.equal(ev.shortRef, 'B1');
      assert.equal(ev.passengerName, 'Fathima');
      assert.ok(ev.at instanceof Timestamp);
    }
    assert.deepEqual([e.created.actorName, e.created.actorUid],
      ['Ela', ela]);
    assert.deepEqual(e.created.seats, [1, 2]);
    assert.equal(e.created.totalMinor, 320000);
    assert.deepEqual([e.received_0.actorName, e.received_0.reference,
      e.received_0.paidMinorBefore, e.received_0.paidMinorAfter,
      e.received_0.balanceMinorAfter], ['Ravi', 'BOC-7', 0, 320000, 0]);
    assert.deepEqual([e.cancelled.actorName, e.cancelled.reason,
      e.cancelled.refundDueMinor, e.cancelled.paidMinor],
    ['Kamal', 'Passenger changed plans', 320000, 320000]);
    assert.deepEqual(e.cancelled.seats, [1, 2]);
    assert.deepEqual([e.refund_r1.actorName, e.refund_r1.amountMinor,
      e.refund_r1.remainingMinorAfter, e.refund_r1.refundStatus],
    ['Ravi', 100000, 220000, 'partially_refunded']);
    assert.deepEqual([e.refund_r2.actorName, e.refund_r2.refundedMinorBefore,
      e.refund_r2.remainingMinorAfter, e.refund_r2.refundStatus],
    ['Nusair', 100000, 0, 'refunded']);
    // Original totals stay unchanged.
    const b = (await db.collection('trips').doc(tripId).collection('bookings')
      .doc('b1').get()).data();
    assert.deepEqual([b.paidMinor, b.refundDueMinor, b.totalMinor],
      [320000, 320000, 320000]);
  });

test('Retries and double clicks add no events; failures add none',
  async () => {
    const tripId = await trip();
    const {ela, ravi, owner} = people;
    const book = {tripId, requestId: 'b2', passengerName: 'P',
      phone: '0771234567', seats: [3]};
    const pay = {tripId, bookingId: 'b2', amountMinor: 50000,
      expectedPaidMinor: 0, method: 'cash', reference: ''};
    await Promise.all([call(fns.bookSeats, book, ela),
      call(fns.bookSeats, book, ela)]);
    await call(fns.recordPayment, pay, ravi);
    await call(fns.recordPayment, pay, ravi); // lost response, retried
    await assert.rejects(call(fns.recordPayment, {...pay, amountMinor:
      999999, expectedPaidMinor: 50000}, ravi)); // overpayment
    await call(fns.cancelBooking, {tripId, bookingId: 'b2', reason: 'x',
      expectedPaidMinor: 50000}, owner);
    await call(fns.cancelBooking, {tripId, bookingId: 'b2', reason: 'x',
      expectedPaidMinor: 50000}, owner); // retried
    const refund = (id, amount, prev, uid) => call(fns.recordRefund,
      {tripId, bookingId: 'b2', requestId: id, amountMinor: amount,
        expectedRefundedMinor: prev, kind: 'part', method: 'cash',
        reference: '', confirmedReturned: true}, uid);
    // Two staff at the same moment: only one is recorded.
    const results = await Promise.allSettled([refund('x1', 30000, 0, ravi),
      refund('x2', 30000, 0, owner)]);
    assert.equal(results.filter((r) => r.status === 'fulfilled').length, 1);
    await assert.rejects(refund('x3', 50000, 0, ravi)); // stale review
    const e = await events(tripId, 'b2');
    assert.equal(Object.keys(e).length, 4,
      Object.keys(e).join(', ')); // created, payment, cancelled, 1 refund
  });

test('Names are kept as they were when staff are renamed or disabled',
  async () => {
    const tripId = await trip();
    const temp = await staff('Temporary', ['viewBookings', 'createBookings']);
    await call(fns.bookSeats, {tripId, requestId: 'b3', passengerName: 'P',
      phone: '0771234567', seats: [4]}, temp);
    await db.collection('staff').doc(temp).update({name: 'Renamed',
      active: false});
    const e = await events(tripId, 'b3');
    assert.equal(e.created.actorName, 'Temporary');
    assert.equal(e.created.actorUid, temp);
  });

test('Names, amounts and times sent by the client are ignored', async () => {
  const tripId = await trip();
  await call(fns.bookSeats, {tripId, requestId: 'b4', passengerName: 'P',
    phone: '0771234567', seats: [1], actorName: 'Boss', actorUid: 'forged',
    at: 'yesterday', totalMinor: 1}, people.ela);
  const e = await events(tripId, 'b4');
  assert.equal(e.created.actorName, 'Ela');
  assert.equal(e.created.actorUid, people.ela);
  assert.equal(e.created.totalMinor, 160000);
  assert.ok(e.created.at instanceof Timestamp);
});

test('Rebooked seats get their own history; refunds stay on the old booking',
  async () => {
    const tripId = await trip();
    const {ela, ravi, owner} = people;
    await call(fns.bookSeats, {tripId, requestId: 'old', passengerName: 'Old',
      phone: '0771234567', seats: [1]}, ela);
    await call(fns.recordPayment, {tripId, bookingId: 'old',
      amountMinor: 160000, expectedPaidMinor: 0, method: 'cash',
      reference: ''}, ravi);
    await call(fns.cancelBooking, {tripId, bookingId: 'old', reason: 'x',
      expectedPaidMinor: 160000}, owner);
    await call(fns.bookSeats, {tripId, requestId: 'new', passengerName: 'New',
      phone: '0771234568', seats: [1]}, ela);
    await call(fns.recordRefund, {tripId, bookingId: 'old', requestId: 'q',
      amountMinor: 160000, expectedRefundedMinor: 0, kind: 'full_balance',
      method: 'cash', reference: '', confirmedReturned: true}, ravi);
    assert.deepEqual(Object.keys(await events(tripId, 'new')), ['created']);
    assert.ok((await events(tripId, 'old')).refund_q);
    const seat = await db.collection('trips').doc(tripId)
      .collection('seat_reservations').doc('1').get();
    assert.equal(seat.get('bookingId'), 'new');
  });

test('Owner activity queries: staff, action and date filters with paging',
  async () => {
    const since = Timestamp.fromMillis(Date.now() - 10 * 60000);
    const base = () => db.collectionGroup('events')
      .where('at', '>=', since).orderBy('at', 'desc');
    const ravi = await db.collectionGroup('events')
      .where('actorUid', '==', people.ravi).where('at', '>=', since)
      .orderBy('at', 'desc').get();
    assert.ok(ravi.size >= 5);
    assert.ok(ravi.docs.every((d) => d.get('actorName') === 'Ravi'));
    const refunds = await db.collectionGroup('events')
      .where('actorUid', '==', people.ravi)
      .where('action', '==', 'refund_recorded')
      .where('at', '>=', since).orderBy('at', 'desc').get();
    assert.ok(refunds.size >= 2);
    assert.ok(refunds.docs.every((d) => d.get('action') ===
      'refund_recorded'));
    const future = await base().where('at', '>=',
      Timestamp.fromMillis(Date.now() + 3600000)).get();
    assert.equal(future.size, 0);
    // Paging: every event exactly once, newest first.
    const all = (await base().get()).docs.map((d) => d.ref.path);
    const seen = [];
    let cursor;
    for (let i = 0; i < 50; i++) {
      let q = base().limit(3);
      if (cursor) q = q.startAfter(cursor);
      const page = await q.get();
      seen.push(...page.docs.map((d) => d.ref.path));
      if (page.size < 3) break;
      cursor = page.docs[page.size - 1];
    }
    assert.deepEqual(seen, all);
  });

test.after(async () => {
  await db.terminate();
});
