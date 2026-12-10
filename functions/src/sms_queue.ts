// Customer text messages (SMS): durable queue and sending.
//
// 1. A business change (booking, cancellation, refund) writes ONE message to
//    `message_outbox/{tripId}~{bookingId}~{event}` in its own transaction.
//    The ID is deterministic, so a retried request never queues a second
//    message, and a message can never undo or block the business change.
// 2. After the commit, a worker claims the message in a transaction (lease),
//    then calls the provider OUTSIDE any transaction, then records the result
//    in another transaction. Concurrent workers cannot both claim it.
// 3. Messages for one booking go out in the order they were created. A
//    confirmation whose booking was cancelled meanwhile is not sent, nor is
//    anything older than MAX_AGE_MS (it is marked, and staff may resend).
// 4. If a worker stops after claiming (crash, timeout), the lease expires and
//    the message becomes "unknown": it may have been sent, so it is never
//    retried automatically. The owner reviews it against the provider log.
// 5. Each message records the mode it was created in and is only sent in
//    that mode. In test mode a message reaches Notify.lk only if it was
//    created in test mode, its number is an approved test number, the owner
//    approved that message, and the daily limit allows it. Production mode
//    sends to customers ONLY in ANR's real project, and never more than its
//    daily limit (all staff together; counted when claimed, so a timeout or
//    two workers at once cannot exceed it).
import {randomUUID} from "node:crypto";
import {DocumentReference, DocumentSnapshot, FieldPath, FieldValue,
  Firestore, getFirestore, Timestamp, Transaction}
  from "firebase-admin/firestore";
import {logger} from "firebase-functions/v2";
import {defineSecret} from "firebase-functions/params";
import {onCall, HttpsError} from "firebase-functions/v2/https";
import {onDocumentCreated} from "firebase-functions/v2/firestore";
import {onSchedule} from "firebase-functions/v2/scheduler";
import {shortRef} from "./booking_search";
import {eventBase} from "./events";
import {assertEnabledEnvironment, isEnabledEnvironment, isLocalDemo,
  isProduction, isStaging, requireActiveOwner, requirePermission,
  requireSignedIn} from "./guards";
import {maskedSummary, readSmsConfig, SmsConfig} from "./sms_config";
import {notifyLkAccount, notifyLkProvider, SendOutcome, simulatedProvider,
  SmsProvider} from "./sms_provider";
import {isSriLankanMobile, maskPhone, providerNumber, SmsKind, smsLength}
  from "./sms_text";
import {baseInText, LINK_MARK, linkBase, linkExpiry, linkFor, newToken,
  tokenHash, withoutLink, withToken} from "./customer_link";
import {Shortener, shortenerFor, shortLinkMode, ShortResult}
  from "./shortener";
import {demoData} from "./environment";

export const OUTBOX = "message_outbox";
export const LEASE_MS = 60000;
export const MAX_ATTEMPTS = 3;
export const RETRY_DELAYS_MS = [60000, 300000];
export const MAX_AGE_MS = 6 * 3600000;
const ACTIVE = ["queued", "processing"];
const ID = /^[A-Za-z0-9_-]{1,128}$/;
const MESSAGE_ID = /^[A-Za-z0-9_~-]{1,450}$/;

// Server-side secrets (Secret Manager when deployed; functions/.secret.local
// on the local emulator). Never sent to the app or written to logs.
export const NOTIFYLK_USER_ID = defineSecret("NOTIFYLK_USER_ID");
export const NOTIFYLK_API_KEY = defineSecret("NOTIFYLK_API_KEY");
export const SMS_TEST_RECIPIENTS = defineSecret("SMS_TEST_RECIPIENTS");
export const TINYURL_API_TOKEN = defineSecret("TINYURL_API_TOKEN");
const SECRETS = [NOTIFYLK_USER_ID, NOTIFYLK_API_KEY, SMS_TEST_RECIPIENTS,
  TINYURL_API_TOKEN];

export type WorkerDeps = {
  config: SmsConfig;
  /** Null when the settings do not allow sending. */
  provider: SmsProvider | null;
  now: () => number;
  /** Runs on the local demo emulator. */
  local: boolean;
  /** Runs in the approved staging project (never production). */
  staging?: boolean;
  /** Runs in ANR's real project (the only place production mode sends). */
  production?: boolean;
  /** Shortens the customer link before sending (none when absent). */
  shortener?: (base: string) => Shortener | null;
};

/**
 * The deterministic message ID for one business event.
 * @param {string} tripId Trip.
 * @param {string} bookingId Booking.
 * @param {string} event "confirmed", "cancelled" or "refund_{requestId}".
 * @return {string} Message ID.
 */
export function messageId(tripId: string, bookingId: string, event: string):
  string {
  return `${tripId}~${bookingId}~${event}`;
}

export type QueueInput = {
  kind: SmsKind;
  eventId: string;
  /** Payment receipt ID: its link opens that receipt first. */
  paymentId?: string;
  phone: unknown;
  text: string;
  actorUid: string;
  staff: Record<string, unknown>;
  departureMs: number | null;
};

/**
 * Inside a business transaction, BEFORE its first write: reads the company
 * name and whether this event's message already exists. Call `queue` in the
 * write phase. It never throws for an existing message, so a messaging
 * problem cannot undo the business change.
 * @param {Transaction} tx Business transaction.
 * @param {Firestore} db Firestore.
 * @param {string} tripId Trip.
 * @param {string} bookingId Booking.
 * @param {string} event Event part of the message ID.
 * @return {Promise<Object>} Company name and the queue function.
 */
export async function prepareMessage(tx: Transaction, db: Firestore,
  tripId: string, bookingId: string, event: string):
  Promise<{company: string; phone: string; link: string | null;
    queue: (m: QueueInput) => void}> {
  const ref = db.collection(OUTBOX).doc(messageId(tripId, bookingId, event));
  const [existing, settings] = await tx.getAll(ref,
    db.collection("settings").doc("company"));
  const name = settings.get("businessName");
  return {
    company: typeof name === "string" && name.trim() ? name.trim() :
      "ANR Travels",
    // Shown as "Bookings: ..." on confirmations (company settings).
    phone: typeof settings.get("phone") === "string" ?
      String(settings.get("phone")).trim() : "",
    link: queuedLink(),
    queue(m) {
      if (existing.exists) return;
      tx.create(ref, newMessage(tripId, bookingId, m, null));
    },
  };
}

