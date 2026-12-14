// SIMULATED ONLY: no test here makes a network request. The real fetch is
// replaced so that any accidental request fails the test run.
import test from 'node:test';
import assert from 'node:assert/strict';
let realRequests = 0;
globalThis.fetch = async () => {
  realRequests++;
  throw new Error('Network requests are not allowed in tests.');
};
const text = await import('../lib/sms_text.js');
const {readSmsConfig, maskedSummary} = await import('../lib/sms_config.js');
const {simulatedProvider, notifyLkProvider, classifyNetworkError,
  classifyRefusal, classifyAnswer, safeDetail, notifyLkAccount,
  NOTIFY_SEND_URL}
  = await import('../lib/sms_provider.js');

const departure = Date.parse('2026-12-08T16:30:00Z'); // 10:00 PM in Sri Lanka
const trip = {company: 'ANR Travels', ref: 'XYZ123',
  routeName: 'Eravur → Colombo', departureMs: departure, seats: [1, 2]};

test('Rupees, Sri Lankan times and seats are formatted like the app', () => {
  assert.equal(text.formatRupees(320000), 'Rs. 3,200.00');
  assert.equal(text.formatRupees(5), 'Rs. 0.05');
  assert.equal(text.formatRupees(123456789), 'Rs. 1,234,567.89');
  assert.equal(text.sriLankaTime(departure), '8 Dec 2026, 10:00 PM');
  assert.equal(text.sriLankaTime(Date.parse('2026-12-07T18:30:00Z')),
    '8 Dec 2026, 12:00 AM');
  assert.equal(text.seatText([5]), 'Seat 05');
  assert.equal(text.seatText([1, 2, 55]), 'Seats 01, 02 and 55');
  assert.equal(text.seatText([1, 2, 55], true), '3 seats');
});

const RULE = '------------------------------';
const LINK = 'https://tinyurl.com/abc123xy';
// 10 Dec 2026, 7:30 PM in Sri Lanka = 14:00 UTC.
const ex = {company: 'ANR Travels', ref: 'ABC123',
  routeName: 'Eravur → Colombo', departureMs: Date.parse('2026-12-10T14:00:00Z'),
  seats: [50, 51], link: LINK};
const on8Dec = Date.parse('2026-12-08T06:00:00Z'); // 11:30 AM, 8 Dec
const parts = (t) => {
  const len = text.smsLength(t);
  return {len, expected: len.encoding === 'gsm7' ?
    (len.units <= 160 ? 1 : Math.ceil(len.units / 153)) :
    (len.units <= 70 ? 1 : Math.ceil(len.units / 67))};
};

test('Booking confirmed: the agreed ANR layout, all seats, not a receipt',
  () => {
    const t = text.confirmedText({...ex, totalMinor: 200000, paidMinor: 0,
      bookingsPhone: '077 93 93 967 / 076 01 62 610'});
    assert.equal(t, ['Booking Confirmed!',
      'Thank you for choosing ANR Travels',
      'Ref: ABC123', 'Route: Eravur to Colombo',
      'Date: 2026-12-10', 'Departure: Eravur @ 7:30 PM',
      'Seat No: 50, 51', 'Booking Total: Rs. 2,000.00',
      'Amount Paid: Rs. 0.00', 'Balance Due: Rs. 2,000.00',
      'Please arrive 15 mins before departure.',
      'View your booking:', LINK, '',
      'Hotlines:', '077 93 93 967', '076 01 62 610'].join('\n'));
    assert.doesNotMatch(t, /receipt/i);
    const {len, expected} = parts(t);
    assert.equal(len.encoding, 'gsm7');
    assert.equal(len.segments, expected);
    assert.ok(len.segments >= 2, 'detailed messages take several parts');
    // No booking phone configured: Hotlines block is left out, never invented.
    assert.doesNotMatch(text.confirmedText({...ex, totalMinor: 1,
      paidMinor: 0}), /Hotlines:|Bookings:/);
  });

