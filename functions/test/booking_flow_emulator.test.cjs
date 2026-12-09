// Run against an isolated Firestore emulator only: `npm run test:emulator`.
// Calls actual callable handlers via .run() using real Firestore
// transactions. It does not test HTTP transport or Auth-token verification.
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
// Only a placeholder for the emulator guard; the test runner's own value wins.
process.env.FIREBASE_AUTH_EMULATOR_HOST ||= '127.0.0.1:9399';
const {Timestamp, getFirestore} = require('firebase-admin/firestore');
const {openTrip, bookSeats, cancelBooking, recordPayment}
  = require('../lib/index.js');
const db = getFirestore();
const suffix = Date.now().toString(36);
let seq = 0;
const owner = 'flow_owner_' + suffix;
const call = (fn, data, uid = owner) => fn.run({data, auth: {uid}});
const inHours = (h) => Timestamp.fromMillis(Date.now() + h * 3600000);
const FARE = 150000;

/** Resolve to 'ok' or the HttpsError code, so assertions name the reason. */
async function outcome(promise) {
  try {
    await promise;
    return 'ok';
  } catch (e) {
    return e.code || String(e);
  }
}

async function openTestTrip({departureH = 24, seats = [1, 2, 3, 55]} = {}) {
  const tripId = 'flow_' + suffix + '_' + (++seq);
  await db.collection('staff').doc(owner).set({active: true, role: 'owner'});
  const trip = db.collection('trips').doc(tripId);
  await trip.set({
    status: 'open', testOnly: true, departureAt: inHours(departureH),
    seatNumbers: seats, seatCount: seats.length, fareMinor: FARE,
  });
  return {tripId, trip};
}

const booking = (tripId, requestId, seats) => ({
  tripId, requestId, seats,
  passengerName: 'Passenger ' + requestId, phone: '0771234567',
});
const reservations = async (trip) =>
  Object.fromEntries((await trip.collection('seat_reservations').get())
    .docs.map((d) => [d.id, d.get('bookingId')]));

test('Retrying the same booking request creates exactly one booking',
  async () => {
    const t = await openTestTrip();
    const first = await call(bookSeats, booking(t.tripId, 'r1', [1, 2]));
    const retry = await call(bookSeats, booking(t.tripId, 'r1', [2, 1]));
    assert.equal(first.alreadyBooked, false);
    assert.equal(retry.alreadyBooked, true);
    assert.equal((await t.trip.collection('bookings').get()).size, 1);
    assert.deepEqual(await reservations(t.trip), {1: 'r1', 2: 'r1'});
  });

test('Two staff booking the same seat at once: exactly one succeeds',
  async () => {
    const t = await openTestTrip();
    const results = await Promise.allSettled([
      call(bookSeats, booking(t.tripId, 'staffA', [2])),
      call(bookSeats, booking(t.tripId, 'staffB', [2, 3])),
    ]);
    assert.equal(results.filter((r) => r.status === 'fulfilled').length, 1);
    const winner = results[0].status === 'fulfilled' ? 'staffA' : 'staffB';
    const seats = await reservations(t.trip);
    assert.equal(seats[2], winner);
    // The loser's other seat (3) must not be half-reserved.
    if (winner === 'staffA') assert.equal(seats[3], undefined);
    assert.equal((await t.trip.collection('bookings').get()).size, 1);
  });

test('A multi-seat request with one taken seat books nothing', async () => {
  const t = await openTestTrip();
  await call(bookSeats, booking(t.tripId, 'first', [1]));
  assert.equal(await outcome(
    call(bookSeats, booking(t.tripId, 'second', [1, 2, 3]))), 'already-exists');
  assert.deepEqual(await reservations(t.trip), {1: 'first'});
  assert.equal((await t.trip.collection('bookings').doc('second').get())
    .exists, false);
});

test('Non-contiguous labels (55) are bookable; unknown seats are rejected',
  async () => {
    const t = await openTestTrip();
    await call(bookSeats, booking(t.tripId, 'label55', [55]));
    assert.equal(await outcome(
      call(bookSeats, booking(t.tripId, 'missing4', [4]))),
    'failed-precondition');
    assert.deepEqual(await reservations(t.trip), {55: 'label55'});
  });