/**
 * A new queued message (or one marked as not sendable to a non-mobile).
 * @param {string} tripId Trip.
 * @param {string} bookingId Booking.
 * @param {QueueInput} m Message details.
 * @param {Object|null} resend Link to the original, for a resend.
 * @return {Object} Document data.
 */
function newMessage(tripId: string, bookingId: string, m: QueueInput,
  resend: Record<string, unknown> | null): Record<string, unknown> {
  const mobile = isSriLankanMobile(providerNumber(m.phone));
  const length = smsLength(m.text);
  const now = FieldValue.serverTimestamp();
  return {
    kind: m.kind, tripId, bookingId, bookingKey: `${tripId}/${bookingId}`,
    shortRef: shortRef(bookingId), eventId: m.eventId,
    recipientMasked: maskPhone(m.phone),
    text: m.text, encoding: length.encoding, units: length.units,
    segments: length.segments,
    status: mobile ? "queued" : "skipped",
    statusReason: mobile ? null : "not_mobile",
    attempts: 0, maxAttempts: MAX_ATTEMPTS, nextAttemptAt: Timestamp.now(),
    leaseExpiresAt: null, attemptId: null, attemptLog: [],
    provider: null, providerRef: null,
    departureAt: m.departureMs === null ? null :
      Timestamp.fromMillis(m.departureMs),
    createdAt: now, updatedAt: now,
    finishedAt: mobile ? null : now,
    createdBy: m.actorUid,
    createdByName: typeof m.staff.name === "string" ? m.staff.name : null,
    // The settings it was created under. A message is only ever sent under
    // the same mode, so switching to test mode cannot send older messages.
    mode: currentMode(),
    // A real link (new token) is created only when the message is sent.
    linkState: m.text.includes(LINK_MARK) ? "pending" : "none",
    linkOmittedReason: m.text.includes(LINK_MARK) ? null :
      linkBase(process.env.CUSTOMER_LINK_BASE_URL, currentMode()).problem,
    linkId: null,
    testApprovedAt: null, testApprovedBy: null, testApprovedByName: null,
    paymentId: m.paymentId ?? null,
    resendOf: null, review: null, testOnly: demoData(),
    ...resend,
  };
}

/**
 * The mode set on the server now (environment only; no secrets needed).
 * @return {string} "simulated", "test", "production" or "invalid".
 */
function currentMode(): string {
  return readSmsConfig(process.env, {}).mode;
}

/**
 * The customer link for queued text: the configured public address with
 * LINK_MARK in place of the token, or null when no usable address is set
 * for this mode (the message then has no link; never a broken one).
 * @return {string|null} Link with the marker, or null.
 */
function queuedLink(): string | null {
  const {base} = linkBase(process.env.CUSTOMER_LINK_BASE_URL, currentMode());
  return base ? linkFor(base, LINK_MARK) : null;
}

/**
 * The provider these settings allow, or null.
 * @param {SmsConfig} config Settings.
 * @return {SmsProvider|null} Provider.
 */
export function providerFor(config: SmsConfig): SmsProvider | null {
  if (config.mode === "simulated") return simulatedProvider();
  if ((config.mode === "test" || config.mode === "production") &&
      config.credentials && config.senderIdValid) {
    return notifyLkProvider({...config.credentials,
      senderId: config.senderId});
  }
  return null;
}

/**
 * Settings and provider for this function run (secrets must be bound).
 * @return {WorkerDeps} Dependencies.
 */
function runtimeDeps(): WorkerDeps {
  const config = readSmsConfig(process.env, {
    userId: NOTIFYLK_USER_ID.value(), apiKey: NOTIFYLK_API_KEY.value(),
    recipients: SMS_TEST_RECIPIENTS.value()});
  return {config, provider: providerFor(config), now: Date.now,
    local: isLocalDemo(), staging: isStaging(), production: isProduction(),
    shortener: (base) => shortenerFor(process.env, config.mode, base,
      TINYURL_API_TOKEN.value())};
}

/**
 * "2026-12-08" for the Sri Lankan calendar day of an instant.
 * @param {number} ms Instant.
 * @return {string} Day key.
 */
function sriLankaDay(ms: number): string {
  return new Date(ms + 330 * 60000).toISOString().slice(0, 10);
}

/**
 * The daily send counter for a mode with a limit: `test_2026-12-08` or
 * `live_2026-12-08` (production), or null for simulated messages.
 * @param {Firestore} db Firestore.
 * @param {string} mode SMS mode.
 * @param {number} ms Instant.
 * @return {DocumentReference|null} Counter document.
 */
function dayCounter(db: Firestore, mode: string, ms: number):
  DocumentReference | null {
  const prefix = mode === "test" ? "test_" :
    mode === "production" ? "live_" : null;
  return prefix ? db.collection("sms_counters")
    .doc(prefix + sriLankaDay(ms)) : null;
}

/**
 * Messages and SMS parts counted this Sri Lankan month under a mode with
 * a limit (zero for simulated).
 * @param {Firestore} db Firestore.
 * @param {string} mode SMS mode.
 * @param {number} ms Instant.
 * @return {Promise<Object>} Totals.
 */
async function monthUsage(db: Firestore, mode: string, ms: number):
  Promise<{messages: number; parts: number}> {
  const today = dayCounter(db, mode, ms);
  if (!today) return {messages: 0, parts: 0};
  const prefix = today.id.slice(0, -2); // "live_2026-12-"
  const days = await db.collection("sms_counters")
    .where(FieldPath.documentId(), ">=", prefix + "01")
    .where(FieldPath.documentId(), "<=", prefix + "31").get();
  return days.docs.reduce((t, d) => ({
    messages: t.messages + Number(d.get("count") ?? 0),
    parts: t.parts + Number(d.get("parts") ?? 0)}), {messages: 0, parts: 0});
}

/**
 * @param {Object} m Message data.
 * @return {number} Creation time, or 0.
 */
function createdMs(m: Record<string, unknown>): number {
  return m.createdAt instanceof Timestamp ? m.createdAt.toMillis() : 0;
}

/**
 * Whether [other] was created before the message [mine] / [id].
 * @param {DocumentSnapshot} other Other message.
 * @param {number} mine Creation time of this message.
 * @param {string} id This message's ID.
 * @return {boolean} True when [other] comes first.
 */
function isEarlier(other: DocumentSnapshot, mine: number, id: string):
  boolean {
  const theirs = createdMs(other.data() ?? {});
  return theirs < mine || (theirs === mine && other.id < id);
}

type Decision =
  | {stop: "skipped" | "failed"; reason: string}
  | {hold: "awaiting_approval"}
  | {send: string};

