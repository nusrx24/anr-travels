// Text message (SMS) settings. Read on the server only, from environment
// parameters (mode, sender ID, daily limits) and secrets (Notify.lk
// credentials and the approved test numbers). The app can never change them.
import {maskPhone, providerNumber, isSriLankanMobile} from "./sms_text";

/**
 * simulated: default; no external requests, nothing is sent.
 * test: Notify.lk, approved test numbers only, small daily limit.
 * production: Notify.lk to customers, ONLY in ANR's real project
 *   (sms_queue.ts), with a hard daily limit for all staff together.
 */
export type SmsMode = "simulated" | "test" | "production" | "invalid";

export type SmsConfig = {
  mode: SmsMode;
  senderId: string;
  senderIdValid: boolean;
  dailyLimit: number;
  /** Approved test numbers, provider format (94XXXXXXXXX). */
  allowlist: string[];
  ignoredAllowlistEntries: number;
  credentials: {userId: string; apiKey: string} | null;
};

export const DEFAULT_SENDER_ID = "NotifyDEMO";
export const DEFAULT_DAILY_LIMIT = 5;
export const MAX_DAILY_LIMIT = 20;
/** Production trial: 10 messages a day (owner, 2026-12-10). */
export const DEFAULT_PRODUCTION_DAILY_LIMIT = 10;
export const MAX_PRODUCTION_DAILY_LIMIT = 200;

/**
 * Whether a secret value is really set (placeholders count as missing).
 * @param {string|undefined} v Value.
 * @return {boolean} Set.
 */
function isSet(v: string | undefined): v is string {
  return typeof v === "string" && v.trim() !== "" &&
    !/^(not[-_ ]?set|placeholder|changeme)$/i.test(v.trim());
}

/**
 * Parse the settings. Anything unexpected falls back to the SAFE choice:
 * an unknown mode is "invalid" (nothing is sent), a bad limit is the
 * default, bad test numbers are ignored.
 * @param {Object} env Environment parameters.
 * @param {Object} secrets Secret values.
 * @return {SmsConfig} Settings.
 */
export function readSmsConfig(
  env: Record<string, string | undefined>,
  secrets: {userId?: string; apiKey?: string; recipients?: string},
): SmsConfig {
  const rawMode = (env.SMS_MODE ?? "").trim().toLowerCase();
  const mode: SmsMode = rawMode === "" || rawMode === "simulated" ?
    "simulated" : rawMode === "test" || rawMode === "production" ?
      rawMode : "invalid";
  const senderId = (env.SMS_SENDER_ID ?? "").trim() || DEFAULT_SENDER_ID;
  // Production has its own limit setting, so a test limit is never
  // mistaken for the customer limit (or the other way round).
  const live = mode === "production";
  const [defaultLimit, maxLimit] = live ?
    [DEFAULT_PRODUCTION_DAILY_LIMIT, MAX_PRODUCTION_DAILY_LIMIT] :
    [DEFAULT_DAILY_LIMIT, MAX_DAILY_LIMIT];
  const limit = Number(((live ? env.SMS_DAILY_LIMIT :
    env.SMS_TEST_DAILY_LIMIT) ?? "").trim() || defaultLimit);
  const entries = isSet(secrets.recipients) ?
    secrets.recipients.split(/[,;\n]+/).map((x) => x.trim())
      .filter((x) => x) : [];
  const allowlist = [...new Set(entries.map(providerNumber)
    .filter((n): n is string => isSriLankanMobile(n)))];
  return {
    mode,
    senderId,
    // Notify.lk: up to 11 characters; "NotifyDEMO" is case sensitive.
    senderIdValid: /^[A-Za-z0-9]{1,11}$/.test(senderId),
    dailyLimit: Number.isInteger(limit) && limit >= 1 &&
      limit <= maxLimit ? limit : defaultLimit,
    allowlist,
    ignoredAllowlistEntries: entries.length - allowlist.length,
    credentials: isSet(secrets.userId) && isSet(secrets.apiKey) ?
      {userId: secrets.userId.trim(), apiKey: secrets.apiKey.trim()} : null,
  };
}

/**
 * What the owner's status screen may show. Never includes credentials or
 * full phone numbers.
 * @param {SmsConfig} c Settings.
 * @return {Object} Masked summary.
 */
export function maskedSummary(c: SmsConfig): Record<string, unknown> {
  return {
    mode: c.mode,
    senderId: c.senderId,
    senderIdValid: c.senderIdValid,
    dailyLimit: c.dailyLimit,
    testRecipients: c.allowlist.map(maskPhone),
    ignoredTestRecipients: c.ignoredAllowlistEntries,
    credentialsSet: c.credentials !== null,
    productionEnabled: c.mode === "production",
  };
}
