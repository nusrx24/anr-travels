// The free-hosting web server (src/server.ts) against the isolated
// emulators: real HTTP requests, real ID tokens from the Auth emulator,
// real handlers and transactions. Text messages are SIMULATED.
const {test, before, after} = require('node:test');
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
const {getAuth} = require('firebase-admin/auth');
const {Timestamp, getFirestore} = require('firebase-admin/firestore');
const index = require('../lib/index.js');
const {appServer, callables} = require('../lib/server.js');
const db = getFirestore();

const ORIGIN = 'https://anr-web.example';
const SWEEP = 'sweep-secret-for-server-tests-0123';
const suffix = Date.now().toString(36);
let server;
let base;
before(async () => {
  // Drain queued outbox items left behind by earlier test suites in this
  // shared emulator process so this suite's single /sweep tests srv1 directly.
  const stale = await db.collection('message_outbox')
    .where('status', '==', 'queued').get();
  if (!stale.empty) {
    const batch = db.batch();
    stale.docs.forEach((d) => batch.delete(d.ref));
    await batch.commit();
  }
  server = appServer({origins: [ORIGIN], sweepToken: SWEEP});
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => server.close());

/** A real ID token from the Auth emulator for a new login. */
async function idToken(name) {
  const email = `${name}_${suffix}@server.test`;
  const user = await getAuth().createUser({email,
    password: 'server-test-password'});
  const r = await fetch(`http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}` +
    '/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword' +
    '?key=demo-api-key', {method: 'POST',
    headers: {'Content-Type': 'application/json'},
    body: JSON.stringify({email, password: 'server-test-password',
      returnSecureToken: true})});
  return {uid: user.uid, token: (await r.json()).idToken};
}
async function call(name, data, {token, origin, raw} = {}) {
  const r = await fetch(`${base}/${name}`, {method: 'POST', headers: {
    'Content-Type': 'application/json',
    ...(token ? {Authorization: 'Bearer ' + token} : {}),
    ...(origin ? {Origin: origin} : {})},
  body: raw ?? JSON.stringify({data})});
  return {status: r.status, headers: r.headers,
    body: await r.json().catch(() => null)};
}

test('Only the app\'s server actions are reachable', async () => {
  const actions = Object.entries(index)
    .filter(([, f]) => f.__endpoint?.callableTrigger).map(([n]) => n);
  assert.equal(callables.size, actions.length);
  assert.ok(callables.has('bookSeats') && callables.has('cancelSeats'));
  for (const hidden of ['sendQueuedMessage', 'sweepMessageQueue',
    'customerPage', 'nope']) {
    assert.equal((await call(hidden, {})).status, 404, hidden);
  }
  const health = await fetch(`${base}/health`);
  assert.equal(health.status, 200);
  assert.equal(await health.text(), 'ok');
  assert.equal((await fetch(`${base}/bookSeats`)).status, 405);
});

test('Sign-in is checked; bad tokens and bad requests are refused',
  async () => {
    const none = await call('smsSettingsStatus', {});
    assert.equal(none.status, 401);
    assert.equal(none.body.error.status, 'UNAUTHENTICATED');
    const forged = await call('smsSettingsStatus', {}, {token: 'abc.def.ghi'});
    assert.equal(forged.status, 401);
    const stranger = await idToken('stranger');
    const refused = await call('smsSettingsStatus', {},
      {token: stranger.token});
    assert.equal(refused.status, 403);
    assert.equal(refused.body.error.status, 'PERMISSION_DENIED');
    for (const raw of ['not json', '{"nodata":1}', 'null']) {
      const bad = await call('smsSettingsStatus', null,
        {token: stranger.token, raw});
      assert.equal(bad.status, 400, raw);
    }
  });

test('A browser may call it only from the web app\'s address', async () => {
  const preflight = (origin) => fetch(`${base}/bookSeats`, {
    method: 'OPTIONS', headers: {Origin: origin,
      'Access-Control-Request-Method': 'POST',
      'Access-Control-Request-Headers': 'authorization,content-type'}});
  const ok = await preflight(ORIGIN);
  assert.equal(ok.status, 204);
  assert.equal(ok.headers.get('access-control-allow-origin'), ORIGIN);
  assert.match(ok.headers.get('access-control-allow-headers'),
    /authorization/);
  const other = await preflight('https://evil.example');
  assert.equal(other.status, 403);
  assert.equal(other.headers.get('access-control-allow-origin'), null);
  const answer = await call('smsSettingsStatus', {}, {origin: ORIGIN});
  assert.equal(answer.headers.get('access-control-allow-origin'), ORIGIN);
});

test('An owner\'s action works like a Firebase callable, and the booking\'s ' +
  'text message goes out afterwards', async () => {
  const owner = await idToken('owner');
  await db.collection('staff').doc(owner.uid).set({active: true,
    role: 'owner', name: 'Server Owner'});
  const status = await call('smsSettingsStatus', {}, {token: owner.token});
  assert.equal(status.status, 200);
  assert.equal(status.body.result.mode, 'simulated');
  assert.equal(status.body.result.sentToday, 0);

  const tripId = 'server_test_' + suffix;
  await db.collection('trips').doc(tripId).set({status: 'open',
    testOnly: true,
    departureAt: Timestamp.fromMillis(Date.now() + 2 * 86400000),
    seatNumbers: [1, 2, 3, 4], seatCount: 4, fareMinor: 160000,
    route: {name: 'Eravur → Colombo', stops: ['Eravur', 'Colombo']}});
  const booked = await call('bookSeats', {tripId, requestId: 'srv1',
    passengerName: 'Server Test', phone: '0775550199', seats: [2, 3]},
  {token: owner.token});
  assert.equal(booked.status, 200);
  const again = await call('bookSeats', {tripId, requestId: 'srv2',
    passengerName: 'Second', phone: '0775550198', seats: [3]},
  {token: owner.token});
  assert.equal(again.status, 409);
  assert.equal(again.body.error.status, 'ALREADY_EXISTS');

  // The timer needs its secret.
  const sweep = (token) => fetch(`${base}/sweep`, {method: 'POST',
    headers: token ? {'X-Sweep-Token': token} : {}});
  assert.equal((await sweep()).status, 403);
  assert.equal((await sweep('wrong-secret-of-the-same-size-0123')).status,
    403);
  assert.equal((await sweep(SWEEP)).status, 200);
  const messages = await db.collection('message_outbox')
    .where('tripId', '==', tripId).get();
  assert.equal(messages.size, 1);
  assert.equal(messages.docs[0].get('kind'), 'booking_confirmed');
  assert.equal(messages.docs[0].get('status'), 'accepted'); // simulated
});
