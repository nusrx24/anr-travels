// Customer confirmation links: https://<domain>/t/#<token>
//
// - The token is 128 bits from a cryptographic random source (22 URL-safe
//   characters). It is a bearer credential: whoever has the link can view
//   that one booking. It is never the booking reference.
// - It sits after "#", which browsers never send to a server: it cannot
//   appear in hosting, CDN or Cloud Run request logs, or in Referer
//   headers. The page posts it once in a request body.
// - Only its SHA-256 hash is stored (`customer_links/{hash}`, server-only).
//   The token itself exists only in the SMS (or is shown once to the owner).
// - Expiry: 30 days after the trip's arrival (departure if no arrival), and
//   never less than 30 days after the link was created. Links can be
//   revoked at any time.
// Pure functions (node:crypto only); unit tested.
import {createHash, randomBytes} from "node:crypto";

export const TOKEN_PATTERN = /^[A-Za-z0-9_-]{22}$/;
export const LINK_VALID_DAYS = 30;
const DAY_MS = 86400000;

// Stands for the token in queued message text until the message is sent.
// Same length and the same kind of characters as a real token (all in the
// standard SMS alphabet), so SMS-part estimates are exact.
export const LINK_MARK = "@@CUSTOMERLINKTOKEN@@@";

/** @return {string} A new 128-bit token (22 characters, base64url). */
export function newToken(): string {
  return randomBytes(16).toString("base64url");
}

/**
 * The stored form of a token.
 * @param {string} token Token.
 * @return {string} SHA-256, hex.
 */
export function tokenHash(token: string): string {
  return createHash("sha256").update(token).digest("hex");
}

/**
 * @param {string} host Host name.
 * @return {boolean} Whether it only works on this computer/network.
 */
function localHost(host: string): boolean {
  const h = host.toLowerCase().replace(/^\[|\]$/g, "");
  return h === "localhost" || h.endsWith(".localhost") || h === "::1" ||
    h === "0.0.0.0" || /^127\./.test(h) || h.endsWith(".local") ||
    /^(10|192\.168)\./.test(h) || /^172\.(1[6-9]|2\d|3[01])\./.test(h);
}

/**
 * The configured public address of the customer page, if usable in this
 * text message mode. Real messages (test or production mode) need HTTPS on
 * a public host; a local address is allowed only for simulated messages.
 * @param {string|undefined} raw CUSTOMER_LINK_BASE_URL, e.g.
 *   "https://example.lk/t".
 * @param {string} mode Text message mode.
 * @return {Object} Base (no trailing slash) or the problem.
 */
export function linkBase(raw: string | undefined, mode: string):
  {base: string | null; problem: string | null} {
  const value = (raw ?? "").trim();
  if (!value) return {base: null, problem: "not_configured"};
  let url: URL;
  try {
    url = new URL(value);
  } catch {
    return {base: null, problem: "invalid_address"};
  }
  if (url.search || url.hash || url.username || url.password) {
    return {base: null, problem: "invalid_address"};
  }
  const local = localHost(url.hostname);
  const ok = url.protocol === "https:" && !local ? true :
    mode === "simulated" && local &&
      (url.protocol === "http:" || url.protocol === "https:");
  if (!ok) {
    return {base: null, problem: local ? "local_address_not_allowed" :
      "https_required"};
  }
  return {base: url.toString().replace(/\/+$/, ""), problem: null};
}

/**
 * @param {string} base Usable base address.
 * @param {string} token Token (or LINK_MARK).
 * @return {string} The customer link.
 */
export function linkFor(base: string, token: string): string {
  return `${base}/#${token}`;
}

/**
 * When a link stops working.
 * @param {number} createdMs Creation time.
 * @param {number|null} tripEndMs Arrival (or departure) time.
 * @return {number} Expiry time.
 */
export function linkExpiry(createdMs: number, tripEndMs: number | null):
  number {
  const days = LINK_VALID_DAYS * DAY_MS;
  return Math.max(createdMs + days, (tripEndMs ?? createdMs) + days);
}

/**
 * Put the real token into queued message text.
 * @param {string} text Text containing LINK_MARK.
 * @param {string} token Token.
 * @return {string} Text to send.
 */
export function withToken(text: string, token: string): string {
  return text.split(LINK_MARK).join(token);
}

// In a message the link stands alone on its own line, after a label line
// such as "View your booking:".
const LINK_LINE = /^(\S+)\/#\S+$/m;

/**
 * Remove the link and its label line (never send a broken or placeholder
 * link).
 * @param {string} text Message text.
 * @return {string} Text without the link.
 */
export function withoutLink(text: string): string {
  return text.replace(/\n[^\n]*:\n\S+\/#\S+(?=\n|$)/, "");
}

/**
 * The link address in a queued message, if any.
 * @param {string} text Message text.
 * @return {string|null} Base address used.
 */
export function baseInText(text: string): string | null {
  const m = LINK_LINE.exec(text);
  return m ? m[1] : null;
}
