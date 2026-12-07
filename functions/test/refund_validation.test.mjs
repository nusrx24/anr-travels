import test from 'node:test';
import assert from 'node:assert/strict';
import {validateRefund, refundTotals} from '../src/refund_validation.ts';

// Instalment payload (current app).
const input = (patch = {}) => ({
  tripId:'trip1', bookingId:'booking1', requestId:'req1', amountMinor:10000,
  expectedRefundedMinor:0, kind:'part', method:'cash', reference:'',
  confirmedReturned:true, ...patch,
});
// Single full-refund payload (earlier app version).
const legacy = (patch = {}) => ({
  tripId:'trip1', bookingId:'booking1', expectedRefundMinor:50000,
  method:'cash', reference:'', confirmedReturned:true, ...patch,
});
const booking = (patch = {}) => ({
  status:'cancelled', testOnly:true, paidMinor:320000, totalMinor:320000,
  refundDueMinor:320000, refundedMinor:0, refundStatus:'pending', ...patch,
});
const totals = (b, i) => refundTotals(b, validateRefund(i));

test('Part, then part, then the rest: status follows the remaining balance',
  () => {
    let b = booking();
    let t = totals(b, input({amountMinor:100000}));
    assert.deepEqual(t, {amountMinor:100000, refundedMinorAfter:100000,
      remainingMinorAfter:220000, refundStatus:'partially_refunded'});
    b = {...b, refundedMinor:100000, refundStatus:'partially_refunded'};
    t = totals(b, input({amountMinor:20000, expectedRefundedMinor:100000}));
    assert.equal(t.refundStatus, 'partially_refunded');
    b = {...b, refundedMinor:120000};
    t = totals(b, input({amountMinor:200000, expectedRefundedMinor:120000,
      kind:'full_balance'}));
    assert.equal(t.refundStatus, 'refunded');
    assert.equal(t.remainingMinorAfter, 0);
  });

test('The entitlement and money received are never changed', () => {
  const b = booking();
  totals(b, input({amountMinor:320000, kind:'full_balance'}));
  assert.equal(b.paidMinor, 320000);
  assert.equal(b.refundDueMinor, 320000);
  assert.equal(b.refundedMinor, 0);
});

test('An advance-paid booking is owed only the advance', () => {
  const b = booking({paidMinor:50000, refundDueMinor:50000});
  assert.throws(() => totals(b, input({amountMinor:50001})), /more than/);
  assert.equal(totals(b, input({amountMinor:50000})).refundStatus,
    'refunded');
});

test('Zero, negative, fractional and non-numeric amounts are rejected', () => {
  for (const amountMinor of [0, -1, 1.5, '500', Infinity, NaN, 1e11]) {
    assert.throws(() => validateRefund(input({amountMinor})), String(amountMinor));
  }
});

test('More than the remaining balance is rejected', () => {
  const b = booking({refundedMinor:300000, refundStatus:'partially_refunded'});
  assert.throws(() => totals(b, input({amountMinor:20001,
    expectedRefundedMinor:300000})), /more than/);
});

test('A stale review (someone else recorded meanwhile) records nothing', () => {
  const b = booking({refundedMinor:100000, refundStatus:'partially_refunded'});
  assert.throws(() => totals(b, input({amountMinor:320000,
    kind:'full_balance'})), /meanwhile/);
  assert.throws(() => totals(b, input({amountMinor:1000})), /meanwhile/);
});

test('"Full balance" must equal the remaining balance exactly', () => {
  const b = booking();
  assert.throws(() => totals(b, input({amountMinor:100000,
    kind:'full_balance'})), /balance changed/);
});

test('Active, unpaid, fully refunded and inconsistent bookings are refused',
  () => {
    assert.throws(() => totals(booking({status:'confirmed'}), input()),
      /cancelled/);
    assert.throws(() => totals(booking({refundStatus:'not_required',
      paidMinor:0, refundDueMinor:0}), input()), /nothing was received/);
    assert.throws(() => totals(booking({refundStatus:'refunded',
      refundedMinor:320000}), input()), /already been recorded/);
    for (const patch of [{refundDueMinor:300000}, {testOnly:false},
      {refundStatus:'pending', refundedMinor:5}, {refundedMinor:-1},
      {refundStatus:'partially_refunded', refundedMinor:0}]) {
      assert.throws(() => totals(booking(patch), input()), JSON.stringify(patch));
    }
  });

test('Requires confirmation, a method, and a bank reference', () => {
  assert.throws(() => validateRefund(input({confirmedReturned:false})));
  assert.throws(() => validateRefund(input({method:'card'})));
  assert.throws(() => validateRefund(input({method:'bank'})));
  assert.equal(validateRefund(input({method:'bank', reference:' REF1 '}))
    .reference, 'REF1');
});

test('Request IDs and document paths are validated', () => {
  assert.throws(() => validateRefund(input({bookingId:'a/b'})));
  assert.throws(() => validateRefund(input({requestId:'a/b'})));
  assert.throws(() => validateRefund(input({requestId:'full_refund'})));
  assert.throws(() => validateRefund(input({kind:'all'})));
});

test('The earlier full-refund payload maps to the legacy entry', () => {
  const v = validateRefund(legacy());
  assert.equal(v.requestId, 'full_refund');
  assert.equal(v.kind, 'full_balance');
  assert.equal(v.amountMinor, 50000);
  assert.equal(v.expectedRefundedMinor, 0);
  // Same fields and order as the earlier fingerprint.
  assert.deepEqual(Object.keys(v.fingerprintFields),
    ['tripId', 'bookingId', 'expectedRefundMinor', 'method', 'reference']);
  for (const expectedRefundMinor of [0, -1, 1.5, '500']) {
    assert.throws(() => validateRefund(legacy({expectedRefundMinor})));
  }
});