/**
 * Whether this message may be sent now, and to which number.
 * @param {Object} m Message.
 * @param {Object|undefined} booking Booking now.
 * @param {WorkerDeps} deps Settings.
 * @param {number} sentToday Sends today under this mode's daily limit.
 * @param {number} now Now.
 * @return {Decision} Decision.
 */
function decide(m: Record<string, unknown>,
  booking: Record<string, unknown> | undefined, deps: WorkerDeps,
  sentToday: number, now: number): Decision {
  if (!booking) return {stop: "skipped", reason: "booking_missing"};
  if (m.kind === "booking_confirmed") {
    if (booking.status === "cancelled") {
      return {stop: "skipped", reason: "superseded_cancelled"};
    }
    if (m.departureAt instanceof Timestamp &&
        m.departureAt.toMillis() <= now) {
      return {stop: "skipped", reason: "departed"};
    }
  }
  if (now - createdMs(m) > MAX_AGE_MS) {
    return {stop: "skipped", reason: "expired"};
  }
  const to = providerNumber(booking.phone);
  if (!to || !isSriLankanMobile(to)) {
    return {stop: "skipped", reason: "not_mobile"};
  }
  const c = deps.config;
  // Production mode sends ONLY in ANR's real project. The other modes run
  // on the local demo, the approved staging project and the real project
  // (test mode keeps owner approval, the allowlist and its small limit).
  if (c.mode === "production" ? !deps.production :
    !(deps.local || deps.staging || deps.production)) {
    return {stop: "skipped", reason: "production_disabled"};
  }
  if (c.mode === "invalid") {
    return {stop: "skipped", reason: "settings_invalid"};
  }
  // Older messages (no mode recorded) were all created in simulated mode.
  if ((typeof m.mode === "string" ? m.mode : "simulated") !== c.mode) {
    return {stop: "skipped", reason: "mode_changed"};
  }
  if (c.mode === "test") {
    if (!c.allowlist.includes(to)) {
      return {stop: "skipped", reason: "not_test_recipient"};
    }
    // Nothing reaches Notify.lk until the owner approves this message.
    if (!(m.testApprovedAt instanceof Timestamp)) {
      return {hold: "awaiting_approval"};
    }
    if (sentToday >= c.dailyLimit) {
      return {stop: "skipped", reason: "test_limit_reached"};
    }
  }
  // Production: no per-message approval, but a hard daily limit; past it
  // the message is not sent and staff see why.
  if (c.mode === "production" && sentToday >= c.dailyLimit) {
    return {stop: "skipped", reason: "daily_limit_reached"};
  }
  if (!deps.provider) return {stop: "failed", reason: "not_configured"};
  return {send: to};
}

export type Claim =
  | {claimed: false; state: string; bookingKey?: string}
  | {claimed: true; attemptId: string; bookingKey: string;
      request: {to: string; text: string; unicode: boolean};
      /** The full customer link in the text, if any (never stored). */
      longUrl?: string; linkBase?: string; linkId?: string;
      reusedShortLink?: boolean};

/**
 * Claim a due message for one send attempt (or settle it without sending).
 * @param {Firestore} db Firestore.
 * @param {string} id Message ID.
 * @param {WorkerDeps} deps Settings and clock.
 * @return {Promise<Claim>} Claim.
 */
export async function claimMessage(db: Firestore, id: string,
  deps: WorkerDeps): Promise<Claim> {
  const ref = db.collection(OUTBOX).doc(id);
  return db.runTransaction(async (tx): Promise<Claim> => {
    const snap = await tx.get(ref);
    const m = snap.data();
    if (!m) return {claimed: false, state: "missing"};
    const bookingKey = String(m.bookingKey);
    if (m.status !== "queued") {
      return {claimed: false, state: String(m.status), bookingKey};
    }
    const now = deps.now();
    if (m.nextAttemptAt instanceof Timestamp &&
        m.nextAttemptAt.toMillis() > now) {
      return {claimed: false, state: "not_due", bookingKey};
    }
    const siblings = await tx.get(db.collection(OUTBOX)
      .where("bookingKey", "==", bookingKey));
    const mine = createdMs(m);
    if (siblings.docs.some((d) => d.id !== id &&
        ACTIVE.includes(d.get("status")) && isEarlier(d, mine, id))) {
      return {claimed: false, state: "waiting", bookingKey};
    }
    const booking = (await tx.get(db.collection("trips").doc(m.tripId)
      .collection("bookings").doc(m.bookingId))).data();
    const counterRef = dayCounter(db, deps.config.mode, now);
    const sentToday = counterRef ?
      Number((await tx.get(counterRef)).get("count") ?? 0) : 0;
    const hasLink = String(m.text ?? "").includes(LINK_MARK);
    const trip = hasLink ? (await tx.get(db.collection("trips")
      .doc(m.tripId))).data() : undefined;
    // A retry reuses the short link of an earlier attempt of THIS message
    // (server-only record) while its customer link is still valid.
    const memo = hasLink ? (await tx.get(db.collection("message_links")
      .doc(id))).data() : undefined;
    const memoLink = typeof memo?.linkId === "string" ? (await tx.get(
      db.collection("customer_links").doc(memo.linkId))).data() : undefined;
    const reusable = !!memoLink && !memoLink.revokedAt &&
      memoLink.expiresAt instanceof Timestamp &&
      memoLink.expiresAt.toMillis() > now && typeof memo?.shortUrl === "string";
    const decision = decide(m, booking, deps, sentToday, now);
    const at = Timestamp.fromMillis(now);
    if ("stop" in decision) {
      tx.update(ref, {status: decision.stop, statusReason: decision.reason,
        finishedAt: at, updatedAt: FieldValue.serverTimestamp()});
      return {claimed: false, state: decision.stop, bookingKey};
    }
    if ("hold" in decision) {
      return {claimed: false, state: decision.hold, bookingKey};
    }
    let text = String(m.text);
    let link: Record<string, unknown> = {};
    let longUrl: string | undefined;
    let usedBase: string | undefined;
    let linkId: string | undefined;
    let reused = false;
    if (hasLink) {
      // Re-check the address for the mode it is sent in.
      if (!linkBase(baseInText(text) ?? "", deps.config.mode).base) {
        text = withoutLink(text);
        link = {linkState: "omitted",
          linkOmittedReason: "address_not_allowed"};
      } else if (reusable) {
        // Same link and short link as the earlier attempt: no new link and
        // no second shortening.
        const base = baseInText(text) as string;
        text = text.split(linkFor(base, LINK_MARK)).join(memo?.shortUrl);
        linkId = memo?.linkId;
        reused = true;
        link = {linkState: "created", linkId};
      } else {
        const base = baseInText(text) as string;
        // Sent as a short link? Then opening it also needs the last 4
        // digits of the mobile number (see customer_page.ts).
        const willShorten = !!deps.shortener?.(base);
        const token = newToken();
        const hash = tokenHash(token);
        const tripEnd = trip?.arrivalAt instanceof Timestamp ?
          trip.arrivalAt.toMillis() : trip?.departureAt instanceof Timestamp ?
            trip.departureAt.toMillis() : null;
        const expiresAt = Timestamp.fromMillis(linkExpiry(now, tripEnd));
        tx.create(db.collection("customer_links").doc(hash), {
          tripId: m.tripId, bookingId: m.bookingId, bookingKey,
          source: "sms", messageId: id, createdAt: at, expiresAt,
          verify: willShorten ? "phone_last4" : null,
          focusPaymentId: typeof m.paymentId === "string" ? m.paymentId :
            null,
          revokedAt: null, testOnly: demoData()});
        text = withToken(text, token); // the token is not stored anywhere
        usedBase = baseInText(text) ?? undefined;
        longUrl = usedBase ? linkFor(usedBase, token) : undefined;
        linkId = hash;
        link = {linkState: "created", linkId: hash, linkExpiresAt: expiresAt};
      }
    }
    const attemptId = randomUUID();
    if (deps.provider?.name === "simulated" && deps.local && demoData()) {
      // SIMULATED mode on the local demo only: keep what the passenger's
      // phone would have received (including the private link), so the
      // owner can open it. Never written for real sends; server-only.
      tx.set(db.collection("simulated_inbox").doc(id), {text, bookingKey,
        attemptId, at, testOnly: true,
        ...(reused ? {} : {longUrl: longUrl ?? null})}, {merge: true});
    }
    tx.update(ref, {...link, status: "processing", statusReason: null,
      attemptId,
      attempts: Number(m.attempts ?? 0) + 1, lastAttemptAt: at,
      leaseExpiresAt: Timestamp.fromMillis(now + LEASE_MS),
      provider: deps.provider?.name ?? null,
      updatedAt: FieldValue.serverTimestamp()});
    if (counterRef) {
      // Counted when claimed, so the limit holds even if a send times out.
      // SMS parts are counted too: Notify.lk charges per part.
      tx.set(counterRef, {count: sentToday + 1, day: sriLankaDay(now),
        month: sriLankaDay(now).slice(0, 7), mode: deps.config.mode,
        parts: FieldValue.increment(Number(m.segments ?? 1)),
        updatedAt: FieldValue.serverTimestamp()}, {merge: true});
    }
    return {claimed: true, attemptId, bookingKey, request: {
      to: decision.send, text,
      unicode: m.encoding === "unicode"}, longUrl, linkBase: usedBase,
    linkId, reusedShortLink: reused};
  });
}

