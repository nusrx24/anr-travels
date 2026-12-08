// Staging and production are NOT enabled in this version: with APP_ENV set
// to anything but demo, every callable refuses before reading data, and the
// text message worker does nothing. Isolated Firestore emulator only.
const test = require('node:test');
const assert = require('node:assert/strict');
const host = process.env.FIRESTORE_EMULATOR_HOST || '';
if (!/^(127\.0\.0\.1|localhost):\d+$/.test(host) ||
    process.env.GCLOUD_PROJECT !== 'demo-anr-travels') {
  throw new Error('Use a local demo-anr-travels Firestore emulator only.');
}
process.env.FUNCTIONS_EMULATOR = 'true';
process.env.FIREBASE_AUTH_EMULATOR_HOST ||= '127.0.0.1:9399';
globalThis.fetch = async () => {
  throw new Error('Network requests are not allowed in tests.');
};
const {getFirestore} = require('firebase-admin/firestore');
const index = require('../lib/index.js');
const {isLocalDemo} = require('../lib/guards.js');
const db = getFirestore();
const owner = 'env_owner_' + Date.now().toString(36);

const callables = ['openTrip', 'bookSeats', 'cancelBooking', 'recordPayment',
  'recordRefund', 'backfillBookingSearch', 'cashReport', 'tripReport',
  'setBusMaintenance', 'changeBusMaintenanceEnd', 'resolveBusMaintenance',
  'createStaffAccount', 'updateStaffAccess', 'issueStaffSetupLink',
  'resendMessage', 'reviewMessageOutcome', 'approveTestMessage',
  'processMessageQueue', 'smsSettingsStatus', 'checkSmsAccount'];

test('Every callable refuses staging, production and unknown settings',
  async () => {
    await db.collection('staff').doc(owner).set({active: true,
      role: 'owner', name: 'Env Owner'});
    for (const value of ['staging', 'production', 'prod']) {
      process.env.APP_ENV = value;
      try {
        assert.equal(isLocalDemo(), false);
        for (const name of callables) {
          await assert.rejects(index[name].run({data: {},
            auth: {uid: owner}}),
          value === 'prod' ? /Staging and production are not enabled/ :
            /not enabled in this version/, `${name} with ${value}`);
        }
      } finally {
        delete process.env.APP_ENV;
      }
    }
    assert.equal(isLocalDemo(), true);
  });

test('Every exported callable is covered by this check', () => {
  const exported = Object.keys(index).filter((n) =>
    typeof index[n]?.run === 'function' && !/^(sendQueuedMessage|sweepMessageQueue)$/.test(n));
  assert.deepEqual(exported.sort(), [...callables].sort());
});

test.after(async () => { await db.terminate(); });