test('The server sets the fare; client-supplied totals are ignored',
  async () => {
    const t = await openTestTrip();
    await call(bookSeats, {...booking(t.tripId, 'forged', [1, 2]),
      totalMinor: 1, fareMinor: 1, paidMinor: 999999, status: 'cancelled'});
    const saved = (await t.trip.collection('bookings').doc('forged').get())
      .data();
    assert.equal(saved.totalMinor, FARE * 2);
    assert.equal(saved.paidMinor, 0);
    assert.equal(saved.status, 'confirmed');
  });

test('Booking and cancellation are refused after departure', async () => {
  const past = await openTestTrip({departureH: -1});
  assert.equal(await outcome(
    call(bookSeats, booking(past.tripId, 'late', [1]))), 'failed-precondition');

  const t = await openTestTrip();
  await call(bookSeats, booking(t.tripId, 'boarded', [1]));
  await t.trip.update({departureAt: inHours(-0.1)});
  assert.equal(await outcome(call(cancelBooking, {tripId: t.tripId,
    bookingId: 'boarded', reason: 'Too late', expectedPaidMinor: 0})),
  'failed-precondition');
  assert.deepEqual(await reservations(t.trip), {1: 'boarded'});
});

const pay = (tripId, amountMinor, expectedPaidMinor, extra = {}) => ({
  tripId, bookingId: 'payer', amountMinor, expectedPaidMinor,
  method: 'cash', reference: '', ...extra,
});

test('Concurrent payments from the same balance: only one is recorded',
  async () => {
    const t = await openTestTrip();
    await call(bookSeats, booking(t.tripId, 'payer', [1, 2]));
    const results = await Promise.allSettled([
      call(recordPayment, pay(t.tripId, 50000, 0)),
      call(recordPayment, pay(t.tripId, 60000, 0)),
    ]);
    assert.equal(results.filter((r) => r.status === 'fulfilled').length, 1);
    const ref = t.trip.collection('bookings').doc('payer');
    const payments = await ref.collection('payments').get();
    assert.equal(payments.size, 1);
    assert.equal((await ref.get()).get('paidMinor'),
      payments.docs[0].get('amountMinor'));
  });

test('A lost payment response can be retried without double counting',
  async () => {
    const t = await openTestTrip();
    await call(bookSeats, booking(t.tripId, 'payer', [1, 2]));
    const first = await call(recordPayment, pay(t.tripId, 50000, 0));
    const retry = await call(recordPayment, pay(t.tripId, 50000, 0));
    assert.equal(first.alreadyRecorded, false);
    assert.equal(retry.alreadyRecorded, true);
    const ref = t.trip.collection('bookings').doc('payer');
    assert.equal((await ref.collection('payments').get()).size, 1);
    const saved = (await ref.get()).data();
    assert.equal(saved.paidMinor, 50000);
    assert.equal(saved.paymentStatus, 'partial');
  });

test('Overpayment, zero and fractional amounts are rejected', async () => {
  const t = await openTestTrip();
  await call(bookSeats, booking(t.tripId, 'payer', [1, 2]));
  const total = FARE * 2;
  assert.equal(await outcome(call(recordPayment,
    pay(t.tripId, total + 1, 0))), 'failed-precondition');
  assert.equal(await outcome(call(recordPayment,
    pay(t.tripId, 0, 0))), 'invalid-argument');
  assert.equal(await outcome(call(recordPayment,
    pay(t.tripId, 10.5, 0))), 'invalid-argument');
  assert.equal(await outcome(call(recordPayment,
    pay(t.tripId, 100, 0, {method: 'bank', reference: ' '}))),
  'invalid-argument');
  await call(recordPayment, pay(t.tripId, total, 0));
  const ref = t.trip.collection('bookings').doc('payer');
  assert.equal((await ref.get()).get('paymentStatus'), 'paid');
  assert.equal(await outcome(call(recordPayment,
    pay(t.tripId, 1, total))), 'failed-precondition');
  assert.equal((await ref.get()).get('paidMinor'), total);
});

