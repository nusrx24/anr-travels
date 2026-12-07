import test from 'node:test';
import assert from 'node:assert/strict';
import {validateRefund, refundAmount} from '../src/refund_validation.ts';
const input = () => ({
  tripId:'trip1', bookingId:'booking1', expectedRefundMinor:50000,
  method:'cash', reference:'', confirmedReturned:true,
});
const booking = () => ({
  status:'cancelled', testOnly:true, paidMinor:50000, totalMinor:320000,
  refundDueMinor:50000, refundedMinor:0, refundStatus:'pending',
});
test('Returns full advance and preserves source totals', () => {
  const b=booking();
  assert.equal(refundAmount(b,50000),50000);
  assert.equal(b.paidMinor,50000);
  assert.equal(b.refundedMinor,0);
});
test('Full payment refund returns the full received amount', () => {
  assert.equal(refundAmount({...booking(),paidMinor:320000,
    refundDueMinor:320000},320000),320000);
});
test('Requires actual-return confirmation', () => {
  assert.throws(() => validateRefund({...input(),confirmedReturned:false}));
});
test('Rejects zero, negative and fractional refund amounts', () => {
  for (const expectedRefundMinor of [0,-1,1.5,'500',Infinity]) {
    assert.throws(() => validateRefund({...input(),expectedRefundMinor}));
  }
});
test('Requires bank reference and accepted method', () => {
  assert.throws(() => validateRefund({...input(),method:'bank'}));
  assert.throws(() => validateRefund({...input(),method:'card'}));
  assert.equal(validateRefund({...input(),method:'bank',
    reference:' REF1 '}).reference,'REF1');
});
test('Rejects document paths', () => {
  assert.throws(() => validateRefund({...input(),bookingId:'a/b'}));
});
test('Rejects active, refunded and non-test bookings', () => {
  for (const patch of [{status:'confirmed'}, {refundStatus:'refunded'},
    {refundedMinor:50000}, {testOnly:false}]) {
    assert.throws(() => refundAmount({...booking(),...patch},50000));
  }
});
test('Rejects partial refunds and corrupted refund liability', () => {
  assert.throws(() => refundAmount(booking(),25000));
  assert.throws(() => refundAmount({...booking(),refundDueMinor:60000},60000));
  assert.throws(() => refundAmount({...booking(),totalMinor:100},50000));
});
