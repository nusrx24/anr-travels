import test from "node:test";
import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {searchTokens, shortRef, sriLankaDay, bookingSearchFields}
  from "../lib/booking_search.js";

const vectors = JSON.parse(readFileSync(
  new URL("../../test/search_vectors.json", import.meta.url), "utf8"));

test("Stored name tokens match the shared client query vectors", () => {
  for (const v of vectors.names) {
    const tokens = new Set(searchTokens("id", v.name, "+94771234567"));
    for (const [query, token] of Object.entries(v.matches)) {
      assert.ok(tokens.has(token), `${v.name} should match "${query}"`);
    }
    for (const [query, token] of Object.entries(v.misses)) {
      assert.ok(!tokens.has(token), `${v.name} should not match "${query}"`);
    }
  }
});

test("Phone, short reference and full ID tokens are stored", () => {
  const id = "AbCdEfGhIjKlMnOpQrSt";
  const tokens = searchTokens(id, "Test", "+94771234567");
  assert.ok(tokens.includes("p:+94771234567"));
  assert.ok(tokens.includes("r:" + vectors.shortRefs[id]));
  assert.ok(tokens.includes("id:" + id));
  assert.equal(shortRef(id), vectors.shortRefs[id]);
});

test("Departure day is the Sri Lankan calendar date", () => {
  for (const v of vectors.days) {
    assert.equal(sriLankaDay(Date.parse(v.utc)), v.day, v.utc);
  }
});

test("Tokens are bounded, unique and never contain single letters", () => {
  const tokens = searchTokens("id", "x".repeat(100) + " " + "y ".repeat(40),
    "+94771234567");
  assert.equal(new Set(tokens).size, tokens.length);
  assert.ok(tokens.length < 80, `too many tokens: ${tokens.length}`);
  assert.ok(!tokens.includes("n:y"));
});

test("Search fields are deterministic (safe to recompute in a backfill)", () => {
  const a = bookingSearchFields("b1", "Ali", "+94771234567", "T", 0);
  const b = bookingSearchFields("b1", "Ali", "+94771234567", "T", 0);
  assert.deepEqual(a, b);
  assert.equal(a.searchVersion, 1);
});
