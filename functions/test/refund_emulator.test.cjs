// Run against an isolated Firestore emulator only; no live Firebase access.
// Build TypeScript first. This calls actual callable handlers via .run()
// using real Firestore transactions; it does not test HTTP/Auth transport.
const test = require('node:test');
const assert = require('node:assert/strict');
const host = process.env.FIRESTORE_EMULATOR_HOST || '';
if (!/^(127\.0\.0\.1|localhost):\d+$/.test(host)) {
  throw new Error('Local FIRESTORE_EMULATOR_HOST is required.');
}
if (process.env.GCLOUD_PROJECT !== 'demo-anr-travels') {
  throw new Error('Use the isolated demo-anr-travels test project only.');
}
process.env.FUNCTIONS_EMULATOR = 'true';
// Only a placeholder for the emulator guard; the test runner's own value wins.
process.env.FIREBASE_AUTH_EMULATOR_HOST ||= '127.0.0.1:9399';
const {Timestamp, getFirestore} = require('firebase-admin/firestore');
const {bookSeats, cancelBooking, recordPayment, recordRefund}
  = require('../lib/index.js');
const db = getFirestore();
const suffix = Date.now().toString(36);
let seq = 0;
const owner = 'refund_test_owner_' + suffix;
const call = (fn,data,uid=owner) => fn.run({data,auth:{uid}});
const future = () => Timestamp.fromMillis(Date.now()+86400000);
async function fixture(paid=0) {
  const tripId = 'refund_test_' + suffix + '_' + (++seq);
  const trip = db.collection('trips').doc(tripId);
  await db.collection('staff').doc(owner).set({active:true,role:'owner'});
  await trip.set({
    status:'open',testOnly:true,departureAt:future(),
    seatNumbers:[1,2],seatCount:2,fareMinor:160000,
  });
  await call(bookSeats,{tripId,requestId:'original',passengerName:'Test',
    phone:'0771234567',seats:[1,2]});
  const booking = trip.collection('bookings').doc('original');
  if(paid) await call(recordPayment,{
    tripId,bookingId:'original',amountMinor:paid,
    expectedPaidMinor:0,method:'cash',reference:'',
  });
  const cancel = {tripId,bookingId:'original',reason:'Test cancellation',
    expectedPaidMinor:paid};
  const refund = {tripId,bookingId:'original',expectedRefundMinor:paid,
    confirmedReturned:true,method:'cash',reference:''};
  return {tripId,trip,booking,cancel,refund};
}
test('Paid two-seat cancellation → rebooking → refund preserves new seats',
  async () => {
    const f=await fixture(320000);
    await call(cancelBooking,f.cancel);
    assert.equal((await f.trip.collection('seat_reservations').get()).size,0);
    let b=(await f.booking.get()).data();
    assert.equal(b.status,'cancelled');
    assert.equal(b.refundDueMinor,320000);
    assert.equal(b.refundStatus,'pending');
    assert.equal(b.paidMinor,320000);
    await call(bookSeats,{tripId:f.tripId,requestId:'new_customer',
      passengerName:'Next',phone:'0771234568',seats:[1,2]});
    await call(recordRefund,f.refund);
    await call(recordRefund,f.refund);
    await call(cancelBooking,f.cancel);
    b=(await f.booking.get()).data();
    assert.equal(b.refundStatus,'refunded');
    assert.equal(b.refundedMinor,320000);
    assert.equal(b.paidMinor,320000);
    assert.equal((await f.booking.collection('payments').get()).size,1);
    assert.equal((await f.booking.collection('refunds').get()).size,1);
    for(const doc of (await f.trip.collection('seat_reservations').get()).docs){
      assert.equal(doc.get('bookingId'),'new_customer');
    }
    await assert.rejects(call(bookSeats,{tripId:f.tripId,requestId:'original',
      passengerName:'Test',phone:'0771234567',seats:[1,2]}));
  });