test('Payment received: THIS payment, total received so far and balance',
  () => {
    const t = text.paymentText({...ex, amountMinor: 50000, method: 'cash',
      receivedAtMs: on8Dec, totalMinor: 200000, totalReceivedMinor: 150000});
    assert.equal(t, ['Payment Received!',
      'Thank you for choosing ANR Travels',
      'Ref: ABC123', 'Route: Eravur to Colombo',
      'Date: 2026-12-10', 'Departure: Eravur @ 7:30 PM',
      'Seat No: 50, 51', 'Amount Received: Rs. 500.00',
      'Paid On: 8 Dec 2026', 'Method: CASH',
      'Booking Total: Rs. 2,000.00', 'Total Received: Rs. 1,500.00',
      'Balance Due: Rs. 500.00',
      'View your receipt:', LINK].join('\n'));
    assert.equal(parts(t).len.segments, parts(t).expected);
    const bank = text.paymentText({...ex, amountMinor: 200000,
      method: 'bank', receivedAtMs: on8Dec, totalMinor: 200000,
      totalReceivedMinor: 200000});
    assert.match(bank, /Method: BANK TRANSFER\nBooking Total: Rs\. 2,000\.00/);
    assert.match(bank, /Balance Due: Rs\. 0\.00/);
  });

test('Optional earlier payments: at most 3, off unless given', () => {
  const earlier = [1, 2, 3, 4].map((d) => ({atMs: Date.parse(
    `2026-12-0${d}T06:00:00Z`), amountMinor: d * 10000, method: 'cash'}))
    .reverse();
  const t = text.paymentText({...ex, amountMinor: 50000, method: 'bank',
    receivedAtMs: on8Dec, totalMinor: 200000, totalReceivedMinor: 150000,
    earlier});
  assert.match(t, /Balance Due: Rs\. 500\.00\nEarlier payments:\n4 Dec 2026: Rs\. 400\.00 CASH\n3 Dec 2026: Rs\. 300\.00 CASH\n2 Dec 2026: Rs\. 200\.00 CASH\nView your receipt:/);
  assert.doesNotMatch(t, /1 Dec 2026/);
  assert.doesNotMatch(text.paymentText({...ex, amountMinor: 1,
    method: 'cash', receivedAtMs: on8Dec, totalMinor: 2,
    totalReceivedMinor: 1}), /Earlier payments/);
});

test('Cancelled: seats released and refund OWED (not returned)', () => {
  const t = text.cancelledText({...ex, paidMinor: 150000,
    refundOwedMinor: 150000});
  assert.equal(t, ['Booking Cancelled', 'ANR Travels',
    'Ref: ABC123', 'Route: Eravur to Colombo',
    'Date: 2026-12-10', 'Departure: Eravur @ 7:30 PM',
    'Seats Released: 50, 51', 'Amount Paid: Rs. 1,500.00',
    'Refund Owed: Rs. 1,500.00 (not yet returned)',
    'View your booking:', LINK].join('\n'));
  const none = text.cancelledText({...ex, paidMinor: 0, refundOwedMinor: 0});
  assert.match(none, /Refund: none due \(nothing was paid\)/);
  assert.doesNotMatch(none, /Owed|Returned|Please arrive/);
});

test('Refund recorded: returned THIS time, total returned, still owed', () => {
  const part = text.refundText({company: 'ANR Travels', ref: 'ABC123',
    amountMinor: 50000, method: 'cash', recordedAtMs: on8Dec,
    totalReturnedMinor: 100000, remainingMinor: 50000, link: LINK});
  assert.equal(part, ['Refund Recorded', 'ANR Travels',
    'Ref: ABC123', 'Refund Returned: Rs. 500.00', 'Date: 8 Dec 2026',
    'Method: CASH', 'Total Returned: Rs. 1,000.00',
    'Refund Still Owed: Rs. 500.00', 'View your booking:', LINK].join('\n'));
  const full = text.refundText({company: 'ANR Travels', ref: 'ABC123',
    amountMinor: 50000, method: 'bank', recordedAtMs: on8Dec,
    totalReturnedMinor: 150000, remainingMinor: 0, link: LINK});
  assert.match(full, /Method: BANK TRANSFER/);
  assert.match(full, /Total Returned: Rs\. 1,500\.00\nRefund complete: nothing more owed/);
  assert.doesNotMatch(full, /Still Owed/);
});

