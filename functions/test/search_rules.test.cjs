// Client security rules for cross-trip booking search.
// Requires a LOCAL Firestore emulator (`npm run test:emulator`).
const test = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const {initializeTestEnvironment, assertSucceeds, assertFails} =
  require('@firebase/rules-unit-testing');
const {doc, getDoc, getDocs, setDoc, updateDoc, collectionGroup, query,
  where, orderBy, limit} = require('firebase/firestore');
const host = process.env.FIRESTORE_EMULATOR_HOST || '';
if (!/^(127\.0\.0\.1|localhost):\d+$/.test(host) ||
    process.env.GCLOUD_PROJECT !== 'demo-anr-travels') {
  throw new Error('Use a local demo-anr-travels Firestore emulator only.');
}
let env;
const stamp = Date.now().toString(36);
const owner = 'srules_owner_' + stamp;
const inactive = 'srules_inactive_' + stamp;
const coworker = 'srules_coworker_' + stamp;
const bookingPath = 'trips/srules_' + stamp + '/bookings/b1';
const searchQuery = (db) => query(collectionGroup(db, 'bookings'),
  where('status', '==', 'confirmed'),
  where('searchTokens', 'array-contains', 'n:srules'),
  orderBy('departureAt', 'desc'), limit(25));

test.before(async () => {
  const [hostname, port] = host.split(':');
  env = await initializeTestEnvironment({
    projectId: 'demo-anr-travels',
    firestore: {host: hostname, port: Number(port),
      rules: fs.readFileSync(path.join(__dirname, '../../firestore.rules'),
        'utf8')},
  });
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'staff/' + owner), {active: true, role: 'owner'});
    await setDoc(doc(db, 'staff/' + inactive), {active: false, role: 'owner'});
    await setDoc(doc(db, 'staff/' + coworker),
      {active: true, role: 'coworker'});
    await setDoc(doc(db, bookingPath), {status: 'confirmed',
      searchTokens: ['n:srules'], departureAt: new Date(), paidMinor: 0});
    await setDoc(doc(db, 'app_meta/booking_search'), {version: 1});
  });
});

test('An active owner can search bookings across trips', async () => {
  await assertSucceeds(getDocs(searchQuery(
    env.authenticatedContext(owner).firestore())));
  await assertSucceeds(getDoc(doc(env.authenticatedContext(owner).firestore(),
    'app_meta/booking_search')));
});

test('Coworkers without viewBookings, inactive owners and signed-out users ' +
  'cannot search bookings', async () => {
  for (const ctx of [env.authenticatedContext(coworker),
    env.authenticatedContext(inactive), env.unauthenticatedContext()]) {
    await assertFails(getDocs(searchQuery(ctx.firestore())));
    await assertFails(getDoc(doc(ctx.firestore(), 'app_meta/booking_search')));
  }
});

test('No client can write search fields, money or the search marker',
  async () => {
    const db = env.authenticatedContext(owner).firestore();
    await assertFails(updateDoc(doc(db, bookingPath),
      {searchTokens: ['n:forged']}));
    await assertFails(updateDoc(doc(db, bookingPath), {paidMinor: 1}));
    await assertFails(setDoc(doc(db, 'app_meta/booking_search'),
      {version: 99}));
  });

test.after(async () => {
  if (env) await env.cleanup();
});
