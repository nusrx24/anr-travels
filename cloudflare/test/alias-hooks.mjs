// Runs the server functions with the SAME database library as the
// Cloudflare Worker (the "firebase-admin/firestore" alias in wrangler.jsonc)
// against the LOCAL Firestore emulator, so the existing emulator tests also
// cover the live code path. Never reaches a real project.
//   cd functions
//   firebase --config ../firebase.test.json emulators:exec --project demo-anr-travels --only firestore,auth "node --import ../cloudflare/test/alias-hooks.mjs --test --test-concurrency=1 test/<file>.test.cjs"
import {generateKeyPairSync} from "node:crypto";
import {registerHooks} from "node:module";

const host = process.env.FIRESTORE_EMULATOR_HOST ?? "";
if (!/^(127\.0\.0\.1|localhost):\d+$/.test(host) ||
    process.env.GCLOUD_PROJECT !== "demo-anr-travels") {
  throw new Error("Local demo-anr-travels Firestore emulator only.");
}

// A throwaway key (the library needs a service account shape; the emulator
// never checks it).
const {privateKey} = generateKeyPairSync("rsa", {modulusLength: 2048,
  privateKeyEncoding: {type: "pkcs8", format: "pem"},
  publicKeyEncoding: {type: "spki", format: "pem"}});
process.env.GOOGLE_SERVICE_ACCOUNT_JSON = JSON.stringify({
  type: "service_account", project_id: process.env.GCLOUD_PROJECT,
  client_email: "cloudflare-path-test@demo-anr-travels.iam.gserviceaccount.com",
  private_key: privateKey,
});

// The library talks to the database over HTTP. Database requests always go
// to the emulator ("Bearer owner": admin access there, as the server has in
// production); everything else goes through whatever fetch a test installs
// (many tests replace fetch to forbid network requests, e.g. to Notify.lk).
const realFetch = globalThis.fetch;
let testFetch = null;
const routedFetch = (input, init = {}) => {
  const url = typeof input === "string" ? input : input.url ?? String(input);
  if (url.startsWith(`http://${host}`)) {
    const headers = new Headers(init.headers);
    if (!headers.has("authorization")) {
      headers.set("authorization", "Bearer owner");
    }
    return realFetch(input, {...init, headers});
  }
  return (testFetch ?? realFetch)(input, init);
};
Object.defineProperty(globalThis, "fetch", {configurable: true,
  get: () => routedFetch, set: (f) => {
    testFetch = f;
  }});

const compat = new URL("../compat/firestore.ts", import.meta.url).href;
registerHooks({
  resolve(specifier, context, nextResolve) {
    if (specifier === "firebase-admin/firestore") {
      return {url: compat, shortCircuit: true};
    }
    return nextResolve(specifier, context);
  },
});

// Test clean-up only (the server never calls it): the library has no
// terminate().
const {Firestore} = await import(compat);
Firestore.prototype.terminate ??= async () => {};
