// Permissions and staff management against isolated Firestore + Auth
// emulators (`npm run test:emulator`). Callable handlers run via .run() with
// real transactions; Auth calls go to the isolated Auth emulator.
const test = require('node:test');
const assert = require('node:assert/strict');
const host = process.env.FIRESTORE_EMULATOR_HOST || '';
if (!/^(127\.0\.0\.1|localhost):\d+$/.test(host) ||
    process.env.GCLOUD_PROJECT !== 'demo-anr-travels' ||
    !/:9399$/.test(process.env.FIREBASE_AUTH_EMULATOR_HOST || '')) {
  throw new Error('Run via npm run test:emulator (isolated Auth on 9399).');
}
process.env.FUNCTIONS_EMULATOR = 'true';
const {Timestamp, getFirestore} = require('firebase-admin/firestore');
const {getAuth} = require('firebase-admin/auth');
const fns = require('../lib/index.js');
const db = getFirestore();
const suffix = Date.now().toString(36);
const owner = 'perm_owner_' + suffix;
const call = (fn, data, uid) => fn.run({data, auth: {uid}});
let seq = 0;

const PERMS = ['viewBookings', 'createBookings', 'cancelBookings',
  'recordPayments', 'recordRefunds', 'manageFleet', 'viewReports'];
const NEEDS = {createBookings: ['viewBookings'],
  cancelBookings: ['viewBookings'], recordPayments: ['viewBookings'],
  recordRefunds: ['viewBookings'], viewReports: ['viewBookings']};

async function outcome(promise) {
  try {
    await promise;
    return 'ok';
  } catch (e) {
    return e.code || String(e);
  }
}

/** A coworker profile with exactly `granted` (written directly). */
async function coworker(granted, extra = {}) {
  const uid = 'perm_cw_' + suffix + '_' + (++seq);
  await db.collection('staff').doc(uid).set({
    role: 'coworker', active: true, name: 'Coworker ' + seq,
    permissions: Object.fromEntries(PERMS.map((p) =>
      [p, granted.includes(p)])), revision: 1, ...extra,
  });
  return uid;
}
const only = (p) => [p, ...(NEEDS[p] || [])];
const allExcept = (p) => PERMS.filter((x) => x !== p);

async function tripWithBooking({paid = 0, cancelled = false} = {}) {
  const tripId = 'perm_trip_' + suffix + '_' + (++seq);
  await db.collection('staff').doc(owner)
    .set({active: true, role: 'owner', name: 'Owner'});
  await db.collection('trips').doc(tripId).set({status: 'open',
    testOnly: true, seatNumbers: [1, 2, 3, 4], seatCount: 4,
    fareMinor: 100000,
    departureAt: Timestamp.fromMillis(Date.now() + 86400000)});
  await call(fns.bookSeats, {tripId, requestId: 'b', passengerName: 'P',
    phone: '0771234567', seats: [1]}, owner);
  if (paid) {
    await call(fns.recordPayment, {tripId, bookingId: 'b', amountMinor: paid,
      expectedPaidMinor: 0, method: 'cash', reference: ''}, owner);
  }
  if (cancelled) {
    await call(fns.cancelBooking, {tripId, bookingId: 'b', reason: 'x',
      expectedPaidMinor: paid}, owner);
  }
  return tripId;
}

async function tripDraft() {
  const busId = 'PERMBUS' + suffix.toUpperCase() + (++seq);
  await db.collection('staff').doc(owner)
    .set({active: true, role: 'owner', name: 'Owner'});
  await db.collection('buses').doc(busId).set({registration: busId,
    name: 'Bus', isAc: true, seatCount: 2});
  await db.collection('bus_layout_drafts').doc(busId).set({status: 'draft',
    columns: 6, cells: [1, 2, 0, 0, 0, 0], seatCount: 2, revision: 1});
  await db.collection('routes').doc('perm_route').set({name: 'R',
    stops: ['A', 'B'], active: true});
  const id = 'perm_draft_' + suffix + '_' + (++seq);
  await db.collection('trip_drafts').doc(id).set({busId, routeId: 'perm_route',
    status: 'draft', fareMinor: 100000,
    departureAt: Timestamp.fromMillis(Date.now() + 864e5 * (seq + 2)),
    arrivalAt: Timestamp.fromMillis(Date.now() + 864e5 * (seq + 2) + 36e5)});
  return id;
}

