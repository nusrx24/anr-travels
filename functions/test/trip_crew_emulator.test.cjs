// Isolated Firestore emulator tests for trip crew snapshot and updateTripCrew.
// Run via `npm run test:emulator`.
const test = require('node:test');
const assert = require('node:assert/strict');
const host = process.env.FIRESTORE_EMULATOR_HOST || '';
if (!/^(127\.0\.0\.1|localhost):\d+$/.test(host) ||
    process.env.GCLOUD_PROJECT !== 'demo-anr-travels') {
  throw new Error('Use the isolated demo-anr-travels test project only.');
}
process.env.FUNCTIONS_EMULATOR = 'true';
process.env.FIREBASE_AUTH_EMULATOR_HOST ||= '127.0.0.1:9399';
const {Timestamp, getFirestore} = require('firebase-admin/firestore');
const {openTrip, updateTripCrew} = require('../lib/index.js');

const db = getFirestore();
const suffix = Date.now().toString(36);
const owner = 'crew_owner_' + suffix;
const cashier = 'crew_cashier_' + suffix;
const busId = 'CREWB' + suffix.toUpperCase().replace(/[^A-Z0-9]/g, '');
const routeId = 'crew_route_' + suffix;
let seq = 0;

const call = (fn, data, uid = owner) => fn.run({data, auth: {uid}});
const inHours = (h) => Timestamp.fromMillis(Date.now() + h * 3600000);

async function setupSeed() {
  await db.collection('staff').doc(owner).set({
    active: true, role: 'owner', name: 'Ansar',
  });
  await db.collection('staff').doc(cashier).set({
    active: true, role: 'coworker', name: 'Cashier',
    permissions: {viewBookings: true, createBookings: true},
  });
  await db.collection('buses').doc(busId).set({
    registration: 'NJ-5252',
    name: 'ANR Star',
    isAc: true,
    seatCount: 2,
    driverName: 'Kamal',
    driverPhone: '+94711112222',
    conductorName: 'Jiffry',
    conductorPhone: '+94778775252',
  });
  await db.collection('bus_layout_drafts').doc(busId).set({
    status: 'draft', columns: 6, cells: [1, 2, 0, 0, 0, 0],
    seatCount: 2, revision: 1,
  });
  await db.collection('routes').doc(routeId).set({
    name: 'Eravur → Colombo', stops: ['Eravur', 'Colombo'], active: true,
  });
}

async function createDraft(departureH, arrivalH) {
  const id = 'crew_trip_' + suffix + '_' + (++seq);
  await db.collection('trip_drafts').doc(id).set({
    busId, routeId, status: 'draft',
    departureAt: inHours(departureH), arrivalAt: inHours(arrivalH),
    fareMinor: 150000,
  });
  return id;
}

test('openTrip snapshots bus crew defaults and supports per-trip overrides',
  async () => {
    await setupSeed();
    const id1 = await createDraft(10, 16);
    await call(openTrip, {
      tripId: id1, layoutRevision: 1,
      confirmedLayout: true, confirmedAvailability: true,
    });
    const t1 = (await db.collection('trips').doc(id1).get()).data();
    assert.equal(t1.bus.driverName, 'Kamal');
    assert.equal(t1.bus.driverPhone, '+94711112222');
    assert.equal(t1.bus.conductorName, 'Jiffry');
    assert.equal(t1.bus.conductorPhone, '+94778775252');

    const id2 = await createDraft(24, 30);
    await call(openTrip, {
      tripId: id2, layoutRevision: 1,
      confirmedLayout: true, confirmedAvailability: true,
      crew: {
        driverName: 'Relief Driver',
        driverPhone: '0719998877',
        conductorName: 'Relief Cond',
        conductorPhone: '0772223344',
      },
    });
    const t2 = (await db.collection('trips').doc(id2).get()).data();
    assert.equal(t2.bus.driverName, 'Relief Driver');
    assert.equal(t2.bus.conductorPhone, '0772223344');

    // Permanent bus profile remains untouched.
    const bus = (await db.collection('buses').doc(busId).get()).data();
    assert.equal(bus.driverName, 'Kamal');
    assert.equal(bus.conductorPhone, '+94778775252');
  });

test('updateTripCrew enforces manageFleet, idempotency, clears empty fields, ' +
  'and logs audit history', async () => {
  const id = await createDraft(40, 46);
  await call(openTrip, {
    tripId: id, layoutRevision: 1,
    confirmedLayout: true, confirmedAvailability: true,
  });

  // Coworker without manageFleet is rejected.
  await assert.rejects(
    call(updateTripCrew, {
      tripId: id, requestId: 'crew_unauth_' + suffix,
      driverName: 'X', driverPhone: '', conductorName: '', conductorPhone: '',
    }, cashier),
    (err) => err.code === 'permission-denied',
  );

  const reqId = 'crew_ok_' + suffix;
  const first = await call(updateTripCrew, {
    tripId: id, requestId: reqId,
    driverName: 'Nizam',
    driverPhone: '077 555 6677',
    conductorName: '',
    conductorPhone: '0761112233',
  });
  assert.equal(first.alreadyUpdated, false);

  // Idempotent retry returns alreadyUpdated without changing data or failing.
  const retry = await call(updateTripCrew, {
    tripId: id, requestId: reqId,
    driverName: 'Nizam',
    driverPhone: '077 555 6677',
    conductorName: '',
    conductorPhone: '0761112233',
  });
  assert.equal(retry.alreadyUpdated, true);

  // Mismatched details on same requestId fail.
  await assert.rejects(
    call(updateTripCrew, {
      tripId: id, requestId: reqId,
      driverName: 'Someone Else', driverPhone: '',
      conductorName: '', conductorPhone: '',
    }),
    (err) => err.code === 'already-exists',
  );

  const updated = (await db.collection('trips').doc(id).get()).data();
  assert.equal(updated.bus.driverName, 'Nizam');
  assert.equal(updated.bus.driverPhone, '0775556677');
  assert.equal(updated.bus.conductorName, undefined);
  assert.equal(updated.bus.conductorPhone, '0761112233');

  const logSnap = await db.collection('activity_logs').doc('crew_' + reqId)
    .get();
  assert.equal(logSnap.exists, true);
  assert.equal(logSnap.get('action'), 'trip_crew_updated');
  assert.equal(logSnap.get('before.conductorName'), 'Jiffry');
  assert.equal(logSnap.get('after.driverPhone'), '0775556677');
});

