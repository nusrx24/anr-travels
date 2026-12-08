// Client security rules for text messages, on a LOCAL Firestore emulator.
const test = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const {initializeTestEnvironment, assertSucceeds, assertFails} =
  require('@firebase/rules-unit-testing');
const {doc, getDoc, setDoc, updateDoc, deleteDoc, collection, getDocs, query,
  where, serverTimestamp} = require('firebase/firestore');
const host = process.env.FIRESTORE_EMULATOR_HOST || '';
if (!/^(127\.0\.0\.1|localhost):\d+$/.test(host) ||
    process.env.GCLOUD_PROJECT !== 'demo-anr-travels') {
  throw new Error('Use a local demo-anr-travels Firestore emulator only.');
}
let env;
const stamp = Date.now().toString(36);
const owner = 'smsr_owner_' + stamp;
const viewer = 'smsr_viewer_' + stamp;
const fleet = 'smsr_fleet_' + stamp;
const off = 'smsr_off_' + stamp;
const msgPath = 'message_outbox/t~b~confirmed_' + stamp;
const counterPath = 'sms_counters/test_' + stamp;
const as = (uid) => env.authenticatedContext(uid).firestore();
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
    await setDoc(doc(db, 'staff/' + viewer), {active: true, role: 'coworker',
      permissions: {viewBookings: true}});
    await setDoc(doc(db, 'staff/' + fleet), {active: true, role: 'coworker',
      permissions: {manageFleet: true}});
    await setDoc(doc(db, 'staff/' + off), {active: false, role: 'coworker',
      permissions: {viewBookings: true, resendMessages: true}});
    await setDoc(doc(db, msgPath), {status: 'accepted',
      bookingKey: 't/b_' + stamp, recipientMasked: '+94 77 *** 4567'});
    await setDoc(doc(db, counterPath), {count: 1});
  });
});
test('People who can view bookings see message status', async () => {
  await assertSucceeds(getDoc(doc(as(owner), msgPath)));
  await assertSucceeds(getDoc(doc(as(viewer), msgPath)));
  await assertSucceeds(getDocs(query(collection(as(viewer), 'message_outbox'),
    where('bookingKey', '==', 't/b_' + stamp))));
});
test('Others, disabled staff and signed-out clients cannot', async () => {
  await assertFails(getDoc(doc(as(fleet), msgPath)));
  await assertFails(getDoc(doc(as(off), msgPath)));
  await assertFails(getDoc(doc(env.unauthenticatedContext().firestore(),
    msgPath)));
});
test('No client can queue, forge a status (e.g. "delivered") or delete',
  async () => {
    for (const uid of [owner, viewer]) {
      const db = as(uid);
      await assertFails(updateDoc(doc(db, msgPath), {status: 'delivered'}));
      await assertFails(setDoc(doc(db, 'message_outbox/forged_' + uid),
        {status: 'queued', text: 'Hi', bookingKey: 't/b'}));
      await assertFails(deleteDoc(doc(db, msgPath)));
    }
  });
test('Customer links are server-only (no client can read or write them)',
  async () => {
    const path = 'customer_links/' + 'a'.repeat(64);
    await env.withSecurityRulesDisabled((ctx) => setDoc(
      doc(ctx.firestore(), path), {bookingKey: 't/b', testOnly: true}));
    for (const db of [as(owner), as(viewer),
      env.unauthenticatedContext().firestore()]) {
      await assertFails(getDoc(doc(db, path)));
      await assertFails(getDocs(query(collection(db, 'customer_links'),
        where('bookingKey', '==', 't/b'))));
      await assertFails(setDoc(doc(db, 'customer_links/forged'),
        {bookingKey: 't/b'}));
    }
  });

test('The simulated inbox and short-link records are server-only',
  async () => {
    for (const path of ['simulated_inbox/t~b~confirmed_' + stamp,
      'message_links/t~b~confirmed_' + stamp]) {
      await env.withSecurityRulesDisabled((ctx) => setDoc(
        doc(ctx.firestore(), path), {text: 'x', testOnly: true}));
      for (const db of [as(owner), as(viewer)]) {
        await assertFails(getDoc(doc(db, path)));
        await assertFails(setDoc(doc(db, path), {text: 'forged'}));
      }
    }
  });

test('Company logo: optional; only a small embedded PNG/JPEG/WebP; owner only',
  async () => {
    const company = (extra) => ({businessName: 'ANR Travels', phone: '',
      address: '', footer: '', updatedBy: owner,
      updatedAt: serverTimestamp(), ...extra});
    const ref = doc(as(owner), 'settings/company');
    await assertSucceeds(setDoc(ref, company({})));
    await assertSucceeds(setDoc(ref, company({
      logoDataUrl: 'data:image/png;base64,iVBORw0KGgo='})));
    for (const bad of ['https://example.com/logo.png',
      'data:image/svg+xml;base64,PHN2Zz4=', 'data:image/png;base64,<b>',
      'data:image/png;base64,' + 'A'.repeat(210001), 42]) {
      await assertFails(setDoc(ref, company({logoDataUrl: bad})));
    }
    await assertFails(setDoc(ref, company({logoUrl: 'x'})));
    await assertFails(setDoc(doc(as(viewer), 'settings/company'),
      {...company({}), updatedBy: viewer}));
  });

test('Test send counters are server-only', async () => {
  await assertFails(getDoc(doc(as(owner), counterPath)));
  await assertFails(setDoc(doc(as(owner), counterPath), {count: 0}));
});
test.after(async () => { if (env) await env.cleanup(); });
