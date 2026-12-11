// SMS providers: a simulated one (default, no network) and Notify.lk.
//
// What Notify.lk documents (developer.notify.lk/api-endpoints, checked
// 2026-12-08): `send` (user_id, api_key, sender_id, to=9471XXXXXXX,
// message, optional type=unicode) answering {"status":"success","data":
// "Sent"}, and `status` (account active flag and balance). It documents NO
// message ID, NO delivery reports or callbacks, NO idempotency key, NO
// error format and NO rate limits. So:
// - "accepted" is the strongest outcome; "delivered" is never reported;
// - anything that may have reached Notify.lk without a clear answer is
//   "unknown" and is NOT retried automatically (it could duplicate);
// - only failures that establish the request was not taken are retried:
//   a connection that could not be made (DNS, refused, unreachable, TLS
//   certificate, connect timeout) or HTTP 429. Timeouts, resets, 5xx and
//   unrecognised answers are "unknown".
import {randomUUID} from "node:crypto";

export type SendOutcome =
  /** The provider accepted the request. Not proof of delivery. */
  | {result: "accepted"; providerRef: string | null}
  /** Clearly not processed; safe to try again later. */
  | {result: "retry"; code: string; detail?: string}
  /** Refused; trying again would not help. */
  | {result: "failed"; code: string; detail?: string}
  /** May or may not have been sent; needs manual review. */
  | {result: "unknown"; code: string; detail?: string};

export type SmsRequest = {to: string; text: string; unicode: boolean};

export interface SmsProvider {
  name: "simulated" | "notifylk";
  send(request: SmsRequest): Promise<SendOutcome>;
}

/**
 * The simulated provider: never makes a network request. Numbers ending in
 * 0001-0004 simulate problems so screens and tests can show them.
 * @return {SmsProvider} Provider.
 */
export function simulatedProvider(): SmsProvider {
  return {
    name: "simulated",
    async send(request) {
      switch (request.to.slice(-4)) {
      case "0001": return {result: "failed", code: "invalid_number"};
      case "0002": return {result: "failed", code: "insufficient_credit"};
      case "0003": return {result: "retry", code: "provider_unavailable"};
      case "0004": return {result: "unknown", code: "timeout"};
      default:
        return {result: "accepted",
          providerRef: "SIM-" + randomUUID().slice(0, 8)};
      }
    },
  };
}

export const NOTIFY_SEND_URL = "https://app.notify.lk/api/v1/send";
export const NOTIFY_STATUS_URL = "https://app.notify.lk/api/v1/status";

// Network errors raised before the request could reach the provider.
const NOT_SENT_CODES = new Set(["ENOTFOUND", "EAI_AGAIN", "ECONNREFUSED",
  "EHOSTUNREACH", "ENETUNREACH", "CERT_HAS_EXPIRED",
  "UNABLE_TO_VERIFY_LEAF_SIGNATURE", "DEPTH_ZERO_SELF_SIGNED_CERT",
  "ERR_TLS_CERT_ALTNAME_INVALID", "UND_ERR_CONNECT_TIMEOUT"]);

/**
 * For server logs only: shorten and hide digit runs (phone numbers, keys).
 * @param {unknown} value Provider text.
 * @return {string} Safe detail.
 */
export function safeDetail(value: unknown): string {
  return String(value ?? "").replace(/\d{5,}/g, "#####")
    .replace(/[A-Za-z0-9]{24,}/g, "[hidden]").slice(0, 120);
}

/**
 * Classify a thrown fetch error.
 * @param {unknown} error Error.
 * @return {SendOutcome} Outcome.
 */
export function classifyNetworkError(error: unknown): SendOutcome {
  const e = error as {name?: string; cause?: {code?: string}; code?: string};
  if (e?.name === "TimeoutError" || e?.name === "AbortError") {
    return {result: "unknown", code: "timeout"};
  }
  const code = e?.cause?.code ?? e?.code;
  if (code && NOT_SENT_CODES.has(code)) {
    return {result: "retry", code: "network_unreachable", detail: code};
  }
  return {result: "unknown", code: "connection_lost",
    detail: safeDetail(code ?? e?.name)};
}

/**
 * Label an explicit refusal (a JSON answer whose `status` is not
 * "success"; Notify.lk says it answers "in a success or a failure
 * attempt"). The refusal itself is what makes it "failed"; the wording only
 * picks a friendlier explanation, because the error format is not
 * documented. It NEVER leads to an automatic retry.
 * @param {unknown} body Parsed response.
 * @return {SendOutcome} Always "failed".
 */
export function classifyRefusal(body: unknown): SendOutcome {
  const text = JSON.stringify(body ?? "").toLowerCase();
  const detail = safeDetail(text);
  if (/balance|credit|insufficient|recharge|top.?up/.test(text)) {
    return {result: "failed", code: "insufficient_credit", detail};
  }
  if (/sender/.test(text)) {
    return {result: "failed", code: "sender_id_rejected", detail};
  }
  if (/api.?key|user.?id|unauthori[sz]ed|authenticat|credential/.test(text)) {
    return {result: "failed", code: "provider_auth", detail};
  }
  if (/number|recipient|mobile|invalid.*\bto\b|\bto\b.*invalid/.test(text)) {
    return {result: "failed", code: "invalid_number", detail};
  }
  return {result: "failed", code: "provider_rejected", detail};
}

