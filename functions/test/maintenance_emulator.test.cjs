// Bus maintenance against isolated emulators (`npm run test:emulator`).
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
const owner = 'mnt_owner_' + s;
const H = 3600000;
const at = (hours) => Date.now() + hours * H;
let seq = 0;

async function outcome(promise) {
  try {
    await promise;
    return 'ok';
  } catch (e) {
    return e.code || String(e);
  }
}
async function staff(name, granted, extra = {}) {
  const uid = `mnt_${name}_${s}`;
  await db.collection('staff').doc(uid).set({role: 'coworker', active: true,
    name, permissions: Object.fromEntries(PERMS.map((p) =>
      [p, granted.includes(p)])), ...extra});
  return uid;
}
async function bus() {
  const busId = 'MNTBUS' + s.toUpperCase() + (++seq);
  await db.collection('buses').doc(busId).set({registration: busId,
    name: 'Bus', isAc: true, seatCount: 4});
  await db.collection('bus_layout_drafts').doc(busId).set({status: 'draft',
    columns: 6, cells: [1, 2, 0, 3, 4, 0], seatCount: 4, revision: 1});
  return busId;
}
async function draft(busId, depH, arrH) {
  const id = 'mnt_draft_' + s + '_' + (++seq);
  await db.collection('trip_drafts').doc(id).set({busId,
    routeId: 'mnt_route', status: 'draft', fareMinor: 100000,
    departureAt: Timestamp.fromMillis(at(depH)),
    arrivalAt: Timestamp.fromMillis(at(arrH))});
  return id;
}
const open = (id) => call(fns.openTrip, {tripId: id, layoutRevision: 1,
  confirmedLayout: true, confirmedAvailability: true}, owner);
async function openTrip(busId, depH, arrH) {
  const id = await draft(busId, depH, arrH);
  await open(id);
  return id;
}
const block = (busId, startH, endH, extra = {}) => call(fns.setBusMaintenance,
  {requestId: 'blk' + s + (++seq), busId, startAtMs: Math.round(at(startH)),
    endAtMs: endH === null ? null : Math.round(at(endH)),
    reason: 'Brake repair', ...extra}, extra.uid ?? owner);
const trip = async (id) => (await db.collection('trips').doc(id).get())
  .data();

test.before(async () => {
  await db.collection('staff').doc(owner)
    .set({role: 'owner', active: true, name: 'Nusair'});
  await db.collection('routes').doc('mnt_route').set({name: 'Eravur → Kandy',
    stops: ['Eravur', 'Kandy'], active: true});
});

test('Trips cannot be opened during maintenance; other checks unchanged',
  async () => {
    const b = await bus();
    const r = await block(b, 48, 72);
    assert.ok(r.blockId);
    let message = '';
    try {
      await open(await draft(b, 50, 55));
    } catch (e) {
      message = e.message;
    }
    assert.match(message, /marked unavailable \(maintenance\)/);
    assert.match(message, /Brake repair/);
    await openTrip(b, 80, 85); // after the period: allowed
    // Existing overlap / 30-minute turnaround rules still apply.
    assert.equal(await outcome(open(await draft(b, 85.25, 90))),
      'failed-precondition');
  });