test('Advance cancellation refunds only what was received', async () => {
  const f=await fixture(50000);
  await call(cancelBooking,f.cancel);
  await call(recordRefund,f.refund);
  const b=(await f.booking.get()).data();
  assert.equal(b.refundDueMinor,50000);
  assert.equal(b.refundedMinor,50000);
  assert.equal(b.totalMinor,320000);
});
test('Unpaid cancellation creates no refund liability', async () => {
  const f=await fixture();
  await call(cancelBooking,f.cancel);
  assert.equal((await f.booking.get()).get('refundStatus'),'not_required');
  await assert.rejects(call(recordRefund,{...f.refund,expectedRefundMinor:1}));
});
test('Concurrent identical refund retries record once', async () => {
  const f=await fixture(320000);
  await call(cancelBooking,f.cancel);
  await Promise.all([call(recordRefund,f.refund),call(recordRefund,f.refund)]);
  assert.equal((await f.booking.collection('refunds').get()).size,1);
  assert.equal((await f.booking.get()).get('refundedMinor'),320000);
});
test('Concurrent different refund details have one winner', async () => {
  const f=await fixture(320000);
  await call(cancelBooking,f.cancel);
  const results=await Promise.allSettled([
    call(recordRefund,f.refund),
    call(recordRefund,{...f.refund,method:'bank',reference:'REF2'}),
  ]);
  assert.equal(results.filter(r=>r.status==='fulfilled').length,1);
  assert.equal((await f.booking.collection('refunds').get()).size,1);
});
test('Payment/cancellation race never loses received money', async () => {
  const f=await fixture();
  const results=await Promise.allSettled([
    call(cancelBooking,f.cancel),
    call(recordPayment,{tripId:f.tripId,bookingId:'original',amountMinor:50000,
      expectedPaidMinor:0,method:'cash',reference:''}),
  ]);
  assert.equal(results.filter(r=>r.status==='fulfilled').length,1);
  const b=(await f.booking.get()).data();
  if(b.status==='cancelled'){
    assert.equal(b.paidMinor,0);
    assert.equal(b.refundDueMinor,0);
    assert.equal((await f.booking.collection('payments').get()).size,0);
  }else{
    assert.equal(b.paidMinor,50000);
    await call(cancelBooking,{...f.cancel,expectedPaidMinor:50000});
    assert.equal((await f.booking.get()).get('refundDueMinor'),50000);
  }
});
test('Cancellation with stale payment amount refuses without releasing seats',
  async () => {
    const f=await fixture(50000);
    await assert.rejects(call(cancelBooking,{...f.cancel,expectedPaidMinor:0}));
    assert.equal((await f.booking.get()).get('status'),'confirmed');
    assert.equal((await f.trip.collection('seat_reservations').get()).size,2);
  });
test('Wrong seat owner blocks entire cancellation', async () => {
  const f=await fixture(320000);
  await f.trip.collection('seat_reservations').doc('2')
    .update({bookingId:'someone_else'});
  await assert.rejects(call(cancelBooking,f.cancel));
  assert.equal((await f.booking.get()).get('status'),'confirmed');
  assert.equal((await f.trip.collection('seat_reservations').get()).size,2);
});
test('Owner authorization applies even to replayed refunds', async () => {
  const f=await fixture(320000);
  await call(cancelBooking,f.cancel);
  await call(recordRefund,f.refund);
  const inactive='inactive_'+suffix;
  await db.collection('staff').doc(inactive).set({active:false,role:'owner'});
  await assert.rejects(call(recordRefund,f.refund,inactive));
  await assert.rejects(recordRefund.run({data:f.refund}));
});
test('Refund may be recorded after departure; new payment remains blocked',
  async () => {
    const f=await fixture(50000);
    await call(cancelBooking,f.cancel);
    await f.trip.update({departureAt:Timestamp.fromMillis(Date.now()-60000)});
    await call(recordRefund,f.refund);
    await assert.rejects(call(recordPayment,{
      tripId:f.tripId,bookingId:'original',amountMinor:1,
      expectedPaidMinor:50000,method:'cash',reference:'',
    }));
    assert.equal((await f.booking.get()).get('paidMinor'),50000);
  });
test.after(async () => { await db.terminate(); });