/**
 * Record the provider's answer for the attempt that holds the claim.
 * @param {Firestore} db Firestore.
 * @param {string} id Message ID.
 * @param {string} attemptId Attempt.
 * @param {SendOutcome} outcome Provider outcome.
 * @param {WorkerDeps} deps Clock.
 * @param {Object} sent What was sent (short-link state, length); never
 *   the text or the links.
 * @return {Promise<string>} New status, or "stale".
 */
export async function finishAttempt(db: Firestore, id: string,
  attemptId: string, outcome: SendOutcome, deps: WorkerDeps,
  sent: Record<string, unknown> = {}): Promise<string> {
  const ref = db.collection(OUTBOX).doc(id);
  return db.runTransaction(async (tx) => {
    const m = (await tx.get(ref)).data();
    if (!m || m.attemptId !== attemptId) return "stale";
    const memoRef = db.collection("message_links").doc(id);
    const memo = (await tx.get(memoRef)).data();
    // A real answer that arrives after the lease ran out still wins over
    // "interrupted" (it is better information), but never over a review.
    const interrupted = m.status === "unknown" &&
      m.statusReason === "interrupted" && !m.review;
    if (m.status !== "processing" && !interrupted) return "stale";
    const now = deps.now();
    const at = Timestamp.fromMillis(now);
    const attempts = Number(m.attempts ?? 1);
    let update: Record<string, unknown>;
    if (outcome.result === "accepted") {
      update = {status: "accepted", statusReason: null, acceptedAt: at,
        providerRef: outcome.providerRef, finishedAt: at};
    } else if (outcome.result === "retry" && attempts < MAX_ATTEMPTS) {
      update = {status: "queued", statusReason: outcome.code,
        nextAttemptAt: Timestamp.fromMillis(now + RETRY_DELAYS_MS[
          Math.min(attempts - 1, RETRY_DELAYS_MS.length - 1)])};
    } else if (outcome.result === "retry") {
      update = {status: "failed", statusReason: "retries_exhausted",
        lastProblem: outcome.code, finishedAt: at};
    } else {
      update = {status: outcome.result, statusReason: outcome.code,
        finishedAt: at};
    }
    // Not sent (refused, or retried later with a new link): withdraw the
    // link created for this attempt.
    // A retry that will reuse this link and short link keeps them.
    const keepForRetry = outcome.result === "retry" &&
      attempts < MAX_ATTEMPTS && memo?.linkId === m.linkId;
    if ((outcome.result === "retry" || outcome.result === "failed") &&
        typeof m.linkId === "string" && !keepForRetry) {
      if (memo) tx.delete(memoRef);
      tx.update(db.collection("customer_links").doc(m.linkId),
        {revokedAt: at, revokeReason: "message_not_sent"});
      update = {...update, linkId: null, linkState: "withdrawn_not_sent"};
    }
    tx.update(ref, {...sent, ...update, leaseExpiresAt: null,
      updatedAt: FieldValue.serverTimestamp(),
      attemptLog: FieldValue.arrayUnion({attempt: attempts, attemptId, at,
        outcome: outcome.result,
        code: outcome.result === "accepted" ? null : outcome.code})});
    return String(update.status);
  });
}

/**
 * Send one message if it is due (and then the next one for its booking).
 * @param {Firestore} db Firestore.
 * @param {string} id Message ID.
 * @param {WorkerDeps} deps Settings, provider and clock.
 * @param {number} depth Chain depth (bounded).
 * @return {Promise<string>} Resulting state.
 */