test('Every message ends with Hotlines block when set; omitted when blank',
  () => {
    const bookingsPhone = '077 93 93 967\n076 01 62 610';
    const at = {amountMinor: 50000, method: 'cash'};
    const all = {
      confirmed: text.confirmedText({...ex, bookingsPhone, totalMinor: 200000,
        paidMinor: 0}),
      payment: text.paymentText({...ex, ...at, bookingsPhone,
        receivedAtMs: on8Dec, totalMinor: 200000, totalReceivedMinor: 150000}),
      cancelled: text.cancelledText({...ex, bookingsPhone, paidMinor: 150000,
        refundOwedMinor: 150000}),
      refund: text.refundText({company: 'ANR Travels', ref: 'ABC123', ...at,
        bookingsPhone, recordedAtMs: on8Dec, totalReturnedMinor: 100000,
        remainingMinor: 50000, link: LINK}),
    };
    const suffix = `${LINK}\n\nHotlines:\n077 93 93 967\n076 01 62 610`;
    for (const [kind, t] of Object.entries(all)) {
      assert.ok(t.endsWith(suffix), kind);
      const len = text.smsLength(t);
      assert.equal(len.encoding, 'gsm7', kind);
      assert.ok(text.withinProviderLimit(t), kind);
      assert.equal(len.segments, parts(t).expected, kind);
    }
    for (const t of [text.paymentText({...ex, ...at, receivedAtMs: on8Dec,
      totalMinor: 1, totalReceivedMinor: 1}), text.refundText({company: 'A',
      ref: 'R', ...at, recordedAtMs: 0, totalReturnedMinor: 1,
      remainingMinor: 0})]) {
      assert.doesNotMatch(t, /Hotlines:|Bookings:/);
    }
  });

test('Unicode route: left out rather than exceed the provider limit; ' +
  'amounts and the link are never cut', () => {
  const tamil = text.paymentText({...ex, routeName: 'ஏறாவூர் → கொழும்பு',
    amountMinor: 50000, method: 'cash', receivedAtMs: on8Dec,
    totalMinor: 200000, totalReceivedMinor: 150000});
  const {len, expected} = parts(tamil);
  assert.equal(len.segments, expected);
  assert.ok(text.withinProviderLimit(tamil));
  assert.doesNotMatch(tamil, /Route:/);
  for (const must of ['Ref: ABC123', 'Seat No: 50, 51',
    'Amount Received: Rs. 500.00', 'Total Received: Rs. 1,500.00',
    'Balance Due: Rs. 500.00', 'View your receipt:\n' + LINK]) {
    assert.ok(tamil.includes(must), must);
  }
  const long = text.confirmedText({...ex,
    routeName: 'ஏறாவூர் → கொழும்பு '.repeat(8), totalMinor: 3200000,
    paidMinor: 0, seats: Array.from({length: 20}, (_, i) => i + 1)});
  assert.ok(text.withinProviderLimit(long));
  assert.match(long, /Booking Total: Rs\. 32,000\.00/);
  assert.ok(long.endsWith(LINK));
  assert.equal(text.smsLength('x'.repeat(160)).segments, 1);
  assert.equal(text.smsLength('x'.repeat(161)).segments, 2);
  assert.equal(text.smsLength('x'.repeat(306)).segments, 2);
  assert.equal(text.smsLength('€'.repeat(80)).units, 160); // 2 each
  assert.equal(text.smsLength('ஆ'.repeat(70)).segments, 1);
  assert.equal(text.smsLength('ஆ'.repeat(71)).segments, 2);
});

test('Typographic characters do not force Unicode', () => {
  assert.equal(text.plainText('Eravur → Colombo – “Express”…'),
    'Eravur to Colombo - "Express"...');
  const odd = String.fromCharCode(0, 0x200b, 0x2028);
  assert.equal(text.plainText(`a${odd[0]}b${odd[1]}c${odd[2]}d`), 'a b c d');
});

test('Phone numbers: provider format, mobile only, masked', () => {
  assert.equal(text.providerNumber('+94771234567'), '94771234567');
  assert.equal(text.providerNumber('0771234567'), '94771234567');
  assert.equal(text.providerNumber('12345'), null);
  assert.equal(text.isSriLankanMobile('94771234567'), true);
  assert.equal(text.isSriLankanMobile('94112345678'), false); // landline
  assert.equal(text.maskPhone('+94771234567'), '+94 77 *** 4567');
});

