// Run against an isolated Firestore emulator only: `npm run test:emulator`.
// Uses the SAME query shapes as the Bookings tab
// (lib/search/booking_search.dart). The emulator does not enforce composite
// indexes; test/booking_search_test.dart checks firestore.indexes.json.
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
const {bookSeats, cancelBooking, recordPayment, backfillBookingSearch}
  = require('../lib/index.js');
const db = getFirestore();
const suffix = Date.now().toString(36);
// A unique surname per run keeps queries isolated from other test data.
const surname = 'Zq' + suffix.replace(/[0-9]/g, (d) => 'abcdefghij'[d]);
const owner = 'search_owner_' + suffix;
const call = (fn, data, uid = owner) => fn.run({data, auth: {uid}});
let seq = 0;
// Distinct endings, so each booking's 6-character short reference differs.
const bid = (name) => suffix + '_' + name;

// Sri Lankan 2031-03-0N 08:00 = 02:30 UTC; a 23:45 departure is 18:15 UTC.
const slTime = (day, h, m) =>
  Timestamp.fromMillis(Date.UTC(2031, 2, day, h, m) - 330 * 60000);

async function trip(departureAt, seats = [1, 2, 3, 4, 5, 6]) {
  const tripId = 'search_' + suffix + '_' + (++seq);
  await db.collection('staff').doc(owner).set({active: true, role: 'owner'});
  await db.collection('trips').doc(tripId).set({
    status: 'open', testOnly: true, departureAt, seatNumbers: seats,
    seatCount: seats.length, fareMinor: 100000,
  });
  return tripId;
}

let phoneSeq = 0;
const phone = () => '07' + String(Date.now() % 1e6).padStart(6, '0') +
  String(++phoneSeq).padStart(2, '0');
const book = (tripId, id, name, seats, tel = phone()) =>
  call(bookSeats, {tripId, requestId: id, passengerName: name, phone: tel,
    seats}).then(() => tel);

/** The Bookings-tab query: base filter, optional token, optional scope. */
function search({status, refundPending, token, tripId, day, limit = 25,
  after}) {
  let q = db.collectionGroup('bookings');
  q = refundPending ? q.where('refundStatus', 'in',
    ['pending', 'partially_refunded'])
    : q.where('status', '==', status);
  if (token) q = q.where('searchTokens', 'array-contains', token);
  if (tripId) q = q.where('tripId', '==', tripId);
  if (day) q = q.where('departureDay', '==', day);
  q = q.orderBy('departureAt', 'desc').limit(limit);
  if (after) q = q.startAfter(after);
  return q.get();
}
const ids = (snap) => snap.docs.map((d) => d.id);

let fixture;
test.before(async () => {
  const early = await trip(slTime(3, 8, 0));
  const late = await trip(slTime(4, 23, 45));
  const aliPhone = await book(early, bid('ali'),
    'Mohamed Ali ' + surname, [1]);
  await book(late, bid('ali2'), 'Ali Hassan ' + surname, [1]);
  await book(early, bid('fat'), 'Fathima Rizna ' + surname, [2]);
  await call(recordPayment, {tripId: early, bookingId: bid('fat'),
    amountMinor: 50000, expectedPaidMinor: 0, method: 'cash', reference: ''});
  await call(cancelBooking, {tripId: early, bookingId: bid('fat'),
    reason: 'Plans changed', expectedPaidMinor: 50000});
  await book(early, bid('unpaid'), 'Unpaid Cancel ' + surname, [3]);
  await call(cancelBooking, {tripId: early, bookingId: bid('unpaid'),
    reason: 'No show', expectedPaidMinor: 0});
  fixture = {early, late, aliPhone};
});

test('New bookings carry search fields with the Sri Lankan departure day',
  async () => {
    const b = (await db.collection('trips').doc(fixture.late)
      .collection('bookings').doc(bid('ali2')).get()).data();
    // 23:45 in Sri Lanka is 18:15 UTC the same day; the day must be the 4th.
    assert.equal(b.departureDay, '2031-03-04');
    assert.ok(b.departureAt.isEqual(slTime(4, 23, 45)));
    assert.equal(b.searchVersion, 1);
    assert.ok(b.searchTokens.includes('n:ali'));
    assert.ok(b.searchTokens.includes('r:' + (bid('ali2')).slice(-6)
      .toUpperCase()));
  });

