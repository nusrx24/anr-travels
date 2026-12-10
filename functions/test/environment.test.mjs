import test from 'node:test';
import assert from 'node:assert/strict';
import {appEnvironment, demoData, belongsHere, productionAllowed,
  stagingAllowed, PRODUCTION_PROJECT_ID} from '../src/environment.ts';
import {cancellationSeats} from '../src/cancellation_validation.ts';
import {paymentTotals} from '../src/payment_validation.ts';

test('APP_ENV defaults to demo; anything unexpected is invalid', () => {
  assert.equal(appEnvironment({}), 'demo');
  assert.equal(appEnvironment({APP_ENV: ' Demo '}), 'demo');
  assert.equal(appEnvironment({APP_ENV: 'staging'}), 'staging');
  assert.equal(appEnvironment({APP_ENV: 'production'}), 'production');
  assert.equal(appEnvironment({APP_ENV: 'prod'}), 'invalid');
  assert.equal(demoData({}), true);
  assert.equal(demoData({APP_ENV: 'production'}), false);
});

test('Production is enabled only in ANR\'s real project, deployed', () => {
  const env = {APP_ENV: 'production'};
  assert.equal(PRODUCTION_PROJECT_ID, 'anrbus-bd70a');
  assert.equal(productionAllowed(env, 'anrbus-bd70a'), true);
  for (const project of ['anr-travels-staging', 'demo-anr-travels',
    'anrbus-bd70a-copy', undefined]) {
    assert.equal(productionAllowed(env, project), false, String(project));
  }
  for (const appEnv of [undefined, 'demo', 'staging', 'prod']) {
    assert.equal(productionAllowed({APP_ENV: appEnv}, 'anrbus-bd70a'), false,
      String(appEnv));
  }
  for (const emu of [{FUNCTIONS_EMULATOR: 'true'},
    {FIRESTORE_EMULATOR_HOST: '127.0.0.1:8085'},
    {FIREBASE_AUTH_EMULATOR_HOST: '127.0.0.1:9099'}]) {
    assert.equal(productionAllowed({...env, ...emu}, 'anrbus-bd70a'), false);
  }
  // Production data is never demo data, and staging never qualifies.
  assert.equal(demoData(env), false);
  assert.equal(stagingAllowed({APP_ENV: 'staging',
    STAGING_PROJECT_ID: 'anrbus-bd70a'}, 'anrbus-bd70a'), false);
});

test('Staging is enabled only in the ONE named staging project, never ' +
  'production, a demo project or an emulator', () => {
  const env = {APP_ENV: 'staging', STAGING_PROJECT_ID: 'anr-travels-stg'};
  assert.equal(stagingAllowed(env, 'anr-travels-stg'), true);
  assert.equal(stagingAllowed(env, 'another-project'), false);
  assert.equal(stagingAllowed({...env, APP_ENV: 'demo'}, 'anr-travels-stg'),
    false);
  assert.equal(stagingAllowed({...env, APP_ENV: 'production'},
    'anr-travels-stg'), false);
  assert.equal(stagingAllowed({APP_ENV: 'staging'}, 'anr-travels-stg'),
    false); // not named
  assert.equal(stagingAllowed({APP_ENV: 'staging',
    STAGING_PROJECT_ID: PRODUCTION_PROJECT_ID}, PRODUCTION_PROJECT_ID), false);
  assert.equal(stagingAllowed({APP_ENV: 'staging',
    STAGING_PROJECT_ID: 'demo-anr-travels'}, 'demo-anr-travels'), false);
  for (const emu of [{FUNCTIONS_EMULATOR: 'true'},
    {FIRESTORE_EMULATOR_HOST: '127.0.0.1:8085'},
    {FIREBASE_AUTH_EMULATOR_HOST: '127.0.0.1:9099'}]) {
    assert.equal(stagingAllowed({...env, ...emu}, 'anr-travels-stg'), false);
  }
  assert.equal(stagingAllowed(env, undefined), false);
  // Staging data is never demo data.
  assert.equal(demoData(env), false);
});

test('Records only count in the environment that wrote them', () => {
  assert.equal(belongsHere({testOnly: true}, true), true);
  assert.equal(belongsHere({testOnly: false}, true), false);
  assert.equal(belongsHere({}, true), false);
  assert.equal(belongsHere(undefined, true), false);
  assert.equal(belongsHere({testOnly: false}, false), true);
  assert.equal(belongsHere({testOnly: true}, false), false);
  assert.equal(belongsHere({}, false), false); // unmarked: never
});

test('A demo booking cannot be cancelled or paid in a real environment',
  () => {
    const demo = {status: 'confirmed', testOnly: true, seats: [1],
      totalMinor: 1000, paidMinor: 0, paymentStatus: 'unpaid'};
    assert.deepEqual(cancellationSeats(demo), [1]);
    assert.throws(() => cancellationSeats(demo, false), /Only confirmed/);
    assert.deepEqual(cancellationSeats({...demo, testOnly: false}, false),
      [1]);
    const pay = {tripId: 't', bookingId: 'b', amountMinor: 100,
      expectedPaidMinor: 0, method: 'cash', reference: ''};
    assert.throws(() => paymentTotals(demo, pay, false), /Only confirmed/);
    assert.equal(paymentTotals({...demo, testOnly: false}, pay, false)
      .paidMinor, 100);
  });
