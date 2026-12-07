// Optional client security-rules checks. Requires @firebase/rules-unit-testing
// and firebase dev dependencies, plus a LOCAL Firestore emulator.
const test = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const {initializeTestEnvironment, assertSucceeds, assertFails} =
  require('@firebase/rules-unit-testing');
const {doc, getDoc, setDoc, deleteDoc} = require('firebase/firestore');
const host = process.env.FIRESTORE_EMULATOR_HOST || '';
if (!/^(127\.0\.0\.1|localhost):\d+$/.test(host) ||
    process.env.GCLOUD_PROJECT !== 'demo-anr-travels') {
  throw new Error('Use a local demo-anr-travels Firestore emulator only.');
}
let env;
const stamp = Date.now().toString(36);
const owner = 'rules_owner_' + stamp;
const other = 'rules_other_' + stamp;
const trip = 'rules_trip_' + stamp;
const refundPath = 'trips/' + trip + '/bookings/original/refunds/full_refund';
const bookingPath = 'trips/' + trip + '/bookings/original';
const seatPath = 'trips/' + trip + '/seat_reservations/1';
test.before(async () => {
  const [hostname, port] = host.split(':');
  env = await initializeTestEnvironment({
    projectId:'demo-anr-travels',
    firestore:{host:hostname,port:Number(port),
      rules:fs.readFileSync(path.join(__dirname,'../../firestore.rules'),'utf8')},
  });
  await env.withSecurityRulesDisabled(async ctx => {
    const db = ctx.firestore();
    await setDoc(doc(db,'staff/'+owner),{active:true,role:'owner'});
    await setDoc(doc(db,'staff/'+other),{active:true,role:'coworker'});
    await setDoc(doc(db,refundPath),{amountMinor:320000});
    await setDoc(doc(db,bookingPath),{status:'cancelled'});
    await setDoc(doc(db,seatPath),{bookingId:'new_customer'});
  });
});
test('Active owner may read refund history', async () => {
  await assertSucceeds(getDoc(doc(env.authenticatedContext(owner).firestore(),
    refundPath)));
});
test('Other roles and anonymous clients cannot read refund history', async () => {
  await assertFails(getDoc(doc(env.authenticatedContext(other).firestore(),
    refundPath)));
  await assertFails(getDoc(doc(env.unauthenticatedContext().firestore(),
    refundPath)));
});
test('Owner client cannot forge or delete refund receipts', async () => {
  const db=env.authenticatedContext(owner).firestore();
  await assertFails(setDoc(doc(db,refundPath),{amountMinor:1}));
  await assertFails(deleteDoc(doc(db,refundPath)));
});
test('Owner client cannot directly cancel bookings or release seats', async () => {
  const db=env.authenticatedContext(owner).firestore();
  await assertFails(setDoc(doc(db,bookingPath),{status:'cancelled'}));
  await assertFails(deleteDoc(doc(db,seatPath)));
});
test.after(async () => { if(env) await env.cleanup(); });
