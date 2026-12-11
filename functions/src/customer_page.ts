// Customer confirmation page, without sign-in (https://<domain>/t/#<token>).
// GET returns the page; the page POSTs the token to the same URL and gets
// the CURRENT booking as display values. Firestore stays closed to clients:
// this function reads with the Admin SDK and returns only an allow-list
// (customer_view.ts). Nothing about the request or the token is logged.
import {createHash, randomBytes} from "node:crypto";
import {Firestore, getFirestore, Timestamp} from "firebase-admin/firestore";
import {onRequest} from "firebase-functions/v2/https";
import {TOKEN_PATTERN, tokenHash} from "./customer_link";
import {customerView} from "./customer_view";
import {pageHtml, unavailableHtml} from "./customer_page_html";
import {belongsHere} from "./environment";
import {isEnabledEnvironment, isLocalDemo} from "./guards";

export const RATE_LIMIT_PER_MINUTE = 20;
export const MAX_CHECKS = 5;
export const GLOBAL_LIMIT_PER_MINUTE = 300;

const ms = (v: unknown): number | null =>
  v instanceof Timestamp ? v.toMillis() : null;

/**
 * The customer view for a token, or a uniform "not valid" answer (the same
 * for unknown, malformed, expired, revoked and other-environment links, so
 * the answer reveals nothing).
 *
 * A link that was sent as a SHORT link (verify "phone_last4") also needs
 * the last 4 digits of the booking's mobile number: a third-party short
 * code may be far easier to guess than the token, and free TinyURL links
 * cannot be deleted. Five wrong answers revoke that link for good.
 * @param {Firestore} db Firestore.
 * @param {unknown} token Token from the request body.
 * @param {number} now Now.
 * @param {unknown} check Last 4 phone digits, when asked for.
 * @return {Promise<Object>} HTTP status and JSON body.
 */
export async function customerAnswer(db: Firestore, token: unknown,
  now: number, check?: unknown):
  Promise<{status: number; body: Record<string, unknown>}> {
  const invalid = {status: 404, body: {error: "invalid_link"}};
  if (typeof token !== "string" || !TOKEN_PATTERN.test(token)) return invalid;
  const linkRef = db.collection("customer_links").doc(tokenHash(token));
  const link = (await linkRef.get()).data();
  const expires = ms(link?.expiresAt);
  if (!link || link.revokedAt || expires === null || expires <= now ||
      !belongsHere(link) || typeof link.tripId !== "string" ||
      typeof link.bookingId !== "string") {
    return invalid;
  }
  const tripRef = db.collection("trips").doc(link.tripId);
  const bookingRef = tripRef.collection("bookings").doc(link.bookingId);
  const [booking, trip, payments, refunds, company] = await Promise.all([
    bookingRef.get(), tripRef.get(), bookingRef.collection("payments").get(),
    bookingRef.collection("refunds").get(),
    db.collection("settings").doc("company").get()]);
  const b = booking.data();
  if (!b || !belongsHere(b)) return invalid;
  if (link.verify === "phone_last4") {
    if (check === undefined || check === null || check === "") {
      return {status: 401, body: {error: "verification_required"}};
    }
    const digits = String(b.phone ?? "").replace(/\D/g, "").slice(-4);
    const right = typeof check === "string" && /^\d{4}$/.test(check) &&
      digits.length === 4 && check === digits;
    if (!right) {
      // Counted in a transaction, so parallel guesses cannot exceed it.
      const left = await db.runTransaction(async (tx) => {
        const now2 = (await tx.get(linkRef)).data();
        if (!now2 || now2.revokedAt) return 0;
        const failed = Number(now2.failedChecks ?? 0) + 1;
        tx.update(linkRef, failed >= MAX_CHECKS ? {failedChecks: failed,
          revokedAt: Timestamp.fromMillis(now),
          revokeReason: "too_many_attempts"} : {failedChecks: failed});
        return Math.max(0, MAX_CHECKS - failed);
      });
      return left === 0 ? invalid :
        {status: 401, body: {error: "verification_failed", attemptsLeft: left}};
    }
  }
  const t = trip.data();
  return {status: 200, body: customerView({
    nowMs: now, linkExpiresMs: expires, company: company.data(),
    bookingId: link.bookingId, booking: b, trip: t,
    departureMs: ms(t?.departureAt), arrivalMs: ms(t?.arrivalAt),
    boardingTimeMs: ms(b.boardingTimeAt),
    focusPaymentId: typeof link.focusPaymentId === "string" ?
      link.focusPaymentId : null,
    payments: payments.docs.map((p) => ({id: p.id,
      amountMinor: Number(p.get("amountMinor") ?? 0),
      method: p.get("method"), atMs: ms(p.get("recordedAt")),
      balanceAfterMinor: Number.isSafeInteger(p.get("balanceMinorAfter")) ?
        p.get("balanceMinorAfter") : null})),
    refunds: refunds.docs.map((r) => ({
      amountMinor: Number(r.get("amountMinor") ?? 0),
      method: r.get("method"), atMs: ms(r.get("recordedAt"))})),
  })};
}

