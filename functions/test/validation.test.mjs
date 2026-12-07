import test from 'node:test';
import assert from 'node:assert/strict';

import {
  validateLayout,
  validateTrip,
  conflicts,
} from '../src/validation.ts';

const draft = () => ({
  status: 'draft',
  columns: 6,
  cells: [1, 2, 0, 3, 4, 5],
  seatCount: 5,
  revision: 1,
});

test('Valid layout is copied independently', () => {
  const original = draft();
  const result = validateLayout(original, 5, 1);

  original.cells[0] = 99;

  assert.equal(result.cells[0], 1);
});

test('Duplicate seat numbers are rejected', () => {
  const value = draft();
  value.cells[1] = 1;

  assert.throws(() => validateLayout(value, 5, 1), /unique/);
});

test('An extra seat exceeding capacity is rejected', () => {
  const value = draft();
  value.cells[2] = 55;

  assert.throws(() => validateLayout(value, 5, 1), /count/);
});

test('An outdated layout revision is rejected', () => {
  assert.throws(() => validateLayout(draft(), 5, 2), /changed/);
});

test('Invalid seat numbers and grid sizes are rejected', () => {
  for (const number of [-1, 1.5, '2', 1000, null]) {
    const value = draft();
    value.cells[1] = number;

    assert.throws(() => validateLayout(value, 5, 1), /invalid/);
  }

  const value = draft();
  value.cells.pop();

  assert.throws(() => validateLayout(value, 5, 1), /invalid/);
});

test('Incorrect bus capacity is rejected', () => {
  assert.throws(() => validateLayout(draft(), 6, 1), /count/);
  assert.throws(() => validateLayout(draft(), 101, 1));
});

test('Trip times and fare are validated', () => {
  assert.throws(() => validateTrip(10, 30, 150000, 20));
  assert.throws(() => validateTrip(30, 20, 150000, 10));
  assert.throws(() => validateTrip(20, 30, 1500.1, 10));

  assert.doesNotThrow(() => validateTrip(20, 30, 150000, 10));
});

const minute = 60000;
const firstTrip = {
  departureMs: 100 * minute,
  arrivalMs: 200 * minute,
};

test('Overlapping trips are detected in both directions', () => {
  const otherTrips = [
    {departureMs: 110 * minute, arrivalMs: 150 * minute},
    {departureMs: 50 * minute, arrivalMs: 250 * minute},
  ];

  for (const other of otherTrips) {
    assert.equal(conflicts(firstTrip, other), true);
    assert.equal(conflicts(other, firstTrip), true);
  }
});

test('At least 30 minutes between trips is required', () => {
  assert.equal(conflicts(firstTrip, {
    departureMs: 230 * minute,
    arrivalMs: 300 * minute,
  }), false);

  assert.equal(conflicts(firstTrip, {
    departureMs: 229 * minute,
    arrivalMs: 300 * minute,
  }), true);

  assert.equal(conflicts(firstTrip, {
    departureMs: 0,
    arrivalMs: 70 * minute,
  }), false);

  assert.equal(conflicts(firstTrip, {
    departureMs: 0,
    arrivalMs: 71 * minute,
  }), true);
});