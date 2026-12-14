// Customer confirmation links on an isolated Firestore emulator. Providers
// are fakes and the network is blocked: nothing is sent anywhere.
const test = require('node:test');
const assert = require('node:assert/strict');
const host = process.env.FIRESTORE_EMULATOR_HOST || '';
if (!/^(127\.0\.0\.1|localhost):\d+$/.test(host) ||
    process.env.GCLOUD_PROJECT !== 'demo-anr-travels') {
  throw new Error('Use a local demo-anr-travels Firestore emulator only.');
}
process.env.FUNCTIONS_EMULATOR = 'true';
process.env.FIREBASE_AUTH_EMULATOR_HOST ||= '127.0.0.1:9399';
globalThis.fetch = async () => {
  throw new Error('Network requests are not allowed in tests.');
};
const {Timestamp, getFirestore} = require('firebase-admin/firestore');
const {bookSeats, cancelBooking, recordPayment, recordRefund} =
  require('../lib/index.js');
const q = require('../lib/sms_queue.js');
const {readSmsConfig} = require('../lib/sms_config.js');
const {customerAnswer, allowRequest, resetRateLimits} =
  require('../lib/customer_page.js');
const {createLink, revokeLinks, simulatedLink} =
  require('../lib/customer_links_admin.js');
const {simulatedProvider} = require('../lib/sms_provider.js');
const {shortenerFor} = require('../lib/shortener.js');
const {tokenHash, LINK_MARK} = require('../lib/customer_link.js');
const db = getFirestore();
const suffix = Date.now().toString(36);
const owner = 'links_owner_' + suffix;
const call = (fn, data, uid = owner) => fn.run({data, auth: {uid}});
const BASE = 'https://book.example.lk/t';
let seq = 0;
let phoneSeq = 6000;

/**
 * A provider that records what it was asked to send.
 * @param {Object} answer Outcome.
 * @return {Object} Provider with .calls.
 */
function fake(answer = {result: 'accepted', providerRef: null}) {
  const calls = [];
  return {name: 'notifylk', calls,
    async send(r) { calls.push(r); return answer; }};
}
const deps = (provider) => ({config: readSmsConfig({}, {}), provider,
  now: Date.now, local: true});
const tokenIn = (sent) => /\/#([A-Za-z0-9_-]{22})$/m.exec(sent.text)?.[1];
const answer = (token, check) => customerAnswer(db, token, Date.now(),
  check);
const last4 = (phone) => phone.replace(/\D/g, '').slice(-4);
const simShort = (provider) => ({...deps(provider), shortener: (base) =>
  shortenerFor({SHORT_LINKS: 'tinyurl'}, 'simulated', base, 'x')});

async function withBase(value, fn) {
  const before = process.env.CUSTOMER_LINK_BASE_URL;
  if (value === undefined) delete process.env.CUSTOMER_LINK_BASE_URL;
  else process.env.CUSTOMER_LINK_BASE_URL = value;
  try {
    return await fn();
  } finally {
    if (before === undefined) delete process.env.CUSTOMER_LINK_BASE_URL;
    else process.env.CUSTOMER_LINK_BASE_URL = before;
  }
}

async function fixture(base = BASE) {
  const tripId = 'links_' + suffix + '_' + (++seq);
  const trip = db.collection('trips').doc(tripId);
  await db.collection('staff').doc(owner).set({active: true, role: 'owner',
    name: 'Owner Links'});
  await trip.set({status: 'open', testOnly: true,
    departureAt: Timestamp.fromMillis(Date.now() + 2 * 86400000),
    arrivalAt: Timestamp.fromMillis(Date.now() + 2 * 86400000 + 7 * 3600000),
    seatNumbers: [1, 2, 3, 4], seatCount: 4, fareMinor: 160000,
    route: {name: 'Eravur → Colombo', stops: ['Eravur', 'Colombo']},
    bus: {registration: 'NC-1234', name: 'Express', isAc: true}});
  const phone = '077' + String(Date.now() % 1000).padStart(3, '0') +
    String(++phoneSeq).padStart(4, '0');
  // null = no address configured.
  await withBase(base ?? undefined, () => call(bookSeats, {tripId,
    requestId: 'b1',
    passengerName: 'Link Passenger', phone, seats: [1, 2]}));
  const msg = (e) => db.collection(q.OUTBOX).doc(`${tripId}~b1~${e}`);
  return {tripId, trip, phone, msg,
    ref: trip.collection('bookings').doc('b1'),
    send: async (e, provider = fake()) => {
      await q.processMessage(db, `${tripId}~b1~${e}`, deps(provider));
      return provider.calls[provider.calls.length - 1];
    }};
}

