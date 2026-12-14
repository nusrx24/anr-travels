#!/usr/bin/env node
// Exports the WHOLE database (every collection and subcollection) as one
// JSON line per document: {"path": "...", "data": {...}}. Values JSON cannot
// hold are tagged: {"$ts": [seconds, nanos]}, {"$ref": "path"},
// {"$geo": [lat, lng]}, {"$bytes": "base64"}. Read-only. Each document costs
// one read, plus one to list its subcollections.
//
//   node scripts/backup_export.cjs --project <id> --out <file>
// Credentials: GOOGLE_APPLICATION_CREDENTIALS (a service account file), or
// the local emulator (FIRESTORE_EMULATOR_HOST). Used by
// .github/workflows/backup.yml; restore with backup_restore.cjs.
const fs = require("node:fs");
const {initializeApp} = require("firebase-admin/app");
const {DocumentReference, GeoPoint, getFirestore, Timestamp} =
  require("firebase-admin/firestore");

const args = Object.fromEntries(process.argv.slice(2).join(" ")
  .split(/\s*--/).filter(Boolean).map((a) => {
    const [k, ...v] = a.split(" ");
    return [k, v.join(" ")];
  }));
if (!/^[a-z][a-z0-9-]{4,29}$/.test(args.project ?? "") || !args.out) {
  console.error("Usage: --project <id> --out <file>");
  process.exit(2);
}
initializeApp({projectId: args.project});
const db = getFirestore();

/**
 * A Firestore value as JSON (tagged where JSON has no type for it).
 * @param {unknown} v Value.
 * @return {unknown} JSON value.
 */
function encode(v) {
  if (v instanceof Timestamp) return {$ts: [v.seconds, v.nanoseconds]};
  if (v instanceof DocumentReference) return {$ref: v.path};
  if (v instanceof GeoPoint) return {$geo: [v.latitude, v.longitude]};
  if (Buffer.isBuffer(v) || v instanceof Uint8Array) {
    return {$bytes: Buffer.from(v).toString("base64")};
  }
  if (Array.isArray(v)) return v.map(encode);
  if (v && typeof v === "object") {
    return Object.fromEntries(Object.entries(v).map(([k, x]) =>
      [k, encode(x)]));
  }
  return v;
}

let count = 0;
const out = fs.createWriteStream(args.out);

/**
 * Write every document under these collections, depth first.
 * @param {Array} collections Collection references.
 */
async function exportCollections(collections) {
  for (const col of collections) {
    // listDocuments also finds documents that only hold subcollections.
    const refs = await col.listDocuments();
    for (let i = 0; i < refs.length; i += 100) {
      const snaps = await db.getAll(...refs.slice(i, i + 100));
      for (const snap of snaps) {
        if (snap.exists) {
          out.write(JSON.stringify({path: snap.ref.path,
            data: encode(snap.data())}) + "\n");
          count++;
        }
        await exportCollections(await snap.ref.listCollections());
      }
    }
  }
}

(async () => {
  await exportCollections(await db.listCollections());
  await new Promise((resolve) => out.end(resolve));
  console.log(`Backup: ${count} documents from ${args.project}.`);
})().catch((e) => {
  console.error("Backup failed:", e.message);
  process.exit(1);
});
