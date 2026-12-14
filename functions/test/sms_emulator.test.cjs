// Text message queue against an isolated Firestore emulator. SIMULATED ONLY:
// providers here are fakes and the real fetch is replaced, so no request can
// leave this machine. Calls real callable handlers via .run() and the real
// worker functions with real Firestore transactions.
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
let networkRequests = 0;
globalThis.fetch = async () => {
  networkRequests++;
  throw new Error('Network requests are not allowed in tests.');
};
const {FieldValue, Timestamp, getFirestore} =
  require('firebase-admin/firestore');
const index = require('../lib/index.js');
const {bookSeats, cancelBooking, recordPayment, recordRefund, resendMessage,
  reviewMessageOutcome} = index;
const q = require('../lib/sms_queue.js');
const {readSmsConfig} = require('../lib/sms_config.js');
const {simulatedProvider} = require('../lib/sms_provider.js');
const db = getFirestore();
const suffix = Date.now().toString(36);
let seq = 0;
let phoneSeq = 5000;
const owner = 'sms_owner_' + suffix;
const call = (fn, data, uid = owner) => fn.run({data, auth: {uid}});
const future = () => Timestamp.fromMillis(Date.now() + 2 * 86400000);
const nextPhone = () => '077' + String(Date.now() % 1000).padStart(3, '0') +
  String(++phoneSeq).padStart(4, '0');
const simulated = readSmsConfig({}, {});

/**
 * A fake provider that records requests and answers from [answer].
 * @param {Function|Object} answer Outcome, or (n, request) => outcome.
 * @return {Object} Provider with .calls.
 */
function fake(answer = {result: 'accepted', providerRef: null}) {
  const calls = [];
  return {name: 'notifylk', calls, async send(request) {
    calls.push(request);
    return typeof answer === 'function' ? answer(calls.length, request) :
      answer;
  }};
}
const deps = (over = {}) => ({config: simulated,
  provider: simulatedProvider(), now: Date.now, local: true, ...over});

async function fixture({seats = [1, 2], phone = nextPhone(), paid = 0} = {}) {
  const tripId = 'sms_test_' + suffix + '_' + (++seq);
  const trip = db.collection('trips').doc(tripId);
  await db.collection('staff').doc(owner).set({active: true, role: 'owner',
    name: 'Owner Test'});
  await trip.set({status: 'open', testOnly: true, departureAt: future(),
    seatNumbers: [1, 2, 3, 4], seatCount: 4, fareMinor: 160000,
    route: {name: 'Eravur → Colombo', stops: ['Eravur', 'Colombo']}});
  const booking = {tripId, requestId: 'b1', passengerName: 'Test Passenger',
    phone, seats};
  await call(bookSeats, booking);
  if (paid) {
    await call(recordPayment, {tripId, bookingId: 'b1', amountMinor: paid,
      expectedPaidMinor: 0, method: 'cash', reference: ''});
  }
  const id = (event, bookingId = 'b1') => `${tripId}~${bookingId}~${event}`;
  return {tripId, trip, booking, phone, to: '94' + phone.slice(1), id,
    ref: trip.collection('bookings').doc('b1'),
    msg: (event) => db.collection(q.OUTBOX).doc(id(event)),
    cancel: {tripId, bookingId: 'b1', reason: 'Customer asked',
      expectedPaidMinor: paid},
    refund: (amount, expected, requestId, kind) => ({tripId,
      bookingId: 'b1', requestId, amountMinor: amount, kind,
      expectedRefundedMinor: expected, confirmedReturned: true,
      method: 'cash', reference: ''})};
}
const data = async (ref) => (await ref.get()).data();
const forBooking = async (f) => (await db.collection(q.OUTBOX)
  .where('bookingKey', '==', `${f.tripId}/b1`).get()).docs;

test('Booking: ONE queued message with every seat; retries add none; ' +
  'failed bookings queue nothing', async () => {
  const f = await fixture({seats: [1, 2, 3]});
  await call(bookSeats, f.booking); // retried request
  await assert.rejects(call(bookSeats, {...f.booking, requestId: 'b2',
    seats: [3]})); // seat already taken
  const docs = await forBooking(f);
  assert.equal(docs.length, 1);
  const m = docs[0].data();
  assert.equal(docs[0].id, f.id('confirmed'));
  assert.equal(m.kind, 'booking_confirmed');
  assert.equal(m.status, 'queued');
  assert.match(m.text, /^Booking Confirmed!\n/);
  assert.match(m.text, /\nSeat No: 01, 02, 03\n/);
  assert.match(m.text, /Booking Total: Rs\. 4,800\.00\nAmount Paid: Rs\. 0\.00\nBalance Due: Rs\. 4,800\.00/);
  assert.doesNotMatch(m.text, /receipt/i);
  assert.doesNotMatch(m.text, /localhost|http/);
  assert.equal(m.recipientMasked.includes(f.phone.slice(3, 6)), false);
  assert.equal(m.segments >= 1, true);
  assert.equal(m.encoding, 'gsm7');
  assert.equal((await db.collection(q.OUTBOX)
    .where('bookingKey', '==', `${f.tripId}/b2`).get()).size, 0);
});