test('Settings default to simulated; anything odd is safe', () => {
  const none = readSmsConfig({}, {});
  assert.equal(none.mode, 'simulated');
  assert.equal(none.senderId, 'NotifyDEMO');
  assert.equal(none.dailyLimit, 5);
  assert.equal(none.credentials, null);
  assert.equal(readSmsConfig({SMS_MODE: 'live'}, {}).mode, 'invalid');
  assert.equal(readSmsConfig({SMS_MODE: ' TEST '}, {}).mode, 'test');
  assert.equal(readSmsConfig({SMS_TEST_DAILY_LIMIT: '500'}, {}).dailyLimit,
    5);
  assert.equal(readSmsConfig({SMS_TEST_DAILY_LIMIT: '3'}, {}).dailyLimit, 3);
  assert.equal(readSmsConfig({}, {userId: 'not-set', apiKey: 'k'})
    .credentials, null);
  const c = readSmsConfig({SMS_MODE: 'test'}, {userId: 'u1', apiKey: 'k1',
    recipients: '0771234567, +94 71 765 4321;0112345678;junk'});
  assert.deepEqual(c.allowlist, ['94771234567', '94717654321']);
  assert.equal(c.ignoredAllowlistEntries, 2);
  const shown = JSON.stringify(maskedSummary(c));
  assert.doesNotMatch(shown, /k1|u1|771234567|717654321/);
  assert.match(shown, /\+94 77 \*\*\* 4567/);
  assert.equal(readSmsConfig({SMS_SENDER_ID: 'Way too long name'}, {})
    .senderIdValid, false);
});

test('Production has its own daily limit: 10 by default, at most 200', () => {
  const live = (env) => readSmsConfig({SMS_MODE: 'production', ...env}, {});
  assert.equal(live({}).mode, 'production');
  assert.equal(live({}).dailyLimit, 10);
  assert.equal(live({SMS_DAILY_LIMIT: '25'}).dailyLimit, 25);
  // The test limit never applies to customers, and the other way round.
  assert.equal(live({SMS_TEST_DAILY_LIMIT: '3'}).dailyLimit, 10);
  assert.equal(readSmsConfig({SMS_MODE: 'test', SMS_DAILY_LIMIT: '50'}, {})
    .dailyLimit, 5);
  for (const bad of ['0', '-1', '201', '2.5', 'ten']) {
    assert.equal(live({SMS_DAILY_LIMIT: bad}).dailyLimit, 10, bad);
  }
  assert.equal(maskedSummary(live({})).productionEnabled, true);
  assert.equal(maskedSummary(readSmsConfig({}, {})).productionEnabled, false);
});

test('Simulated provider never uses the network', async () => {
  const p = simulatedProvider();
  const ok = await p.send({to: '94771234567', text: 'x', unicode: false});
  assert.equal(ok.result, 'accepted');
  assert.match(ok.providerRef, /^SIM-/);
  assert.equal((await p.send({to: '94770000001', text: 'x'})).code,
    'invalid_number');
  assert.equal((await p.send({to: '94770000002', text: 'x'})).code,
    'insufficient_credit');
  assert.equal((await p.send({to: '94770000003', text: 'x'})).result,
    'retry');
  assert.equal((await p.send({to: '94770000004', text: 'x'})).result,
    'unknown');
  assert.equal(realRequests, 0);
});

/**
 * A stand-in for fetch that records requests and answers as told.
 * @param {Function} answer (url, init) => response or throws.
 * @return {Object} Fake fetch and its calls.
 */
function fakeFetch(answer) {
  const calls = [];
  return {calls, fetchFn: async (url, init) => {
    calls.push({url, init});
    return answer(url, init);
  }};
}
const reply = (status, body) => ({status,
  text: async () => typeof body === 'string' ? body : JSON.stringify(body)});
const send = (fetchFn, unicode = false) => notifyLkProvider({userId: 'u1',
  apiKey: 'secret-key', senderId: 'NotifyDEMO', fetchFn})
  .send({to: '94771234567', text: 'Hello', unicode});

test('Notify.lk request: documented parameters, POST body, no secret in URL',
  async () => {
    const f = fakeFetch(() => reply(200, {status: 'success', data: 'Sent'}));
    const result = await send(f.fetchFn, true);
    assert.deepEqual(result, {result: 'accepted', providerRef: null});
    assert.equal(f.calls.length, 1);
    const {url, init} = f.calls[0];
    assert.equal(url, NOTIFY_SEND_URL);
    assert.doesNotMatch(url, /secret-key|u1/);
    assert.equal(init.method, 'POST');
    assert.equal(init.redirect, 'manual');
    const body = Object.fromEntries(init.body);
    assert.deepEqual(body, {user_id: 'u1', api_key: 'secret-key',
      sender_id: 'NotifyDEMO', to: '94771234567', message: 'Hello',
      type: 'unicode'});
    await send(f.fetchFn, false);
    assert.equal(f.calls[1].init.body.has('type'), false);
  });