// Best-effort limits per server instance (at most 2 instances). Keys are
// hashed client addresses, kept in memory for a minute, never logged.
const hits = new Map<string, {count: number; start: number}>();
let global = {count: 0, start: 0};

/**
 * Whether this client may make another request now.
 * @param {string} client Client address.
 * @param {number} now Now.
 * @return {boolean} Allowed.
 */
export function allowRequest(client: string, now: number): boolean {
  if (now - global.start >= 60000) global = {count: 0, start: now};
  if (++global.count > GLOBAL_LIMIT_PER_MINUTE) return false;
  if (hits.size > 5000) hits.clear();
  const key = createHash("sha256").update(client).digest("hex");
  const h = hits.get(key);
  if (!h || now - h.start >= 60000) {
    hits.set(key, {count: 1, start: now});
    return true;
  }
  return ++h.count <= RATE_LIMIT_PER_MINUTE;
}

/** Test helper: forget all counts. */
export function resetRateLimits(): void {
  hits.clear();
  global = {count: 0, start: 0};
}

/**
 * Private, never-cached, never-indexed responses with a strict CSP.
 * @param {string} nonce Script/style nonce.
 * @return {Object} Headers.
 */
export function privateHeaders(nonce: string): Record<string, string> {
  return {
    "Cache-Control": "no-store, private, max-age=0",
    "Pragma": "no-cache",
    "Expires": "0",
    "X-Robots-Tag": "noindex, nofollow, noarchive",
    "Referrer-Policy": "no-referrer",
    "X-Content-Type-Options": "nosniff",
    "X-Frame-Options": "DENY",
    "Permissions-Policy": "camera=(), microphone=(), geolocation=()",
    "Content-Security-Policy": "default-src 'none'; " +
      `script-src 'nonce-${nonce}'; style-src 'nonce-${nonce}'; ` +
      "connect-src 'self'; img-src 'self' data:; base-uri 'none'; " +
      "form-action 'none'; frame-ancestors 'none'",
  };
}

export const customerPage = onRequest({
  region: "us-central1", maxInstances: 2, timeoutSeconds: 20,
}, async (req, res) => {
  const nonce = randomBytes(16).toString("base64");
  res.set(privateHeaders(nonce));
  // Only the local demo, the approved staging project and ANR's real
  // project.
  if (!isEnabledEnvironment()) {
    res.status(503).type("html").send(unavailableHtml());
    return;
  }
  if (req.method === "GET" || req.method === "HEAD") {
    res.status(200).type("html").send(pageHtml(nonce, isLocalDemo()));
    return;
  }
  if (req.method !== "POST") {
    res.status(405).set("Allow", "GET, POST").end();
    return;
  }
  const cfIp = String(req.headers["cf-connecting-ip"] ?? "").trim();
  const forwarded = String(req.headers["x-forwarded-for"] ?? "")
    .split(",")[0].trim();
  if (!allowRequest(cfIp || forwarded || req.socket?.remoteAddress || "unknown",
    Date.now())) {
    res.status(429).json({error: "too_many_requests"});
    return;
  }
  const body = req.body && typeof req.body === "object" ? req.body : {};
  try {
    const answer = await customerAnswer(getFirestore(),
      (body as Record<string, unknown>).token, Date.now(),
      (body as Record<string, unknown>).check);
    res.status(answer.status).json(answer.body);
  } catch {
    res.status(500).json({error: "unavailable"});
  }
});