// Each protected operation, with a fresh state it can succeed on.
const OPERATIONS = {
  manageFleet: async () => {
    const tripId = await tripDraft();
    return [fns.openTrip, {tripId, layoutRevision: 1, confirmedLayout: true,
      confirmedAvailability: true}];
  },
  createBookings: async () => {
    const tripId = await tripWithBooking();
    return [fns.bookSeats, {tripId, requestId: 'new', passengerName: 'N',
      phone: '0771234568', seats: [2]}];
  },
  cancelBookings: async () => {
    const tripId = await tripWithBooking();
    return [fns.cancelBooking, {tripId, bookingId: 'b', reason: 'x',
      expectedPaidMinor: 0}];
  },
  recordPayments: async () => {
    const tripId = await tripWithBooking();
    return [fns.recordPayment, {tripId, bookingId: 'b', amountMinor: 100,
      expectedPaidMinor: 0, method: 'cash', reference: ''}];
  },
  recordRefunds: async () => {
    const tripId = await tripWithBooking({paid: 100000, cancelled: true});
    return [fns.recordRefund, {tripId, bookingId: 'b', requestId: 'r',
      amountMinor: 1000, expectedRefundedMinor: 0, kind: 'part',
      method: 'cash', reference: '', confirmedReturned: true}];
  },
};

for (const [permission, prepare] of Object.entries(OPERATIONS)) {
  test(`"${permission}" alone allows its operation; every other ` +
    'permission together does not', async () => {
    const allowed = await coworker(only(permission));
    const denied = await coworker(allExcept(permission));
    let [fn, data] = await prepare();
    assert.equal(await outcome(call(fn, data, denied)), 'permission-denied');
    [fn, data] = await prepare();
    assert.equal(await outcome(call(fn, data, allowed)), 'ok');
  });
}

test('Owners can do every operation; coworkers with no permissions none',
  async () => {
    const none = await coworker([]);
    for (const prepare of Object.values(OPERATIONS)) {
      let [fn, data] = await prepare();
      assert.equal(await outcome(call(fn, data, none)), 'permission-denied');
      [fn, data] = await prepare();
      assert.equal(await outcome(call(fn, data, owner)), 'ok');
    }
  });

test('A permission without its dependency (hand-edited profile) is refused',
  async () => {
    const uid = await coworker(['createBookings']);
    const [fn, data] = await OPERATIONS.createBookings();
    assert.equal(await outcome(call(fn, data, uid)), 'permission-denied');
  });

test('Cancelling creates refund liability; it does not allow recording ' +
  'the refund', async () => {
    const cashier = await coworker(['viewBookings', 'cancelBookings']);
    const tripId = await tripWithBooking({paid: 100000});
    await call(fns.cancelBooking, {tripId, bookingId: 'b', reason: 'x',
      expectedPaidMinor: 100000}, cashier);
    const ref = db.collection('trips').doc(tripId).collection('bookings')
      .doc('b');
    assert.equal((await ref.get()).get('refundStatus'), 'pending');
    const refund = {tripId, bookingId: 'b', requestId: 'r1',
      amountMinor: 100000, expectedRefundedMinor: 0, kind: 'full_balance',
      method: 'cash', reference: '', confirmedReturned: true};
    assert.equal(await outcome(call(fns.recordRefund, refund, cashier)),
      'permission-denied');
    assert.equal((await ref.collection('refunds').get()).size, 0);
    await call(fns.recordRefund, refund, owner);
    assert.equal((await ref.get()).get('refundStatus'), 'refunded');
  });