export async function processMessage(db: Firestore, id: string,
  deps: WorkerDeps, depth = 0): Promise<string> {
  const claim = await claimMessage(db, id, deps);
  let state: string;
  if (!claim.claimed) {
    state = claim.state;
    if (!["skipped", "failed"].includes(state)) return state;
  } else {
    // Short link, outside any transaction and just before sending. On any
    // problem the full customer link is sent instead (never blocked).
    let request = claim.request;
    let short: Record<string, unknown> = claim.reusedShortLink ?
      {shortLinkState: "reused"} : {shortLinkState: "not_used"};
    const shortener = claim.longUrl && claim.linkBase && deps.shortener ?
      deps.shortener(claim.linkBase) : null;
    if (claim.longUrl && shortener) {
      let result: ShortResult;
      try {
        result = await shortener.shorten(claim.longUrl);
      } catch {
        result = {ok: false, code: "error"};
      }
      if (result.ok) {
        request = {...request,
          text: request.text.split(claim.longUrl).join(result.url)};
        short = {shortLinkState: "shortened", shortLinkBy: shortener.name};
        // Server-only, never logged: lets a retry reuse this short link.
        await db.collection("message_links").doc(id).set({
          linkId: claim.linkId, shortUrl: result.url,
          createdAt: Timestamp.now(), testOnly: demoData()});
      } else {
        short = {shortLinkState: "failed_full_link_sent",
          shortLinkBy: shortener.name, shortLinkProblem: result.code};
        // The full 128-bit link is sent instead: no extra check needed.
        if (claim.linkId) {
          await db.collection("customer_links").doc(claim.linkId)
            .update({verify: null});
        }
        // Only the reason: never the links or the token.
        logger.warn("Short link not created", {messageId: id,
          code: result.code});
      }
      if (deps.provider?.name === "simulated" && deps.local && demoData()) {
        await db.collection("simulated_inbox").doc(id)
          .set({text: request.text}, {merge: true});
      }
    }
    const length = smsLength(request.text);
    const sent = {...short, sentUnits: length.units,
      sentSegments: length.segments};
    let outcome: SendOutcome;
    try {
      outcome = await deps.provider!.send(request);
    } catch {
      outcome = {result: "unknown", code: "worker_error"};
    }
    if (outcome.result !== "accepted") {
      // No phone number or message text in logs.
      logger.warn("SMS not accepted", {messageId: id, result: outcome.result,
        code: outcome.code, detail: outcome.detail ?? null});
    }
    state = await finishAttempt(db, id, claim.attemptId, outcome, deps,
      sent);
    if (state === "queued" || state === "stale") return state;
  }
  if (depth < 10 && claim.bookingKey) {
    await processNextFor(db, claim.bookingKey, id, deps, depth + 1);
  }
  return state;
}

/**
 * After a message settles, send the booking's next waiting message.
 * @param {Firestore} db Firestore.
 * @param {string} bookingKey Booking.
 * @param {string} doneId Message that just settled.
 * @param {WorkerDeps} deps Dependencies.
 * @param {number} depth Chain depth.
 * @return {Promise<void>} Done.
 */
async function processNextFor(db: Firestore, bookingKey: string,
  doneId: string, deps: WorkerDeps, depth: number): Promise<void> {
  const snap = await db.collection(OUTBOX)
    .where("bookingKey", "==", bookingKey).get();
  const next = snap.docs.filter((d) => d.id !== doneId &&
    d.get("status") === "queued")
    .sort((a, b) => createdMs(a.data()) - createdMs(b.data()) ||
      (a.id < b.id ? -1 : 1))[0];
  if (next) await processMessage(db, next.id, deps, depth);
}

/**
 * Mark messages whose worker stopped mid-attempt as "unknown" (never
 * retried automatically: the provider may already have them).
 * @param {Firestore} db Firestore.
 * @param {WorkerDeps} deps Clock.
 * @return {Promise<number>} How many were marked.
 */
export async function recoverInterrupted(db: Firestore, deps: WorkerDeps):
  Promise<number> {
  const now = deps.now();
  const snap = await db.collection(OUTBOX).where("status", "==", "processing")
    .where("leaseExpiresAt", "<=", Timestamp.fromMillis(now)).limit(50).get();
  let count = 0;
  for (const doc of snap.docs) {
    const marked = await db.runTransaction(async (tx) => {
      const m = (await tx.get(doc.ref)).data();
      if (!m || m.status !== "processing" ||
          !(m.leaseExpiresAt instanceof Timestamp) ||
          m.leaseExpiresAt.toMillis() > now) return false;
      const at = Timestamp.fromMillis(now);
      tx.update(doc.ref, {status: "unknown", statusReason: "interrupted",
        leaseExpiresAt: null, finishedAt: at,
        updatedAt: FieldValue.serverTimestamp(),
        attemptLog: FieldValue.arrayUnion({attempt: m.attempts,
          attemptId: m.attemptId, at, outcome: "unknown",
          code: "interrupted"})});
      return true;
    });
    if (marked) count++;
  }
  return count;
}

/**
 * Recover interrupted attempts, then send due messages (retries, and any
 * whose trigger did not run).
 * @param {Firestore} db Firestore.
 * @param {WorkerDeps} deps Dependencies.
 * @param {number} limit Most messages to try.
 * @return {Promise<Object>} Counts.
 */
export async function processDueMessages(db: Firestore, deps: WorkerDeps,
  limit = 25): Promise<{interrupted: number; tried: number;
    results: Record<string, number>}> {
  const interrupted = await recoverInterrupted(db, deps);
  const due = await db.collection(OUTBOX).where("status", "==", "queued")
    .where("nextAttemptAt", "<=", Timestamp.fromMillis(deps.now()))
    .orderBy("nextAttemptAt").limit(limit).get();
  const results: Record<string, number> = {};
  for (const doc of due.docs) {
    const state = await processMessage(db, doc.id, deps);
    results[state] = (results[state] ?? 0) + 1;
  }
  return {interrupted, tried: due.size, results};
}

// Sends each new message right after its business transaction committed.
export const sendQueuedMessage = onDocumentCreated({
  document: `${OUTBOX}/{messageId}`, region: "us-central1",
  secrets: SECRETS, timeoutSeconds: 60, maxInstances: 1,
}, async (event) => {
  if (!isEnabledEnvironment()) return; // not an approved place to run
  await processMessage(getFirestore(), event.params.messageId,
    runtimeDeps());
});

// Retries and recovery. (The emulator does not run schedules: the owner's
// "Process due messages now" button does the same.)
export const sweepMessageQueue = onSchedule({
  schedule: "every 5 minutes", region: "us-central1", secrets: SECRETS,
  timeoutSeconds: 120, maxInstances: 1,
}, async () => {
  if (!isEnabledEnvironment()) return;
  await processDueMessages(getFirestore(), runtimeDeps());
});