test('The link is made when the SMS is sent; only its hash is stored',
  async () => {
    const f = await fixture();
    const queued = (await f.msg('confirmed').get()).data();
    assert.match(queued.text, new RegExp(
      `\nView your booking:\n${BASE.replace(/\./g, '\\.')}/#${LINK_MARK}(?:\n|$)`));
    assert.equal(queued.linkState, 'pending');
    assert.equal((await db.collection('customer_links')
      .where('bookingKey', '==', `${f.tripId}/b1`).get()).size, 0);
    const sent = await f.send('confirmed');
    const token = tokenIn(sent);
    assert.ok(token, sent.text);
    assert.ok(sent.text.startsWith('Booking Confirmed!\n'));
    const m = (await f.msg('confirmed').get()).data();
    assert.equal(m.linkState, 'created');
    assert.equal(m.linkId, tokenHash(token));
    assert.doesNotMatch(JSON.stringify(m), new RegExp(token));
    const l = (await db.collection('customer_links').doc(tokenHash(token))
      .get()).data();
    assert.equal(l.bookingKey, `${f.tripId}/b1`);
    assert.doesNotMatch(JSON.stringify(l), new RegExp(token));
    // Expiry: 30 days after arrival.
    const arrival = (await f.trip.get()).get('arrivalAt').toMillis();
    assert.equal(l.expiresAt.toMillis(), arrival + 30 * 86400000);
  });

test('A payment SMS opens THAT payment\'s receipt, with the full history; ' +
  'each message keeps the amounts as at its payment', async () => {
  const f = await fixture();
  const booked = await answer(tokenIn(await f.send('confirmed')));
  assert.equal(booked.body.focusReceipt, null);
  const pay = (amountMinor, expectedPaidMinor, method) => withBase(BASE,
    () => call(recordPayment, {tripId: f.tripId, bookingId: 'b1',
      amountMinor, expectedPaidMinor, method,
      reference: method === 'bank' ? 'BOC-REF-9' : ''}));
  await pay(100000, 0, 'cash');
  await pay(50000, 100000, 'bank');
  // Queued text captured at each payment; a later payment changes nothing.
  const queued = (await f.msg('payment_received_0').get()).data();
  assert.equal(queued.kind, 'payment_received');
  assert.equal(queued.paymentId, 'received_0');
  // Sending the first sends the booking's next message too, in order.
  const p = fake();
  await q.processMessage(db, `${f.tripId}~b1~payment_received_0`, deps(p));
  assert.equal(p.calls.length, 2);
  const [first, second] = p.calls;
  assert.match(first.text, /^Payment Received!\n/);
  assert.match(first.text, /\nAmount Received: Rs\. 1,000\.00\n/);
  assert.match(first.text, /\nMethod: CASH\n/);
  assert.match(first.text,
    /\nTotal Received: Rs\. 1,000\.00\nBalance Due: Rs\. 2,200\.00\n/);
  assert.match(second.text, /\nAmount Received: Rs\. 500\.00\n/);
  assert.match(second.text, /\nMethod: BANK TRANSFER\n/);
  assert.match(second.text,
    /\nTotal Received: Rs\. 1,500\.00\nBalance Due: Rs\. 1,700\.00\n/);
  assert.match(first.text, /\nView your receipt:\nhttps:\/\/book\.example/);
  const a = await answer(tokenIn(first));
  const b = await answer(tokenIn(second));
  assert.equal(a.status, 200);
  assert.equal(a.body.focusReceipt, a.body.payments[0].receiptNo);
  assert.equal(b.body.focusReceipt, b.body.payments[1].receiptNo);
  // Both links show every payment, with the amounts as recorded.
  for (const r of [a, b]) {
    assert.deepEqual(r.body.payments.map((p) => p.amount),
      ['Rs. 1,000.00', 'Rs. 500.00']);
    assert.deepEqual(r.body.payments.map((p) => p.balanceAfter),
      ['Rs. 2,200.00', 'Rs. 1,700.00']);
  }
  assert.doesNotMatch(JSON.stringify(b.body), /received_|payment_/);
});

