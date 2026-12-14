import test from 'node:test';
import assert from 'node:assert/strict';
import {seatCancellationMoney, seatCancellationPlan,
  validateSeatCancellation, receivedAmount}
  from '../src/cancellation_validation.ts';
import {paymentTotals, validatePayment} from '../src/payment_validation.ts';
import {refundTotals, validateRefund} from '../src/refund_validation.ts';
import {seatsCancelledText} from '../src/sms_text.ts';

const FARE = 100000; // Rs. 1,000.00
const money = (seatsKept, paidMinor, refundDueMinor = 0, refundedMinor = 0) =>
  seatCancellationMoney({fareMinor: FARE, seatsKept, paidMinor,
    refundDueMinor, refundedMinor});

test('Proposed policy: received money stays against the remaining seats',
  () => {
    // 5 seats (Rs. 5,000), cancel 2 → Rs. 3,000 remain.
    assert.deepEqual(money(3, 0), {totalMinorAfter: 300000,
      balanceMinorAfter: 300000, refundDueMinorAfter: 0,
      newlyRefundableMinor: 0, refundOutstandingMinorAfter: 0,
      refundStatusAfter: null, paymentStatusAfter: 'unpaid'});
    // Rs. 2,000 received: still Rs. 1,000 to pay, nothing refundable.
    assert.equal(money(3, 200000).balanceMinorAfter, 100000);
    assert.equal(money(3, 200000).refundDueMinorAfter, 0);
    // Rs. 4,000 received: Rs. 1,000 excess becomes refundable.
    assert.equal(money(3, 400000).refundDueMinorAfter, 100000);
    assert.equal(money(3, 400000).balanceMinorAfter, 0);
    assert.equal(money(3, 400000).paymentStatusAfter, 'paid');
    // Fully paid Rs. 5,000: Rs. 2,000 refundable.
    assert.equal(money(3, 500000).refundDueMinorAfter, 200000);
    assert.equal(money(3, 500000).refundStatusAfter, 'pending');
  });

test('Repeated partial cancellations and refunds already returned', () => {
  // Fully paid 5 seats; 2 cancelled earlier (Rs. 2,000 due), Rs. 1,500
  // returned; now 1 more cancelled → Rs. 3,000 due in all.
  const m = money(2, 500000, 200000, 150000);
  assert.equal(m.refundDueMinorAfter, 300000);
  assert.equal(m.newlyRefundableMinor, 100000);
  assert.equal(m.refundOutstandingMinorAfter, 150000);
  assert.equal(m.refundStatusAfter, 'partially_refunded');
  // Already refunded in full, then another seat cancelled.
  const n = money(2, 500000, 200000, 200000);
  assert.equal(n.refundOutstandingMinorAfter, 100000);
  assert.equal(n.refundStatusAfter, 'partially_refunded');
  // What is due never goes down.
  assert.equal(money(2, 100000, 50000).refundDueMinorAfter, 50000);
});

const request = (patch = {}) => ({tripId: 't1', bookingId: 'b1',
  requestId: 'r1', seats: [4, 2], expectedSeats: [5, 1, 2, 3, 4],
  expectedPaidMinor: 0, reason: ' Cannot travel ', ...patch});
const booking = (patch = {}) => ({status: 'confirmed', testOnly: true,
  seats: [1, 2, 3, 4, 5], fareMinor: FARE, totalMinor: 500000,
  paidMinor: 0, paymentStatus: 'unpaid', ...patch});

test('Seat cancellation requests are validated', () => {
  const r = validateSeatCancellation(request());
  assert.deepEqual(r.seats, [2, 4]);
  assert.deepEqual(r.expectedSeats, [1, 2, 3, 4, 5]);
  assert.equal(r.reason, 'Cannot travel');
  for (const bad of [{seats: []}, {seats: [2, 2]}, {seats: [0]},
    {reason: ''}, {reason: 'x'.repeat(201)}, {requestId: 'a/b'},
    {expectedPaidMinor: -1}]) {
    assert.throws(() => validateSeatCancellation(request(bad)), undefined,
      JSON.stringify(bad));
  }
});