test('Name search spans trips; active and cancelled are separate views',
  async () => {
    const token = 'n:' + surname.toLowerCase().slice(0, 20);
    assert.deepEqual(ids(await search({status: 'confirmed', token})),
      [bid('ali2'), bid('ali')]); // later departure first
    assert.deepEqual(new Set(ids(await search({status: 'cancelled', token}))),
      new Set([bid('fat'), bid('unpaid')]));
    assert.deepEqual(ids(await search({status: 'confirmed', token: 'n:ali',
      tripId: fixture.early})), [bid('ali')]);
  });

test('Refund pending shows only cancelled bookings with money to return',
  async () => {
    const snap = await search({refundPending: true, tripId: fixture.early});
    assert.deepEqual(ids(snap), [bid('fat')]);
    assert.equal(snap.docs[0].get('refundDueMinor'), 50000);
    assert.equal(snap.docs[0].get('paidMinor'), 50000);
  });

test('Phone, reference and departure-day filters', async () => {
  const tel = '+94' + fixture.aliPhone.slice(1);
  assert.deepEqual(ids(await search({status: 'confirmed', token: 'p:' + tel})),
    [bid('ali')]);
  const ref = 'r:' + (bid('ali')).slice(-6).toUpperCase();
  assert.deepEqual(ids(await search({status: 'confirmed', token: ref})),
    [bid('ali')]);
  assert.deepEqual(ids(await search({status: 'confirmed',
    token: 'id:' + bid('ali')})), [bid('ali')]);
  const token = 'n:' + surname.toLowerCase().slice(0, 20);
  assert.deepEqual(ids(await search({status: 'confirmed', token,
    day: '2031-03-04'})), [bid('ali2')]);
});

test('Pagination returns every booking exactly once', async () => {
  const tripId = await trip(slTime(5, 9, 0), [1, 2, 3, 4, 5]);
  for (let i = 1; i <= 5; i++) {
    await book(tripId, 'page_' + i + '_' + suffix, 'Page ' + surname, [i]);
  }
  const seen = [];
  let after;
  for (let page = 0; page < 5; page++) {
    const snap = await search({status: 'confirmed', tripId, limit: 2, after});
    seen.push(...ids(snap));
    if (snap.size < 2) break;
    after = snap.docs[snap.size - 1];
  }
  assert.equal(seen.length, 5);
  assert.equal(new Set(seen).size, 5);
});

// CONFIRMED POLICY (ANR, 2026-12-08): authorised staff may record outstanding
// payments after departure, including after arrival, for confirmed
// bookings; every other payment rule still applies.
test('Payment after departure and after arrival: allowed for confirmed ' +
  'bookings with all normal checks; cancelled bookings refused', async () => {
  const tripId = await trip(slTime(6, 9, 0));
  const bookingId = 'boarding_' + suffix;
  await book(tripId, bookingId, 'Boarding ' + surname, [1]);
  await book(tripId, 'gone_' + suffix, 'Gone ' + surname, [2]);
  await call(cancelBooking, {tripId, bookingId: 'gone_' + suffix,
    reason: 'Cancelled', expectedPaidMinor: 0});
  // The trip departed 8 hours ago and ARRIVED an hour ago.
  await db.collection('trips').doc(tripId).update({
    departureAt: Timestamp.fromMillis(Date.now() - 8 * 3600000),
    arrivalAt: Timestamp.fromMillis(Date.now() - 3600000)});
  const pay = (amountMinor, expectedPaidMinor, uid) => call(recordPayment,
    {tripId, bookingId, amountMinor, expectedPaidMinor, method: 'cash',
      reference: ''}, uid);
  const booking = () => db.collection('trips').doc(tripId)
    .collection('bookings').doc(bookingId).get().then((s) => s.data());

  // Permission still required.
  const viewer = 'search_viewer_' + suffix;
  await db.collection('staff').doc(viewer).set({active: true,
    role: 'coworker', name: 'Viewer', permissions: {viewBookings: true}});
  await assert.rejects(pay(40000, 0, viewer), /permission/);

  // Part payment, then a retried request: counted once.
  await pay(40000, 0);
  assert.equal((await pay(40000, 0)).alreadyRecorded, true);
  assert.equal((await booking()).paidMinor, 40000);
  // Overpayment refused (balance is Rs. 600.00).
  await assert.rejects(pay(60001, 40000));
  // The rest is accepted; the booking is then fully paid.
  await pay(60000, 40000);
  const b = await booking();
  assert.equal(b.paidMinor, 100000);
  assert.equal(b.paymentStatus, 'paid');
  await assert.rejects(pay(1, 100000));
  // Audit history: one event per payment, with who recorded it.
  const events = await db.collection('trips').doc(tripId)
    .collection('bookings').doc(bookingId).collection('events')
    .where('action', '==', 'payment_recorded').get();
  assert.equal(events.size, 2);
  assert.ok(events.docs.every((e) => e.get('actorUid') === owner));
  // Cancelled bookings still reject payments.
  await assert.rejects(call(recordPayment, {tripId, bookingId: 'gone_' + suffix,
    amountMinor: 100, expectedPaidMinor: 0, method: 'cash', reference: ''}));
});