test('Booking SMS includes bus AC, arrival, Conductor No, stand, and Hotlines',
  async () => {
    const depMs = Date.now() + 2 * 86400000;
    const arrMs = depMs + 5 * 3600000;
    const boardMs = depMs + 25 * 60000;
    const tripId = 'sms_full_' + suffix + '_' + (++seq);
    await db.collection('staff').doc(owner).set({active: true, role: 'owner',
      name: 'Owner Test'});
    await db.collection('settings').doc('company').set({
      businessName: 'ANR Travels',
      phone: '0772 373979 / 0777776697',
    });
    await db.collection('trips').doc(tripId).set({
      status: 'open', testOnly: true,
      departureAt: Timestamp.fromMillis(depMs),
      arrivalAt: Timestamp.fromMillis(arrMs),
      seatNumbers: [1, 2], seatCount: 2, fareMinor: 150000,
      route: {name: 'Eravur to Colombo', stops: ['Eravur', 'Colombo']},
      bus: {
        registration: 'NJ-5252', isAc: false,
        conductorPhone: '+94778775252',
      },
    });
    await call(bookSeats, {
      tripId, requestId: 'full1', passengerName: 'Nusair',
      phone: nextPhone(), seats: [1, 2],
      boardingPoint: 'Chenkalady Stand', boardingTimeMs: boardMs,
      dropOffPoint: 'Colombo Fort',
    });
    const m = (await db.collection(q.OUTBOX).doc(`${tripId}~full1~confirmed`)
      .get()).data();
    assert.match(m.text, /^Booking Confirmed!\nThank you for choosing ANR Travels/);
    assert.match(m.text, /Bus: NJ-5252 \(Non-AC\)/);
    assert.match(m.text, /Departure: Eravur @ /);
    assert.match(m.text, /Boarding: Chenkalady Stand @ Est\. /);
    assert.match(m.text, /Arrival: Colombo @ /);
    assert.match(m.text, /Drop-off: Colombo Fort/);
    assert.match(m.text, /Conductor No:\n0778775252/);
    assert.match(m.text, /Please arrive 15 mins before departure\./);
    assert.match(m.text,
      /If conductor unreachable, call ANR:\n0772 373979\n0777776697/);
    assert.equal(m.encoding, 'gsm7');
    await db.collection('settings').doc('company').delete();
  });

test('Cancellation and part/full refunds: one message each, accurate wording',
  async () => {
    const f = await fixture({paid: 320000});
    await call(cancelBooking, f.cancel);
    await call(cancelBooking, f.cancel); // repeat
    const cancelled = await data(f.msg('cancelled'));
    assert.match(cancelled.text, /^Booking Cancelled\n/);
    assert.match(cancelled.text, /Seats Released: 01, 02/);
    assert.match(cancelled.text, /Refund Owed: Rs\. 3,200\.00 \(not yet returned\)/);
    await call(recordRefund, f.refund(100000, 0, 'r1', 'part'));
    await call(recordRefund, f.refund(100000, 0, 'r1', 'part')); // repeat
    await call(recordRefund, f.refund(220000, 100000, 'r2', 'full_balance'));
    const part = await data(f.msg('refund_r1'));
    assert.match(part.text, /Refund Returned: Rs\. 1,000\.00\n/);
    assert.match(part.text, /Total Returned: Rs\. 1,000\.00\nRefund Still Owed: Rs\. 2,200\.00/);
    const full = await data(f.msg('refund_r2'));
    assert.match(full.text, /Refund Returned: Rs\. 2,200\.00\n/);
    assert.match(full.text, /Total Returned: Rs\. 3,200\.00\nRefund complete: nothing more owed/);
    // Confirmation, payment, cancellation and two refunds.
    assert.equal((await forBooking(f)).length, 5);
  });

test('Unpaid cancellation says no refund is due', async () => {
  const f = await fixture();
  await call(cancelBooking, f.cancel);
  assert.match((await data(f.msg('cancelled'))).text,
    /Refund: none due \(nothing was paid\)/);
});

