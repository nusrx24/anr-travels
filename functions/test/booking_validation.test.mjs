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
test('Seat genders: one entry per seat, "unspecified" by default', () => {
  assert.deepEqual(validateBooking(valid()).seatGenders,
    {1: 'unspecified', 55: 'unspecified'});
  assert.deepEqual(validateBooking({...valid(),
    seatGenders: {55: 'female', 1: 'male'}}).seatGenders,
  {1: 'male', 55: 'female'});
  assert.deepEqual(validateBooking({...valid(),
    seatGenders: {55: 'female'}}).seatGenders,
  {1: 'unspecified', 55: 'female'});
});
test('Seat genders: only allowed values, only for seats in the booking',
  () => {
    for (const seatGenders of [{1: 'M'}, {1: 'other'}, {1: ''}, {1: 1},
      {2: 'male'}, {'01': 'male'}, JSON.parse('{"__proto__": "male"}'),
      ['male'],
      'female', 5]) {
      assert.throws(() => validateBooking({...valid(), seatGenders}),
        undefined, JSON.stringify(seatGenders));
    }
  });

test('Boarding stand, estimated time, drop-off stand and notes', () => {
  const b = validateBooking({
    ...valid(),
    boardingPoint: '  Chenkalady Stand  ',
    boardingTimeMs: 1796912100000,
    dropOffPoint: '  Colombo Fort  ',
    notes: '  Near clock tower  ',
  });
  assert.equal(b.boardingPoint, 'Chenkalady Stand');
  assert.equal(b.boardingTimeMs, 1796912100000);
  assert.equal(b.dropOffPoint, 'Colombo Fort');
  assert.equal(b.notes, 'Near clock tower');
  // Blank strings are omitted cleanly.
  const blank = validateBooking({
    ...valid(), boardingPoint: '   ', dropOffPoint: '', notes: ' ',
  });
  assert.equal(blank.boardingPoint, undefined);
  assert.equal(blank.dropOffPoint, undefined);
  assert.equal(blank.notes, undefined);
  // Invalid values throw.
  assert.throws(() => validateBooking({...valid(), boardingTimeMs: -5}));
  assert.throws(() => validateBooking({...valid(), boardingTimeMs: 'bad'}));
  assert.throws(() => validateBooking({
    ...valid(), boardingPoint: 'x'.repeat(101),
  }));
  assert.throws(() => validateBooking({...valid(), notes: 'x'.repeat(301)}));
});

test('Notification channel accepts sms, whatsapp, both, or omitted default', () => {
  assert.equal(validateBooking(valid()).notificationChannel, undefined);
  assert.equal(validateBooking({...valid(), notificationChannel: 'sms'})
    .notificationChannel, undefined);
  assert.equal(validateBooking({...valid(), notificationChannel: 'whatsapp'})
    .notificationChannel, 'whatsapp');
  assert.equal(validateBooking({...valid(), notificationChannel: 'both'})
    .notificationChannel, 'both');
  for (const bad of ['email', 'SMS', '', 123]) {
    assert.throws(() => validateBooking({...valid(), notificationChannel: bad}));
  }
});