test('Affected trips need acknowledgement; bookings pause, nothing else ' +
  'changes; resolving resumes bookings', async () => {
  const b = await bus();
  const t = await openTrip(b, 100, 106);
  await call(fns.bookSeats, {tripId: t, requestId: 'k1', passengerName: 'K',
    phone: '0771234567', seats: [1]}, owner);
  await call(fns.bookSeats, {tripId: t, requestId: 'k2', passengerName: 'L',
    phone: '0771234568', seats: [2]}, owner);
  await call(fns.recordPayment, {tripId: t, bookingId: 'k2',
    amountMinor: 100000, expectedPaidMinor: 0, method: 'cash',
    reference: ''}, owner);

  const requestId = 'ack' + s;
  const args = {requestId, busId: b, startAtMs: Math.round(at(90)),
    endAtMs: Math.round(at(110)), reason: 'Engine'};
  let r = await call(fns.setBusMaintenance, args, owner);
  assert.equal(r.needsAcknowledgement, true);
  assert.deepEqual(r.affected.map((a) => [a.tripId, a.confirmedBookings]),
    [[t, 2]]);
  assert.equal((await db.collection('bus_maintenance').doc(requestId).get())
    .exists, false);
  assert.equal((await trip(t)).maintenanceBlockIds, undefined);
  r = await call(fns.setBusMaintenance, {...args, acknowledgedTripIds: []},
    owner);
  assert.equal(r.needsAcknowledgement, true);
  r = await call(fns.setBusMaintenance, {...args, acknowledgedTripIds: [t]},
    owner);
  assert.equal(r.blockId, requestId);
  assert.deepEqual((await trip(t)).maintenanceBlockIds, [requestId]);
  assert.equal((await trip(t)).status, 'open');

  // New bookings are paused; existing ones, cancellation and refunds work.
  let message = '';
  try {
    await call(fns.bookSeats, {tripId: t, requestId: 'k3',
      passengerName: 'M', phone: '0771234569', seats: [3]}, owner);
  } catch (e) {
    message = e.message;
  }
  assert.match(message, /New bookings are paused/);
  const seats = await db.collection('trips').doc(t)
    .collection('seat_reservations').get();
  assert.equal(seats.size, 2);
  await call(fns.cancelBooking, {tripId: t, bookingId: 'k2', reason: 'Bus',
    expectedPaidMinor: 100000}, owner);
  await call(fns.recordRefund, {tripId: t, bookingId: 'k2', requestId: 'q',
    amountMinor: 100000, expectedRefundedMinor: 0, kind: 'full_balance',
    method: 'cash', reference: '', confirmedReturned: true}, owner);
  const k1 = (await db.collection('trips').doc(t).collection('bookings')
    .doc('k1').get()).data();
  assert.equal(k1.status, 'confirmed');

  await call(fns.resolveBusMaintenance, {requestId: 'res' + s,
    blockId: requestId, note: 'Fixed early'}, owner);
  assert.deepEqual((await trip(t)).maintenanceBlockIds, []);
  await call(fns.bookSeats, {tripId: t, requestId: 'k4', passengerName: 'N',
    phone: '0771234560', seats: [3]}, owner);
  const blockDoc = (await db.collection('bus_maintenance').doc(requestId)
    .get()).data();
  assert.equal(blockDoc.status, 'resolved');
  assert.equal(blockDoc.resolvedByName, 'Nusair');
  assert.deepEqual(blockDoc.changes.map((c) => c.action),
    ['created', 'resolved']);
});

test('Resolving never reopens a cancelled trip', async () => {
  const b = await bus();
  const t = await openTrip(b, 150, 152);
  const r = await call(fns.setBusMaintenance, {requestId: 'cx' + s,
    busId: b, startAtMs: Math.round(at(140)), endAtMs: Math.round(at(160)),
    reason: 'Accident', acknowledgedTripIds: [t]}, owner);
  assert.equal(r.blockId, 'cx' + s);
  await db.collection('trips').doc(t).update({status: 'cancelled'});
  await call(fns.resolveBusMaintenance, {requestId: 'cxr' + s,
    blockId: 'cx' + s, note: ''}, owner);
  assert.equal((await trip(t)).status, 'cancelled');
});