test('The page always shows the CURRENT booking: payment, cancellation and ' +
  'refunds after the link was opened', async () => {
  const f = await fixture();
  const token = tokenIn(await f.send('confirmed'));
  let r = await answer(token);
  assert.equal(r.status, 200);
  assert.equal(r.body.status, 'CONFIRMED');
  assert.equal(r.body.paymentState, 'No payment received yet');
  assert.equal(r.body.balance, 'Rs. 3,200.00');
  await call(recordPayment, {tripId: f.tripId, bookingId: 'b1',
    amountMinor: 100000, expectedPaidMinor: 0, method: 'bank',
    reference: 'BOC-SECRET-1'});
  r = await answer(token);
  assert.equal(r.body.paymentState, 'Partly paid');
  assert.equal(r.body.payments.length, 1);
  assert.equal(r.body.payments[0].method, 'Bank transfer');
  await call(recordPayment, {tripId: f.tripId, bookingId: 'b1',
    amountMinor: 220000, expectedPaidMinor: 100000, method: 'cash',
    reference: ''});
  r = await answer(token);
  assert.equal(r.body.paymentState, 'Fully paid');
  assert.equal(r.body.balance, 'Rs. 0.00');
  await withBase(BASE, () => call(cancelBooking, {tripId: f.tripId,
    bookingId: 'b1', reason: 'Secret internal reason',
    expectedPaidMinor: 320000}));
  r = await answer(token);
  assert.equal(r.body.status, 'CANCELLED');
  assert.match(r.body.seatsNote, /released/);
  assert.equal(r.body.refund.stillOwed, 'Rs. 3,200.00');
  // The cancellation SMS carries a (new) link to the same page. It goes
  // out after the two payment messages queued before it.
  const p = fake();
  await q.processMessage(db, `${f.tripId}~b1~payment_received_0`, deps(p));
  assert.deepEqual(p.calls.map((c) => c.text.split('\n')[0]),
    ['Payment Received!', 'Payment Received!',
      'Booking Cancelled']);
  const cancelToken = tokenIn(p.calls[2]);
  assert.ok(cancelToken);
  assert.notEqual(cancelToken, token);
  assert.equal((await answer(cancelToken)).body.reference,
    r.body.reference);
  await withBase(BASE, () => call(recordRefund, {tripId: f.tripId,
    bookingId: 'b1', requestId: 'r1', amountMinor: 100000,
    expectedRefundedMinor: 0, kind: 'part', confirmedReturned: true,
    method: 'bank', reference: 'BOC-SECRET-2'}));
  r = await answer(token);
  assert.equal(r.body.refund.state, 'Partly refunded');
  assert.equal(r.body.refund.stillOwed, 'Rs. 2,200.00');
  await withBase(BASE, () => call(recordRefund, {tripId: f.tripId,
    bookingId: 'b1', requestId: 'r2', amountMinor: 220000,
    expectedRefundedMinor: 100000, kind: 'full_balance',
    confirmedReturned: true, method: 'cash', reference: ''}));
  r = await answer(token);
  assert.equal(r.body.refund.state, 'Refunded in full');
  assert.equal(r.body.refunds.length, 2);
  const json = JSON.stringify(r.body);
  for (const secret of ['BOC-SECRET', 'Secret internal', 'Owner Links',
    owner, f.phone.slice(1), 'b1', f.tripId]) {
    assert.doesNotMatch(json, new RegExp(secret), secret);
  }
});

test('Invalid, unknown, expired, revoked and other-environment links all ' +
  'get the same "not valid" answer; a link opens only its own booking',
async () => {
  const a = await fixture();
  const b = await fixture();
  const ta = tokenIn(await a.send('confirmed'));
  const tb = tokenIn(await b.send('confirmed'));
  const ra = await answer(ta);
  const rb = await answer(tb);
  assert.notEqual(ra.body.reference, undefined);
  assert.equal(ra.body.reference, 'B1'); // both bookings are "b1"...
  assert.notEqual(ta, tb);
  // ...but each token is bound to its own trip's booking.
  await call(recordPayment, {tripId: a.tripId, bookingId: 'b1',
    amountMinor: 1000, expectedPaidMinor: 0, method: 'cash', reference: ''});
  assert.equal((await answer(ta)).body.received, 'Rs. 10.00');
  assert.equal((await answer(tb)).body.received, 'Rs. 0.00');
  assert.equal(rb.status, 200);
  const invalid = {status: 404, body: {error: 'invalid_link'}};
  for (const bad of [undefined, null, 42, '', 'short', 'B1',
    'x'.repeat(23), 'has space in it 123456', '../../etc/passwd0000000',
    'A'.repeat(22)]) {
    assert.deepEqual(await answer(bad), invalid, String(bad));
  }
  await db.collection('customer_links').doc(tokenHash(ta))
    .update({expiresAt: Timestamp.fromMillis(Date.now() - 1000)});
  assert.deepEqual(await answer(ta), invalid);
  await db.collection('customer_links').doc(tokenHash(tb))
    .update({testOnly: false});
  assert.deepEqual(await answer(tb), invalid);
});

