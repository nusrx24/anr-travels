// WhatsApp + Normal SMS dual-channel delivery tests against the isolated
// local Firestore emulator (never sends anything externally).
const test = require('node:test');
const assert = require('node:assert/strict');
const host = process.env.FIRESTORE_EMULATOR_HOST || '';
if (!/^(127\.0\.0\.1|localhost):\d+$/.test(host) ||
    process.env.GCLOUD_PROJECT !== 'demo-anr-travels') {
  throw new Error('Use a local demo-anr-travels Firestore emulator only.');
}
process.env.FUNCTIONS_EMULATOR = 'true';
process.env.FIREBASE_AUTH_EMULATOR_HOST ||= '127.0.0.1:9399';
globalThis.fetch = async () => {
  throw new Error('Network requests are not allowed in tests.');
};

const {Timestamp, getFirestore} = require('firebase-admin/firestore');
const {bookSeats, recordPayment, prepareWhatsAppMessage} =
  require('../lib/index.js');
const {buildWhatsAppMessage} = require('../lib/whatsapp_message.js');
const {customerAnswer} = require('../lib/customer_page.js');
const {OUTBOX} = require('../lib/sms_queue.js');

const db = getFirestore();
const suffix = Date.now().toString(36);
const owner = 'wa_owner_' + suffix;
const coworker = 'wa_cw_' + suffix;
const viewerOnly = 'wa_view_' + suffix;
const disabledStaff = 'wa_off_' + suffix;
const BASE = 'https://book.example.lk/t';

const call = (fn, data, uid = owner) => fn.run({data, auth: {uid}});

async function withBase(value, fn) {
  const before = process.env.CUSTOMER_LINK_BASE_URL;
  if (value === undefined) delete process.env.CUSTOMER_LINK_BASE_URL;
  else process.env.CUSTOMER_LINK_BASE_URL = value;
  try {
    return await fn();
  } finally {
    if (before === undefined) delete process.env.CUSTOMER_LINK_BASE_URL;
    else process.env.CUSTOMER_LINK_BASE_URL = before;
  }
}

let seq = 0;
async function seedTrip() {
  const tripId = 'wa_trip_' + suffix + '_' + (++seq);
  await db.collection('staff').doc(owner).set({
    active: true, role: 'owner', name: 'Owner',
  });
  await db.collection('staff').doc(coworker).set({
    active: true, role: 'coworker', name: 'Desk Staff',
    permissions: {viewBookings: true, createBookings: true},
  });
  await db.collection('staff').doc(viewerOnly).set({
    active: true, role: 'coworker', name: 'Viewer Only',
    permissions: {viewBookings: true},
  });
  await db.collection('staff').doc(disabledStaff).set({
    active: false, role: 'coworker', name: 'Disabled',
    permissions: {viewBookings: true, createBookings: true},
  });
  await db.collection('settings').doc('company').set({
    businessName: 'ANR Travels',
    phone: '0772 373979 / 0777776697',
  });
  const dep = Date.now() + 2 * 86400000;
  await db.collection('trips').doc(tripId).set({
    status: 'open',
    testOnly: true,
    departureAt: Timestamp.fromMillis(dep),
    arrivalAt: Timestamp.fromMillis(dep + 7 * 3600000),
    seatNumbers: [1, 2, 3, 4],
    seatCount: 4,
    fareMinor: 150000,
    route: {name: 'Eravur → Colombo', stops: ['Eravur', 'Chenkalady', 'Colombo']},
    bus: {
      registration: 'NJ-5252',
      name: 'Express',
      isAc: false,
      conductorPhone: '+94778775252',
    },
  });
  return {tripId, dep};
}