test('Notify.lk outcomes: accepted is never "delivered"; lost answers are ' +
  'unknown; only clear failures retry', async () => {
  const cases = [
    [() => reply(200, {status: 'success', data: 'Sent'}), 'accepted'],
    [() => reply(200, {status: 'error', message: 'Invalid number'}),
      'failed', 'invalid_number'],
    [() => reply(200, {status: 'error', message: 'Insufficient balance'}),
      'failed', 'insufficient_credit'],
    [() => reply(200, {status: 'error', message: 'Sender ID not approved'}),
      'failed', 'sender_id_rejected'],
    [() => reply(302, 'redirect'), 'unknown', 'http_302'],
    [() => reply(429, 'slow down'), 'retry', 'rate_limited'],
    // Not established as "not taken": never retried automatically.
    [() => reply(503, 'maintenance'), 'unknown', 'http_503'],
    [() => reply(200, {status: 'error', message: 'Too many requests'}),
      'failed', 'provider_rejected'],
    [() => reply(400, 'Bad request'), 'unknown', 'unreadable_response'],
    [() => reply(200, {}), 'unknown', 'unrecognized_response'],
    [() => reply(200, {status: 'queued'}), 'unknown', 'unrecognized_response'],
    [() => reply(200, ['Sent']), 'unknown', 'unrecognized_response'],
    [() => reply(400, {status: 'success'}), 'unknown', 'http_400'],
    [() => reply(401, {status: 'error'}), 'failed', 'provider_auth'],
    [() => reply(500, 'oops'), 'unknown', 'http_500'],
    [() => reply(504, 'gateway'), 'unknown', 'http_504'],
    [() => reply(200, '<html>'), 'unknown', 'unreadable_response'],
    [() => ({status: 200, text: async () => {
      throw new Error('socket closed');
    }}), 'unknown', 'response_lost'],
    [() => {
      throw Object.assign(new Error('t'), {name: 'TimeoutError'});
    }, 'unknown', 'timeout'],
    [() => {
      throw Object.assign(new TypeError('fetch failed'),
        {cause: {code: 'ECONNREFUSED'}});
    }, 'retry', 'network_unreachable'],
    [() => {
      throw Object.assign(new TypeError('fetch failed'),
        {cause: {code: 'ECONNRESET'}});
    }, 'unknown', 'connection_lost'],
  ];
  for (const [answer, result, code] of cases) {
    const outcome = await send(fakeFetch(answer).fetchFn);
    assert.equal(outcome.result, result, JSON.stringify(outcome));
    if (code) assert.equal(outcome.code, code);
    assert.notEqual(outcome.result, 'delivered');
  }
});

test('Only HTTP 429 or a connection that was never made can retry', () => {
  const bodies = ['', 'x', '{}', '{"status":"success"}', '{"status":"error"}',
    '{"status":"error","message":"Too many requests, try again"}',
    '{"status":"queued"}', '[]', 'null'];
  for (let status = 100; status < 600; status++) {
    for (const body of bodies) {
      const outcome = classifyAnswer(status, body);
      if (outcome.result === 'retry') {
        assert.equal(status, 429, `${status} ${body}`);
      }
      if (outcome.result === 'accepted') {
        assert.ok(status >= 200 && status < 300, `${status} ${body}`);
        assert.equal(body, '{"status":"success"}');
      }
    }
  }
  for (const code of ['ECONNRESET', 'EPIPE', 'UND_ERR_SOCKET',
    'UND_ERR_HEADERS_TIMEOUT', 'UND_ERR_BODY_TIMEOUT', undefined]) {
    assert.equal(classifyNetworkError(Object.assign(new TypeError('f'),
      {cause: {code}})).result, 'unknown', String(code));
  }
});

test('Provider details for logs hide numbers and keys', () => {
  assert.equal(safeDetail('to 94771234567 failed'), 'to ##### failed');
  assert.match(safeDetail('key abcdefghijklmnopqrstuvwxyz123'), /\[hidden\]/);
  // Refusal wording only picks the explanation; it never causes a retry.
  for (const words of ['Too many requests', 'Insufficient balance',
    'Invalid number', 'try again later', 'unknown problem']) {
    assert.equal(classifyRefusal({status: 'error', message: words}).result,
      'failed', words);
  }
  assert.equal(classifyNetworkError({name: 'AbortError'}).result, 'unknown');
});