/**
 * Validate a message ID from the app.
 * @param {unknown} v Value.
 * @return {string} ID.
 */
function validMessageId(v: unknown): string {
  if (typeof v !== "string" || !MESSAGE_ID.test(v)) {
    throw new HttpsError("invalid-argument", "Choose a message.");
  }
  return v;
}

/**
 * Send a message again, on purpose. Needs "resend customer text messages".
 * Creates a NEW message linked to the original (never re-opens it), records
 * who asked and when, and checks the booking as it is now.
 */
export const resendMessage = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  const d = request.data || {};
  const originalId = validMessageId(d.messageId);
  if (typeof d.requestId !== "string" || !ID.test(d.requestId) ||
      d.confirmDuplicate !== true) {
    throw new HttpsError("invalid-argument",
      "Confirm that the passenger may receive another copy.");
  }
  const db = getFirestore();
  const originalRef = db.collection(OUTBOX).doc(originalId);
  return db.runTransaction(async (tx) => {
    const staff = await requirePermission(tx, db, uid, "resendMessages");
    const original = (await tx.get(originalRef)).data();
    if (!original) throw new HttpsError("not-found", "Message not found.");
    const rootId = typeof original.resendOf === "string" ?
      original.resendOf : originalId;
    const ref = db.collection(OUTBOX).doc(`${rootId}~r~${d.requestId}`);
    const previous = await tx.get(ref);
    if (previous.exists) {
      if (previous.get("requestedBy") !== uid ||
          previous.get("resendOf") !== rootId) {
        throw new HttpsError("already-exists",
          "This request was already used. Refresh and try again.");
      }
      return {messageId: ref.id, alreadyRequested: true};
    }
    if (ACTIVE.includes(original.status)) {
      throw new HttpsError("failed-precondition",
        "This message is still being sent. Wait for its result.");
    }
    const bookingRef = db.collection("trips").doc(original.tripId)
      .collection("bookings").doc(original.bookingId);
    const booking = (await tx.get(bookingRef)).data();
    if (!booking) throw new HttpsError("not-found", "Booking not found.");
    if (original.kind === "booking_confirmed") {
      if (booking.status === "cancelled") {
        throw new HttpsError("failed-precondition", "This booking is " +
          "cancelled. Its confirmation cannot be sent again.");
      }
      if (original.departureAt instanceof Timestamp &&
          original.departureAt.toMillis() <= Date.now()) {
        throw new HttpsError("failed-precondition",
          "This trip has departed. The confirmation is no longer useful.");
      }
    }
    const siblings = await tx.get(db.collection(OUTBOX)
      .where("bookingKey", "==", original.bookingKey));
    if (siblings.docs.some((s) => ACTIVE.includes(s.get("status")))) {
      throw new HttpsError("failed-precondition", "Another message for " +
        "this booking is waiting to be sent. Wait for its result first.");
    }
    const root = siblings.docs.find((s) => s.id === rootId)?.data() ??
      original;
    if (siblings.docs.some((s) => s.get("resendOf") === null &&
        s.id !== rootId && createdMs(s.data()) > createdMs(root))) {
      throw new HttpsError("failed-precondition", "A newer message about " +
        "this booking exists, so this one may be out of date. Resend the " +
        "newest message instead.");
    }
    if (!isSriLankanMobile(providerNumber(booking.phone))) {
      throw new HttpsError("failed-precondition",
        "The booking's phone number is not a Sri Lankan mobile number.");
    }
    const at = Timestamp.now();
    const eventRef = bookingRef.collection("events")
      .doc("sms_resend_" + d.requestId);
    tx.create(ref, newMessage(original.tripId, original.bookingId, {
      kind: original.kind, eventId: eventRef.id, phone: booking.phone,
      text: String(original.text), actorUid: uid, staff,
      departureMs: original.departureAt instanceof Timestamp ?
        original.departureAt.toMillis() : null,
    }, {resendOf: rootId, requestedBy: uid, requestedAt: at,
      requestedByName: typeof staff.name === "string" ? staff.name : null}));
    tx.create(eventRef, {
      ...eventBase({actorUid: uid, staff, tripId: original.tripId,
        bookingId: original.bookingId, passengerName: booking.passengerName}),
      action: "sms_resend_requested", messageKind: original.kind,
      messageId: ref.id, originalMessageId: rootId,
      recipientMasked: maskPhone(booking.phone),
    });
    return {messageId: ref.id, alreadyRequested: false};
  });
});

/**
 * Owner's review of an "unknown" message after checking the Notify.lk
 * dashboard log: found there (counts as accepted) or not found (failed, and
 * may then be resent on purpose). Recorded with who reviewed it and when.
 */
export const reviewMessageOutcome = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  const d = request.data || {};
  const id = validMessageId(d.messageId);
  if (typeof d.requestId !== "string" || !ID.test(d.requestId) ||
      (d.outcome !== "sent" && d.outcome !== "not_sent") ||
      typeof d.note !== "string" || d.note.trim().length > 200) {
    throw new HttpsError("invalid-argument",
      "Choose what the provider log shows; the note can be up to 200 " +
      "characters.");
  }
  const db = getFirestore();
  const ref = db.collection(OUTBOX).doc(id);
  return db.runTransaction(async (tx) => {
    const staff = await requireActiveOwner(tx, db, uid);
    const m = (await tx.get(ref)).data();
    if (!m) throw new HttpsError("not-found", "Message not found.");
    const bookingRef = db.collection("trips").doc(m.tripId)
      .collection("bookings").doc(m.bookingId);
    const eventRef = bookingRef.collection("events")
      .doc("sms_review_" + d.requestId);
    const [previous, bookingSnap] = await tx.getAll(eventRef, bookingRef);
    if (previous.exists) {
      return {messageId: id, alreadyRecorded: true};
    }
    if (m.status !== "unknown") {
      throw new HttpsError("failed-precondition",
        "Only messages with an unknown outcome can be reviewed.");
    }
    const at = Timestamp.now();
    const note = d.note.trim();
    const name = typeof staff.name === "string" ? staff.name : null;
    tx.update(ref, {
      status: d.outcome === "sent" ? "accepted" : "failed",
      statusReason: d.outcome === "sent" ? "confirmed_in_provider_log" :
        "not_in_provider_log",
      review: {outcome: d.outcome, note, by: uid, byName: name, at,
        previousReason: m.statusReason ?? null},
      finishedAt: at, updatedAt: FieldValue.serverTimestamp(),
    });
    tx.create(eventRef, {
      ...eventBase({actorUid: uid, staff, tripId: m.tripId,
        bookingId: m.bookingId,
        passengerName: bookingSnap.get("passengerName")}),
      action: "sms_outcome_reviewed", messageKind: m.kind, messageId: id,
      outcome: d.outcome, note,
    });
    return {messageId: id, alreadyRecorded: false};
  });
});

