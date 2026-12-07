import test from 'node:test';
import assert from 'node:assert/strict';
import {validateBooking} from '../src/booking_validation.ts';
const valid = () => ({
  tripId: 'trip1', requestId: 'request1',
  passengerName: ' Nusair ', phone: '077 123 4567', seats: [55, 1],
});
test('Normalizes name, Sri Lankan phone and sorted seat labels', () => {
  const result = validateBooking(valid());
  assert.equal(result.passengerName, 'Nusair');
  assert.equal(result.phone, '+94771234567');
  assert.deepEqual(result.seats, [1, 55]);
});
test('Rejects duplicate, gap, fractional and invalid seat labels', () => {
  for (const seats of [[1,1], [0], [-1], [1.5], ['1'], [1000], []]) {
    assert.throws(() => validateBooking({...valid(), seats}));
  }
});
test('Rejects paths and absent request identifiers', () => {
  assert.throws(() => validateBooking({...valid(), tripId: 'a/b'}));
  assert.throws(() => validateBooking({...valid(), requestId: ''}));
});
test('Rejects missing or oversized passenger names and invalid phones', () => {
  for (const passengerName of ['', ' ', 'a'.repeat(101), null]) {
    assert.throws(() => validateBooking({...valid(), passengerName}));
  }
  for (const phone of ['', '123', '+94123', {}, null]) {
    assert.throws(() => validateBooking({...valid(), phone}));
  }
});
test('Does not mutate the caller seat array', () => {
  const input = valid();
  const result = validateBooking(input);
  result.seats.push(2);
  assert.deepEqual(input.seats, [55, 1]);
});
