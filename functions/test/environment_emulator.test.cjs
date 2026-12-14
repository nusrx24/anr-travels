// Production is NOT enabled in this version, and staging only in the one
// approved, deployed staging project (never on an emulator, never a demo
// or the production project): here, with APP_ENV set to anything but demo,
// every callable refuses before reading data, and the text message worker
// does nothing. Isolated Firestore emulator only.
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
const {isLocalDemo, isEnabledEnvironment} = require('../lib/guards.js');
const db = getFirestore();
const owner = 'env_owner_' + Date.now().toString(36);

const callables = ['openTrip', 'bookSeats', 'cancelBooking', 'cancelSeats',
  'changeBookingSeats', 'recordPayment', 'recordRefund',
  'backfillBookingSearch', 'cashReport', 'collectionsReport', 'tripReport',
  'setBusMaintenance', 'changeBusMaintenanceEnd', 'resolveBusMaintenance',
  'createStaffAccount', 'updateStaffAccess', 'issueStaffSetupLink',
  'markBoarded', 'updateBookingDetails', 'updateTripCrew',
  'saveScheduleTemplate', 'toggleScheduleTemplate',
  'generateTripsFromSchedule', 'resendMessage', 'reviewMessageOutcome',
  'approveTestMessage', 'declineTestMessage', 'prepareTestLink',
  'processMessageQueue', 'smsSettingsStatus', 'checkSmsAccount',
  'createCustomerLink', 'revokeCustomerLinks', 'openSimulatedCustomerPage',
  'prepareWhatsAppMessage', 'saveCrewMember', 'recordTripCrewAttendance',
  'recordTripExpense', 'voidTripExpense'];

/**
 * Call the customer page handler with a minimal request/response pair.
 * @param {string} method HTTP method.
 * @param {Object} body JSON body.
 * @return {Promise<Object>} Status, headers and body.
 */
async function page(method, body = {}) {
  const out = {status: 200, headers: {}, body: undefined};
  await new Promise((resolve) => {
    const res = {
      set(k, v) {
        if (typeof k === 'object') Object.assign(out.headers, k);
        else out.headers[k] = v;
        return res;
      },
      status(s) { out.status = s; return res; },
      type() { return res; },
      send(b) { out.body = b; resolve(); return res; },
      json(b) { out.body = b; resolve(); return res; },
      end() { resolve(); return res; },
      on() { return res; }, getHeader: () => undefined, setHeader() {},
    };
    index.customerPage({method, headers: {}, body,
      socket: {remoteAddress: '127.0.0.1'}, get: () => undefined}, res);
  });
  return out;
}

test('The customer page is not available in staging or production',
  async () => {
    for (const value of ['staging', 'production', 'prod']) {
      process.env.APP_ENV = value;
      // Naming a project never enables staging on an emulator.
      process.env.STAGING_PROJECT_ID = 'demo-anr-travels';
      try {
        for (const method of ['GET', 'POST']) {
          const r = await page(method, {token: 'x'.repeat(22)});
          assert.equal(r.status, 503, `${method} ${value}`);
          assert.match(r.headers['Cache-Control'], /no-store/);
        }
      } finally {
        delete process.env.APP_ENV;
        delete process.env.STAGING_PROJECT_ID;
      }
    }
    const r = await page('GET');
    assert.equal(r.status, 200);
    assert.match(r.body, /<title>Your booking<\/title>/);
  });

test('On an emulator, every callable refuses staging, production and ' +
  'unknown settings', async () => {
    await db.collection('staff').doc(owner).set({active: true,
      role: 'owner', name: 'Env Owner'});
    for (const value of ['staging', 'production', 'prod']) {
      process.env.APP_ENV = value;
      process.env.STAGING_PROJECT_ID = 'demo-anr-travels';
      try {
        assert.equal(isLocalDemo(), false);
        assert.equal(isEnabledEnvironment(), false);
        for (const name of callables) {
          await assert.rejects(index[name].run({data: {},
            auth: {uid: owner}}),
          /Available on the local demo only/, `${name} with ${value}`);
        }
      } finally {
        delete process.env.APP_ENV;
        delete process.env.STAGING_PROJECT_ID;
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