test('Payments: ONE message per payment, keyed by the receipt; retries and ' +
  'concurrent payments add none', async () => {
  const f = await fixture();
  const pay = (amountMinor, expectedPaidMinor, method = 'cash') =>
    call(recordPayment, {tripId: f.tripId, bookingId: 'b1', amountMinor,
      expectedPaidMinor, method,
      reference: method === 'bank' ? 'BOC-REF-7' : ''});
  await pay(100000, 0);
  await pay(100000, 0); // the same request retried
  // Two tabs record different payments from the same balance: one wins.
  const results = await Promise.allSettled([pay(50000, 100000),
    pay(70000, 100000, 'bank')]);
  assert.equal(results.filter((r) => r.status === 'fulfilled').length, 1);
  assert.match(String(results.find((r) => r.status === 'rejected').reason),
    /already recorded from this balance|aborted|contention/i);
  const payments = (await forBooking(f)).filter((d) =>
    d.get('kind') === 'payment_received');
  assert.deepEqual(payments.map((d) => d.id).sort(),
    [f.id('payment_received_0'), f.id('payment_received_100000')]);
  const first = await data(f.msg('payment_received_0'));
  assert.equal(first.paymentId, 'received_0');
  assert.equal(first.status, 'queued');
  assert.match(first.text, /\nAmount Received: Rs\. 1,000\.00\n/);
  assert.match(first.text,
    /\nTotal Received: Rs\. 1,000\.00\nBalance Due: Rs\. 2,200\.00/);
  const second = await data(f.msg('payment_received_100000'));
  const won = (await f.ref.get()).get('paidMinor') - 100000;
  assert.ok(won === 50000 || won === 70000);
  assert.ok(second.text.includes(
    `Total Received: Rs. ${won === 50000 ? '1,500' : '1,700'}.00\n`));
  // Honest length estimate for a multi-line message.
  assert.equal(first.encoding, 'gsm7');
  assert.equal(first.segments, Math.ceil(first.units / 153));
  assert.ok(first.segments >= 2);
});

test('Delayed messages go out in order: confirmation, payment, then ' +
  'cancellation; the payment receipt is still sent', async () => {
  const f = await fixture({paid: 100000});
  await call(cancelBooking, f.cancel);
  const p = fake();
  // Newer messages wait while an older one for the booking is queued.
  assert.equal(await q.processMessage(db, f.id('cancelled'),
    deps({provider: p})), 'waiting');
  assert.equal(await q.processMessage(db, f.id('payment_received_0'),
    deps({provider: p})), 'waiting');
  assert.equal(p.calls.length, 0);
  // The confirmation is superseded; the rest follow in order.
  assert.equal(await q.processMessage(db, f.id('confirmed'),
    deps({provider: p})), 'skipped');
  assert.deepEqual(p.calls.map((c) => c.text.split('\n')[0]),
    ['Payment Received!', 'Booking Cancelled']);
  assert.match(p.calls[1].text,
    /Refund Owed: Rs\. 1,000\.00 \(not yet returned\)/);
});

test('Simulated sending: accepted with a simulated reference, no network',
  async () => {
    const f = await fixture();
    assert.equal(await q.processMessage(db, f.id('confirmed'), deps()),
      'accepted');
    const m = await data(f.msg('confirmed'));
    assert.equal(m.status, 'accepted');
    assert.match(m.providerRef, /^SIM-/);
    assert.equal(m.attempts, 1);
    assert.equal(m.attemptLog.length, 1);
    assert.equal(m.leaseExpiresAt, null);
    assert.equal(networkRequests, 0);
    // Processing again never sends again.
    assert.equal(await q.processMessage(db, f.id('confirmed'), deps()),
      'accepted');
    assert.equal((await data(f.msg('confirmed'))).attempts, 1);
  });

test('Concurrent workers send a message exactly once', async () => {
  const f = await fixture();
  const p = fake(async () => {
    await new Promise((r) => setTimeout(r, 200));
    return {result: 'accepted', providerRef: null};
  });
  const results = await Promise.all(Array.from({length: 5}, () =>
    q.processMessage(db, f.id('confirmed'), deps({provider: p}))));
  assert.equal(p.calls.length, 1);
  assert.ok(results.includes('accepted'));
  assert.equal((await data(f.msg('confirmed'))).status, 'accepted');
});

test('Worker crash after claiming: becomes "unknown", never resent',
  async () => {
    const f = await fixture();
    const claim = await q.claimMessage(db, f.id('confirmed'), deps());
    assert.equal(claim.claimed, true); // ...and the worker stops here.
    const p = fake();
    const early = await q.processDueMessages(db, deps({provider: p}), 1000);
    assert.equal(early.interrupted, 0); // lease still valid
    assert.equal((await data(f.msg('confirmed'))).status, 'processing');
    const later = deps({provider: p, now: () => Date.now() + q.LEASE_MS + 1});
    await q.processDueMessages(db, later, 1000);
    const m = await data(f.msg('confirmed'));
    assert.equal(m.status, 'unknown');
    assert.equal(m.statusReason, 'interrupted');
    await q.processDueMessages(db, later, 1000);
    assert.equal(p.calls.filter((c) => c.to === f.to).length, 0);
    // The crashed worker's real answer arriving late still wins.
    assert.equal(await q.finishAttempt(db, f.id('confirmed'),
      claim.attemptId, {result: 'accepted', providerRef: null}, deps()),
    'accepted');
    // A stale or duplicate answer for another attempt is ignored.
    assert.equal(await q.finishAttempt(db, f.id('confirmed'), 'other-attempt',
      {result: 'failed', code: 'x'}, deps()), 'stale');
    assert.equal((await data(f.msg('confirmed'))).status, 'accepted');
  });

