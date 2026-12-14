import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
const link = await import('../lib/customer_link.js');
const {customerView} = await import('../lib/customer_view.js');
const {pageHtml} = await import('../lib/customer_page_html.js');
const text = await import('../lib/sms_text.js');

test('Tokens: 128-bit random, URL-safe, never the booking reference', () => {
  const seen = new Set();
  for (let i = 0; i < 2000; i++) {
    const t = link.newToken();
    assert.match(t, link.TOKEN_PATTERN);
    seen.add(t);
  }
  assert.equal(seen.size, 2000);
  const t = link.newToken();
  assert.equal(link.tokenHash(t).length, 64);
  assert.notEqual(link.tokenHash(t), t);
  assert.equal(link.LINK_MARK.length, 22);
  assert.match(link.LINK_MARK, /^[@A-Z]+$/); // standard SMS characters
});

test('Public address: HTTPS on a public host for real messages; local ' +
  'only when simulated; never a placeholder', () => {
  assert.deepEqual(link.linkBase('https://book.example.lk/t/', 'test'),
    {base: 'https://book.example.lk/t', problem: null});
  assert.equal(link.linkBase(undefined, 'test').problem, 'not_configured');
  assert.equal(link.linkBase('  ', 'simulated').problem, 'not_configured');
  for (const bad of ['http://book.example.lk/t', 'ftp://x.lk/t']) {
    assert.equal(link.linkBase(bad, 'test').problem, 'https_required');
  }
  for (const local of ['http://localhost:5001/x', 'https://127.0.0.1/t',
    'http://192.168.1.5/t', 'https://anr.local/t']) {
    assert.equal(link.linkBase(local, 'test').problem,
      'local_address_not_allowed', local);
    assert.equal(link.linkBase(local, 'production').base, null);
  }
  assert.equal(link.linkBase('http://127.0.0.1:5001/p/us/customerPage',
    'simulated').base, 'http://127.0.0.1:5001/p/us/customerPage');
  for (const bad of ['https://x.lk/t?a=1', 'https://x.lk/t#a',
    'https://u:p@x.lk/t', 'not a url']) {
    assert.equal(link.linkBase(bad, 'test').base, null, bad);
  }
  assert.equal(link.linkFor('https://x.lk/t', 'TOKEN'), 'https://x.lk/t/#TOKEN');
});

test('Expiry: 30 days after the trip ends, at least 30 days', () => {
  const day = 86400000;
  assert.equal(link.linkExpiry(0, 10 * day), 40 * day);
  assert.equal(link.linkExpiry(50 * day, 10 * day), 80 * day);
  assert.equal(link.linkExpiry(5 * day, null), 35 * day);
});

test('SMS with the full link: estimated honestly, link never shortened',
  () => {
    const url = link.linkFor('https://book.example.lk/t', link.LINK_MARK);
    const facts = {company: 'ANR Travels', ref: 'XYZ123',
      routeName: 'Eravur → Colombo', departureMs: Date.UTC(2026, 11, 8, 16, 30),
      seats: [1, 2], totalMinor: 320000, paidMinor: 0};
    const t = text.confirmedText({...facts, link: url});
    // The link sits alone on its own line, under its label.
    assert.ok(t.includes(`\nView your booking:\n${url}`));
    const len = text.smsLength(t);
    assert.equal(len.encoding, 'gsm7');
    assert.equal(len.units, t.length);
    assert.equal(len.segments, Math.ceil(t.length / 153));
    assert.ok(len.segments >= 3); // a full-link message is several parts
    const real = link.withToken(t, link.newToken());
    assert.equal(text.smsLength(real).units, len.units);
    assert.equal(link.baseInText(t), 'https://book.example.lk/t');
    assert.equal(link.withoutLink(t), text.confirmedText(facts));
    // Long Unicode route: left out, but the link stays whole.
    const long = text.confirmedText({...facts,
      routeName: 'ஏறாவூர் → கொழும்பு '.repeat(6),
      seats: Array.from({length: 30}, (_, i) => i + 1), link: url});
    assert.ok(long.includes(`\n${url}`));
    assert.ok(text.withinProviderLimit(long));
    for (const t2 of [text.cancelledText({company: 'A', ref: 'R',
      routeName: 'X', departureMs: 0, seats: [1], paidMinor: 5,
      refundOwedMinor: 5, link: url}), text.refundText({company: 'A',
      ref: 'R', amountMinor: 5, method: 'cash', recordedAtMs: 0,
      totalReturnedMinor: 5, remainingMinor: 0, link: url})]) {
      assert.ok(t2.includes(`\nView your booking:\n${url}`));
      assert.equal(link.baseInText(t2), 'https://book.example.lk/t');
    }
  });

