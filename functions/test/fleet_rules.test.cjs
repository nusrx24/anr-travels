// Client security rules for buses and company hotline settings.
// Requires a LOCAL Firestore emulator (`npm run test:emulator`).
const test = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const {initializeTestEnvironment, assertSucceeds, assertFails} =
  require('@firebase/rules-unit-testing');
const {doc, getDoc, setDoc, updateDoc, deleteDoc, serverTimestamp} =
  require('firebase/firestore');
const host = process.env.FIRESTORE_EMULATOR_HOST || '';
if (!/^(127\.0\.0\.1|localhost):\d+$/.test(host) ||
    process.env.GCLOUD_PROJECT !== 'demo-anr-travels') {
  throw new Error('Use a local demo-anr-travels Firestore emulator only.');
}

let env;
const stamp = Date.now().toString(36);
const owner = 'fleet_owner_' + stamp;
const fleet = 'fleet_mgr_' + stamp;
const viewer = 'fleet_viewer_' + stamp;
const busId = 'NJ5252' + stamp.toUpperCase().replace(/[^A-Z0-9]/g, '');

const as = (uid) => env.authenticatedContext(uid).firestore();

test.before(async () => {
  const [hostname, port] = host.split(':');
  env = await initializeTestEnvironment({
    projectId: 'demo-anr-travels',
    firestore: {
      host: hostname,
      port: Number(port),
      rules: fs.readFileSync(
        path.join(__dirname, '../../firestore.rules'),
        'utf8',
      ),
    },
  });
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'staff/' + owner), {active: true, role: 'owner'});
    await setDoc(doc(db, 'staff/' + fleet), {
      active: true,
      role: 'coworker',
      permissions: {manageFleet: true},
    });
    await setDoc(doc(db, 'staff/' + viewer), {
      active: true,
      role: 'coworker',
      permissions: {viewBookings: true},
    });
  });
});

test('Fleet managers can create and update a bus with separate driver and conductor profiles', async () => {
  const db = as(fleet);
  const reg = 'NJ-5252' + stamp.toUpperCase().replace(/[^A-Z0-9]/g, '');
  const ref = doc(db, 'buses/' + busId);

  await assertSucceeds(setDoc(ref, {
    registration: reg,
    name: 'ANR Star',
    isAc: true,
    seatCount: 49,
    driverName: 'M. Kamal',
    driverPhone: '+94712345678',
    conductorName: 'A. Jiffry',
    conductorPhone: '0778775252',
    createdBy: fleet,
    createdAt: serverTimestamp(),
  }));

  await assertSucceeds(updateDoc(ref, {
    name: 'ANR Star Express',
    isAc: false,
    driverName: 'M. Kamal',
    driverPhone: '0712345678',
    conductorName: 'S. Nizam',
    conductorPhone: '',
    updatedBy: fleet,
    updatedAt: serverTimestamp(),
  }));

  // Immutable registration and seatCount cannot be altered on update.
  await assertFails(updateDoc(ref, {
    seatCount: 54,
    updatedBy: fleet,
    updatedAt: serverTimestamp(),
  }));
  await assertFails(updateDoc(ref, {
    registration: 'OTHER999',
    updatedBy: fleet,
    updatedAt: serverTimestamp(),
  }));
  // Invalid conductor phone fails validation.
  await assertFails(updateDoc(ref, {
    conductorPhone: '12345',
    updatedBy: fleet,
    updatedAt: serverTimestamp(),
  }));
  await assertFails(deleteDoc(ref));
});

test('Bookings staff can read bus crew profiles but cannot create or modify buses', async () => {
  const db = as(viewer);
  const ref = doc(db, 'buses/' + busId);
  await assertSucceeds(getDoc(ref));
  await assertFails(setDoc(doc(db, 'buses/VIEWER99'), {
    registration: 'VIEWER-99',
    name: 'Blocked',
    isAc: true,
    seatCount: 40,
    createdBy: viewer,
    createdAt: serverTimestamp(),
  }));
  await assertFails(updateDoc(ref, {
    conductorPhone: '0770001122',
    updatedBy: viewer,
    updatedAt: serverTimestamp(),
  }));
});

test('Older bus documents without crew fields can be updated with driver and conductor', async () => {
  const legacyId = 'LEGACY' + stamp.toUpperCase().replace(/[^A-Z0-9]/g, '');
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), 'buses/' + legacyId), {
      registration: 'EP-125',
      name: 'ela',
      isAc: true,
      seatCount: 54,
      createdBy: owner,
      createdAt: serverTimestamp(),
    });
  });

  const db = as(fleet);
  await assertSucceeds(updateDoc(doc(db, 'buses/' + legacyId), {
    name: 'ela',
    isAc: true,
    driverName: 'Kamal',
    driverPhone: '0771112233',
    conductorName: 'Jiffry',
    conductorPhone: '0778775252',
    updatedBy: fleet,
    updatedAt: serverTimestamp(),
  }));

  await assertFails(setDoc(doc(db, 'buses/BADCREW9'), {
    registration: 'BAD-CREW9',
    name: 'Bad Phone Coach',
    isAc: false,
    seatCount: 45,
    conductorPhone: 'not-a-phone',
    createdBy: fleet,
    createdAt: serverTimestamp(),
  }));
});

test('Trip draft crew phones are Sri Lankan numbers as the app saves them',
  async () => {
    const routeId = 'route_' + stamp;
    const draftBus = 'DRAFTBUS' + stamp.toUpperCase().replace(/[^A-Z0-9]/g, '');
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'routes/' + routeId), {active: true,
        name: 'Eravur → Colombo'});
      await setDoc(doc(ctx.firestore(), 'buses/' + draftBus), {
        registration: draftBus, name: 'Draft coach', isAc: true,
        seatCount: 45});
    });
    const db = as(fleet);
    const departure = new Date(Date.now() + 86400000);
    const draft = (n, crew) => setDoc(doc(db, `trip_drafts/d${n}_${stamp}`), {
      routeId, busId: draftBus, departureAt: departure,
      arrivalAt: new Date(departure.getTime() + 7 * 3600000),
      fareMinor: 160000, status: 'draft', createdBy: fleet,
      createdAt: serverTimestamp(), driverName: 'Kamal', ...crew});
    await assertSucceeds(draft(1, {driverPhone: '0771112233',
      conductorPhone: '+94778775252'}));
    await assertSucceeds(draft(2, {driverPhone: '', conductorPhone: ''}));
    for (const [n, phone] of [[3, '077 111 2233'], [4, 'not-a-phone'],
      [5, '12345']]) {
      await assertFails(draft(n, {driverPhone: phone}));
    }
  });

test('Owners can save multiple hotlines in settings/company up to 120 chars', async () => {
  const db = as(owner);
  await assertSucceeds(setDoc(doc(db, 'settings/company'), {
    businessName: 'ANR Travels',
    phone: '0772 373979 / 0777776697 / 0652241122',
    address: 'Main Street, Eravur',
    footer: 'Arrive 15 mins early',
    updatedBy: owner,
    updatedAt: serverTimestamp(),
  }));
});

test.after(async () => {
  if (env) await env.cleanup();
});