async function runBackfill(uid = owner) {
  let after = null;
  let updated = 0;
  for (let i = 0; i < 1000; i++) {
    const r = await call(backfillBookingSearch, {afterTripId: after}, uid);
    updated += r.bookingsUpdated;
    if (r.done) return updated;
    after = r.nextAfterTripId;
  }
  throw new Error('Backfill did not finish.');
}

test('Backfill adds search fields to old bookings, changes nothing else, ' +
  'and is safe to repeat', async () => {
  const tripId = await trip(slTime(7, 6, 30));
  const tripRef = db.collection('trips').doc(tripId);
  // Old-shape bookings, as written before search existed.
  const old = {
    tripId, passengerName: 'Old Record ' + surname, phone: '+94770000001',
    seats: [1], totalMinor: 100000, paidMinor: 40000, paymentStatus: 'partial',
    status: 'cancelled', refundDueMinor: 40000, refundedMinor: 0,
    refundStatus: 'pending', testOnly: true, fingerprint: 'x',
  };
  const ref = tripRef.collection('bookings').doc('old_' + suffix);
  await ref.set(old);
  await ref.collection('payments').doc('received_0').set({amountMinor: 40000});
  await tripRef.collection('bookings').doc('broken_' + suffix)
    .set({tripId, status: 'confirmed'});

  await runBackfill();
  const after = (await ref.get());
  const saved = after.data();
  for (const [key, value] of Object.entries(old)) {
    assert.deepEqual(saved[key], value, key + ' must not change');
  }
  assert.equal(saved.departureDay, '2031-03-07');
  assert.ok(saved.searchTokens.includes('n:old record'));
  assert.equal((await ref.collection('payments').get()).size, 1);
  assert.equal((await tripRef.collection('bookings').doc('broken_' + suffix)
    .get()).get('searchTokens'), undefined);
  const meta = (await db.collection('app_meta').doc('booking_search').get());
  assert.equal(meta.get('version'), 1);

  // Repeating writes nothing to bookings that are already current.
  await runBackfill();
  assert.ok((await ref.get()).updateTime.isEqual(after.updateTime));
  // The refund-pending view now finds the old booking.
  assert.deepEqual(ids(await search({refundPending: true, tripId})),
    ['old_' + suffix]);
});

test('Only an active owner can run the backfill', async () => {
  const coworker = 'search_coworker_' + suffix;
  await db.collection('staff').doc(coworker)
    .set({active: true, role: 'coworker'});
  await assert.rejects(call(backfillBookingSearch, {}, coworker),
    {code: 'permission-denied'});
  await assert.rejects(backfillBookingSearch.run({data: {}}),
    {code: 'unauthenticated'});
  await assert.rejects(call(backfillBookingSearch, {afterTripId: 'a/b'}),
    {code: 'invalid-argument'});
});

test.after(async () => {
  await db.terminate();
});