/**
 * Owner, test mode only: approve ONE waiting test-mode message, which is
 * then sent to Notify.lk (if its number is approved and the daily limit
 * allows). Approving again never sends a second copy.
 */
export const approveTestMessage = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
  secrets: SECRETS,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  return approveAndSend(getFirestore(), uid, request.data || {},
    runtimeDeps());
});

/**
 * The approval itself (separate so tests can use a fake provider).
 * @param {Firestore} db Firestore.
 * @param {string} uid Caller.
 * @param {Object} d Request data.
 * @param {WorkerDeps} deps Settings and provider.
 * @return {Promise<Object>} Message ID and resulting state.
 */
export async function approveAndSend(db: Firestore, uid: string,
  d: Record<string, unknown>, deps: WorkerDeps):
  Promise<{messageId: string; state: string}> {
  const id = validMessageId(d.messageId);
  if (d.confirmRealSms !== true) {
    throw new HttpsError("invalid-argument",
      "Confirm that one real SMS will be sent.");
  }
  const ref = db.collection(OUTBOX).doc(id);
  await db.runTransaction(async (tx) => {
    const staff = await requireActiveOwner(tx, db, uid);
    if (deps.config.mode !== "test") {
      throw new HttpsError("failed-precondition",
        "Test mode is not switched on for text messages.");
    }
    const m = (await tx.get(ref)).data();
    if (!m) throw new HttpsError("not-found", "Message not found.");
    if (m.testApprovedAt instanceof Timestamp) return; // already approved
    if (m.status !== "queued" || m.mode !== "test") {
      throw new HttpsError("failed-precondition",
        "Only a waiting message created in test mode can be approved.");
    }
    tx.update(ref, {testApprovedAt: Timestamp.now(), testApprovedBy: uid,
      testApprovedByName: typeof staff.name === "string" ? staff.name : null,
      updatedAt: FieldValue.serverTimestamp()});
  });
  return {messageId: id, state: await processMessage(db, id, deps)};
}

/**
 * Owner, test mode only: make the private customer link and the REAL short
 * link (TinyURL) for ONE waiting test message WITHOUT sending it, so the
 * owner can open it on a phone first. The send later reuses exactly this
 * link and short link (message_links), so no second TinyURL is made.
 * Returns the exact text the phone would receive and its SMS-part
 * estimate. Nothing is sent; no SMS credit is used.
 */
export const prepareTestLink = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
  secrets: SECRETS,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  return prepareLink(getFirestore(), uid, request.data || {},
    runtimeDeps());
});

/**
 * The preparation itself (separate so tests can use a fake shortener).
 * @param {Firestore} db Firestore.
 * @param {string} uid Caller.
 * @param {Object} d Request data.
 * @param {WorkerDeps} deps Settings and shortener.
 * @return {Promise<Object>} Exact text, its length and the short link.
 */
export async function prepareLink(db: Firestore, uid: string,
  d: Record<string, unknown>, deps: WorkerDeps): Promise<{
    messageId: string; text: string; shortUrl: string; units: number;
    segments: number; encoding: string; reused: boolean}> {
  const id = validMessageId(d.messageId);
  const ref = db.collection(OUTBOX).doc(id);
  const memoRef = db.collection("message_links").doc(id);
  const now = deps.now();
  // Checks, and a new customer link unless a valid prepared one exists.
  const made = await db.runTransaction(async (tx) => {
    await requireActiveOwner(tx, db, uid);
    if (deps.config.mode !== "test") {
      throw new HttpsError("failed-precondition",
        "Test mode is not switched on for text messages.");
    }
    const m = (await tx.get(ref)).data();
    if (!m) throw new HttpsError("not-found", "Message not found.");
    if (m.status !== "queued" || m.mode !== "test" ||
        m.testApprovedAt instanceof Timestamp) {
      throw new HttpsError("failed-precondition",
        "Only a waiting test message that is not approved yet can get a " +
        "prepared link.");
    }
    const text = String(m.text ?? "");
    const base = text.includes(LINK_MARK) ? baseInText(text) : null;
    if (!base || !linkBase(base, "test").base) {
      throw new HttpsError("failed-precondition",
        "This message has no public (HTTPS) customer link, so no short " +
        "link can be made. Local addresses never work on a phone.");
    }
    const shortener = deps.shortener?.(base);
    if (!shortener || shortener.name !== "tinyurl") {
      throw new HttpsError("failed-precondition",
        "Real short links (TinyURL) are not switched on for test mode.");
    }
    const memo = (await tx.get(memoRef)).data();
    const memoLink = typeof memo?.linkId === "string" ? (await tx.get(
      db.collection("customer_links").doc(memo.linkId))).data() : undefined;
    if (memoLink && !memoLink.revokedAt &&
        memoLink.expiresAt instanceof Timestamp &&
        memoLink.expiresAt.toMillis() > now &&
        typeof memo?.shortUrl === "string") {
      return {text, base, shortUrl: memo.shortUrl as string,
        encoding: String(m.encoding ?? "gsm7")};
    }
    const trip = (await tx.get(db.collection("trips").doc(m.tripId))).data();
    const tripEnd = trip?.arrivalAt instanceof Timestamp ?
      trip.arrivalAt.toMillis() : trip?.departureAt instanceof Timestamp ?
        trip.departureAt.toMillis() : null;
    const token = newToken();
    const hash = tokenHash(token);
    // Sent as a short link: opening it also needs the last 4 digits.
    tx.create(db.collection("customer_links").doc(hash), {
      tripId: m.tripId, bookingId: m.bookingId, bookingKey: m.bookingKey,
      source: "sms", messageId: id, createdAt: Timestamp.fromMillis(now),
      expiresAt: Timestamp.fromMillis(linkExpiry(now, tripEnd)),
      verify: "phone_last4",
      focusPaymentId: typeof m.paymentId === "string" ? m.paymentId : null,
      revokedAt: null, preparedBy: uid, testOnly: demoData()});
    return {text, base, hash, longUrl: linkFor(base, token),
      encoding: String(m.encoding ?? "gsm7")};
  });
  let shortUrl = made.shortUrl;
  if (!shortUrl) {
    // TinyURL is called outside any transaction; the token is never stored.
    const shortener = deps.shortener?.(made.base) as Shortener;
    let result: ShortResult;
    try {
      result = await shortener.shorten(made.longUrl as string);
    } catch {
      result = {ok: false, code: "error"};
    }
    if (!result.ok) {
      await db.collection("customer_links").doc(made.hash as string).update({
        revokedAt: Timestamp.fromMillis(deps.now()),
        revokeReason: "short_link_failed"});
      logger.warn("Short link not prepared", {messageId: id,
        code: result.code});
      throw new HttpsError("unavailable",
        `TinyURL did not make a short link (${result.code}). Nothing was ` +
        "sent. Try again later.");
    }
    shortUrl = result.url;
    // Server-only, never logged: the send reuses this link and short link.
    await memoRef.set({linkId: made.hash, shortUrl,
      createdAt: Timestamp.fromMillis(deps.now()), prepared: true,
      testOnly: demoData()});
  }
  const text = made.text.split(linkFor(made.base, LINK_MARK))
    .join(shortUrl);
  const len = smsLength(text);
  return {messageId: id, text, shortUrl, units: len.units,
    segments: len.segments, encoding: len.encoding,
    reused: !!made.shortUrl};
}