test('Accepted but answer lost: "unknown", no automatic retry; owner ' +
  'review is recorded', async () => {
  const f = await fixture();
  const p = fake({result: 'unknown', code: 'timeout'});
  assert.equal(await q.processMessage(db, f.id('confirmed'),
    deps({provider: p})), 'unknown');
  await q.processDueMessages(db, deps({provider: p,
    now: () => Date.now() + 3600000}), 1000);
  assert.equal(p.calls.filter((c) => c.to === f.to).length, 1);
  const coworker = 'sms_cw_review_' + suffix;
  await db.collection('staff').doc(coworker).set({active: true,
    role: 'coworker', name: 'Co', permissions: {viewBookings: true,
      resendMessages: true}});
  const review = {messageId: f.id('confirmed'), requestId: 'rv1',
    outcome: 'sent', note: 'Seen in the Notify.lk log'};
  await assert.rejects(call(reviewMessageOutcome, review, coworker),
    /owner/);
  await call(reviewMessageOutcome, review);
  assert.equal((await call(reviewMessageOutcome, review)).alreadyRecorded,
    true);
  const m = await data(f.msg('confirmed'));
  assert.equal(m.status, 'accepted');
  assert.equal(m.statusReason, 'confirmed_in_provider_log');
  assert.equal(m.review.by, owner);
  assert.equal(m.review.byName, 'Owner Test');
  assert.equal(m.review.previousReason, 'timeout');
  const event = await data(f.ref.collection('events').doc('sms_review_rv1'));
  assert.equal(event.action, 'sms_outcome_reviewed');
  assert.equal(event.actorName, 'Owner Test');
  await assert.rejects(call(reviewMessageOutcome, {...review,
    requestId: 'rv2'}), /unknown outcome/);
});

test('Invalid numbers and missing credit fail at once; rate limits and ' +
  'downtime retry a bounded number of times', async () => {
  const invalid = await fixture();
  const p1 = fake({result: 'failed', code: 'invalid_number'});
  assert.equal(await q.processMessage(db, invalid.id('confirmed'),
    deps({provider: p1})), 'failed');
  const credit = await fixture();
  const p2 = fake({result: 'failed', code: 'insufficient_credit'});
  assert.equal(await q.processMessage(db, credit.id('confirmed'),
    deps({provider: p2})), 'failed');
  assert.equal((await data(credit.msg('confirmed'))).statusReason,
    'insufficient_credit');
  const limited = await fixture();
  const p3 = fake((n) => n === 1 ? {result: 'retry', code: 'rate_limited'} :
    {result: 'accepted', providerRef: null});
  assert.equal(await q.processMessage(db, limited.id('confirmed'),
    deps({provider: p3})), 'queued');
  let m = await data(limited.msg('confirmed'));
  assert.equal(m.statusReason, 'rate_limited');
  assert.ok(m.nextAttemptAt.toMillis() > Date.now() + 50000);
  // Not due yet: nothing happens.
  assert.equal(await q.processMessage(db, limited.id('confirmed'),
    deps({provider: p3})), 'not_due');
  await q.processMessage(db, limited.id('confirmed'), deps({provider: p3,
    now: () => Date.now() + 61000}));
  m = await data(limited.msg('confirmed'));
  assert.equal(m.status, 'accepted');
  assert.equal(m.attempts, 2);
  const down = await fixture();
  const p4 = fake({result: 'retry', code: 'provider_unavailable'});
  let now = Date.now();
  for (let i = 0; i < 5; i++) {
    await q.processMessage(db, down.id('confirmed'), deps({provider: p4,
      now: () => now}));
    now += 10 * 60000;
  }
  m = await data(down.msg('confirmed'));
  assert.equal(p4.calls.length, 3);
  assert.equal(m.status, 'failed');
  assert.equal(m.statusReason, 'retries_exhausted');
  assert.equal(m.lastProblem, 'provider_unavailable');
  assert.equal(m.attemptLog.length, 3);
});