test('Owner creates a link to share (shown once) and revokes every link',
  async () => {
    const f = await fixture();
    const smsToken = tokenIn(await f.send('confirmed'));
    const coworker = 'links_cw_' + suffix;
    await db.collection('staff').doc(coworker).set({active: true,
      role: 'coworker', name: 'Co', permissions: {viewBookings: true,
        resendMessages: true}});
    const req = {tripId: f.tripId, bookingId: 'b1', requestId: 'c1'};
    await assert.rejects(createLink(db, coworker, req, Date.now()), /owner/);
    await assert.rejects(revokeLinks(db, coworker, req, Date.now()), /owner/);
    const made = await withBase(BASE, () => createLink(db, owner, req,
      Date.now()));
    assert.match(made.token, /^[A-Za-z0-9_-]{22}$/);
    assert.equal(made.url, `${BASE}/#${made.token}`);
    const again = await createLink(db, owner, req, Date.now());
    assert.deepEqual(again, {alreadyCreated: true});
    assert.equal((await answer(made.token)).status, 200);
    const event = (await f.ref.collection('events').doc('customer_link_c1')
      .get()).data();
    assert.equal(event.action, 'customer_link_created');
    assert.equal(event.actorName, 'Owner Links');
    assert.doesNotMatch(JSON.stringify(event), new RegExp(made.token));
    const local = await withBase(undefined, () => createLink(db, owner,
      {...req, requestId: 'c2'}, Date.now()));
    assert.equal(local.url, null); // no address configured: no URL invented
    const revoked = await revokeLinks(db, owner,
      {...req, requestId: 'v1'}, Date.now());
    assert.equal(revoked.revoked, 3);
    assert.equal((await revokeLinks(db, owner, {...req, requestId: 'v1'},
      Date.now())).alreadyDone, true);
    for (const t of [smsToken, made.token, local.token]) {
      assert.equal((await answer(t)).status, 404);
    }
    // A later message gets a fresh, working link.
    await withBase(BASE, () => call(cancelBooking, {tripId: f.tripId,
      bookingId: 'b1', reason: 'x', expectedPaidMinor: 0}));
    const fresh = tokenIn(await f.send('cancelled'));
    assert.equal((await answer(fresh)).status, 200);
  });

test('No usable address: no link in the SMS (never a broken one); a link ' +
  'failure never undoes the booking', async () => {
  for (const [base, reason] of [[null, 'not_configured'],
    ['not a url', 'invalid_address'],
    ['http://book.example.lk/t', 'https_required']]) {
    const f = await fixture(base);
    assert.equal((await f.ref.get()).get('status'), 'confirmed');
    const m = (await f.msg('confirmed').get()).data();
    assert.equal(m.linkState, 'none');
    assert.equal(m.linkOmittedReason, reason);
    assert.doesNotMatch(m.text, /View your|http|@@/);
    const sent = await f.send('confirmed');
    assert.doesNotMatch(sent.text, /View your|http/);
  }
  // Test mode never accepts a local address.
  const before = process.env.SMS_MODE;
  process.env.SMS_MODE = 'test';
  try {
    const f = await fixture('http://127.0.0.1:5001/demo/us-central1/x');
    const m = (await f.msg('confirmed').get()).data();
    assert.equal(m.linkOmittedReason, 'local_address_not_allowed');
    assert.doesNotMatch(m.text, /127\.0\.0\.1|localhost/);
  } finally {
    if (before === undefined) delete process.env.SMS_MODE;
    else process.env.SMS_MODE = before;
  }
});

