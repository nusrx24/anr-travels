// Short links for the customer link in booking text messages.
//
// Setting SHORT_LINKS: "none" (default), "simulated" or "tinyurl".
// - Only a PUBLIC HTTPS customer link is ever shortened (never a local one).
// - With simulated text messages, a simulated shortener is used: no network.
// - TinyURL is called only for messages actually sent in the controlled
//   test mode (each approved by the owner); production sending is refused.
// - If shortening fails, the full customer link is sent instead: the
//   message is never blocked and never carries a broken link.
//
// TinyURL, per its official OpenAPI file (tinyurl.com/openapi/v2.json,
// 2.4.2) and help pages: POST https://api.tinyurl.com/create with
// "Authorization: Bearer <token>" (token with the "Create TinyURL"
// permission) and JSON {url, domain}; the short link is data.tiny_url and
// code 0 means OK; documented errors 401, 405, 422 and 5xx (no rate limit
// documented). expires_at, tags and description are paid-plan only and are
// not sent; free-plan links never expire and cannot be deleted, so access
// is controlled by the app's own link (expiry, revocation and, for short
// links, the phone-digits check).
//
// Privacy: TinyURL stores the full customer link (with its token) as the
// redirect target, and anyone with the short link can open the page. The
// short link, the long link and the API token are never stored in message
// records or written to logs.
import {randomBytes} from "node:crypto";
import {linkBase} from "./customer_link";

export type ShortLinkMode = "none" | "simulated" | "tinyurl" | "invalid";

export type ShortResult = {ok: true; url: string} | {ok: false; code: string};

export interface Shortener {
  name: "simulated" | "tinyurl";
  shorten(longUrl: string): Promise<ShortResult>;
}

export const TINYURL_CREATE = "https://api.tinyurl.com/create";
const TINY = /^https:\/\/tinyurl\.com\/[A-Za-z0-9_-]{1,64}$/;

/**
 * The configured short-link setting; anything unexpected is "invalid".
 * @param {Object} env Environment variables.
 * @return {ShortLinkMode} Mode.
 */
export function shortLinkMode(env: Record<string, string | undefined>):
  ShortLinkMode {
  const v = (env.SHORT_LINKS ?? "").trim().toLowerCase();
  if (v === "" || v === "none") return "none";
  return v === "simulated" || v === "tinyurl" ? v : "invalid";
}

/**
 * A shortener that makes no network request. Its links use the reserved
 * ".invalid" domain, so they can never be opened by mistake.
 * @return {Shortener} Simulated shortener.
 */
export function simulatedShortener(): Shortener {
  return {
    name: "simulated",
    async shorten() {
      return {ok: true, url: "https://tinyurl.invalid/sim" +
        randomBytes(5).toString("hex")};
    },
  };
}

type FetchLike = (url: string, init: {
  method: string; headers: Record<string, string>; body: string;
  signal: AbortSignal; redirect: "manual";
}) => Promise<{status: number; text(): Promise<string>}>;

/**
 * TinyURL. The token goes in the Authorization header only (never in a
 * URL); the request body holds only the link and the domain.
 * @param {Object} o API token and (for tests) a fetch stand-in.
 * @return {Shortener} TinyURL shortener.
 */
export function tinyUrlShortener(o: {token: string; timeoutMs?: number;
  fetchFn?: FetchLike}): Shortener {
  const fetchFn = o.fetchFn ?? (fetch as unknown as FetchLike);
  return {
    name: "tinyurl",
    async shorten(longUrl) {
      let status: number;
      let raw: string;
      try {
        const res = await fetchFn(TINYURL_CREATE, {method: "POST",
          headers: {"Authorization": `Bearer ${o.token}`,
            "Content-Type": "application/json", "Accept": "application/json"},
          body: JSON.stringify({url: longUrl, domain: "tinyurl.com"}),
          signal: AbortSignal.timeout(o.timeoutMs ?? 8000),
          redirect: "manual"});
        status = res.status;
        raw = await res.text();
      } catch (e) {
        const name = (e as {name?: string})?.name;
        return {ok: false, code: name === "TimeoutError" ||
          name === "AbortError" ? "timeout" : "unreachable"};
      }
      if (status >= 300 && status < 400) {
        return {ok: false, code: "unexpected_response"};
      }
      // 401: token not accepted; 405 (documented "PermissionDenied"): the
      // token lacks the "Create TinyURL" permission.
      if (status === 401 || status === 403) {
        return {ok: false, code: "not_authorized"};
      }
      if (status === 405) return {ok: false, code: "not_permitted"};
      if (status === 422) return {ok: false, code: "rejected"};
      if (status === 429) return {ok: false, code: "rate_limited"};
      if (status >= 500) return {ok: false, code: "unavailable"};
      let body: {code?: unknown; data?: {tiny_url?: unknown}};
      try {
        body = JSON.parse(raw);
      } catch {
        return {ok: false, code: "unexpected_response"};
      }
      const url = body?.data?.tiny_url;
      if (status >= 200 && status < 300 && body?.code === 0 &&
          typeof url === "string" && TINY.test(url)) {
        return {ok: true, url};
      }
      return {ok: false, code: "unexpected_response"};
    },
  };
}

/**
 * The shortener to use for one send, or null (send the full link).
 * @param {Object} env Environment variables.
 * @param {string} smsMode Text message mode of the send.
 * @param {string|null} base Customer link address in the message.
 * @param {string|undefined} token TINYURL_API_TOKEN secret.
 * @return {Shortener|null} Shortener.
 */
export function shortenerFor(env: Record<string, string | undefined>,
  smsMode: string, base: string | null, token: string | undefined):
  Shortener | null {
  const mode = shortLinkMode(env);
  if (mode === "none" || mode === "invalid" || !base) return null;
  // Only a public HTTPS destination (never localhost or a private network).
  if (!linkBase(base, "test").base) return null;
  if (smsMode === "simulated" || mode === "simulated") {
    return smsMode === "simulated" || smsMode === "test" ?
      simulatedShortener() : null;
  }
  const real = typeof token === "string" && token.trim() !== "" &&
    !/^(not[-_ ]?set|placeholder|changeme)$/i.test(token.trim());
  return (smsMode === "test" || smsMode === "production") && real ?
    tinyUrlShortener({token: token.trim()}) : null;
}
