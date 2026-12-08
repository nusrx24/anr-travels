// Which environment this code serves (server setting APP_ENV):
// - "demo" (default): the local emulator. Records carry `testOnly: true`.
// - "staging" / "production": records carry `testOnly: false`. NOT ENABLED
//   in this version: every callable refuses and background work does
//   nothing until the Phase G sign-off (docs/PHASE_G_CHECKLIST.md).
// One switch replaces the scattered "testOnly === true" checks, so a demo
// record can never be used in a real environment, or the other way round.
// No imports: the pure validation modules and their tests use it directly.

export type AppEnvironment = "demo" | "staging" | "production" | "invalid";

/**
 * The configured environment; anything unexpected is "invalid" (refused).
 * @param {Object} env Environment variables.
 * @return {AppEnvironment} Environment.
 */
export function appEnvironment(
  env: Record<string, string | undefined> = process.env,
): AppEnvironment {
  const v = (env.APP_ENV ?? "").trim().toLowerCase();
  if (v === "" || v === "demo") return "demo";
  return v === "staging" || v === "production" ? v : "invalid";
}

/**
 * The `testOnly` value records written here carry.
 * @param {Object} env Environment variables.
 * @return {boolean} True in demo.
 */
export function demoData(
  env: Record<string, string | undefined> = process.env,
): boolean {
  return appEnvironment(env) === "demo";
}

/**
 * Whether a saved record belongs to this environment.
 * @param {Object|undefined} record Saved data.
 * @param {boolean} demo Whether this is the demo environment.
 * @return {boolean} True when its `testOnly` mark matches.
 */
export function belongsHere(record: {testOnly?: unknown} | undefined | null,
  demo: boolean = demoData()): boolean {
  return !!record && record.testOnly === demo;
}
