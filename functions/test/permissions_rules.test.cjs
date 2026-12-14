// Client security rules per permission. Requires a LOCAL Firestore emulator
// (`npm run test:emulator`).
const test = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const {initializeTestEnvironment, assertSucceeds, assertFails} =
  require('@firebase/rules-unit-testing');
const {doc, getDoc, getDocs, setDoc, updateDoc, collection, collectionGroup,
  query, where, orderBy, limit, serverTimestamp} =
  require('firebase/firestore');
const host = process.env.FIRESTORE_EMULATOR_HOST || '';
if (!/^(127\.0\.0\.1|localhost):\d+$/.test(host) ||
    process.env.GCLOUD_PROJECT !== 'demo-anr-travels') {
  throw new Error('Use a local demo-anr-travels Firestore emulator only.');
}
let env;
const s = Date.now().toString(36);
const PERMS = ['viewBookings', 'createBookings', 'cancelBookings',
  'recordPayments', 'recordRefunds', 'manageFleet', 'viewReports'];
const people = {
  owner: {role: 'owner', active: true},
  viewer: {role: 'coworker', active: true, granted: ['viewBookings']},
  cashier: {role: 'coworker', active: true,
    granted: ['viewBookings', 'recordPayments', 'recordRefunds']},
  fleet: {role: 'coworker', active: true, granted: ['manageFleet']},
  none: {role: 'coworker', active: true, granted: []},
  disabled: {role: 'coworker', active: false, granted: PERMS},
};
const uid = (name) => `pr_${name}_${s}`;
const db = (name) => name === 'anon' ? env.unauthenticatedContext().firestore()
  : env.authenticatedContext(uid(name)).firestore();
const trip = 'pr_trip_' + s;
const paths = {
  trip: `trips/${trip}`,
  booking: `trips/${trip}/bookings/b1`,
  seat: `trips/${trip}/seat_reservations/1`,
  payment: `trips/${trip}/bookings/b1/payments/received_0`,
  refund: `trips/${trip}/bookings/b1/refunds/r1`,
  bus: 'buses/PRBUS',
  layout: 'bus_layout_drafts/PRBUS',
  route: 'routes/pr_route',
  draft: 'trip_drafts/pr_draft',
  meta: 'app_meta/booking_search',
  log: 'activity_logs/pr_log',
};
const search = (name) => getDocs(query(collectionGroup(db(name), 'bookings'),
  where('status', '==', 'confirmed'), orderBy('departureAt', 'desc'),
  limit(25)));

test.before(async () => {
  const [hostname, port] = host.split(':');
  env = await initializeTestEnvironment({
    projectId: 'demo-anr-travels',
    firestore: {host: hostname, port: Number(port),
      rules: fs.readFileSync(path.join(__dirname, '../../firestore.rules'),
        'utf8')},
  });
  await env.withSecurityRulesDisabled(async (ctx) => {
    const a = ctx.firestore();
    for (const [name, p] of Object.entries(people)) {
      await setDoc(doc(a, 'staff/' + uid(name)), {role: p.role,
        active: p.active, name,
        permissions: Object.fromEntries(PERMS.map((x) =>
          [x, (p.granted || []).includes(x)]))});
    }
    for (const key of Object.keys(paths)) {
      await setDoc(doc(a, paths[key]), {status: 'confirmed', seatCount: 1,
        departureAt: new Date(), paidMinor: 0});
    }
  });
});

const READS = {
  // name: [path or query, people allowed]
  trip: ['owner', 'viewer', 'cashier', 'fleet'],
  booking: ['owner', 'viewer', 'cashier'],
  seat: ['owner', 'viewer', 'cashier'],
  payment: ['owner', 'viewer', 'cashier'],
  refund: ['owner', 'viewer', 'cashier'],
  bus: ['owner', 'viewer', 'cashier', 'fleet'],
  route: ['owner', 'viewer', 'cashier', 'fleet'],
  draft: ['owner', 'viewer', 'cashier', 'fleet'],
  layout: ['owner', 'fleet'],
  meta: ['owner', 'viewer', 'cashier'],
  log: ['owner'],
};

for (const [key, allowed] of Object.entries(READS)) {
  test(`Read ${key}: only ${allowed.join(', ')}`, async () => {
    for (const name of [...Object.keys(people), 'anon']) {
      const read = getDoc(doc(db(name), paths[key]));
      await (allowed.includes(name) ? assertSucceeds(read) :
        assertFails(read));
    }
  });
}

test('Booking search across trips needs viewBookings', async () => {
  for (const name of ['owner', 'viewer', 'cashier']) {
    await assertSucceeds(search(name));
  }
  for (const name of ['fleet', 'none', 'disabled', 'anon']) {
    await assertFails(search(name));
  }
});

test('Staff profiles: own profile only; owners see everyone', async () => {
  await assertSucceeds(getDoc(doc(db('viewer'), 'staff/' + uid('viewer'))));
  await assertSucceeds(getDoc(doc(db('disabled'),
    'staff/' + uid('disabled'))));
  await assertFails(getDoc(doc(db('viewer'), 'staff/' + uid('cashier'))));
  await assertFails(getDocs(collection(db('cashier'), 'staff')));
  await assertSucceeds(getDocs(collection(db('owner'), 'staff')));
  await assertSucceeds(getDoc(doc(db('owner'), 'staff/' + uid('viewer'))));
});