test('Inactive, coworker, unknown and signed-out users are refused',
  async () => {
    const t = await openTestTrip();
    await call(bookSeats, booking(t.tripId, 'payer', [1]));
    const inactive = 'flow_inactive_' + suffix;
    const coworker = 'flow_coworker_' + suffix;
    await db.collection('staff').doc(inactive)
      .set({active: false, role: 'owner'});
    await db.collection('staff').doc(coworker)
      .set({active: true, role: 'coworker'});
    for (const uid of [inactive, coworker, 'flow_no_profile_' + suffix]) {
      assert.equal(await outcome(call(bookSeats,
        booking(t.tripId, 'x_' + uid, [2]), uid)), 'permission-denied');
      assert.equal(await outcome(call(cancelBooking, {tripId: t.tripId,
        bookingId: 'payer', reason: 'Forged', expectedPaidMinor: 0}, uid)),
      'permission-denied');
      assert.equal(await outcome(call(recordPayment,
        pay(t.tripId, 100, 0), uid)), 'permission-denied');
    }
    assert.equal(await outcome(bookSeats.run({
      data: booking(t.tripId, 'anon', [3])})), 'unauthenticated');
    assert.deepEqual(await reservations(t.trip), {1: 'payer'});
    const saved = (await t.trip.collection('bookings').doc('payer').get())
      .data();
    assert.equal(saved.status, 'confirmed');
    assert.equal(saved.paidMinor, 0);
  });

async function tripDraft(busId, departureH, arrivalH) {
  const draftId = 'flow_draft_' + suffix + '_' + (++seq);
  await db.collection('trip_drafts').doc(draftId).set({
    busId, routeId: 'flow_route_' + suffix, status: 'draft', fareMinor: FARE,
    departureAt: inHours(departureH), arrivalAt: inHours(arrivalH),
  });
  return draftId;
}

async function busFixture() {
  const busId = 'FLOWBUS' + suffix.toUpperCase() + (++seq);
  await db.collection('staff').doc(owner).set({active: true, role: 'owner'});
  await db.collection('buses').doc(busId).set({
    registration: busId, name: 'Test bus', isAc: true, seatCount: 4,
  });
  await db.collection('bus_layout_drafts').doc(busId).set({
    status: 'draft', columns: 6, cells: [1, 2, 0, 3, 55, 0],
    seatCount: 4, revision: 1,
  });
  await db.collection('routes').doc('flow_route_' + suffix).set({
    name: 'Eravur - Colombo', stops: ['Eravur', 'Colombo'], active: true,
  });
  return busId;
}

const open = (tripId, uid = owner) => call(openTrip, {tripId,
  layoutRevision: 1, confirmedLayout: true, confirmedAvailability: true}, uid);

test('Opening a draft twice creates one trip; later layout edits do not ' +
  'change it', async () => {
  const busId = await busFixture();
  const draftId = await tripDraft(busId, 48, 54);
  assert.equal((await open(draftId)).alreadyOpen, false);
  assert.equal((await open(draftId)).alreadyOpen, true);
  await db.collection('bus_layout_drafts').doc(busId).update({
    cells: [55, 3, 0, 2, 1, 0], revision: 2,
  });
  const trip = (await db.collection('trips').doc(draftId).get()).data();
  assert.deepEqual(trip.layout.cells, [1, 2, 0, 3, 55, 0]);
  assert.deepEqual(trip.seatNumbers, [1, 2, 3, 55]);
  assert.equal(trip.status, 'open');
});

test('Same-bus overlap and short turnaround are rejected; 30+ min is allowed',
  async () => {
    const busId = await busFixture();
    await open(await tripDraft(busId, 48, 54));
    // Overnight overlap and a 15-minute turnaround are both refused.
    assert.equal(await outcome(open(await tripDraft(busId, 53, 60))),
      'failed-precondition');
    assert.equal(await outcome(open(await tripDraft(busId, 54.25, 58))),
      'failed-precondition');
    assert.equal(await outcome(open(await tripDraft(busId, 54.6, 58))), 'ok');
  });

test('Only an active owner can open trips', async () => {
  const busId = await busFixture();
  const draftId = await tripDraft(busId, 72, 76);
  const coworker = 'flow_coworker_open_' + suffix;
  await db.collection('staff').doc(coworker)
    .set({active: true, role: 'coworker'});
  assert.equal(await outcome(open(draftId, coworker)), 'permission-denied');
  assert.equal((await db.collection('trips').doc(draftId).get()).exists,
    false);
});