test('A failing or throwing provider never undoes the booking', async () => {
  const f = await fixture();
  const p = fake(() => {
    throw new Error('boom');
  });
  assert.equal(await q.processMessage(db, f.id('confirmed'),
    deps({provider: p})), 'unknown');
  assert.equal((await data(f.ref)).status, 'confirmed');
  assert.equal((await f.trip.collection('seat_reservations').get()).size, 2);
  // An already-existing message never blocks a new business change.
  await db.collection(q.OUTBOX).doc(f.id('confirmed', 'b2'))
    .set({status: 'accepted', marker: true});
  await call(bookSeats, {...f.booking, requestId: 'b2', seats: [3]});
  assert.equal((await data(db.collection(q.OUTBOX)
    .doc(f.id('confirmed', 'b2')))).marker, true);
});

test('Cancelled before the confirmation is sent: confirmation skipped, ' +
  'messages sent in order', async () => {
  const f = await fixture();
  await call(cancelBooking, f.cancel);
  const p = fake();
  // The cancellation waits while the older confirmation is still queued.
  assert.equal(await q.processMessage(db, f.id('cancelled'),
    deps({provider: p})), 'waiting');
  assert.equal(await q.processMessage(db, f.id('confirmed'),
    deps({provider: p})), 'skipped');
  const confirmed = await data(f.msg('confirmed'));
  assert.equal(confirmed.statusReason, 'superseded_cancelled');
  // Settling the confirmation sent the next message for the booking.
  assert.equal((await data(f.msg('cancelled'))).status, 'accepted');
  assert.equal(p.calls.length, 1);
  assert.match(p.calls[0].text, /Cancelled/);
});

test('Old queued messages are not sent automatically', async () => {
  const f = await fixture();
  const p = fake();
  await q.processMessage(db, f.id('confirmed'), deps({provider: p,
    now: () => Date.now() + q.MAX_AGE_MS + 60000}));
  const m = await data(f.msg('confirmed'));
  assert.equal(m.status, 'skipped');
  assert.ok(['expired', 'departed'].includes(m.statusReason));
  assert.equal(p.calls.length, 0);
});

test('Landline numbers are recorded as not sendable', async () => {
  const f = await fixture({phone: '0112345678'});
  const m = await data(f.msg('confirmed'));
  assert.equal(m.status, 'skipped');
  assert.equal(m.statusReason, 'not_mobile');
});

/**
 * Run [fn] with the server's SMS_MODE set to [mode] (as `.env.local` would).
 * @param {string} mode Mode.
 * @param {Function} fn Work.
 * @return {Promise<*>} Result.
 */
async function inMode(mode, fn) {
  const before = process.env.SMS_MODE;
  process.env.SMS_MODE = mode;
  try {
    return await fn();
  } finally {
    if (before === undefined) delete process.env.SMS_MODE;
    else process.env.SMS_MODE = before;
  }
}
const resetTestCounter = () => db.collection('sms_counters').doc('test_' +
  new Date(Date.now() + 330 * 60000).toISOString().slice(0, 10)).delete();
const approve = (f) => f.msg('confirmed').update({
  testApprovedAt: Timestamp.now(), testApprovedBy: owner});
const testConfig = (phones, limit = '2') => readSmsConfig(
  {SMS_MODE: 'test', SMS_TEST_DAILY_LIMIT: limit},
  {userId: 'u', apiKey: 'k', recipients: phones.join(',')});

test('Test mode: only approved numbers, within the daily limit; production ' +
  'and unknown settings send nothing', async () => {
  await resetTestCounter();
  const approved = await inMode('test', async () =>
    [await fixture(), await fixture(), await fixture()]);
  const stranger = await inMode('test', () => fixture());
  for (const f of [...approved, stranger]) await approve(f);
  const config = testConfig(approved.map((f) => f.phone));
  const p = fake();
  assert.equal(await q.processMessage(db, stranger.id('confirmed'),
    deps({config, provider: p})), 'skipped');
  assert.equal((await data(stranger.msg('confirmed'))).statusReason,
    'not_test_recipient');
  for (const f of approved) {
    await q.processMessage(db, f.id('confirmed'), deps({config, provider: p}));
  }
  assert.equal(p.calls.length, 2);
  assert.equal((await data(approved[2].msg('confirmed'))).statusReason,
    'test_limit_reached');
  assert.equal((await data(db.collection('sms_counters').doc('test_' +
    new Date(Date.now() + 330 * 60000).toISOString().slice(0, 10)))).count,
  2);
  const noCreds = await inMode('test', () => fixture());
  await approve(noCreds);
  const missing = readSmsConfig({SMS_MODE: 'test'},
    {recipients: noCreds.phone});
  assert.equal(await q.processMessage(db, noCreds.id('confirmed'),
    deps({config: missing, provider: q.providerFor(missing)})), 'failed');
  assert.equal((await data(noCreds.msg('confirmed'))).statusReason,
    'not_configured');
  for (const [over, reason] of [
    [{config: readSmsConfig({SMS_MODE: 'production'}, {})},
      'production_disabled'],
    [{local: false}, 'production_disabled'],
    [{config: readSmsConfig({SMS_MODE: 'live'}, {})}, 'settings_invalid'],
  ]) {
    const f = await fixture();
    await q.processMessage(db, f.id('confirmed'), deps({provider: p,
      ...over}));
    assert.equal((await data(f.msg('confirmed'))).statusReason, reason);
  }
  assert.equal(p.calls.length, 2);
  assert.equal(networkRequests, 0);
});