/**
 * Owner, test mode only: leave ONE waiting, unapproved test message
 * unsent (e.g. the booking confirmation when only the payment SMS is to
 * be tested). Nothing is sent; the booking's next message can then go
 * (it still needs its own approval).
 */
export const declineTestMessage = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
  secrets: SECRETS,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  return declineHeld(getFirestore(), uid, request.data || {},
    runtimeDeps());
});

/**
 * The decline itself (separate so tests can use a fake provider).
 * @param {Firestore} db Firestore.
 * @param {string} uid Caller.
 * @param {Object} d Request data.
 * @param {WorkerDeps} deps Settings and provider.
 * @return {Promise<Object>} Message ID and resulting state.
 */
export async function declineHeld(db: Firestore, uid: string,
  d: Record<string, unknown>, deps: WorkerDeps):
  Promise<{messageId: string; state: string}> {
  const id = validMessageId(d.messageId);
  const ref = db.collection(OUTBOX).doc(id);
  const bookingKey = await db.runTransaction(async (tx) => {
    const staff = await requireActiveOwner(tx, db, uid);
    const m = (await tx.get(ref)).data();
    if (!m) throw new HttpsError("not-found", "Message not found.");
    if (m.status === "skipped" && m.statusReason === "declined_by_owner") {
      return null; // already declined
    }
    if (m.status !== "queued" || m.mode !== "test" ||
        m.testApprovedAt instanceof Timestamp) {
      throw new HttpsError("failed-precondition",
        "Only a waiting test message that is not approved can be left " +
        "unsent.");
    }
    // A link prepared for it (never sent) is withdrawn.
    const memoRef = db.collection("message_links").doc(id);
    const memo = (await tx.get(memoRef)).data();
    if (typeof memo?.linkId === "string") {
      tx.update(db.collection("customer_links").doc(memo.linkId),
        {revokedAt: Timestamp.fromMillis(deps.now()),
          revokeReason: "message_not_sent"});
      tx.delete(memoRef);
    }
    tx.update(ref, {status: "skipped", statusReason: "declined_by_owner",
      declinedBy: uid,
      declinedByName: typeof staff.name === "string" ? staff.name : null,
      finishedAt: Timestamp.fromMillis(deps.now()),
      updatedAt: FieldValue.serverTimestamp()});
    return String(m.bookingKey);
  });
  if (bookingKey) await processNextFor(db, bookingKey, id, deps, 0);
  return {messageId: id, state: "skipped"};
}

/**
 * Owner: retry due messages and recover interrupted ones now (the emulator
 * does not run the 5-minute schedule).
 */
export const processMessageQueue = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 120,
  secrets: SECRETS,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  const db = getFirestore();
  await db.runTransaction((tx) => requireActiveOwner(tx, db, uid));
  return processDueMessages(db, runtimeDeps());
});

/**
 * Owner: the text message settings, masked (no credentials, no full
 * numbers), today's test sends, and the usage under the current mode
 * (messages today against the daily limit; messages and SMS parts this
 * month).
 */
export const smsSettingsStatus = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 30,
  secrets: SECRETS,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  const db = getFirestore();
  await db.runTransaction((tx) => requireActiveOwner(tx, db, uid));
  const deps = runtimeDeps();
  const now = Date.now();
  const sentOn = async (mode: string) => {
    const ref = dayCounter(db, mode, now);
    return ref ? Number((await ref.get()).get("count") ?? 0) : 0;
  };
  const month = await monthUsage(db, deps.config.mode, now);
  return {...maskedSummary(deps.config),
    testSentToday: await sentOn("test"),
    sentToday: await sentOn(deps.config.mode),
    monthMessages: month.messages, monthParts: month.parts,
    // Production sends only in ANR's real project (never elsewhere).
    productionHere: deps.production === true,
    provider: deps.config.mode === "simulated" ? "simulated" : "notifylk",
    deliveryReports: false,
    // Short links: the setting and whether a token is present, never the
    // token itself; and whether the customer link address is public.
    shortLinks: shortLinkMode(process.env),
    tinyUrlTokenSet: tokenSet(TINYURL_API_TOKEN.value()),
    customerLinkAddress: linkBase(process.env.CUSTOMER_LINK_BASE_URL,
      "test").base ? "public" : linkBase(process.env.CUSTOMER_LINK_BASE_URL,
        "simulated").base ? "local" : "not_configured"};
});

/**
 * Whether a secret holds a real value (placeholders count as missing).
 * @param {string|undefined} v Secret value.
 * @return {boolean} Set.
 */
function tokenSet(v: string | undefined): boolean {
  return typeof v === "string" && v.trim() !== "" &&
    !/^(not[-_ ]?set|placeholder|changeme)$/i.test(v.trim());
}

/**
 * Owner, test or production mode: ask Notify.lk whether the account is
 * active and its balance. Sends no message.
 */
export const checkSmsAccount = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 30,
  secrets: SECRETS,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  const db = getFirestore();
  await db.runTransaction((tx) => requireActiveOwner(tx, db, uid));
  const {config} = runtimeDeps();
  if ((config.mode !== "test" && config.mode !== "production") ||
      !config.credentials) {
    throw new HttpsError("failed-precondition", "Available in test or " +
      "production mode with Notify.lk credentials set on the server.");
  }
  return notifyLkAccount(config.credentials);
});
