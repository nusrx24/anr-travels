import test from 'node:test';
import assert from 'node:assert/strict';
import {cancellationSeats, checkReservationOwners, receivedAmount}
  from '../src/cancellation_validation.ts';
const booking = () => ({
  status:'confirmed', testOnly:true, paymentStatus:'unpaid',
  totalMinor:320000, paidMinor:0, seats:[1,55],
});
test('Unpaid cancellation keeps an independent full seat list', () => {
  const b = booking();
  const seats = cancellationSeats(b);
  seats.push(2);
  assert.deepEqual(b.seats,[1,55]);
  assert.equal(receivedAmount(b),0);
});
test('Fully paid cancellation owes the FULL received amount', () => {
  const b = {...booking(), paymentStatus:'paid', paidMinor:320000};
  assert.deepEqual(cancellationSeats(b),[1,55]);
  assert.equal(receivedAmount(b),320000);
});
test('Advance cancellation owes only the advance received', () => {
  const b = {...booking(), paymentStatus:'partial', paidMinor:50000};
  assert.deepEqual(cancellationSeats(b),[1,55]);
  assert.equal(receivedAmount(b),50000);
});
test('Invalid saved totals or payment status rejected', () => {
  for (const patch of [{paidMinor:-1}, {paidMinor:320001}, {paidMinor:1.5},
    {totalMinor:0}, {paidMinor:'0'}, {paymentStatus:'paid'}]) {
    assert.throws(() => cancellationSeats({...booking(), ...patch}));
  }
});
test('Non-confirmed and non-test bookings rejected', () => {
  assert.throws(() => cancellationSeats({...booking(),status:'cancelled'}));
  assert.throws(() => cancellationSeats({...booking(),testOnly:false}));
});
test('Corrupt seat arrays rejected', () => {
  for (const seats of [[], [1,1], [0], [-1], [1000], ['1'], [1.5]]) {
    assert.throws(() => cancellationSeats({...booking(),seats}));
  }
});
test('Reservation ownership checked for every seat', () => {
  assert.doesNotThrow(() => checkReservationOwners('a',['a','a']));
  assert.throws(() => checkReservationOwners('a',['a',null]));
  assert.throws(() => checkReservationOwners('a',['a','b']));
  assert.throws(() => checkReservationOwners('a',[]));
});