const base = {nowMs: Date.UTC(2026, 11, 8, 4, 30),
  linkExpiresMs: Date.UTC(2027, 0, 8), bookingId: 'abcdefXYZ123',
  company: {businessName: 'ANR Travels', phone: '065 222 2222',
    address: 'Main Street, Eravur', footer: 'Thank you', updatedBy: 'u1'},
  trip: {fareMinor: 160000, route: {name: 'Eravur → Colombo',
    stops: ['Eravur', 'Colombo']}, bus: {registration: 'NC-1234',
    isAc: true, name: 'Internal bus name'}, openedBy: 'u9'},
  departureMs: Date.UTC(2026, 11, 8, 16, 30),
  arrivalMs: Date.UTC(2026, 11, 8, 23, 30),
  payments: [], refunds: []};
const booking = (patch) => ({status: 'confirmed', passengerName: 'Fathima',
  phone: '+94771234567', seats: [1, 55], totalMinor: 320000, paidMinor: 0,
  createdBy: 'staff_uid_1', fingerprint: 'secret-fingerprint',
  cancellationReason: 'Internal: customer was rude', testOnly: true,
  searchTokens: ['n:fathima'], ...patch});

test('Customer view: unpaid, partly paid and fully paid', () => {
  const unpaid = customerView({...base, booking: booking({})});
  assert.equal(unpaid.status, 'CONFIRMED');
  assert.equal(unpaid.reference, 'XYZ123');
  assert.equal(unpaid.seats, '01 and 55');
  assert.equal(unpaid.total, 'Rs. 3,200.00');
  assert.equal(unpaid.balance, 'Rs. 3,200.00');
  assert.equal(unpaid.paymentState, 'No payment received yet');
  assert.equal(unpaid.departure, '8 Dec 2026, 10:00 PM');
  assert.equal(unpaid.arrival, '9 Dec 2026, 5:00 AM');
  assert.equal(unpaid.bus, 'NC-1234 · AC');
  assert.deepEqual(unpaid.payments, []);
  const part = customerView({...base, booking: booking({paidMinor: 100000}),
    payments: [{amountMinor: 100000, method: 'bank', atMs: base.nowMs,
      balanceAfterMinor: 220000}]});
  assert.equal(part.paymentState, 'Partly paid');
  assert.equal(part.balance, 'Rs. 2,200.00');
  assert.deepEqual(part.payments, [{receiptNo: 'XYZ123-P1',
    date: '8 Dec 2026, 10:00 AM', amount: 'Rs. 1,000.00',
    method: 'Bank transfer', balanceAfter: 'Rs. 2,200.00'}]);
  const paid = customerView({...base, booking: booking({paidMinor: 320000}),
    payments: [{amountMinor: 220000, method: 'cash', atMs: 2,
      balanceAfterMinor: 0}, {amountMinor: 100000, method: 'bank', atMs: 1,
      balanceAfterMinor: 220000}]});
  assert.equal(paid.paymentState, 'Fully paid');
  assert.equal(paid.balance, 'Rs. 0.00');
  assert.deepEqual(paid.payments.map((p) => p.receiptNo),
    ['XYZ123-P1', 'XYZ123-P2']);
  assert.equal(paid.payments[0].amount, 'Rs. 1,000.00'); // oldest first
});

test('Customer view: cancelled with refund owed, part and full refund; ' +
  'seats shown as released', () => {
  const owed = customerView({...base, booking: booking({status: 'cancelled',
    paidMinor: 320000, refundDueMinor: 320000, refundedMinor: 0})});
  assert.equal(owed.status, 'CANCELLED');
  assert.equal(owed.cancelled, true);
  assert.equal(owed.balance, null);
  assert.match(owed.seatsNote, /released/);
  assert.equal(owed.refund.stillOwed, 'Rs. 3,200.00');
  assert.equal(owed.refund.state, 'Refund owed (not yet returned)');
  const partly = customerView({...base, booking: booking({status:
    'cancelled', paidMinor: 320000, refundDueMinor: 320000,
  refundedMinor: 100000}), refunds: [{amountMinor: 100000, method: 'cash',
    atMs: base.nowMs}]});
  assert.equal(partly.refund.state, 'Partly refunded');
  assert.equal(partly.refund.stillOwed, 'Rs. 2,200.00');
  assert.deepEqual(partly.refunds, [{date: '8 Dec 2026, 10:00 AM',
    amount: 'Rs. 1,000.00', method: 'Cash'}]);
  const full = customerView({...base, booking: booking({status: 'cancelled',
    paidMinor: 320000, refundDueMinor: 320000, refundedMinor: 320000})});
  assert.equal(full.refund.state, 'Refunded in full');
  const nothing = customerView({...base, booking: booking({
    status: 'cancelled', refundDueMinor: 0})});
  assert.equal(nothing.refund.state, 'No refund due (nothing was paid)');
});