/**
 * Classify an HTTP answer from the send endpoint. Retry ONLY when the
 * answer itself establishes the message was not taken (HTTP 429, "too
 * many requests"). Anything ambiguous or unrecognised is "unknown" and is
 * never retried automatically: Notify.lk has no idempotency key, so a
 * blind retry could send the passenger a second copy.
 * @param {number} status HTTP status.
 * @param {string} raw Response body.
 * @return {SendOutcome} Outcome.
 */
export function classifyAnswer(status: number, raw: string): SendOutcome {
  if (status === 429) return {result: "retry", code: "rate_limited"};
  if (status === 401 || status === 403) {
    return {result: "failed", code: "provider_auth"};
  }
  // Redirects are never followed (redirect: "manual") so credentials cannot
  // be sent to another host.
  if (status >= 300 && status < 400) {
    return {result: "unknown", code: `http_${status}`};
  }
  // Server errors (including 503 from a gateway) may come after the
  // message was already queued by the provider.
  if (status >= 500) return {result: "unknown", code: `http_${status}`};
  let parsed: unknown;
  try {
    parsed = JSON.parse(raw);
  } catch {
    return {result: "unknown", code: "unreadable_response",
      detail: safeDetail(raw)};
  }
  const answer = (parsed && typeof parsed === "object" ?
    (parsed as {status?: unknown}).status : undefined);
  const ok = status >= 200 && status < 300;
  if (answer === "success") {
    // Notify.lk returns no message ID, so there is no reference. "Success"
    // with an error status code is contradictory: unknown.
    return ok ? {result: "accepted", providerRef: null} :
      {result: "unknown", code: `http_${status}`, detail: "success body"};
  }
  // The failure format is not documented: only a status that plainly says
  // failure counts as a refusal. Anything else (e.g. "queued") is unknown.
  if (typeof answer === "string" &&
      /^(error|failed|failure|fail)$/i.test(answer.trim()) &&
      status >= 200 && status < 500) {
    return classifyRefusal(parsed); // an explicit failure answer
  }
  return {result: "unknown", code: "unrecognized_response",
    detail: safeDetail(raw)};
}

type FetchLike = (url: string, init: {
  method: string; body?: URLSearchParams; signal: AbortSignal;
  headers?: Record<string, string>; redirect: "manual";
}) => Promise<{status: number; text(): Promise<string>}>;

/**
 * Notify.lk. Credentials go in the POST body (the docs allow GET or POST),
 * never in a URL, so they cannot end up in proxy or access logs.
 * @param {Object} o Credentials, sender ID and (for tests) a fetch stand-in.
 * @return {SmsProvider} Provider.
 */
export function notifyLkProvider(o: {
  userId: string; apiKey: string; senderId: string; timeoutMs?: number;
  fetchFn?: FetchLike;
}): SmsProvider {
  const fetchFn = o.fetchFn ?? (fetch as unknown as FetchLike);
  return {
    name: "notifylk",
    async send(request) {
      const body = new URLSearchParams({user_id: o.userId,
        api_key: o.apiKey, sender_id: o.senderId, to: request.to,
        message: request.text});
      if (request.unicode) body.set("type", "unicode");
      let status: number;
      let raw: string;
      try {
        const response = await fetchFn(NOTIFY_SEND_URL, {method: "POST", body,
          headers: {"Content-Type": "application/x-www-form-urlencoded"},
          signal: AbortSignal.timeout(o.timeoutMs ?? 15000),
          redirect: "manual"});
        status = response.status;
        try {
          raw = await response.text();
        } catch {
          // The provider answered but the answer was lost: may be accepted.
          return status >= 200 && status < 300 ?
            {result: "unknown", code: "response_lost"} :
            {result: "unknown", code: `http_${status}`};
        }
      } catch (error) {
        return classifyNetworkError(error);
      }
      return classifyAnswer(status, raw);
    },
  };
}

/**
 * Notify.lk account status (no message is sent). Owner-requested, test mode.
 * The docs give this endpoint as GET only, so the credentials are in the
 * query string of this server-to-Notify.lk HTTPS request. The URL is never
 * logged, stored or returned.
 * @param {Object} o Credentials and optional fetch stand-in.
 * @return {Promise<Object>} Whether active and the balance, or a problem.
 */
export async function notifyLkAccount(o: {
  userId: string; apiKey: string; fetchFn?: FetchLike;
}): Promise<{ok: boolean; active?: boolean; balance?: number;
  problem?: string}> {
  const fetchFn = o.fetchFn ?? (fetch as unknown as FetchLike);
  try {
    const query = new URLSearchParams({user_id: o.userId, api_key: o.apiKey});
    const response = await fetchFn(`${NOTIFY_STATUS_URL}?${query}`, {
      method: "GET", signal: AbortSignal.timeout(15000), redirect: "manual"});
    if (response.status >= 300 && response.status < 400) {
      return {ok: false, problem: "Notify.lk returned an unexpected redirect."};
    }
    const parsed = JSON.parse(await response.text());
    if (parsed?.status === "success" && parsed.data &&
        typeof parsed.data === "object") {
      return {ok: true, active: parsed.data.active === true,
        balance: typeof parsed.data.acc_balance === "number" ?
          parsed.data.acc_balance : undefined};
    }
    return {ok: false, problem: "Notify.lk refused the request. Check the " +
      "user ID and API key."};
  } catch {
    return {ok: false, problem: "Could not reach Notify.lk or read its " +
      "answer."};
  }
}
