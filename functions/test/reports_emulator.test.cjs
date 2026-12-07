// Reports against isolated emulators (`npm run test:emulator`). Each test
// uses its own far-future dates so other tests' records cannot interfere.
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
const OFFSET = 330 * 60000;
/** Sri Lankan wall-clock time → Timestamp. */
const sl = (y, mo, d, h = 0, mi = 0, sec = 0, ms = 0) =>
  Timestamp.fromMillis(Date.UTC(y, mo - 1, d, h, mi, sec, ms) - OFFSET);

async function outcome(promise) {
  try {
    await promise;
    return 'ok';
  } catch (e) {
    return e.code || String(e);
  }
}
async function staff(name, granted, extra = {}) {
  const uid = `rep_${name}_${s}`;
  await db.collection('staff').doc(uid).set({role: 'coworker', active: true,
    name, permissions: Object.fromEntries(PERMS.map((p) =>
      [p, granted.includes(p)])), ...extra});
  return uid;
}
const owner = 'rep_owner_' + s;

test.before(async () => {
  await db.collection('staff').doc(owner)
    .set({role: 'owner', active: true, name: 'Owner'});
});

test('Cash movement uses receipt dates, Sri Lankan midnights, both methods',
  async () => {
    // Receipts written as the functions write them (incl. an earlier
    // "full_refund" receipt), on 10–12 May 2031 (Sri Lankan time).
    const booking = db.collection('trips').doc('rep_cash_' + s)
      .collection('bookings').doc('b');
    await booking.set({status: 'cancelled', totalMinor: 400000,
      paidMinor: 376000});
    const pay = (id, amount, method, at) => booking.collection('payments')
      .doc(id).set({amountMinor: amount, method, recordedAt: at});
    const ref = (id, amount, method, at) => booking.collection('refunds')
      .doc(id).set({amountMinor: amount, method, recordedAt: at});
    await pay('p1', 100000, 'cash', sl(2031, 5, 10, 10));
    await pay('p2', 220000, 'bank', sl(2031, 5, 10, 23, 59, 59, 999));
    await pay('p3', 50000, 'cash', sl(2031, 5, 11, 0, 0, 0, 0));
    await ref('r1', 30000, 'cash', sl(2031, 5, 11, 9));
    await ref('r2', 20000, 'bank', sl(2031, 5, 11, 10));
    await ref('full_refund', 50000, 'cash', sl(2031, 5, 12, 8));
    // 60 small payments: totals must include every one, not a first page.
    await Promise.all(Array.from({length: 60}, (_, i) =>
      pay('many_' + i, 100, 'cash', sl(2031, 5, 12, 12, i))));

    const r = await call(fns.cashReport,
      {fromDay: '2031-05-10', toDay: '2031-05-12'}, owner);
    assert.equal(r.basis, 'transaction_date');
    const [d10, d11, d12] = r.days;
    assert.deepEqual([d10.day, d10.receivedCashMinor, d10.receivedBankMinor,
      d10.returnedMinor, d10.netMinor], ['2031-05-10', 100000, 220000, 0,
      320000]);
    assert.deepEqual([d11.receivedMinor, d11.returnedCashMinor,
      d11.returnedBankMinor, d11.netMinor], [50000, 30000, 20000, 0]);
    assert.deepEqual([d12.receivedMinor, d12.paymentsCount,
      d12.returnedMinor, d12.netMinor], [6000, 60, 50000, -44000]);
    assert.deepEqual([r.totals.receivedMinor, r.totals.returnedMinor,
      r.totals.netMinor, r.totals.paymentsCount, r.totals.refundsCount,
      r.totals.receivedOtherMinor], [376000, 100000, 276000, 63, 3, 0]);

    // The same figures through the trip filter (reads that trip only).
    const t = await call(fns.cashReport, {fromDay: '2031-05-10',
      toDay: '2031-05-12', tripId: 'rep_cash_' + s}, owner);
    assert.deepEqual(t.totals, r.totals);
    // A single day excludes 23:59:59.999 of the day before.
    const one = await call(fns.cashReport,
      {fromDay: '2031-05-11', toDay: '2031-05-11'}, owner);
    assert.equal(one.totals.receivedMinor, 50000);
  });

async function trip(id, dep, seats = 4) {
  await db.collection('trips').doc(id).set({status: 'open', testOnly: true,
    seatNumbers: Array.from({length: seats}, (_, i) => i + 1),
    seatCount: seats, fareMinor: 100000, departureAt: dep,
    arrivalAt: Timestamp.fromMillis(dep.toMillis() + 3600000),
    route: {name: 'Eravur → Colombo'}, bus: {registration: 'NC-1'}});
  return id;
}

