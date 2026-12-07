import test from 'node:test';
import assert from 'node:assert/strict';
import {validatePayment, paymentTotals}
  from '../src/payment_validation.ts';
const input = () => validatePayment({
  tripId:'trip1', bookingId:'booking1', amountMinor:50000,
  expectedPaidMinor:0, method:'cash', reference:'',
});
const booking = () => ({
  status:'confirmed', testOnly:true, totalMinor:150000, paidMinor:0,
});
test('First payment gives advance paid and exact balance', () => {
  assert.deepEqual(paymentTotals(booking(), input()),
    {paidMinor:50000, balanceMinor:100000, paymentStatus:'partial'});
});
test('Remaining payment gives fully paid', () => {
  assert.deepEqual(paymentTotals({...booking(), paidMinor:50000},
    {...input(), expectedPaidMinor:50000, amountMinor:100000}),
  {paidMinor:150000, balanceMinor:0, paymentStatus:'paid'});
});
test('Overpayment rejected', () => {
  assert.throws(() => paymentTotals(booking(), {...input(), amountMinor:150001}));
});
test('Stale prior balance rejected', () => {
  assert.throws(() => paymentTotals({...booking(), paidMinor:50000}, input()));
});
test('Cancelled and non-test bookings rejected', () => {
  assert.throws(() => paymentTotals({...booking(), status:'cancelled'}, input()));
  assert.throws(() => paymentTotals({...booking(), testOnly:false}, input()));
});
test('Unsafe and fractional money rejected', () => {
  for (const amountMinor of [0, -1, 0.1, NaN, Infinity, '500',
    Number.MAX_SAFE_INTEGER]) {
    assert.throws(() => validatePayment({...input(), amountMinor}));
  }
});
test('Bank reference required and trimmed', () => {
  assert.throws(() => validatePayment({...input(), method:'bank'}));
  assert.equal(validatePayment({...input(), method:'bank',
    reference:' REF123 '}).reference,'REF123');
});
test('Unknown methods and path IDs rejected', () => {
  assert.throws(() => validatePayment({...input(), method:'card'}));
  assert.throws(() => validatePayment({...input(), bookingId:'a/b'}));
});
test('Corrupt stored totals rejected', () => {
  for (const b of [{totalMinor:0}, {paidMinor:-1}, {paidMinor:150001},
    {totalMinor:1.5}, {paidMinor:'0'}]) {
    assert.throws(() => paymentTotals({...booking(), ...b}, input()));
  }
});
test('One cent stays exact', () => {
  assert.equal(paymentTotals({...booking(), totalMinor:2},
    {...input(), amountMinor:1}).balanceMinor, 1);
});