test('A link made for a send that was refused or will be retried is ' +
  'withdrawn', async () => {
  const f = await fixture();
  const refused = fake({result: 'failed', code: 'invalid_number'});
  const token = tokenIn(await f.send('confirmed', refused));
  assert.equal((await answer(token)).status, 404);
  const m = (await f.msg('confirmed').get()).data();
  assert.equal(m.linkState, 'withdrawn_not_sent');
  const l = (await db.collection('customer_links').doc(tokenHash(token))
    .get()).data();
  assert.equal(l.revokeReason, 'message_not_sent');
  const g = await fixture();
  const busy = fake({result: 'retry', code: 'rate_limited'});
  const first = tokenIn(await g.send('confirmed', busy));
  assert.equal((await answer(first)).status, 404);
  const later = fake();
  await q.processMessage(db, `${g.tripId}~b1~confirmed`, {...deps(later),
    now: () => Date.now() + 61000});
  const second = tokenIn(later.calls[0]);
  assert.notEqual(second, first);
  assert.equal((await answer(second)).status, 200);
});

test('Main workflow: staff confirm once; the SMS is sent automatically with ' +
  'a working link; the same link shows later payments and receipts',
async () => {
  const f = await fixture(); // the booking: the ONLY staff action
  const id = `${f.tripId}~b1~confirmed`;
  // The background worker (trigger) sends it: no approval, no copying.
  assert.equal(await q.processMessage(db, id, deps(simulatedProvider())),
    'accepted');
  const m = (await f.msg('confirmed').get()).data();
  assert.equal(m.linkState, 'created');
  assert.equal(m.testApprovedAt, null);
  assert.equal(m.provider, 'simulated');
  // Owner opens the simulated message's own link (no new link is made).
  const {url} = await simulatedLink(db, owner, {messageId: id});
  assert.ok(url.startsWith(`${BASE}/#`));
  const token = url.split('#')[1];
  assert.equal(tokenHash(token), m.linkId);
  assert.doesNotMatch(JSON.stringify(m), new RegExp(token));
  assert.equal((await answer(token)).body.paymentState,
    'No payment received yet');
  await call(recordPayment, {tripId: f.tripId, bookingId: 'b1',
    amountMinor: 100000, expectedPaidMinor: 0, method: 'cash',
    reference: ''});
  await call(recordPayment, {tripId: f.tripId, bookingId: 'b1',
    amountMinor: 220000, expectedPaidMinor: 100000, method: 'bank',
    reference: 'X'});
  const after = (await answer(token)).body;
  assert.equal(after.paymentState, 'Fully paid');
  assert.deepEqual(after.payments.map((p) => p.receiptNo),
    [`${after.reference}-P1`, `${after.reference}-P2`]);
  assert.equal((await db.collection('customer_links')
    .where('bookingKey', '==', `${f.tripId}/b1`).get()).size, 1);
  // Owner only; simulated mode only; messages without a link say so.
  const coworker = 'links_cw2_' + suffix;
  await db.collection('staff').doc(coworker).set({active: true,
    role: 'coworker', name: 'Co', permissions: {viewBookings: true,
      resendMessages: true}});
  await assert.rejects(simulatedLink(db, coworker, {messageId: id}),
    /owner/);
  const before = process.env.SMS_MODE;
  process.env.SMS_MODE = 'test';
  try {
    await assert.rejects(simulatedLink(db, owner, {messageId: id}),
      /Only available for simulated/);
  } finally {
    if (before === undefined) delete process.env.SMS_MODE;
    else process.env.SMS_MODE = before;
  }
  const plain = await fixture(null);
  await q.processMessage(db, `${plain.tripId}~b1~confirmed`,
    deps(simulatedProvider()));
  await assert.rejects(simulatedLink(db, owner,
    {messageId: `${plain.tripId}~b1~confirmed`}), /no customer link/);
});