test('Changing the end: extending needs acknowledgement, shortening ' +
  'releases holds', async () => {
  const b = await bus();
  const t1 = await openTrip(b, 230, 232);
  const t2 = await openTrip(b, 240, 242);
  const r = await block(b, 220, 225);
  assert.deepEqual(r.affectedTripIds, []);
  const change = (id, endH, ack) => call(fns.changeBusMaintenanceEnd,
    {requestId: id, blockId: r.blockId,
      endAtMs: endH === null ? null : Math.round(at(endH)),
      acknowledgedTripIds: ack}, owner);
  let c = await change('e1' + s, 235);
  assert.deepEqual(c.affected.map((a) => a.tripId), [t1]);
  c = await change('e2' + s, 235, [t1]);
  assert.deepEqual((await trip(t1)).maintenanceBlockIds, [r.blockId]);
  c = await change('e3' + s, 226); // shorter: no acknowledgement needed
  assert.equal(c.needsAcknowledgement, undefined);
  assert.deepEqual((await trip(t1)).maintenanceBlockIds, []);
  c = await change('e4' + s, null); // until returned to service
  assert.deepEqual(c.affected.map((a) => a.tripId), [t1, t2]);
  await change('e5' + s, null, [t1, t2]);
  assert.deepEqual((await trip(t2)).maintenanceBlockIds, [r.blockId]);
  const blockDoc = (await db.collection('bus_maintenance').doc(r.blockId)
    .get()).data();
  assert.equal(blockDoc.endAt, null);
  assert.equal(blockDoc.changes.length, 4); // created + 3 changes
});

test('Maintenance and trip opening at the same time never conflict silently',
  async () => {
    for (let i = 0; i < 4; i++) {
      const b = await bus();
      const d = await draft(b, 300, 305);
      const requestId = `race${s}${i}`;
      await Promise.allSettled([
        call(fns.setBusMaintenance, {requestId, busId: b,
          startAtMs: Math.round(at(295)), endAtMs: Math.round(at(310)),
          reason: 'Race'}, owner),
        open(d),
      ]);
      const t = await trip(d);
      const blockDoc = await db.collection('bus_maintenance').doc(requestId)
        .get();
      // Either outcome is fine, but never an open trip during an active
      // block without its hold.
      assert.ok(t || blockDoc.exists, 'something happened');
      if (t && blockDoc.exists) {
        assert.ok((t.maintenanceBlockIds || []).includes(requestId));
      }
    }
  });

test('Retries are idempotent and history names the actor', async () => {
  const b = await bus();
  const args = {requestId: 'idem' + s, busId: b, reason: 'Tyres',
    startAtMs: Math.round(at(400)), endAtMs: Math.round(at(402))};
  const first = await call(fns.setBusMaintenance, args, owner);
  const again = await call(fns.setBusMaintenance, args, owner);
  assert.equal(first.alreadyRecorded, false);
  assert.equal(again.alreadyRecorded, true);
  assert.equal(await outcome(call(fns.setBusMaintenance,
    {...args, reason: 'Other'}, owner)), 'already-exists');
  const log = (await db.collection('activity_logs').doc('maint_idem' + s)
    .get()).data();
  assert.deepEqual([log.category, log.action, log.actorName, log.actorUid],
    ['maintenance', 'maintenance_created', 'Nusair', owner]);
  assert.ok(log.at instanceof Timestamp);
});

test('Maintenance needs "Manage buses, routes and trips"', async () => {
  const b = await bus();
  const viewer = await staff('viewer', ['viewBookings']);
  const fleet = await staff('fleet', ['manageFleet']);
  assert.equal(await outcome(block(b, 500, 502, {uid: viewer})),
    'permission-denied');
  const r = await block(b, 500, 502, {uid: fleet});
  assert.ok(r.blockId);
  await db.collection('staff').doc(fleet)
    .update({'permissions.manageFleet': false});
  assert.equal(await outcome(call(fns.resolveBusMaintenance,
    {requestId: 'pr' + s, blockId: r.blockId, note: ''}, fleet)),
  'permission-denied');
  await db.collection('staff').doc(fleet).update({
    'permissions.manageFleet': true, 'active': false});
  assert.equal(await outcome(block(b, 510, 512, {uid: fleet})),
    'permission-denied');
});

test('Periods are validated', async () => {
  const b = await bus();
  for (const [startH, endH, reason] of [[10, 5, 'x'], [10, 12, ''],
    [-24 * 40, 12, 'x'], [-10, -5, 'x']]) {
    assert.equal(await outcome(block(b, startH, endH, {reason})),
      'invalid-argument', `${startH} ${endH} ${reason}`);
  }
});

test.after(async () => {
  await db.terminate();
});
