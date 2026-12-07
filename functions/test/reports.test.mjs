import test from 'node:test';
import assert from 'node:assert/strict';
import {sriLankaDayStart, sriLankaDayOf, dayRange, emptyCashLine, addToLine}
  from '../lib/reports.js';

test('Sri Lankan days start at 18:30 UTC the previous evening', () => {
  assert.equal(new Date(sriLankaDayStart('2026-12-08')).toISOString(),
    '2026-12-07T18:30:00.000Z');
  assert.equal(sriLankaDayOf(Date.parse('2026-12-07T18:29:59.999Z')),
    '2026-12-07');
  assert.equal(sriLankaDayOf(Date.parse('2026-12-07T18:30:00.000Z')),
    '2026-12-08');
});

test('Date ranges are inclusive, validated and bounded', () => {
  const r = dayRange('2026-12-30', '2027-01-02', 62);
  assert.deepEqual(r.days, ['2026-12-30', '2026-12-31', '2027-01-01',
    '2027-01-02']);
  assert.equal(r.end - r.start, 4 * 86400000);
  assert.throws(() => dayRange('2026-12-02', '2026-12-01', 62), /before/);
  assert.throws(() => dayRange('2026-01-01', '2026-03-05', 62), /at most 62/);
  assert.throws(() => dayRange('2026-02-30', '2026-03-01', 62), /not exist/);
  assert.throws(() => dayRange('8/12/2026', '2026-12-09', 62), /dates like/);
});

test('Net collected is received minus returned, by method', () => {
  const line = emptyCashLine();
  addToLine(line, 'payment', 'cash', 100000);
  addToLine(line, 'payment', 'bank', 220000);
  addToLine(line, 'refund', 'cash', 30000);
  addToLine(line, 'refund', 'bank', 20000);
  assert.equal(line.receivedMinor, 320000);
  assert.equal(line.returnedMinor, 50000);
  assert.equal(line.netMinor, 270000);
  assert.equal(line.receivedCashMinor, 100000);
  assert.equal(line.returnedBankMinor, 20000);
  assert.equal(line.paymentsCount, 2);
  assert.equal(line.refundsCount, 2);
});