test('Switching to test mode never sends older, historical or simulated ' +
  'messages', async () => {
  await resetTestCounter();
  // Created in simulated mode: one never processed, one left waiting after
  // a SIMULATED failure (number ending 0003), one from before modes existed.
  const untouched = await fixture();
  const simFailure = await fixture({phone: '0773330003'});
  assert.equal(await q.processMessage(db, simFailure.id('confirmed'),
    deps()), 'queued');
  const legacy = await fixture();
  await legacy.msg('confirmed').update({mode: FieldValue.delete()});
  const all = [untouched, simFailure, legacy];
  for (const f of all) await approve(f); // even an approval cannot help
  const config = testConfig(all.map((f) => f.phone), '20');
  const p = fake();
  await q.processDueMessages(db, deps({config, provider: p,
    now: () => Date.now() + 10 * 60000}), 1000);
  for (const f of all) {
    const m = await data(f.msg('confirmed'));
    assert.equal(m.status, 'skipped');
    assert.equal(m.statusReason, 'mode_changed');
  }
  assert.equal(p.calls.length, 0);
  // Test-mode messages are not simulated after switching back either.
  const testMade = await inMode('test', () => fixture());
  await q.processMessage(db, testMade.id('confirmed'), deps());
  assert.equal((await data(testMade.msg('confirmed'))).statusReason,
    'mode_changed');
  assert.equal(networkRequests, 0);
});

test('Test mode: held until the OWNER approves that message; approving ' +
  'again never sends twice; the limit still applies', async () => {
  await resetTestCounter();
  const [a, b] = await inMode('test', async () =>
    [await fixture(), await fixture()]);
  const config = testConfig([a.phone, b.phone], '1');
  const p = fake();
  const testDeps = deps({config, provider: p});
  assert.equal(await q.processMessage(db, a.id('confirmed'), testDeps),
    'awaiting_approval');
  await q.processDueMessages(db, testDeps, 1000);
  assert.equal(p.calls.length, 0);
  assert.equal((await data(a.msg('confirmed'))).status, 'queued');
  const coworker = 'sms_cw_approve_' + suffix;
  await db.collection('staff').doc(coworker).set({active: true,
    role: 'coworker', name: 'Co', permissions: {viewBookings: true,
      resendMessages: true}});
  const ask = {messageId: a.id('confirmed'), confirmRealSms: true};
  await assert.rejects(q.approveAndSend(db, coworker, ask, testDeps),
    /owner/);
  await assert.rejects(q.approveAndSend(db, owner,
    {...ask, confirmRealSms: false}, testDeps), /one real SMS/);
  await assert.rejects(q.approveAndSend(db, owner, ask, deps()),
    /Test mode is not switched on/);
  assert.equal((await q.approveAndSend(db, owner, ask, testDeps)).state,
    'accepted');
  assert.equal((await q.approveAndSend(db, owner, ask, testDeps)).state,
    'accepted');
  assert.equal(p.calls.length, 1);
  const m = await data(a.msg('confirmed'));
  assert.equal(m.testApprovedBy, owner);
  assert.equal(m.testApprovedByName, 'Owner Test');
  assert.equal(m.mode, 'test');
  // Daily limit 1: a second approved message is not sent.
  assert.equal((await q.approveAndSend(db, owner,
    {messageId: b.id('confirmed'), confirmRealSms: true}, testDeps)).state,
  'skipped');
  assert.equal((await data(b.msg('confirmed'))).statusReason,
    'test_limit_reached');
  assert.equal(p.calls.length, 1);
});

