// SIMULATED / FAKE ONLY: the real fetch is replaced so no request leaves.
import test from 'node:test';
import assert from 'node:assert/strict';
let realRequests = 0;
globalThis.fetch = async () => {
  realRequests++;
  throw new Error('Network requests are not allowed in tests.');
};
const s = await import('../lib/shortener.js');

const LONG = 'https://book.example.lk/t/#AbCdEfGhIjKlMnOpQrStUv';
const reply = (status, body) => ({status,
  text: async () => typeof body === 'string' ? body : JSON.stringify(body)});
function fake(answer) {
  const calls = [];
  return {calls, fetchFn: async (url, init) => {
    calls.push({url, init});
    return answer();
  }};
}

test('Setting: none by default; anything unexpected is invalid', () => {
  assert.equal(s.shortLinkMode({}), 'none');
  assert.equal(s.shortLinkMode({SHORT_LINKS: ' TinyURL '}), 'tinyurl');
  assert.equal(s.shortLinkMode({SHORT_LINKS: 'simulated'}), 'simulated');
  assert.equal(s.shortLinkMode({SHORT_LINKS: 'bitly'}), 'invalid');
});

test('When shortening happens: public HTTPS links only; TinyURL only in ' +
  'test mode with a token; simulated otherwise', () => {
  const pub = 'https://book.example.lk/t';
  const env = {SHORT_LINKS: 'tinyurl'};
  assert.equal(s.shortenerFor({}, 'test', pub, 'tok'), null);
  assert.equal(s.shortenerFor({SHORT_LINKS: 'x'}, 'test', pub, 'tok'), null);
  for (const local of ['http://127.0.0.1:5000/t', 'https://localhost/t',
    'http://192.168.1.4/t', null]) {
    assert.equal(s.shortenerFor(env, 'simulated', local, 'tok'), null,
      String(local));
    assert.equal(s.shortenerFor(env, 'test', local, 'tok'), null);
  }
  assert.equal(s.shortenerFor(env, 'simulated', pub, 'tok').name,
    'simulated');
  assert.equal(s.shortenerFor(env, 'test', pub, 'tok').name, 'tinyurl');
  for (const token of [undefined, '', 'not-set']) {
    assert.equal(s.shortenerFor(env, 'test', pub, token), null);
  }
  assert.equal(s.shortenerFor({SHORT_LINKS: 'simulated'}, 'test', pub,
    'tok').name, 'simulated');
  assert.equal(s.shortenerFor(env, 'production', pub, 'tok').name, 'tinyurl');
  assert.equal(s.shortenerFor(env, 'production', pub, 'not-set'), null);
  assert.equal(s.shortenerFor(env, 'invalid', pub, 'tok'), null);
  assert.equal(realRequests, 0);
});

test('Simulated short links never resolve and use no network', async () => {
  const r = await s.simulatedShortener().shorten(LONG);
  assert.equal(r.ok, true);
  assert.match(r.url, /^https:\/\/tinyurl\.invalid\/sim[0-9a-f]{10}$/);
  assert.equal(realRequests, 0);
});

test('TinyURL request: POST /create, token only in the header, body has ' +
  'only the link and domain', async () => {
  const f = fake(() => reply(200, {code: 0, errors: [],
    data: {tiny_url: 'https://tinyurl.com/abc123xy', url: LONG}}));
  const r = await s.tinyUrlShortener({token: 'SECRET-TOKEN',
    fetchFn: f.fetchFn}).shorten(LONG);
  assert.deepEqual(r, {ok: true, url: 'https://tinyurl.com/abc123xy'});
  const {url, init} = f.calls[0];
  assert.equal(url, 'https://api.tinyurl.com/create');
  assert.doesNotMatch(url, /SECRET|token/i);
  assert.equal(init.method, 'POST');
  assert.equal(init.redirect, 'manual');
  assert.equal(init.headers.Authorization, 'Bearer SECRET-TOKEN');
  assert.deepEqual(JSON.parse(init.body), {url: LONG, domain: 'tinyurl.com'});
  assert.doesNotMatch(init.body, /SECRET/);
});

test('TinyURL problems are reported, never a doubtful short link',
  async () => {
    const cases = [
      [() => reply(302, ''), 'unexpected_response'],
      [() => reply(401, {code: 1}), 'not_authorized'],
      [() => reply(403, {code: 3}), 'not_authorized'],
      [() => reply(405, {code: 4}), 'not_permitted'],
      [() => reply(422, {code: 5, errors: ['bad url']}), 'rejected'],
      [() => reply(429, 'slow'), 'rate_limited'],
      [() => reply(500, 'x'), 'unavailable'],
      [() => reply(200, '<html>'), 'unexpected_response'],
      [() => reply(200, {code: 7, data: {}}), 'unexpected_response'],
      [() => reply(200, {code: 0, data: {tiny_url:
        'http://tinyurl.com/abc'}}), 'unexpected_response'],
      [() => reply(200, {code: 0, data: {tiny_url:
        'https://evil.example/abc'}}), 'unexpected_response'],
      [() => {
        throw Object.assign(new Error('t'), {name: 'TimeoutError'});
      }, 'timeout'],
      [() => {
        throw new TypeError('fetch failed');
      }, 'unreachable'],
    ];
    for (const [answer, code] of cases) {
      const r = await s.tinyUrlShortener({token: 't',
        fetchFn: fake(answer).fetchFn}).shorten(LONG);
      assert.deepEqual(r, {ok: false, code}, code);
    }
    assert.equal(realRequests, 0);
  });