test('Refund permission removed while the dialog is open: nothing recorded',
  async () => {
    const uid = await coworker(['viewBookings', 'recordRefunds']);
    const tripId = await tripWithBooking({paid: 100000, cancelled: true});
    // Owner removes the permission (through the real staff function).
    await call(fns.updateStaffAccess, {requestId: 'revoke_' + uid, uid,
      role: 'coworker', active: true, expectedRevision: 1,
      permissions: {viewBookings: true}}, owner);
    assert.equal(await outcome(call(fns.recordRefund, {tripId,
      bookingId: 'b', requestId: 'r', amountMinor: 1000,
      expectedRefundedMinor: 0, kind: 'part', method: 'cash', reference: '',
      confirmedReturned: true}, uid)), 'permission-denied');
    const ref = db.collection('trips').doc(tripId).collection('bookings')
      .doc('b');
    assert.equal((await ref.get()).get('refundedMinor'), 0);
  });

test('A disabled coworker cannot retry, even a request that succeeded',
  async () => {
    const uid = await coworker(['viewBookings', 'recordPayments']);
    const tripId = await tripWithBooking();
    const payment = {tripId, bookingId: 'b', amountMinor: 500,
      expectedPaidMinor: 0, method: 'cash', reference: ''};
    await call(fns.recordPayment, payment, uid);
    await db.collection('staff').doc(uid).update({active: false});
    assert.equal(await outcome(call(fns.recordPayment, payment, uid)),
      'permission-denied');
    assert.equal(await outcome(call(fns.bookSeats, {tripId, requestId: 'z',
      passengerName: 'Z', phone: '0771234569', seats: [3]}, uid)),
    'permission-denied');
  });

test('"Update search" stays owner-only', async () => {
  const uid = await coworker(PERMS);
  assert.equal(await outcome(call(fns.backfillBookingSearch, {}, uid)),
    'permission-denied');
});

// ---- Staff management ----

const newStaff = (requestId, email, name = 'Ravi Kumar', uid = owner) =>
  call(fns.createStaffAccount, {requestId, email, name}, uid);
const staffDoc = async (uid) =>
  (await db.collection('staff').doc(uid).get()).data();

test('The owner creates a coworker with no password and no permissions',
  async () => {
    await db.collection('staff').doc(owner)
      .set({active: true, role: 'owner', name: 'Owner'});
    const email = `ravi-${suffix}@example.com`;
    const r = await newStaff('req1' + suffix, ' Ravi-' + suffix +
      '@Example.com ');
    assert.equal(r.uid, 'staff_req1' + suffix);
    assert.equal(r.alreadyCreated, false);
    assert.equal(typeof r.setupCode, "string");
    assert.ok(r.setupCode.length > 10);
    assert.equal(r.setupLink, undefined);
    const user = await getAuth().getUser(r.uid);
    assert.equal(user.email, email);
    assert.equal(user.passwordHash, undefined);
    const s = await staffDoc(r.uid);
    assert.equal(s.role, 'coworker');
    assert.equal(s.active, true);
    assert.ok(PERMS.every((p) => s.permissions[p] === false));
    const log = (await db.collection('activity_logs')
      .doc('staff_created_' + r.uid).get()).data();
    assert.equal(log.action, 'staff_created');
    assert.equal(log.actorUid, owner);
    assert.equal(log.category, 'staff');
    assert.ok(log.at instanceof Timestamp);
  });

test('Retried account creation never makes a second account', async () => {
  const email = `dup-${suffix}@example.com`;
  const results = await Promise.allSettled([
    newStaff('dup' + suffix, email), newStaff('dup' + suffix, email)]);
  const ok = results.filter((r) => r.status === 'fulfilled')
    .map((r) => r.value);
  assert.ok(ok.length >= 1);
  const again = await newStaff('dup' + suffix, email);
  assert.equal(again.uid, 'staff_dup' + suffix);
  assert.equal(again.alreadyCreated, true);
  const list = await getAuth().getUsers([{email}]);
  assert.equal(list.users.length, 1);
  assert.equal(await outcome(newStaff('dup' + suffix, email, 'Other Name')),
    'already-exists');
  assert.equal(await outcome(newStaff('other' + suffix, email)),
    'already-exists');
  assert.equal((await db.collection('staff').doc('staff_other' + suffix)
    .get()).exists, false);
});