test('Payment SMS test: the held confirmation is left unsent by the owner, ' +
  'then ONLY the approved payment SMS is sent (limit 1)', async () => {
  await resetTestCounter();
  const f = await inMode('test', async () => {
    const made = await fixture();
    await call(recordPayment, {tripId: made.tripId, bookingId: 'b1',
      amountMinor: 50000, expectedPaidMinor: 0, method: 'cash',
      reference: ''});
    return made;
  });
  const config = testConfig([f.phone], '1');
  const p = fake();
  // Staging-like worker: not the local demo, but the approved staging.
  const staging = deps({config, provider: p, local: false, staging: true});
  const payId = f.id('payment_received_0');
  assert.equal(await q.processMessage(db, payId, staging), 'waiting');
  // Only the owner may leave a message unsent; never an approved one.
  const coworker = 'sms_cw_decline_' + suffix;
  await db.collection('staff').doc(coworker).set({active: true,
    role: 'coworker', name: 'Co', permissions: {viewBookings: true,
      resendMessages: true}});
  const confirmed = {messageId: f.id('confirmed')};
  await assert.rejects(q.declineHeld(db, coworker, confirmed, staging),
    /owner/);
  assert.equal((await q.declineHeld(db, owner, confirmed, staging)).state,
    'skipped');
  assert.equal((await q.declineHeld(db, owner, confirmed, staging)).state,
    'skipped'); // repeat: no change
  const declined = await data(f.msg('confirmed'));
  assert.equal(declined.statusReason, 'declined_by_owner');
  assert.equal(declined.declinedBy, owner);
  // The payment SMS still waits for its own approval; nothing sent yet.
  assert.equal((await data(f.msg('payment_received_0'))).status, 'queued');
  assert.equal(p.calls.length, 0);
  const ask = {messageId: payId, confirmRealSms: true};
  assert.equal((await q.approveAndSend(db, owner, ask, staging)).state,
    'accepted');
  assert.equal((await q.approveAndSend(db, owner, ask, staging)).state,
    'accepted');
  assert.equal(p.calls.length, 1);
  assert.match(p.calls[0].text, /^Payment Received!\n/);
  // An approved message cannot be declined afterwards.
  await assert.rejects(q.declineHeld(db, owner, {messageId: payId}, staging),
    /not approved/);
});

test('Sending runs only on the local demo, the approved staging or ANR\'s ' +
  'real project; production mode ONLY in the real project', async () => {
  await resetTestCounter();
  const f = await inMode('test', () => fixture());
  await approve(f);
  const p = fake();
  const nowhere = deps({config: testConfig([f.phone], '1'), provider: p,
    local: false, staging: false});
  assert.equal(await q.processMessage(db, f.id('confirmed'), nowhere),
    'skipped');
  assert.equal((await data(f.msg('confirmed'))).statusReason,
    'production_disabled');
  const live = readSmsConfig({SMS_MODE: 'production'},
    {userId: 'u', apiKey: 'k'});
  for (const where of [{local: true}, {local: false, staging: true}]) {
    const g = await inMode('production', () => fixture());
    await approve(g); // even an approval cannot help
    assert.equal(await q.processMessage(db, g.id('confirmed'),
      deps({config: live, provider: p, ...where})), 'skipped');
    assert.equal((await data(g.msg('confirmed'))).statusReason,
      'production_disabled');
  }
  assert.equal(p.calls.length, 0);
});

test('Production: customers\' messages go out without approval, never more ' +
  'than the daily limit, even when sent at the same moment', async () => {
  const day = new Date(Date.now() + 330 * 60000).toISOString().slice(0, 10);
  const counter = db.collection('sms_counters').doc('live_' + day);
  await counter.delete();
  const live = readSmsConfig({SMS_MODE: 'production', SMS_DAILY_LIMIT: '2'},
    {userId: 'u', apiKey: 'k'});
  assert.equal(live.dailyLimit, 2);
  const p = fake();
  const prod = deps({config: live, provider: p, local: false,
    production: true});
  const all = await inMode('production', async () =>
    [await fixture(), await fixture(), await fixture()]);
  await Promise.all(all.map((f) =>
    q.processMessage(db, f.id('confirmed'), prod)));
  assert.equal(p.calls.length, 2);
  const saved = await Promise.all(all.map((f) => data(f.msg('confirmed'))));
  assert.equal(saved.filter((m) => m.status === 'accepted').length, 2);
  const over = saved.filter((m) => m.status !== 'accepted');
  assert.equal(over.length, 1);
  assert.equal(over[0].status, 'skipped');
  assert.equal(over[0].statusReason, 'daily_limit_reached');
  assert.ok(saved.every((m) => m.testApprovedAt === null));
  const c = await data(counter);
  assert.equal(c.count, 2);
  assert.equal(c.mode, 'production');
  assert.equal(c.month, day.slice(0, 7));
  assert.equal(c.parts, saved.filter((m) => m.status === 'accepted')
    .reduce((n, m) => n + m.segments, 0));
  // A message created in production mode is never sent in test mode.
  const t = await inMode('production', () => fixture());
  await approve(t);
  assert.equal(await q.processMessage(db, t.id('confirmed'),
    deps({config: testConfig([t.phone], '5'), provider: p, local: false,
      production: true})), 'skipped');
  assert.equal((await data(t.msg('confirmed'))).statusReason,
    'mode_changed');
  assert.equal(p.calls.length, 2);
  await counter.delete();
});