test('Presentation: date and time, seat chips, fare per seat, optional logo',
  () => {
    const v = customerView({...base, booking: booking({})});
    assert.equal(v.departureDate, 'Tue, 8 Dec 2026');
    assert.equal(v.departureTime, '10:00 PM');
    assert.equal(v.arrivalTime, '5:00 AM, Wed, 9 Dec 2026');
    assert.deepEqual(v.seatNumbers, ['01', '55']);
    assert.equal(v.fareDetail, 'Rs. 1,600.00 × 2 seats');
    assert.equal(v.company.logo, null); // none configured: text heading
    const png = 'data:image/png;base64,iVBORw0KGgo=';
    assert.equal(customerView({...base, booking: booking({}),
      company: {...base.company, logoDataUrl: png}}).company.logo, png);
    for (const bad of ['https://evil.example/logo.png',
      'data:image/svg+xml;base64,PHN2Zz4=', 'data:text/html;base64,PGI+',
      'data:image/png;base64,' + 'A'.repeat(210001)]) {
      assert.equal(customerView({...base, booking: booking({}),
        company: {...base.company, logoDataUrl: bad}}).company.logo, null,
      bad.slice(0, 40));
    }
  });

test('Customer view never contains internal or sensitive data', () => {
  const v = customerView({...base, booking: booking({status: 'cancelled',
    paidMinor: 100000, refundDueMinor: 100000, refundedMinor: 50000}),
  payments: [{amountMinor: 100000, method: 'bank', atMs: 1,
    balanceAfterMinor: 0, reference: 'BOC-REF-777', recordedBy: 'staff_uid_2',
    recordedByName: 'Ravi Staff'}],
  refunds: [{amountMinor: 50000, method: 'bank', atMs: 2,
    reference: 'BOC-REF-888', recordedByName: 'Ravi Staff'}]});
  const json = JSON.stringify(v);
  for (const secret of ['771234567', '+94771234567', 'rude',
    'Internal', 'staff_uid', 'Ravi', 'BOC-REF', 'fingerprint', 'u9', 'u1',
    'Internal bus name', 'abcdef', 'searchTokens', 'n:fathima', 'testOnly']) {
    assert.doesNotMatch(json, new RegExp(secret.replace(/[+]/g, '\\+')),
      secret);
  }
  assert.equal(v.phoneMasked, '+94 77 *** 4567');
});

test("Customer view never includes passenger gender", () => {
  const view = customerView({...base, booking: booking({
    seatGenders: {1: "female", 55: "male"}})});
  const text = JSON.stringify(view).toLowerCase();
  for (const word of ["gender", "female", "male"]) {
    assert.ok(!text.includes(word), word);
  }
});

test('Customer view: some seats cancelled, refund due on them', () => {
  const view = customerView({...base, trip: {...base.trip,
    fareMinor: 200000}, booking: booking({seats: [1], cancelledSeats: [55],
    fareMinor: 160000, totalMinor: 160000, originalTotalMinor: 320000,
    paidMinor: 320000, paymentStatus: 'paid', refundDueMinor: 160000,
    refundedMinor: 0, refundStatus: 'pending'})});
  assert.equal(view.status, 'CONFIRMED');
  assert.equal(view.partial, true);
  assert.equal(view.cancelledSeats, '55');
  assert.equal(view.seats, '01');
  // The booking's own fare, not a later trip fare.
  assert.equal(view.fare, 'Rs. 1,600.00 per seat');
  assert.equal(view.total, 'Rs. 1,600.00');
  assert.equal(view.originalTotal, 'Rs. 3,200.00');
  assert.equal(view.balance, 'Rs. 0.00');
  assert.equal(view.refund.stillOwed, 'Rs. 1,600.00');
  assert.equal(view.refund.state, 'Refund owed (not yet returned)');
  // A booking without cancelled seats shows none of this.
  const plain = customerView({...base, booking: booking({})});
  assert.equal(plain.partial, false);
  assert.equal(plain.cancelledSeats, null);
  assert.equal(plain.refund, null);
});

