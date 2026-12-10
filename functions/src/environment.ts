// Which environment this code serves (server setting APP_ENV):
// - "demo" (default): the local emulator. Records carry `testOnly: true`.
// - "staging": records carry `testOnly: false`. Enabled ONLY in the one
//   staging project named by STAGING_PROJECT_ID (see stagingAllowed), for
//   the controlled online test (docs/STAGING_RUNBOOK.md).
// - "production": records carry `testOnly: false`. Enabled ONLY in ANR's
//   real project (PRODUCTION_PROJECT_ID), deployed, never on an emulator
//   (see productionAllowed). Approved by the owner on 2026-12-10 for the
//   production trial (docs/PRODUCTION_PLAN.md).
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

/** The real ANR project: never usable as staging. */
export const PRODUCTION_PROJECT_ID = "anrbus-bd70a";

/**
 * Whether this deployed server is the ONE approved staging project:
 * APP_ENV=staging, not an emulator, and the running project equals the
 * STAGING_PROJECT_ID setting (deployed from functions/.env.<project>).
 * The production project and demo projects can never qualify.
 * @param {Object} env Environment variables.
 * @param {string|undefined} projectId The running project.
 * @return {boolean} True only in the approved staging project.
 */
export function stagingAllowed(env: Record<string, string | undefined>,
  projectId: string | undefined): boolean {
  const named = (env.STAGING_PROJECT_ID ?? "").trim();
  return appEnvironment(env) === "staging" &&
    env.FUNCTIONS_EMULATOR !== "true" && !env.FIRESTORE_EMULATOR_HOST &&
    !env.FIREBASE_AUTH_EMULATOR_HOST &&
    typeof projectId === "string" && /^[a-z][a-z0-9-]{4,29}$/.test(projectId) &&
    projectId === named && projectId !== PRODUCTION_PROJECT_ID &&
    !projectId.startsWith("demo-");
}

/**
 * Whether this deployed server is ANR's real project: APP_ENV=production,
 * not an emulator, and the running project is PRODUCTION_PROJECT_ID. Any
 * other project (staging, demo, a copy) can never qualify.
 * @param {Object} env Environment variables.
 * @param {string|undefined} projectId The running project.
 * @return {boolean} True only in the real project.
 */
export function productionAllowed(env: Record<string, string | undefined>,
  projectId: string | undefined): boolean {
  return appEnvironment(env) === "production" &&
    env.FUNCTIONS_EMULATOR !== "true" && !env.FIRESTORE_EMULATOR_HOST &&
    !env.FIREBASE_AUTH_EMULATOR_HOST && projectId === PRODUCTION_PROJECT_ID;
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