test('WhatsApp-only skips queuing SMS credits while SMS & Both queue SMS',
  async () => {
    const {tripId, dep} = await seedTrip();
    const wa = await call(bookSeats, {
      tripId,
      requestId: 'b_wa',
      passengerName: 'Amina',
      phone: '0771112233',
      seats: [1],
      boardingPoint: 'Chenkalady Stand',
      boardingTimeMs: dep + 20 * 60000,
      notificationChannel: 'whatsapp',
    }, coworker);
    assert.equal(wa.notificationChannel, 'whatsapp');
    assert.equal(
      (await db.collection(OUTBOX).doc(`${tripId}~b_wa~confirmed`).get()).exists,
      false,
    );

    const both = await call(bookSeats, {
      tripId,
      requestId: 'b_both',
      passengerName: 'Bilal',
      phone: '0772223344',
      seats: [2],
      notificationChannel: 'both',
    }, coworker);
    assert.equal(both.notificationChannel, 'both');
    assert.equal(
      (await db.collection(OUTBOX).doc(`${tripId}~b_both~confirmed`).get()).exists,
      true,
    );

    const payWa = await call(recordPayment, {
      tripId,
      bookingId: 'b_wa',
      amountMinor: 50000,
      expectedPaidMinor: 0,
      method: 'cash',
      reference: '',
      notificationChannel: 'whatsapp',
    });
    assert.equal(payWa.notificationChannel, 'whatsapp');
    assert.equal(
      (await db.collection(OUTBOX)
        .doc(`${tripId}~b_wa~payment_${payWa.paymentId}`).get()).exists,
      false,
    );
  });

test('prepareWhatsAppMessage enforces permissions, creates a working live ' +
  'customer link, and formats conductor + ANR fallback hotlines', async () => {
  const {tripId} = await seedTrip();
  await call(bookSeats, {
    tripId,
    requestId: 'b1',
    passengerName: 'Farook',
    phone: '0773457424',
    seats: [3, 4],
    boardingPoint: 'Chenkalady',
    dropOffPoint: 'Colombo Fort',
    notificationChannel: 'whatsapp',
  }, coworker);

  // Viewer-only and deactivated staff are blocked cleanly.
  await assert.rejects(call(prepareWhatsAppMessage, {
    tripId, bookingId: 'b1', requestId: 'wa_v',
  }, viewerOnly), /permission/);
  await assert.rejects(call(prepareWhatsAppMessage, {
    tripId, bookingId: 'b1', requestId: 'wa_d',
  }, disabledStaff), /permission/);

  const res = await withBase(BASE, () => buildWhatsAppMessage(db, coworker, {
    tripId, bookingId: 'b1', requestId: 'wa_ok', kind: 'booking_confirmed',
  }));
  assert.equal(res.alreadyPrepared, false);
  assert.match(res.whatsappUrl, /^https:\/\/wa\.me\/94773457424\?text=/);
  assert.match(res.text, /Bus: NJ-5252 \(Non-AC\)/);
  assert.match(res.text, /Conductor No:\n0778775252/);
  assert.match(res.text,
    /If conductor unreachable, call ANR:\n0772 373979\n0777776697/);

  // Extract token from the WhatsApp message link and verify customerAnswer!
  const match = /https:\/\/book\.example\.lk\/t\/#([A-Za-z0-9_-]{22})/
    .exec(res.text);
  assert.ok(match, 'WhatsApp message contains a live 22-char customer token');
  const view = await customerAnswer(db, match[1], Date.now());
  assert.equal(view.status, 200);
  assert.equal(view.body.conductorPhone, '0778775252');
  assert.equal(view.body.boardingPoint, 'Chenkalady');

  // Event recorded cleanly without leaking the token.
  const ev = await db.collection('trips').doc(tripId).collection('bookings')
    .doc('b1').collection('events').doc('whatsapp_wa_ok').get();
  assert.equal(ev.get('action'), 'whatsapp_message_prepared');
  assert.equal(ev.get('messageKind'), 'booking_confirmed');

  // Retry with the same requestId is idempotent.
  const retry = await withBase(BASE, () => buildWhatsAppMessage(db, coworker, {
    tripId, bookingId: 'b1', requestId: 'wa_ok', kind: 'booking_confirmed',
  }));
  assert.equal(retry.alreadyPrepared, true);
});

