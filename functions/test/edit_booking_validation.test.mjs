import test from 'node:test';
import assert from 'node:assert/strict';
import {
  validateChangeSeats,
  validateMarkBoarded,
  validateUpdateBookingDetails,
} from '../lib/edit_booking_validation.js';
import * as sms from '../lib/sms_text.js';

test('validateMarkBoarded accepts valid trip/booking/boolean and rejects bad',
  () => {
    assert.deepEqual(
      validateMarkBoarded({tripId: 't1', bookingId: 'b1', boarded: true}),
      {tripId: 't1', bookingId: 'b1', boarded: true},
    );
    assert.throws(() => validateMarkBoarded({tripId: 't1', bookingId: 'b1'}));
    assert.throws(() => validateMarkBoarded({
      tripId: '../bad', bookingId: 'b1', boarded: true,
    }));
  });

test('validateUpdateBookingDetails normalizes fields and rejects invalid',
  () => {
    const out = validateUpdateBookingDetails({
      tripId: 't1',
      bookingId: 'b1',
      requestId: 'req_1',
      passengerName: '  Nusair  ',
      phone: '077 345 7424',
      boardingPoint: '  Chenkalady  ',
      boardingTimeMs: 1796912100000,
      dropOffPoint: '  Colombo Fort  ',
      notes: '  2 bags  ',
      notifyCustomer: true,
    });
    assert.equal(out.passengerName, 'Nusair');
    assert.equal(out.phone, '+94773457424');
    assert.equal(out.boardingPoint, 'Chenkalady');
    assert.equal(out.dropOffPoint, 'Colombo Fort');
    assert.equal(out.notes, '2 bags');
    assert.equal(out.notifyCustomer, true);
    assert.throws(() => validateUpdateBookingDetails({
      tripId: 't1', bookingId: 'b1', requestId: 'r1',
      passengerName: '', phone: '0771234567',
    }));
    assert.throws(() => validateUpdateBookingDetails({
      tripId: 't1', bookingId: 'b1', requestId: 'r1',
      passengerName: 'Ali', phone: '12345',
    }));
  });

test('validateChangeSeats enforces same seat count and different selection',
  () => {
    const out = validateChangeSeats({
      tripId: 't1',
      bookingId: 'b1',
      requestId: 'r1',
      expectedSeats: [10, 9],
      newSeats: [12, 11],
      seatGenders: {11: 'male', 12: 'female'},
    });
    assert.deepEqual(out.expectedSeats, [9, 10]);
    assert.deepEqual(out.newSeats, [11, 12]);
    assert.deepEqual(out.seatGenders, {11: 'male', 12: 'female'});
    // Different count rejected.
    assert.throws(() => validateChangeSeats({
      tripId: 't1', bookingId: 'b1', requestId: 'r1',
      expectedSeats: [9, 10], newSeats: [11],
    }));
    // Identical seats rejected.
    assert.throws(() => validateChangeSeats({
      tripId: 't1', bookingId: 'b1', requestId: 'r1',
      expectedSeats: [9, 10], newSeats: [10, 9],
    }));
  });

test('bookingUpdatedText and seatsChangedText stay within SMS limits', () => {
  const base = {
    company: 'ANR Travels',
    ref: 'ABC123',
    routeName: 'Eravur to Colombo',
    departureMs: Date.UTC(2026, 11, 10, 14, 0),
    boardingPoint: 'Chenkalady Stand',
    boardingTimeMs: Date.UTC(2026, 11, 10, 14, 15),
    dropOffPoint: 'Colombo Fort',
    seats: [11, 12],
    link: 'https://tinyurl.com/anr1234',
  };
  const updated = sms.bookingUpdatedText({
    ...base, totalMinor: 300000, paidMinor: 100000,
  });
  assert.match(updated, /Booking updated/);
  assert.match(updated, /Boarding: Chenkalady Stand/);
  assert.ok(sms.withinProviderLimit(updated));

  const swapped = sms.seatsChangedText({...base, oldSeats: [9, 10]});
  assert.match(swapped, /Seats updated/);
  assert.match(swapped, /New Seats: 11, 12/);
  assert.match(swapped, /Previous Seats: 09, 10/);
  assert.ok(sms.withinProviderLimit(swapped));
});