// Passenger gender per seat: information for staff only.
const withGenders = (tripId, requestId, seats, seatGenders) =>
  ({...booking(tripId, requestId, seats), seatGenders});
const lockGenders = async (trip) =>
  Object.fromEntries((await trip.collection('seat_reservations').get())
    .docs.map((d) => [d.id, d.get('gender')]));

test('A mixed-gender booking keeps each gender with its own seat',
  async () => {
    const t = await openTestTrip();
    await call(bookSeats, withGenders(t.tripId, 'mixed', [55, 1, 2],
      {1: 'female', 55: 'male'}));
    const saved = (await t.trip.collection('bookings').doc('mixed').get())
      .data();
    assert.deepEqual(saved.seatGenders,
      {1: 'female', 2: 'unspecified', 55: 'male'});
    assert.deepEqual(await lockGenders(t.trip),
      {1: 'female', 2: 'unspecified', 55: 'male'});
    // Never in the activity history or the text message.
    const event = (await t.trip.collection('bookings').doc('mixed')
      .collection('events').doc('created').get()).data();
    assert.ok(!/gender|female|male/i.test(JSON.stringify(event)));
    const sms = (await db.collection('message_outbox')
      .doc(`${t.tripId}~mixed~confirmed`).get()).data();
    assert.ok(sms && !/gender|female|male/i.test(sms.text));
  });

test('Invalid genders or genders for other seats book nothing', async () => {
  const t = await openTestTrip();
  for (const seatGenders of [{1: 'woman'}, {3: 'male'}, ['female']]) {
    assert.equal(await outcome(call(bookSeats,
      withGenders(t.tripId, 'bad', [1], seatGenders))), 'invalid-argument');
  }
  assert.equal((await t.trip.collection('bookings').get()).size, 0);
  assert.deepEqual(await reservations(t.trip), {});
});

test('A retry must repeat the same genders; older requests still match',
  async () => {
    const t = await openTestTrip();
    await call(bookSeats, withGenders(t.tripId, 'g1', [1], {1: 'female'}));
    assert.equal((await call(bookSeats,
      withGenders(t.tripId, 'g1', [1], {1: 'female'}))).alreadyBooked, true);
    assert.equal(await outcome(call(bookSeats,
      withGenders(t.tripId, 'g1', [1], {1: 'male'}))), 'already-exists');
    // A request saved before gender existed (none sent) matches a booking
    // whose seats are all "Not specified".
    await call(bookSeats, booking(t.tripId, 'g2', [2]));
    assert.equal((await call(bookSeats, withGenders(t.tripId, 'g2', [2],
      {2: 'unspecified'}))).alreadyBooked, true);
    assert.equal((await t.trip.collection('bookings').get()).size, 2);
  });

test('Cancelling removes the seat marker; rebooking shows the new passenger',
  async () => {
    const t = await openTestTrip();
    await call(bookSeats, withGenders(t.tripId, 'first', [3], {3: 'female'}));
    await call(cancelBooking, {tripId: t.tripId, bookingId: 'first',
      reason: 'Changed plans', expectedPaidMinor: 0});
    assert.deepEqual(await lockGenders(t.trip), {});
    await call(bookSeats, booking(t.tripId, 'second', [3]));
    assert.deepEqual(await lockGenders(t.trip), {3: 'unspecified'});
    assert.deepEqual(await reservations(t.trip), {3: 'second'});
  });

test('Two staff booking the same seat: the winner\'s gender is kept',
  async () => {
    const t = await openTestTrip();
    const results = await Promise.allSettled([
      call(bookSeats, withGenders(t.tripId, 'staffF', [2], {2: 'female'})),
      call(bookSeats, withGenders(t.tripId, 'staffM', [2], {2: 'male'})),
    ]);
    assert.equal(results.filter((r) => r.status === 'fulfilled').length, 1);
    const winner = results[0].status === 'fulfilled' ? 'staffF' : 'staffM';
    assert.deepEqual(await reservations(t.trip), {2: winner});
    assert.deepEqual(await lockGenders(t.trip),
      {2: winner === 'staffF' ? 'female' : 'male'});
  });

test.after(async () => {
  await db.terminate();
});
