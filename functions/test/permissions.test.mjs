import test from 'node:test';
import assert from 'node:assert/strict';
import {PERMISSIONS, REQUIRES, hasPermission, validatePermissions,
  validateEmail, validateName, noPermissions} from '../src/permissions.ts';

const coworker = (permissions, extra = {}) =>
  ({role:'coworker', active:true, permissions, ...extra});
const all = () => Object.fromEntries(PERMISSIONS.map((p) => [p, true]));

test('A new coworker has no permissions', () => {
  for (const p of PERMISSIONS) {
    assert.equal(hasPermission(coworker(noPermissions()), p), false, p);
  }
});

test('Active owners have every permission; inactive owners none', () => {
  for (const p of PERMISSIONS) {
    assert.equal(hasPermission({role:'owner', active:true}, p), true);
    assert.equal(hasPermission({role:'owner', active:false}, p), false);
  }
});

test('Each permission is granted independently (with its dependencies)',
  () => {
    for (const p of PERMISSIONS) {
      const granted = {...noPermissions(), [p]: true};
      for (const dep of REQUIRES[p]) granted[dep] = true;
      const staff = coworker(granted);
      assert.equal(hasPermission(staff, p), true, p);
      for (const other of PERMISSIONS) {
        if (!granted[other]) {
          assert.equal(hasPermission(staff, other), false, `${p} -> ${other}`);
        }
      }
    }
  });

test('Cancelling does not include recording refunds (or payments)', () => {
  const staff = coworker({...noPermissions(), viewBookings:true,
    cancelBookings:true});
  assert.equal(hasPermission(staff, 'cancelBookings'), true);
  assert.equal(hasPermission(staff, 'recordRefunds'), false);
  assert.equal(hasPermission(staff, 'recordPayments'), false);
});

test('A permission without its dependency is not usable', () => {
  // E.g. a profile edited by hand, bypassing validation.
  const staff = coworker({...noPermissions(), createBookings:true});
  assert.equal(hasPermission(staff, 'createBookings'), false);
});

test('Disabled, unknown-role and malformed profiles have no access', () => {
  for (const staff of [coworker(all(), {active:false}),
    coworker(all(), {role:'manager'}), coworker('all'), coworker(null),
    undefined, {active:true}]) {
    assert.equal(hasPermission(staff, 'viewBookings'), false,
      JSON.stringify(staff));
  }
});

test('Saved permission sets are complete, known and consistent', () => {
  assert.deepEqual(validatePermissions({viewBookings:true}),
    {...noPermissions(), viewBookings:true});
  assert.throws(() => validatePermissions({manageStaff:true}), /Unknown/);
  assert.throws(() => validatePermissions({viewBookings:'yes'}), /on or off/);
  assert.throws(() => validatePermissions({recordRefunds:true}),
    /also needs "view trips and bookings"/);
  assert.throws(() => validatePermissions([]));
  assert.throws(() => validatePermissions(null));
  assert.deepEqual(validatePermissions(all()), all());
});

test('Staff names and emails are normalised', () => {
  assert.equal(validateEmail('  Ravi@Example.COM '), 'ravi@example.com');
  for (const bad of ['', 'ravi', 'ravi@', '@x.lk', 'a b@x.lk', 5]) {
    assert.throws(() => validateEmail(bad), String(bad));
  }
  assert.equal(validateName('  Ravi   Kumar '), 'Ravi Kumar');
  assert.throws(() => validateName(' '));
  assert.throws(() => validateName('x'.repeat(101)));
});