test('Prepared receipt link: the REAL short link is made BEFORE sending ' +
  '(nothing sent), needs the phone digits, and the send reuses it',
async () => {
  const before = process.env.SMS_MODE;
  process.env.SMS_MODE = 'test';
  let f;
  let local;
  try {
    f = await fixture(); // public HTTPS address
    await withBase(BASE, () => call(recordPayment, {tripId: f.tripId,
      bookingId: 'b1', amountMinor: 50000, expectedPaidMinor: 0,
      method: 'cash', reference: ''}));
    local = await fixture('http://127.0.0.1:5000/t');
  } finally {
    if (before === undefined) delete process.env.SMS_MODE;
    else process.env.SMS_MODE = before;
  }
  const config = readSmsConfig({SMS_MODE: 'test', SMS_TEST_DAILY_LIMIT: '20'},
    {userId: 'u', apiKey: 'k', recipients: f.phone});
  let made = 0;
  const tiny = {name: 'tinyurl', async shorten() {
    made++;
    return {ok: true, url: 'https://tinyurl.com/anrtest' + made};
  }};
  const p = fake();
  const d = {config, provider: p, now: Date.now, local: true,
    shortener: () => tiny};
  const payId = `${f.tripId}~b1~payment_received_0`;
  const confId = `${f.tripId}~b1~confirmed`;
  const coworker = 'links_cw_prep_' + suffix;
  await db.collection('staff').doc(coworker).set({active: true,
    role: 'coworker', name: 'Co', permissions: {viewBookings: true,
      resendMessages: true}});
  await assert.rejects(q.prepareLink(db, coworker, {messageId: payId}, d),
    /owner/);
  await assert.rejects(q.prepareLink(db, owner, {messageId: payId},
    {...d, config: readSmsConfig({}, {})}), /Test mode is not switched on/);
  await assert.rejects(q.prepareLink(db, owner, {messageId: payId},
    {...d, shortener: () => null}), /TinyURL\) are not switched on/);
  await assert.rejects(q.prepareLink(db, owner,
    {messageId: `${local.tripId}~b1~confirmed`}, d), /no public \(HTTPS\)/);

  const first = await q.prepareLink(db, owner, {messageId: payId}, d);
  assert.equal(first.shortUrl, 'https://tinyurl.com/anrtest1');
  assert.match(first.text,
    /\nView your receipt:\nhttps:\/\/tinyurl\.com\/anrtest1(?:\n|$)/);
  assert.match(first.text, /Amount Received: Rs\. 500\.00/);
  assert.doesNotMatch(first.text, /@@|book\.example\.lk/);
  assert.equal(first.segments, Math.ceil(first.units / 153));
  const again = await q.prepareLink(db, owner, {messageId: payId}, d);
  assert.equal(again.shortUrl, first.shortUrl);
  assert.equal(again.reused, true);
  assert.equal(made, 1); // one TinyURL only
  assert.equal(p.calls.length, 0); // nothing sent
  const memo = (await db.collection('message_links').doc(payId).get())
    .data();
  const link = (await db.collection('customer_links').doc(memo.linkId)
    .get()).data();
  assert.equal(link.verify, 'phone_last4'); // short link: digits needed
  assert.equal(link.focusPaymentId, 'received_0'); // opens THIS receipt
  assert.equal((await f.msg('payment_received_0').get()).get('status'),
    'queued');

  // A prepared link for a message left unsent is withdrawn.
  await q.prepareLink(db, owner, {messageId: confId}, d);
  const confMemo = (await db.collection('message_links').doc(confId).get())
    .data();
  await q.declineHeld(db, owner, {messageId: confId}, d);
  assert.ok((await db.collection('customer_links').doc(confMemo.linkId)
    .get()).get('revokedAt'));
  assert.equal((await db.collection('message_links').doc(confId).get())
    .exists, false);

  // Approval sends EXACTLY the prepared text: same short link, no new one.
  const sent = await q.approveAndSend(db, owner,
    {messageId: payId, confirmRealSms: true}, d);
  assert.equal(sent.state, 'accepted');
  assert.equal(p.calls.length, 1);
  assert.equal(p.calls[0].text, first.text);
  assert.equal(made, 2); // only the (withdrawn) confirmation made another
  const m = (await f.msg('payment_received_0').get()).data();
  assert.equal(m.shortLinkState, 'reused');
  assert.equal(m.linkId, memo.linkId);
  await assert.rejects(q.prepareLink(db, owner, {messageId: payId}, d),
    /not approved yet/);
});