test('Account status asks Notify.lk only for status (no message)',
  async () => {
    const f = fakeFetch(() => reply(200, {status: 'success',
      data: {active: true, acc_balance: 3500}}));
    assert.deepEqual(await notifyLkAccount({userId: 'u', apiKey: 'k',
      fetchFn: f.fetchFn}), {ok: true, active: true, balance: 3500});
    assert.match(f.calls[0].url, /\/api\/v1\/status\?/);
    assert.equal(f.calls[0].init.method, 'GET');
    assert.equal(f.calls[0].init.redirect, 'manual');
    const redir = fakeFetch(() => reply(302, ''));
    assert.equal((await notifyLkAccount({userId: 'u', apiKey: 'k',
      fetchFn: redir.fetchFn})).ok, false);
    assert.equal(realRequests, 0);
  });

test('Boarding stand, estimated time, bus, conductor & arrival in SMS',
  () => {
    const boardingMs = Date.UTC(2026, 11, 10, 14, 15); // 7:45 PM Sri Lanka
    const arrivalMs = Date.UTC(2026, 11, 10, 23, 30); // 5:00 AM next day
    const t = text.confirmedText({
      ...ex,
      origin: 'Eravur',
      destination: 'Colombo',
      arrivalMs,
      busRegistration: 'NJ-5252',
      busIsAc: false,
      conductorPhone: '+94778775252',
      boardingPoint: 'Chenkalady Stand',
      boardingTimeMs: boardingMs,
      dropOffPoint: 'Colombo Fort',
      bookingsPhone: '0772 373979 / 0777776697',
      totalMinor: 300000,
      paidMinor: 0,
    });
    assert.match(t, /Bus: NJ-5252 \(Non-AC\)/);
    assert.match(t, /Date: 2026-12-10/);
    assert.match(t, /Departure: Eravur @ 7:30 PM/);
    assert.match(t, /Boarding: Chenkalady Stand @ Est\. 7:45 PM/);
    assert.match(t, /Arrival: Colombo @ 5:00 AM/);
    assert.match(t, /Drop-off: Colombo Fort/);
    assert.match(t, /Conductor No:\n0778775252/);
    assert.match(t,
      /If conductor unreachable, call ANR:\n0772 373979\n0777776697/);
    assert.ok(text.withinProviderLimit(t));

    // Midnight-crossing boarding uses passenger's actual boarding date.
    const lateOriginMs = Date.UTC(2026, 11, 10, 18, 25); // 11:55 PM Dec 10
    const nextDayStandMs = Date.UTC(2026, 11, 10, 18, 45); // 12:15 AM Dec 11
    const overnight = text.confirmedText({
      ...ex,
      departureMs: lateOriginMs,
      boardingPoint: 'Valachchenai',
      boardingTimeMs: nextDayStandMs,
      totalMinor: 300000,
      paidMinor: 0,
    });
    assert.match(overnight, /Date: 2026-12-11\nDeparture: Eravur @ 2026-12-10 11:55 PM\nBoarding: Valachchenai @ Est\. 12:15 AM/);

    // tripSmsDetails extracts normalized trip + booking stand fields once.
    const extracted = text.tripSmsDetails({
      route: {name: 'Eravur to Colombo', stops: ['Eravur', 'Colombo']},
      bus: {registration: 'NC-1234', isAc: true, conductorPhone: '+94771112233'},
      departureAt: Date.UTC(2026, 11, 10, 14, 0),
      arrivalAt: arrivalMs,
    }, {
      boardingPoint: 'Eravur',
      boardingTimeAt: Date.UTC(2026, 11, 10, 14, 0),
      dropOffPoint: 'Colombo',
    });
    assert.equal(extracted.busRegistration, 'NC-1234');
    assert.equal(extracted.busIsAc, true);
    assert.equal(extracted.conductorPhone, '0771112233');
    // Same-as-origin stand at origin time does not print redundant Boarding line.
    const deduped = text.confirmedText({
      ...ex, ...extracted, ref: 'DEDUP1', totalMinor: 160000, paidMinor: 0,
    });
    assert.doesNotMatch(deduped, /Boarding:|Drop-off:/);
  });