test('Plans use the booking fare and refuse stale or invalid requests',
  () => {
    const plan = seatCancellationPlan(booking(),
      validateSeatCancellation(request()));
    assert.deepEqual(plan.kept, [1, 3, 5]);
    assert.equal(plan.money.totalMinorAfter, 300000);
    const v = (p) => validateSeatCancellation(request(p));
    // Seats changed since staff looked (another cancellation).
    assert.throws(() => seatCancellationPlan(booking({seats: [1, 3, 5],
      totalMinor: 300000}), v({})), /changed/);
    // A payment was recorded meanwhile.
    assert.throws(() => seatCancellationPlan(booking({paidMinor: 100000,
      paymentStatus: 'partial'}), v({})), /changed/);
    // A seat that is not active on the booking.
    assert.throws(() => seatCancellationPlan(booking(), v({seats: [6]})),
      /not active/);
    // Every seat: the full cancellation is used instead.
    assert.throws(() => seatCancellationPlan(booking(),
      v({seats: [1, 2, 3, 4, 5]})), /whole booking/);
    // Inconsistent fare/total.
    assert.throws(() => seatCancellationPlan(booking({fareMinor: 90000}),
      v({})), /inconsistent/);
  });

test('More received than the remaining total is valid only after seats ' +
  'were cancelled', () => {
  assert.equal(receivedAmount(booking({totalMinor: 300000,
    paidMinor: 500000, paymentStatus: 'paid', cancelledSeats: [4, 5]})),
  500000);
  assert.throws(() => receivedAmount(booking({totalMinor: 300000,
    paidMinor: 500000, paymentStatus: 'paid'})));
});

const payment = (patch = {}) => validatePayment({tripId: 't1',
  bookingId: 'b1', amountMinor: 300000, expectedPaidMinor: 0,
  method: 'cash', reference: '', ...patch});

test('Full balance must still be the exact balance', () => {
  assert.equal(payment().fullBalance, false);
  assert.equal(payment({fullBalance: true}).fullBalance, true);
  assert.throws(() => payment({fullBalance: 'yes'}));
  const b = booking({seats: [1, 2, 3], totalMinor: 300000,
    cancelledSeats: [4, 5]});
  assert.equal(paymentTotals(b, payment({fullBalance: true})).paymentStatus,
    'paid');
  assert.throws(() => paymentTotals(b, payment({fullBalance: true,
    amountMinor: 500000})), /balance changed/);
  // Nothing owed after seats were cancelled from a paid booking.
  assert.throws(() => paymentTotals(booking({totalMinor: 300000,
    paidMinor: 400000, paymentStatus: 'paid', cancelledSeats: [4, 5]}),
  payment({expectedPaidMinor: 400000, amountMinor: 100})), /Nothing is owed/);
});

test('Refunds are allowed for money due on cancelled seats', () => {
  const r = validateRefund({tripId: 't1', bookingId: 'b1', requestId: 'q1',
    amountMinor: 100000, expectedRefundedMinor: 0, kind: 'full_balance',
    method: 'cash', reference: '', confirmedReturned: true});
  const partly = booking({seats: [1, 2, 3], totalMinor: 300000,
    paidMinor: 400000, paymentStatus: 'paid', cancelledSeats: [4, 5],
    refundDueMinor: 100000, refundedMinor: 0, refundStatus: 'pending'});
  assert.equal(refundTotals(partly, r).refundStatus, 'refunded');
  // A confirmed booking without cancelled seats has nothing to refund.
  assert.throws(() => refundTotals(booking({paidMinor: 100000,
    paymentStatus: 'partial'}), r), /cancelled/);
});

test('The seats-cancelled text message', () => {
  const text = seatsCancelledText({company: 'ANR Travels', ref: 'ABC123',
    routeName: 'Eravur → Colombo', departureMs: Date.UTC(2026, 11, 9, 14),
    seats: [4, 5], seatsKept: [1, 2, 3], totalMinor: 300000,
    paidMinor: 400000, balanceMinor: 0, refundOwedMinor: 100000,
    bookingsPhone: '077 93 93 967'});
  assert.match(text, /Seats Cancelled/);
  assert.match(text, /Seats Cancelled: 04, 05/);
  assert.match(text, /Seats Still Booked: 01, 02, 03/);
  assert.match(text, /New Booking Total: Rs\. 3,000\.00/);
  assert.match(text, /Refund Owed: Rs\. 1,000\.00/);
  assert.match(text, /Hotlines:\n077 93 93 967/);
});
