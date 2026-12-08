// Automated tests must always use the SIMULATED text message provider.
// The Functions emulator loads functions/.env, .env.<project> and
// .env.local, so refuse to start if any of them switches SMS_MODE away from
// "simulated". Reads only the SMS_MODE line; prints no other values.
import {existsSync, readFileSync} from "node:fs";
import {fileURLToPath} from "node:url";
import {dirname, join} from "node:path";

// Optional: another folder to check (used to test this guard), and
// --allow-link-base for the acceptance rehearsal, which reads its links
// through the owner's tools instead of the configured address.
const args = process.argv.slice(2);
const allowLinkBase = args.includes("--allow-link-base");
const functionsDir = args.find((a) => !a.startsWith("--")) ??
  join(dirname(fileURLToPath(import.meta.url)), "..", "functions");
for (const name of [".env", ".env.demo-anr-travels", ".env.local"]) {
  const file = join(functionsDir, name);
  if (!existsSync(file)) continue;
  for (const line of readFileSync(file, "utf8").split(/\r?\n/)) {
    const m = /^\s*SMS_MODE\s*=\s*"?([^"#\s]*)"?/.exec(line);
    if (m && m[1].toLowerCase() !== "simulated" && m[1] !== "") {
      console.error(`Refusing to run automated tests: functions/${name} ` +
        `sets SMS_MODE=${m[1]}. Automated tests use the simulated provider ` +
        "only. Remove the line (or set SMS_MODE=simulated) first.");
      process.exit(1);
    }
    // A local customer-link address would point the tests' links at YOUR
    // emulators instead of the test emulators.
    if (!allowLinkBase && /^\s*CUSTOMER_LINK_BASE_URL\s*=\s*\S/.test(line)) {
      console.error(`Refusing to run automated tests: functions/${name} ` +
        "sets CUSTOMER_LINK_BASE_URL (for manual testing). Comment it out " +
        "with # while the automated tests run.");
      process.exit(1);
    }
  }
}
console.log("Text messages: simulated mode (no SMS can be sent).");