test('Nobody can change staff profiles or grant themselves permissions',
  async () => {
    for (const name of ['owner', 'viewer', 'none']) {
      await assertFails(updateDoc(doc(db(name), 'staff/' + uid(name)),
        {'permissions.recordRefunds': true}));
      await assertFails(updateDoc(doc(db(name), 'staff/' + uid(name)),
        {role: 'owner'}));
    }
    await assertFails(setDoc(doc(db('none'), 'staff/pr_new_' + s),
      {role: 'owner', active: true}));
    await assertFails(getDoc(doc(db('owner'), 'staff_provisioning/x')));
  });

test('Money, bookings and seats cannot be written directly by anyone',
  async () => {
    for (const name of ['owner', 'cashier']) {
      await assertFails(setDoc(doc(db(name), paths.payment),
        {amountMinor: 1}));
      await assertFails(setDoc(doc(db(name), paths.refund),
        {amountMinor: 1}));
      await assertFails(updateDoc(doc(db(name), paths.booking),
        {paidMinor: 1}));
      await assertFails(setDoc(doc(db(name), `trips/${trip}/seat_reservations/2`),
        {bookingId: 'x'}));
    }
  });

test('Booking history: per booking with viewBookings; company-wide owner only',
  async () => {
    const eventPath = `trips/${trip}/bookings/b1/events/created`;
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), eventPath), {action: 'booking_created',
        actorUid: 'x', at: new Date()});
    });
    for (const name of ['owner', 'viewer', 'cashier']) {
      await assertSucceeds(getDoc(doc(db(name), eventPath)));
      await assertSucceeds(getDocs(collection(db(name),
        `trips/${trip}/bookings/b1/events`)));
    }
    for (const name of ['fleet', 'none', 'disabled', 'anon']) {
      await assertFails(getDoc(doc(db(name), eventPath)));
    }
    const companyWide = (name) => getDocs(query(collectionGroup(db(name),
      'events'), orderBy('at', 'desc'), limit(25)));
    await assertSucceeds(companyWide('owner'));
    for (const name of ['viewer', 'cashier', 'fleet', 'none', 'anon']) {
      await assertFails(companyWide(name));
    }
  });

test('Nobody can write, edit or delete history', async () => {
  const eventPath = `trips/${trip}/bookings/b1/events/forged`;
  for (const name of ['owner', 'cashier']) {
    await assertFails(setDoc(doc(db(name), eventPath),
      {action: 'refund_recorded', actorName: 'Boss'}));
    await assertFails(updateDoc(doc(db(name),
      `trips/${trip}/bookings/b1/events/created`), {actorName: 'Boss'}));
  }
});

test('Company details: owner edits (validated); ticket printers read',
  async () => {
    const company = (name, patch = {}) => setDoc(doc(db(name),
      'settings/company'), {businessName: 'ANR Travels', phone: '065 222',
      address: 'Eravur', footer: '', updatedBy: uid(name),
      updatedAt: serverTimestamp(), ...patch});
    await assertSucceeds(company('owner'));
    for (const name of ['viewer', 'cashier', 'fleet', 'none', 'disabled']) {
      await assertFails(company(name));
    }
    await assertSucceeds(company('owner', {phone: '0772 373979 / 0777776697'}));
    await assertFails(company('owner', {businessName: ''}));
    await assertFails(company('owner', {phone: 'x'.repeat(121)}));
    await assertFails(company('owner', {logoUrl: 'http://evil'}));
    await assertFails(company('owner', {updatedBy: uid('viewer')}));
    await assertFails(setDoc(doc(db('owner'), 'settings/other'),
      {businessName: 'x', phone: '', address: '', footer: '',
        updatedBy: uid('owner'), updatedAt: serverTimestamp()}));
    for (const name of ['owner', 'viewer', 'cashier']) {
      await assertSucceeds(getDoc(doc(db(name), 'settings/company')));
    }
    for (const name of ['fleet', 'none', 'disabled', 'anon']) {
      await assertFails(getDoc(doc(db(name), 'settings/company')));
    }
  });

test('Receipts across all bookings are only available through reports',
  async () => {
    for (const name of ['owner', 'viewer', 'cashier']) {
      for (const group of ['payments', 'refunds']) {
        await assertFails(getDocs(query(collectionGroup(db(name), group),
          limit(5))));
      }
    }
  });

test('Maintenance periods: readable with trip access; never client-written',
  async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'bus_maintenance/pr_block'),
        {busId: 'PRBUS', status: 'active'});
    });
    for (const name of ['owner', 'viewer', 'fleet']) {
      await assertSucceeds(getDoc(doc(db(name), 'bus_maintenance/pr_block')));
    }
    for (const name of ['none', 'disabled', 'anon']) {
      await assertFails(getDoc(doc(db(name), 'bus_maintenance/pr_block')));
    }
    for (const name of ['owner', 'fleet']) {
      await assertFails(updateDoc(doc(db(name), 'bus_maintenance/pr_block'),
        {status: 'resolved'}));
      await assertFails(setDoc(doc(db(name), 'bus_maintenance/pr_new'),
        {busId: 'PRBUS', status: 'active'}));
    }
  });

test('Only fleet managers (and owners) can add buses', async () => {
  const bus = (name, id) => setDoc(doc(db(name), 'buses/' + id), {
    registration: id, name: 'Bus', isAc: true, seatCount: 40,
    createdBy: uid(name), createdAt: serverTimestamp()});
  await assertSucceeds(bus('fleet', 'PRFLEET' + s.toUpperCase()));
  await assertSucceeds(bus('owner', 'PROWNER' + s.toUpperCase()));
  for (const name of ['viewer', 'cashier', 'none', 'disabled']) {
    await assertFails(bus(name, 'PRX' + name.toUpperCase() +
      s.toUpperCase()));
  }
});

test.after(async () => {
  if (env) await env.cleanup();
});