test('Customer view shows boarding/drop-off stands but never staff notes', () => {
  const boardingMs = Date.UTC(2026, 11, 10, 14, 15); // 7:45 PM Sri Lanka
  const view = customerView({
    ...base,
    boardingTimeMs: boardingMs,
    booking: booking({
      boardingPoint: 'Chenkalady Stand',
      dropOffPoint: 'Colombo Fort',
      notes: 'VIP staff secret note',
    }),
  });
  assert.equal(view.boardingPoint, 'Chenkalady Stand');
  assert.equal(view.boardingTime, '10 Dec 2026, 7:45 PM');
  assert.equal(view.dropOffPoint, 'Colombo Fort');
  assert.doesNotMatch(JSON.stringify(view), /VIP staff secret note/);
});

test('Customer view exposes Conductor No in local form without driver PII',
  () => {
    const view = customerView({
      ...base,
      trip: {
        ...base.trip,
        bus: {
          ...base.trip.bus,
          driverName: 'Secret Driver',
          driverPhone: '+94719998888',
          conductorName: 'S. Conductor',
          conductorPhone: '+94778775252',
        },
      },
      booking: booking({}),
    });
    assert.equal(view.conductorPhone, '0778775252');
    const serialized = JSON.stringify(view);
    assert.doesNotMatch(serialized, /Secret Driver/);
    assert.doesNotMatch(serialized, /719998888/);
    assert.doesNotMatch(serialized, /S\. Conductor/);
  });

test('Customer page inline script parses and renders cleanly in browser',
  async () => {
    const html = pageHtml('testnonce');
    const match = /<script nonce="testnonce">([\s\S]*)<\/script>/.exec(html);
    assert.ok(match, 'inline script with nonce present');
    // Must parse as valid JavaScript (catches broken template regex escapes).
    const script = new vm.Script(match[1]);

    const makeEl = (tag) => {
      const el = {
        tagName: tag.toUpperCase(),
        children: [],
        attributes: {},
        className: '',
        id: '',
        hidden: false,
        textContent: '',
        value: '',
        classList: {toggle() {}},
        appendChild(c) { this.children.push(c); return c; },
        setAttribute(k, v) { this.attributes[k] = String(v); },
        getAttribute(k) { return this.attributes[k] ?? null; },
        addEventListener() {},
        focus() {},
      };
      return el;
    };
    const byId = {
      booking: makeEl('div'),
      docs: makeEl('div'),
      last4: makeEl('input'),
      'verify-msg': makeEl('p'),
      'verify-form': makeEl('form'),
    };
    const views = [makeEl('section'), makeEl('section'), makeEl('section')];
    views[0].setAttribute('data-view', 'loading');
    views[1].setAttribute('data-view', 'invalid');
    views[2].setAttribute('data-view', 'booking');
    const viewData = customerView({
      ...base,
      company: {
        businessName: 'ANR Travels',
        phone: '0772 373979 / 0777776697',
        address: 'Eravur',
      },
      trip: {
        ...base.trip,
        bus: {registration: 'NJ-5252', isAc: false, conductorPhone: '+94778775252'},
      },
      booking: booking({boardingPoint: 'Chenkalady', dropOffPoint: 'Colombo'}),
    });
    let fetched = 0;
    const context = {
      decodeURIComponent,
      location: {hash: '#AbCdEfGhIjKlMnOpQrStUv', pathname: '/t/'},
      window: {addEventListener() {}, print() {}},
      fetch: async () => {
        fetched++;
        return {
          status: 200,
          ok: true,
          json: async () => viewData,
        };
      },
      document: {
        createElement: makeEl,
        createTextNode: (t) => ({textContent: String(t)}),
        getElementById: (id) => byId[id] ?? makeEl('div'),
        querySelectorAll: (sel) => sel === '[data-view]' ? views : [],
      },
    };
    script.runInNewContext(context);
    await new Promise((r) => setTimeout(r, 20));
    assert.equal(fetched, 1);
    assert.ok(byId.booking.children.length > 0, 'rendered booking cards');
    assert.ok(byId.docs.children.length > 0, 'rendered print snapshot');
    assert.equal(views[2].hidden, false, 'booking view is visible');
  });