test('Coworkers cannot create staff or change access, even their own',
  async () => {
    const uid = await coworker(PERMS);
    assert.equal(await outcome(newStaff('cw' + suffix,
      `cw-${suffix}@example.com`, 'X', uid)), 'permission-denied');
    assert.equal(await outcome(call(fns.updateStaffAccess, {
      requestId: 'self' + suffix, uid, role: 'owner', active: true,
      expectedRevision: 1, permissions: {}}, uid)), 'permission-denied');
    assert.equal((await staffDoc(uid)).role, 'coworker');
  });

test('Access changes are validated, versioned, retry-safe and audited',
  async () => {
    const r = await newStaff('acc' + suffix, `acc-${suffix}@example.com`);
    const change = (requestId, permissions, expectedRevision = 1,
      extra = {}) => call(fns.updateStaffAccess, {requestId, uid: r.uid,
      role: 'coworker', active: true, permissions, expectedRevision,
      ...extra}, owner);
    assert.equal(await outcome(change('bad1' + suffix,
      {recordRefunds: true})), 'invalid-argument');
    assert.equal(await outcome(change('bad2' + suffix, {manageStaff: true})),
      'invalid-argument');
    const ok = await change('good' + suffix,
      {viewBookings: true, createBookings: true});
    assert.equal(ok.revision, 2);
    // A retry of the same request returns the earlier result.
    assert.equal((await change('good' + suffix,
      {viewBookings: true, createBookings: true})).alreadyApplied, true);
    // An edit from an out-of-date screen (revision 1) is refused.
    assert.equal(await outcome(change('stale' + suffix,
      {viewBookings: true})), 'failed-precondition');
    const s = await staffDoc(r.uid);
    assert.equal(s.permissions.createBookings, true);
    assert.equal(s.permissions.cancelBookings, false);
    assert.equal(s.revision, 2);
    const log = (await db.collection('activity_logs')
      .doc('staff_good' + suffix).get()).data();
    assert.equal(log.action, 'staff_access_changed');
    assert.equal(log.before.permissions.createBookings, false);
    assert.equal(log.after.permissions.createBookings, true);
    assert.equal(log.actorUid, owner);
  });

test('Disabling blocks the login and protected actions; enabling restores',
  async () => {
    const r = await newStaff('dis' + suffix, `dis-${suffix}@example.com`);
    const set = (requestId, active, expectedRevision) =>
      call(fns.updateStaffAccess, {requestId, uid: r.uid, role: 'coworker',
        active, expectedRevision,
        permissions: {viewBookings: true, createBookings: true}}, owner);
    await set('on' + suffix, true, 1);
    const [fn, data] = await OPERATIONS.createBookings();
    assert.equal(await outcome(call(fn, data, r.uid)), 'ok');
    const off = await set('off' + suffix, false, 2);
    assert.equal(off.loginUpdated, true);
    assert.equal((await getAuth().getUser(r.uid)).disabled, true);
    const [fn2, data2] = await OPERATIONS.createBookings();
    assert.equal(await outcome(call(fn2, data2, r.uid)), 'permission-denied');
    assert.equal((await db.collection('activity_logs')
      .doc('staff_off' + suffix).get()).get('action'), 'staff_disabled');
    await set('on2' + suffix, true, 3);
    assert.equal((await getAuth().getUser(r.uid)).disabled, false);
  });

test('An owner cannot change their own access; one active owner remains',
  async () => {
    await db.collection('staff').doc(owner)
      .set({active: true, role: 'owner', name: 'Owner', revision: 1});
    assert.equal(await outcome(call(fns.updateStaffAccess, {
      requestId: 'selfoff' + suffix, uid: owner, role: 'owner',
      active: false, expectedRevision: 1, permissions: {}}, owner)),
    'permission-denied');
    assert.equal((await staffDoc(owner)).active, true);

    // A second owner can be added, and then removed again by the first.
    const r = await newStaff('own2' + suffix, `own2-${suffix}@example.com`);
    await call(fns.updateStaffAccess, {requestId: 'promote' + suffix,
      uid: r.uid, role: 'owner', active: true, expectedRevision: 1,
      permissions: {}}, owner);
    assert.equal(await outcome(call(fns.backfillBookingSearch, {}, r.uid)),
      'ok');
    await call(fns.updateStaffAccess, {requestId: 'demote' + suffix,
      uid: r.uid, role: 'coworker', active: true, expectedRevision: 2,
      permissions: {}}, owner);
    assert.equal(await outcome(call(fns.backfillBookingSearch, {}, r.uid)),
      'permission-denied');
  });

