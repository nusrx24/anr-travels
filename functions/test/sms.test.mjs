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

test('Booking confirmed: one message with every seat; not a payment', () => {
  const t = text.confirmedText({...trip, passengerName: 'Fathima Rizna',
    totalMinor: 320000, paidMinor: 0});
  assert.equal(t, 'ANR Travels: Booking XYZ123 confirmed for Fathima ' +
    'Rizna. Eravur to Colombo, 8 Dec 2026, 10:00 PM. Seats 01 and 02. ' +
    'Total Rs. 3,200.00. No payment received yet.');
  assert.doesNotMatch(t, /http|www\.|localhost/i);
  const len = text.smsLength(t);
  assert.equal(len.encoding, 'gsm7');
  assert.equal(len.segments, 1);
  assert.match(text.confirmedText({...trip, passengerName: 'A',
    totalMinor: 100, paidMinor: 40}), /Received Rs\. 0\.40, balance Rs\. 0\.60/);
  assert.match(text.confirmedText({...trip, passengerName: 'A',
    totalMinor: 100, paidMinor: 100}), /received in full/);
});

test('Cancelled: refund OWED, clearly not yet returned', () => {
  const owed = text.cancelledText({...trip, refundOwedMinor: 100000});
  assert.match(owed, /is cancelled/);
  assert.match(owed, /Refund owed to you: Rs\. 1,000\.00 \(not yet returned\)/);
  const none = text.cancelledText({...trip, refundOwedMinor: 0});
  assert.match(none, /no refund is due/);
  assert.doesNotMatch(none, /owed/);
});

test('Refund recorded: amount RETURNED and what is still owed', () => {
  const part = text.refundText({company: 'ANR Travels', ref: 'XYZ123',
    amountMinor: 100000, method: 'cash', recordedAtMs: departure,
    remainingMinor: 220000});
  assert.equal(part, 'ANR Travels: Refund of Rs. 1,000.00 for booking ' +
    'XYZ123 recorded as returned to you in cash on 8 Dec 2026, 10:00 PM. ' +
    'Still owed: Rs. 2,200.00.');
  const full = text.refundText({company: 'ANR Travels', ref: 'XYZ123',
    amountMinor: 220000, method: 'bank', recordedAtMs: departure,
    remainingMinor: 0});
  assert.match(full, /by bank transfer/);
  assert.match(full, /Your refund is complete\./);
});

test('A Tamil/Sinhala NAME alone does not make the SMS Unicode (it is on ' +
  'the customer page)', () => {
  for (const name of ['சுரேஷ் குமார்', 'නිමල් පෙරේරා']) {
    const t = text.confirmedText({...trip, passengerName: name,
      totalMinor: 320000, paidMinor: 0});
    assert.doesNotMatch(t, new RegExp(name));
    assert.equal(text.smsLength(t).encoding, 'gsm7');
    assert.match(t, /^ANR Travels: Booking XYZ123 confirmed\. /);
  }
  assert.match(text.confirmedText({...trip, passengerName: 'Fathima Rizna',
    totalMinor: 1, paidMinor: 0}), /confirmed for Fathima Rizna\./);
});

test('Unicode is detected and estimated, never assumed to be one SMS', () => {
  // A Tamil ROUTE name needs Unicode; the name then stays in as well.
  const tamil = text.confirmedText({...trip, routeName: 'ஏறாவூர் → கொழும்பு',
    passengerName: 'சுரேஷ் குமார்', totalMinor: 320000, paidMinor: 0});
  assert.match(tamil, /சுரேஷ் குமார்/);
  const len = text.smsLength(tamil);
  assert.equal(len.encoding, 'unicode');
  assert.equal(len.units, tamil.length);
  assert.ok(len.segments >= 2, 'Unicode takes more than one SMS here');
  assert.ok(text.withinProviderLimit(tamil));
  assert.equal(text.smsLength('x'.repeat(160)).segments, 1);
  assert.equal(text.smsLength('x'.repeat(161)).segments, 2);
  assert.equal(text.smsLength('x'.repeat(306)).segments, 2);
  assert.equal(text.smsLength('€'.repeat(80)).units, 160); // 2 each
  assert.equal(text.smsLength('ஆ'.repeat(70)).segments, 1);
  assert.equal(text.smsLength('ஆ'.repeat(71)).segments, 2);
});

test('Long Unicode messages are shortened to fit the provider limit', () => {
  const seats = Array.from({length: 20}, (_, i) => i + 1);
  const t = text.confirmedText({...trip, seats,
    routeName: 'ஏறாவூர் → கொழும்பு '.repeat(4),
    passengerName: 'சுரேஷ் குமார் '.repeat(6), totalMinor: 3200000,
    paidMinor: 0});
  assert.ok(text.withinProviderLimit(t), `${t.length} units`);
  assert.match(t, /20 seats/);
  assert.match(t, /Booking XYZ123 confirmed/);
  assert.match(t, /Rs\. 32,000\.00/);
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
    assert.equal(realRequests, 0);
  });