test('Automatic short link: booking → secure link → short link → SMS; the ' +
  'short link, full link and token are never stored', async () => {
  const f = await fixture(); // public HTTPS address
  const id = `${f.tripId}~b1~confirmed`;
  const sim = {...deps(simulatedProvider()), shortener: (base) =>
    shortenerFor({SHORT_LINKS: 'tinyurl'}, 'simulated', base, 'x')};
  assert.equal(await q.processMessage(db, id, sim), 'accepted');
  const inbox = (await db.collection('simulated_inbox').doc(id).get()).data();
  assert.match(inbox.text, /\nView your booking:\nhttps:\/\/tinyurl\.invalid\/sim\w+(?:\n|$)/);
  assert.doesNotMatch(inbox.text, /book\.example\.lk/);
  const m = (await f.msg('confirmed').get()).data();
  assert.equal(m.shortLinkState, 'shortened');
  assert.equal(m.shortLinkBy, 'simulated');
  assert.ok(m.sentUnits < m.units, 'the short link makes the SMS shorter');
  const stored = JSON.stringify(m);
  assert.doesNotMatch(stored, /tinyurl\.invalid|book\.example\.lk\/t\/#[^@]/);
  // The owner's test page opens the full link; as it was sent SHORT, the
  // page also asks for the last 4 digits of the mobile number.
  const {url} = await simulatedLink(db, owner, {messageId: id});
  assert.ok(url.startsWith(`${BASE}/#`));
  const token = url.split('#')[1];
  assert.deepEqual(await answer(token),
    {status: 401, body: {error: 'verification_required'}});
  assert.equal((await answer(token, last4(f.phone))).status, 200);
});

test('Short links need the last 4 phone digits; 5 wrong tries revoke the ' +
  'link; revoked or expired links stay closed', async () => {
  const f = await fixture();
  const id = `${f.tripId}~b1~confirmed`;
  await q.processMessage(db, id, simShort(simulatedProvider()));
  const token = (await simulatedLink(db, owner, {messageId: id})).url
    .split('#')[1];
  const right = last4(f.phone);
  const wrong = right === '0000' ? '1111' : '0000';
  const noData = await answer(token);
  assert.equal(noData.status, 401);
  assert.equal(noData.body.reference, undefined); // nothing revealed
  for (const bad of ['12', 'abcd', 1234]) {
    assert.equal((await answer(token, bad)).status, 401);
  }
  assert.equal((await answer(token, right)).status, 200);
  // 3 wrong so far ('12', 'abcd', 1234); 2 more reach the limit of 5.
  assert.deepEqual(await answer(token, wrong),
    {status: 401, body: {error: 'verification_failed', attemptsLeft: 1}});
  assert.equal((await answer(token, wrong)).status, 404);
  assert.equal((await answer(token, right)).status, 404); // revoked for good
  const l = (await db.collection('customer_links').doc(tokenHash(token))
    .get()).data();
  assert.equal(l.revokeReason, 'too_many_attempts');
  // Expiry also closes a short link, even with the right digits.
  const g = await fixture();
  const gid = `${g.tripId}~b1~confirmed`;
  await q.processMessage(db, gid, simShort(simulatedProvider()));
  const gt = (await simulatedLink(db, owner, {messageId: gid})).url
    .split('#')[1];
  await db.collection('customer_links').doc(tokenHash(gt))
    .update({expiresAt: Timestamp.fromMillis(Date.now() - 1000)});
  assert.equal((await answer(gt, last4(g.phone))).status, 404);
});

test('A retry reuses the SAME link and short link (shortened once); the ' +
  'link is withdrawn only when the message finally fails', async () => {
  const f = await fixture();
  const id = `${f.tripId}~b1~confirmed`;
  let shortened = 0;
  const counting = (provider) => ({...deps(provider), shortener: (base) => {
    const sh = shortenerFor({SHORT_LINKS: 'tinyurl'}, 'simulated', base, 'x');
    return sh && {name: sh.name, async shorten(u) {
      shortened++;
      return sh.shorten(u);
    }};
  }});
  const p = fake();
  p.send = async (r) => {
    p.calls.push(r);
    return p.calls.length === 1 ? {result: 'retry', code: 'rate_limited'} :
      {result: 'accepted', providerRef: null};
  };
  await q.processMessage(db, id, counting(p));
  const first = (await f.msg('confirmed').get()).data();
  assert.equal(first.status, 'queued');
  assert.equal(first.linkState, 'created'); // kept for the retry
  const memo = (await db.collection('message_links').doc(id).get()).data();
  assert.equal(memo.linkId, first.linkId);
  await q.processMessage(db, id, {...counting(p),
    now: () => Date.now() + 61000});
  assert.equal(shortened, 1);
  assert.equal(p.calls.length, 2);
  assert.equal(p.calls[0].text, p.calls[1].text); // same short link
  const done = (await f.msg('confirmed').get()).data();
  assert.equal(done.status, 'accepted');
  assert.equal(done.linkId, first.linkId);
  assert.equal(done.shortLinkState, 'reused');
  assert.doesNotMatch(JSON.stringify(done), /tinyurl\.invalid/);
  const l = (await db.collection('customer_links').doc(first.linkId).get())
    .data();
  assert.equal(l.revokedAt, null);
  // Every try refused: the link is withdrawn and the short link forgotten.
  const g = await fixture();
  const gid = `${g.tripId}~b1~confirmed`;
  const down = fake({result: 'retry', code: 'provider_unavailable'});
  let t = Date.now();
  for (let i = 0; i < 4; i++) {
    await q.processMessage(db, gid, {...simShort(down), now: () => t});
    t += 10 * 60000;
  }
  const gm = (await g.msg('confirmed').get()).data();
  assert.equal(gm.status, 'failed');
  assert.equal(gm.linkState, 'withdrawn_not_sent');
  const gl = (await db.collection('customer_links')
    .where('bookingKey', '==', `${g.tripId}/b1`).get()).docs;
  assert.equal(gl.length, 1); // one link for all three tries
  assert.ok(gl[0].get('revokedAt'));
  assert.equal((await db.collection('message_links').doc(gid).get()).exists,
    false);
});

test('Outcome unknown (or interrupted): the link the passenger may have ' +
  'received stays valid', async () => {
  const g = await fixture();
  const unsure = fake({result: 'unknown', code: 'timeout'});
  await q.processMessage(db, `${g.tripId}~b1~confirmed`, deps(unsure));
  const token = tokenIn(unsure.calls[0]);
  assert.equal((await g.msg('confirmed').get()).get('status'), 'unknown');
  assert.equal((await answer(token)).status, 200);
  // A crash after claiming: recovered as "interrupted"; link kept.
  const h = await fixture();
  const hid = `${h.tripId}~b1~confirmed`;
  const claim = await q.claimMessage(db, hid, deps(fake()));
  await q.recoverInterrupted(db, {...deps(fake()),
    now: () => Date.now() + q.LEASE_MS + 1});
  assert.equal((await h.msg('confirmed').get()).get('statusReason'),
    'interrupted');
  const hl = (await db.collection('customer_links').doc(claim.linkId).get())
    .data();
  assert.equal(hl.revokedAt, null);
});

test('"Open test customer page" opens the original LOCAL page, never a ' +
  'short link; local links need no digits', async () => {
  const f = await fixture('http://127.0.0.1:5000/t');
  const id = `${f.tripId}~b1~confirmed`;
  await q.processMessage(db, id, simShort(simulatedProvider()));
  const inbox = (await db.collection('simulated_inbox').doc(id).get()).data();
  assert.doesNotMatch(inbox.text, /tinyurl/);
  const {url} = await simulatedLink(db, owner, {messageId: id});
  assert.match(url, /^http:\/\/127\.0\.0\.1:5000\/t\/#[A-Za-z0-9_-]{22}$/);
  assert.equal((await answer(url.split('#')[1])).status, 200);
});

test('Short link failure: the full link is sent (never blocked or broken); ' +
  'local links are never shortened', async () => {
  const f = await fixture();
  const p = fake();
  const failing = {name: 'tinyurl',
    async shorten() { return {ok: false, code: 'unavailable'}; }};
  await q.processMessage(db, `${f.tripId}~b1~confirmed`,
    {...deps(p), shortener: () => failing});
  assert.match(p.calls[0].text, new RegExp(
    `\nView your booking:\n${BASE.replace(/\./g, '\\.')}/#[A-Za-z0-9_-]{22}(?:\n|$)`));
  const m = (await f.msg('confirmed').get()).data();
  assert.equal(m.status, 'accepted');
  assert.equal(m.shortLinkState, 'failed_full_link_sent');
  assert.equal(m.shortLinkProblem, 'unavailable');
  // A local address: the factory refuses, nothing is shortened.
  const local = await fixture('http://127.0.0.1:5000/t');
  const p2 = fake();
  let asked = 0;
  await q.processMessage(db, `${local.tripId}~b1~confirmed`,
    {...deps(p2), shortener: (base) => {
      asked++;
      return shortenerFor({SHORT_LINKS: 'tinyurl'}, 'simulated', base, 'x');
    }});
  assert.ok(asked >= 1); // consulted, and it declined (local address)
  assert.match(p2.calls[0].text, /\nhttp:\/\/127\.0\.0\.1:5000\/t\/#/);
  assert.equal((await local.msg('confirmed').get()).get('shortLinkState'),
    'not_used');
});

test('Too many requests from one client are refused for a minute', () => {
  resetRateLimits();
  const t0 = 1000000;
  for (let i = 0; i < 20; i++) assert.equal(allowRequest('1.2.3.4', t0), true);
  assert.equal(allowRequest('1.2.3.4', t0), false);
  assert.equal(allowRequest('5.6.7.8', t0), true);
  assert.equal(allowRequest('1.2.3.4', t0 + 60000), true);
  resetRateLimits();
});

test.after(async () => { await db.terminate(); });