/** What the "Set your password" page does with a code (Auth REST API). */
async function setPassword(code, newPassword) {
  const res = await fetch(`http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}` +
    '/identitytoolkit.googleapis.com/v1/accounts:resetPassword?key=k', {
    method: 'POST', headers: {'Content-Type': 'application/json'},
    body: JSON.stringify({oobCode: code, newPassword})});
  return {ok: res.ok, body: await res.json()};
}

test('A fresh setup link sets the password and changes nothing else',
  async () => {
    const r = await newStaff('link' + suffix, `link-${suffix}@example.com`);
    await call(fns.updateStaffAccess, {requestId: 'lperm' + suffix,
      uid: r.uid, role: 'coworker', active: true, expectedRevision: 1,
      permissions: {viewBookings: true}}, owner);
    const before = await staffDoc(r.uid);
    const issued = await call(fns.issueStaffSetupLink, {uid: r.uid}, owner);
    assert.ok(issued.setupCode && issued.setupCode !== r.setupCode);
    assert.equal((await setPassword(issued.setupCode, 'Fresh1234')).ok, true);
    // Used codes cannot be used again.
    assert.equal((await setPassword(issued.setupCode, 'Other1234')).ok,
      false);
    assert.equal((await setPassword('not-a-real-code', 'Other1234')).ok,
      false);
    const after = await staffDoc(r.uid);
    assert.deepEqual(after, before);
    assert.equal((await getAuth().getUser(r.uid)).disabled, false);
    // Audit: who issued it, never the code.
    const logs = await db.collection('activity_logs')
      .where('targetUid', '==', r.uid)
      .where('action', '==', 'staff_setup_link_issued').get();
    assert.equal(logs.size, 1);
    assert.equal(logs.docs[0].get('actorUid'), owner);
    const stored = JSON.stringify(logs.docs.map((d) => d.data()));
    assert.ok(!stored.includes(issued.setupCode));
    assert.ok(!stored.includes('oobCode'));
  });

test('Setup links: owner only, not for yourself, not for turned-off staff',
  async () => {
    const r = await newStaff('lk2' + suffix, `lk2-${suffix}@example.com`);
    const cw = await coworker(PERMS);
    assert.equal(await outcome(call(fns.issueStaffSetupLink, {uid: r.uid},
      cw)), 'permission-denied');
    assert.equal(await outcome(call(fns.issueStaffSetupLink, {uid: cw},
      cw)), 'permission-denied');
    assert.equal(await outcome(call(fns.issueStaffSetupLink, {uid: owner},
      owner)), 'failed-precondition');
    assert.equal(await outcome(call(fns.issueStaffSetupLink,
      {uid: 'nobody_' + suffix}, owner)), 'not-found');
    assert.equal(await outcome(call(fns.issueStaffSetupLink, {uid: 'a/b'},
      owner)), 'invalid-argument');
    await call(fns.updateStaffAccess, {requestId: 'lkoff' + suffix,
      uid: r.uid, role: 'coworker', active: false, expectedRevision: 1,
      permissions: {}}, owner);
    assert.equal(await outcome(call(fns.issueStaffSetupLink, {uid: r.uid},
      owner)), 'failed-precondition');
    // A code issued earlier cannot turn access back on.
    await setPassword(r.setupCode, 'Late12345');
    assert.equal((await staffDoc(r.uid)).active, false);
    assert.equal((await getAuth().getUser(r.uid)).disabled, true);
  });

test('Staff functions reject signed-out callers', async () => {
  assert.equal(await outcome(fns.createStaffAccount.run({data: {
    requestId: 'anon', name: 'A', email: 'a@b.lk'}})), 'unauthenticated');
  assert.equal(await outcome(fns.updateStaffAccess.run({data: {}})),
    'unauthenticated');
});

test.after(async () => {
  await db.terminate();
});