test('Crash after the provider ACCEPTED: the same message is never sent ' +
  'again automatically', async () => {
  await resetTestCounter();
  const f = await inMode('test', () => fixture());
  await approve(f);
  const p = fake();
  const testDeps = deps({config: testConfig([f.phone]), provider: p});
  const claim = await q.claimMessage(db, f.id('confirmed'), testDeps);
  assert.equal(claim.claimed, true);
  assert.equal((await p.send(claim.request)).result, 'accepted');
  // ...the worker stops before recording the result. A redelivered trigger,
  // the sweep and later sweeps must not send again:
  assert.equal(await q.processMessage(db, f.id('confirmed'), testDeps),
    'processing');
  const later = {...testDeps, now: () => Date.now() + q.LEASE_MS + 1};
  await q.processDueMessages(db, later, 1000);
  await q.processDueMessages(db, {...testDeps,
    now: () => Date.now() + 3 * 3600000}, 1000);
  assert.equal(await q.processMessage(db, f.id('confirmed'), later),
    'unknown');
  assert.equal(p.calls.length, 1);
  const m = await data(f.msg('confirmed'));
  assert.equal(m.status, 'unknown');
  assert.equal(m.statusReason, 'interrupted');
});

test('Resend: permission needed, warns, links to the original, records who',
  async () => {
    const f = await fixture();
    await q.processMessage(db, f.id('confirmed'), deps());
    const request = {messageId: f.id('confirmed'), requestId: 'rs1',
      confirmDuplicate: true};
    const staff = (name, extra) => db.collection('staff').doc(name +
      suffix).set({role: 'coworker', name, active: true, ...extra});
    await staff('none_', {permissions: {viewBookings: true}});
    await staff('allowed_', {permissions: {viewBookings: true,
      resendMessages: true}});
    await staff('disabled_', {active: false, permissions: {
      viewBookings: true, resendMessages: true}});
    await assert.rejects(call(resendMessage, request, 'none_' + suffix),
      /permission/);
    await assert.rejects(call(resendMessage, request, 'disabled_' + suffix),
      /not active/);
    await assert.rejects(resendMessage.run({data: request}));
    await assert.rejects(call(resendMessage, {...request,
      confirmDuplicate: false}, 'allowed_' + suffix), /another copy/);
    const first = await call(resendMessage, request, 'allowed_' + suffix);
    assert.equal((await call(resendMessage, request, 'allowed_' + suffix))
      .alreadyRequested, true);
    const copy = await data(db.collection(q.OUTBOX).doc(first.messageId));
    assert.equal(copy.resendOf, f.id('confirmed'));
    assert.equal(copy.requestedBy, 'allowed_' + suffix);
    assert.equal(copy.requestedByName, 'allowed_');
    assert.equal(copy.status, 'queued');
    assert.equal(copy.text, (await data(f.msg('confirmed'))).text);
    const event = await data(f.ref.collection('events')
      .doc('sms_resend_rs1'));
    assert.equal(event.action, 'sms_resend_requested');
    assert.equal(event.actorName, 'allowed_');
    // While the copy waits, no further resend.
    await assert.rejects(call(resendMessage, {...request, requestId: 'rs2'}),
      /waiting/);
    await q.processMessage(db, first.messageId, deps());
    // Revoked permission applies immediately.
    await db.collection('staff').doc('allowed_' + suffix).update({
      'permissions.resendMessages': false});
    await assert.rejects(call(resendMessage, {...request, requestId: 'rs3'},
      'allowed_' + suffix), /permission/);
  });

test('Resend respects the booking as it is now', async () => {
  const f = await fixture({paid: 100000});
  await q.processMessage(db, f.id('confirmed'), deps());
  await call(cancelBooking, f.cancel);
  await q.processMessage(db, f.id('cancelled'), deps());
  await assert.rejects(call(resendMessage, {messageId: f.id('confirmed'),
    requestId: 'x1', confirmDuplicate: true}), /cancelled/);
  // The cancellation may be resent until newer information exists.
  const ok = await call(resendMessage, {messageId: f.id('cancelled'),
    requestId: 'x2', confirmDuplicate: true});
  await q.processMessage(db, ok.messageId, deps());
  await call(recordRefund, f.refund(100000, 0, 'r1', 'full_balance'));
  await q.processMessage(db, f.id('refund_r1'), deps());
  await assert.rejects(call(resendMessage, {messageId: f.id('cancelled'),
    requestId: 'x3', confirmDuplicate: true}), /newer message/);
});

test('There is no delivery-report endpoint to forge', () => {
  const names = Object.keys(index);
  assert.equal(names.some((n) => /callback|webhook|deliver|report.*sms/i
    .test(n)), false);
});

test.after(async () => {
  assert.equal(networkRequests, 0);
  await db.terminate();
});
