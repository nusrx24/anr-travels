#!/usr/bin/env node
// Restores a backup made by backup_export.cjs (one JSON line per document)
// into a project: each document is written back at its path, exactly as
// saved. Documents that are not in the backup are left untouched, so restore
// into an EMPTY project (the staging project, for a restore drill) unless
// you have decided otherwise with care.
//
//   node scripts/backup_restore.cjs --project <id> --confirm-project <id> --in <file>
// ANR's real project additionally needs --allow-production.
const fs = require("node:fs");
const readline = require("node:readline");
const {initializeApp} = require("firebase-admin/app");
const {GeoPoint, getFirestore, Timestamp} =
  require("firebase-admin/firestore");

const args = Object.fromEntries(process.argv.slice(2).join(" ")
  .split(/\s*--/).filter(Boolean).map((a) => {
    const [k, ...v] = a.split(" ");
    return [k, v.join(" ") || true];
  }));
const project = args.project;
if (!/^[a-z][a-z0-9-]{4,29}$/.test(project ?? "") || !args.in ||
    args["confirm-project"] !== project) {
  console.error("Usage: --project <id> --confirm-project <same id> " +
    "--in <file>");
  process.exit(2);
}
if (project === "anrbus-bd70a" && args["allow-production"] !== true) {
  console.error("Refused: this would write into ANR's REAL project. Add " +
    "--allow-production only after deciding this with care.");
  process.exit(2);
}
initializeApp({projectId: project});
const db = getFirestore();

/**
 * A JSON value from the backup as a Firestore value.
 * @param {unknown} v JSON value.
 * @return {unknown} Firestore value.
 */
function decode(v) {
  if (Array.isArray(v)) return v.map(decode);
  if (v && typeof v === "object") {
    if (Array.isArray(v.$ts)) return new Timestamp(v.$ts[0], v.$ts[1]);
    if (typeof v.$ref === "string") return db.doc(v.$ref);
    if (Array.isArray(v.$geo)) return new GeoPoint(v.$geo[0], v.$geo[1]);
    if (typeof v.$bytes === "string") return Buffer.from(v.$bytes, "base64");
    return Object.fromEntries(Object.entries(v).map(([k, x]) =>
      [k, decode(x)]));
  }
  return v;
}

(async () => {
  const writer = db.bulkWriter();
  let count = 0;
  const lines = readline.createInterface({input: fs.createReadStream(args.in),
    crlfDelay: Infinity});
  for await (const line of lines) {
    if (!line.trim()) continue;
    const {path, data} = JSON.parse(line);
    writer.set(db.doc(path), decode(data));
    count++;
  }
  await writer.close();
  console.log(`Restored ${count} documents into ${project}.`);
})().catch((e) => {
  console.error("Restore failed:", e.message);
  process.exit(1);
});