test('Trip report: balances, cancellations, refunds and rebooked seats',
  async () => {
    const t1 = await trip('rep_t1_' + s, sl(2031, 6, 1, 9));
    const book = (id, seats) => call(fns.bookSeats, {tripId: t1,
      requestId: id, passengerName: id, phone: '0771234567', seats}, owner);
    const pay = (id, amount) => call(fns.recordPayment, {tripId: t1,
      bookingId: id, amountMinor: amount, expectedPaidMinor: 0,
      method: 'cash', reference: ''}, owner);
    const cancel = (id, paid) => call(fns.cancelBooking, {tripId: t1,
      bookingId: id, reason: 'x', expectedPaidMinor: paid}, owner);
    await book('A', [1, 2]);
    await pay('A', 50000); // advance
    await book('B', [3]);
    await pay('B', 100000);
    await cancel('B', 100000); // refund owed, nothing returned yet
    let r = await call(fns.tripReport, {fromDay: '2031-06-01',
      toDay: '2031-06-01', tripId: t1}, owner);
    assert.equal(r.rows[0].refundsReturnedMinor, 0);
    assert.equal(r.rows[0].refundLiabilityMinor, 100000);
    await call(fns.recordRefund, {tripId: t1, bookingId: 'B', requestId: 'q1',
      amountMinor: 40000, expectedRefundedMinor: 0, kind: 'part',
      method: 'cash', reference: '', confirmedReturned: true}, owner);
    await book('C', [3]); // the released seat, rebooked
    await book('D', [4]);
    await cancel('D', 0); // nothing paid: no liability
    r = await call(fns.tripReport, {fromDay: '2031-06-01',
      toDay: '2031-06-01', tripId: t1}, owner);
    assert.equal(r.basis, 'departure_date');
    const row = r.rows[0];
    assert.deepEqual({
      confirmed: row.confirmedBookings, cancelled: row.cancelledBookings,
      seats: row.occupiedSeats, value: row.activeValueMinor,
      outstanding: row.outstandingMinor, received: row.receivedMinor,
      returned: row.refundsReturnedMinor, liability: row.refundLiabilityMinor,
    }, {confirmed: 2, cancelled: 2, seats: 3, value: 300000,
      outstanding: 250000, received: 150000, returned: 40000,
      liability: 60000});
  });

test('Departure dates use Sri Lankan midnight; totals cover every trip',
  async () => {
    await trip('rep_late_' + s, sl(2031, 6, 2, 23, 59));
    await trip('rep_early_' + s, sl(2031, 6, 3, 0, 0));
    const day2 = await call(fns.tripReport,
      {fromDay: '2031-06-02', toDay: '2031-06-02'}, owner);
    assert.deepEqual(day2.rows.map((x) => x.tripId), ['rep_late_' + s]);

    // 30 trips (more than one screen page of 25), each with Rs. 10.00 owed.
    await Promise.all(Array.from({length: 30}, async (_, i) => {
      const id = await trip(`rep_many_${s}_${i}`, sl(2031, 7, 1, 6, i));
      await db.collection('trips').doc(id).collection('bookings').doc('x')
        .set({status: 'confirmed', totalMinor: 1000, paidMinor: 0});
    }));
    const many = await call(fns.tripReport,
      {fromDay: '2031-07-01', toDay: '2031-07-01'}, owner);
    assert.equal(many.tripCount, 30);
    assert.equal(many.totals.outstandingMinor, 30000);
    assert.equal(many.totals.confirmedBookings, 30);
  });

test('Reports need "View reports"; disabled or revoked staff are refused',
  async () => {
    const range = {fromDay: '2031-05-10', toDay: '2031-05-10'};
    const viewer = await staff('viewer', ['viewBookings']);
    const reporter = await staff('reporter', ['viewBookings', 'viewReports']);
    const off = await staff('off', ['viewBookings', 'viewReports'],
      {active: false});
    for (const fn of [fns.cashReport, fns.tripReport]) {
      assert.equal(await outcome(call(fn, range, viewer)),
        'permission-denied');
      assert.equal(await outcome(call(fn, range, off)), 'permission-denied');
      assert.equal(await outcome(call(fn, range, reporter)), 'ok');
      assert.equal(await outcome(fn.run({data: range})), 'unauthenticated');
    }
    await db.collection('staff').doc(reporter)
      .update({'permissions.viewReports': false});
    assert.equal(await outcome(call(fns.cashReport, range, reporter)),
      'permission-denied');
  });

test('Report ranges are validated', async () => {
  for (const data of [{fromDay: '2031-01-01', toDay: '2031-03-05'},
    {fromDay: '2031-02-02', toDay: '2031-02-01'},
    {fromDay: 'yesterday', toDay: '2031-02-01'},
    {fromDay: '2031-02-01', toDay: '2031-02-01', tripId: 'a/b'}]) {
    assert.equal(await outcome(call(fns.cashReport, data, owner)),
      'invalid-argument', JSON.stringify(data));
  }
});

test.after(async () => {
  await db.terminate();
});
