// The one-time owner bootstrap script, run as a real process against the
// ISOLATED test emulators. Clears active owners in this throwaway database
// first (other test files create their own owners again).
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const {spawnSync} = require('node:child_process');
const fsHost = process.env.FIRESTORE_EMULATOR_HOST || '';
if (!/^(127\.0\.0\.1|localhost):\d+$/.test(fsHost) ||
    process.env.GCLOUD_PROJECT !== 'demo-anr-travels' ||
    !/^(127\.0\.0\.1|localhost):\d+$/.test(
      process.env.FIREBASE_AUTH_EMULATOR_HOST || '')) {
  throw new Error('Use the isolated demo-anr-travels emulators only.');
}
const {getFirestore} = require('firebase-admin/firestore');
const {initializeApp, getApps} = require('firebase-admin/app');
const {getAuth} = require('firebase-admin/auth');
if (!getApps().length) initializeApp({projectId: 'demo-anr-travels'});
const db = getFirestore();
const script = path.join(__dirname, '..', 'scripts', 'bootstrap_owner.cjs');
const stamp = Date.now().toString(36);

/**
 * Run the script.
 * @param {string[]} args Arguments.
 * @param {Object} env Environment overrides.
 * @return {Object} Exit status and output.
 */
function run(args, env = {}) {
  const r = spawnSync(process.execPath, [script, ...args], {encoding: 'utf8',
    env: {...process.env, ...env}, timeout: 60000});
  return {status: r.status, out: r.stdout + r.stderr};
}
const args = (email) => ['--project', 'demo-anr-travels', '--email', email,
  '--name', 'First Owner'];

async function clearOwners() {
  const owners = await db.collection('staff').where('role', '==', 'owner')
    .where('active', '==', true).get();
  for (const d of owners.docs) await d.ref.delete();
}

test('A real project needs --confirm-project; nothing is contacted', () => {
  const r = run(['--project', 'anrbus-bd70a', '--email', 'x@example.com',
    '--name', 'X'], {FIRESTORE_EMULATOR_HOST: '',
    FIREBASE_AUTH_EMULATOR_HOST: ''});
  assert.equal(r.status, 1);
  assert.match(r.out, /REAL project "anrbus-bd70a"/);
  const half = run(args('y@example.com'), {FIREBASE_AUTH_EMULATOR_HOST: ''});
  assert.equal(half.status, 1);
  assert.match(half.out, /BOTH emulator hosts/);
});

test('Creates exactly one first owner, with no password', async () => {
  await db.collection('staff').doc('existing_owner_' + stamp)
    .set({active: true, role: 'owner', name: 'Existing'});
  const blocked = run(args(`first-${stamp}@e2e.test`));
  assert.equal(blocked.status, 1);
  assert.match(blocked.out, /active owner already exists/);

  await clearOwners();
  const r = run(args(`first-${stamp}@e2e.test`));
  assert.equal(r.status, 0, r.out);
  assert.match(r.out, /Owner created: First Owner/);
  assert.match(r.out, /oobCode=/);
  const user = await getAuth().getUserByEmail(`first-${stamp}@e2e.test`);
  assert.equal(user.passwordHash, undefined);
  const staff = (await db.collection('staff').doc(user.uid).get()).data();
  assert.equal(staff.role, 'owner');
  assert.equal(staff.active, true);
  assert.equal(staff.createdBy, 'bootstrap');
  const log = (await db.collection('activity_logs')
    .doc('staff_created_' + user.uid).get()).data();
  assert.equal(log.actorName, 'Owner bootstrap script');
  assert.doesNotMatch(JSON.stringify({staff, log}), /oobCode|password/i);

  const again = run(args(`second-${stamp}@e2e.test`));
  assert.equal(again.status, 1);
  assert.match(again.out, /active owner already exists/);
  await assert.rejects(getAuth().getUserByEmail(`second-${stamp}@e2e.test`));
});

test('Bad input is refused before anything is created', () => {
  for (const bad of [['--project', 'demo-anr-travels'],
    ['--project', 'demo-anr-travels', '--email', 'nope', '--name', 'X'],
    ['--project', 'BAD ID', '--email', 'a@b.lk', '--name', 'X'],
    ['--email']]) {
    assert.equal(run(bad).status, 1, bad.join(' '));
  }
});

test.after(async () => { await db.terminate(); });
