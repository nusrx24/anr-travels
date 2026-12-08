// Owner actions for customer confirmation links: create one to share by
// hand (the token is shown ONCE and never stored), and revoke every link of
// a booking (e.g. a link reached the wrong person). Both are recorded in the
// booking's history without the token.
import {Firestore, getFirestore, Timestamp} from "firebase-admin/firestore";
import {onCall, HttpsError} from "firebase-functions/v2/https";
import {linkBase, linkExpiry, linkFor, newToken, tokenHash}
  from "./customer_link";
import {belongsHere, demoData} from "./environment";
import {eventBase} from "./events";
import {readSmsConfig} from "./sms_config";
import {assertEnabledEnvironment, assertLocalDemo, requireActiveOwner,
  requireSignedIn}
  from "./guards";

const ID = /^[A-Za-z0-9_-]{1,128}$/;

/**
 * Validate {tripId, bookingId, requestId}.
 * @param {unknown} data Request data.
 * @return {Object} Valid IDs.
 */
function ids(data: unknown): {tripId: string; bookingId: string;
  requestId: string} {
  const d = (data ?? {}) as Record<string, unknown>;
  for (const k of ["tripId", "bookingId", "requestId"]) {
    if (typeof d[k] !== "string" || !ID.test(d[k] as string)) {
      throw new HttpsError("invalid-argument", "Choose a booking.");
    }
  }
  return d as {tripId: string; bookingId: string; requestId: string};
}

/**
 * Create a customer link for one booking (owner only).
 * @param {Firestore} db Firestore.
 * @param {string} uid Caller.
 * @param {unknown} data Request data.
 * @param {number} now Now.
 * @return {Promise<Object>} The link (once) or "already created".
 */
export async function createLink(db: Firestore, uid: string, data: unknown,
  now: number): Promise<Record<string, unknown>> {
  const {tripId, bookingId, requestId} = ids(data);
  const tripRef = db.collection("trips").doc(tripId);
  const bookingRef = tripRef.collection("bookings").doc(bookingId);
  const eventRef = bookingRef.collection("events")
    .doc("customer_link_" + requestId);
  return db.runTransaction(async (tx) => {
    const staff = await requireActiveOwner(tx, db, uid);
    const [previous, bookingSnap, tripSnap] =
      await tx.getAll(eventRef, bookingRef, tripRef);
    // A retried request never shows (or creates) a second token.
    if (previous.exists) return {alreadyCreated: true};
    const booking = bookingSnap.data();
    if (!booking || !belongsHere(booking)) {
      throw new HttpsError("not-found", "Booking not found.");
    }
    const trip = tripSnap.data();
    const end = trip?.arrivalAt instanceof Timestamp ?
      trip.arrivalAt.toMillis() : trip?.departureAt instanceof Timestamp ?
        trip.departureAt.toMillis() : null;
    const token = newToken();
    const expiresAt = Timestamp.fromMillis(linkExpiry(now, end));
    tx.create(db.collection("customer_links").doc(tokenHash(token)), {
      tripId, bookingId, bookingKey: `${tripId}/${bookingId}`,
      source: "staff", createdBy: uid, createdAt: Timestamp.fromMillis(now),
      expiresAt, revokedAt: null, testOnly: demoData()});
    tx.create(eventRef, {...eventBase({actorUid: uid, staff, tripId,
      bookingId, passengerName: booking.passengerName}),
    action: "customer_link_created", expiresAt});
    const {base} = linkBase(process.env.CUSTOMER_LINK_BASE_URL,
      demoData() ? "simulated" : "production");
    return {alreadyCreated: false, token,
      url: base ? linkFor(base, token) : null,
      expiresAtMs: expiresAt.toMillis()};
  });
}

/**
 * Revoke every link of one booking (owner only).
 * @param {Firestore} db Firestore.
 * @param {string} uid Caller.
 * @param {unknown} data Request data.
 * @param {number} now Now.
 * @return {Promise<Object>} How many were revoked.
 */
export async function revokeLinks(db: Firestore, uid: string, data: unknown,
  now: number): Promise<Record<string, unknown>> {
  const {tripId, bookingId, requestId} = ids(data);
  const bookingRef = db.collection("trips").doc(tripId)
    .collection("bookings").doc(bookingId);
  const eventRef = bookingRef.collection("events")
    .doc("customer_links_revoked_" + requestId);
  return db.runTransaction(async (tx) => {
    const staff = await requireActiveOwner(tx, db, uid);
    const [previous, bookingSnap] = await tx.getAll(eventRef, bookingRef);
    if (previous.exists) {
      return {revoked: previous.get("revokedCount"), alreadyDone: true};
    }
    const booking = bookingSnap.data();
    if (!booking || !belongsHere(booking)) {
      throw new HttpsError("not-found", "Booking not found.");
    }
    const links = await tx.get(db.collection("customer_links")
      .where("bookingKey", "==", `${tripId}/${bookingId}`));
    const at = Timestamp.fromMillis(now);
    const name = typeof staff.name === "string" ? staff.name : null;
    let count = 0;
    for (const l of links.docs) {
      if (l.get("revokedAt")) continue;
      tx.update(l.ref, {revokedAt: at, revokedBy: uid, revokedByName: name,
        revokeReason: "revoked_by_owner"});
      count++;
    }
    tx.create(eventRef, {...eventBase({actorUid: uid, staff, tripId,
      bookingId, passengerName: booking.passengerName}),
    action: "customer_links_revoked", revokedCount: count});
    return {revoked: count, alreadyDone: false};
  });
}

/**
 * Owner, SIMULATED mode on the local demo only: the customer link that a
 * simulated text message carried, so the automatic flow can be inspected
 * without creating another link. Real sends are never kept.
 * @param {Firestore} db Firestore.
 * @param {string} uid Caller.
 * @param {unknown} data {messageId}.
 * @return {Promise<Object>} The link.
 */
export async function simulatedLink(db: Firestore, uid: string,
  data: unknown): Promise<{url: string}> {
  const d = (data ?? {}) as Record<string, unknown>;
  if (typeof d.messageId !== "string" ||
      !/^[A-Za-z0-9_~-]{1,450}$/.test(d.messageId)) {
    throw new HttpsError("invalid-argument", "Choose a message.");
  }
  if (readSmsConfig(process.env, {}).mode !== "simulated" || !demoData()) {
    throw new HttpsError("failed-precondition",
      "Only available for simulated text messages on the local demo.");
  }
  const messageId = d.messageId;
  return db.runTransaction(async (tx) => {
    await requireActiveOwner(tx, db, uid);
    const sent = (await tx.get(db.collection("simulated_inbox")
      .doc(messageId))).data();
    // The full link (a simulated short link never resolves).
    const url = typeof sent?.longUrl === "string" ? sent.longUrl :
      typeof sent?.text === "string" ?
        /^(\S+\/#[A-Za-z0-9_-]{22})$/m.exec(sent.text)?.[1] :
        undefined;
    if (!url) {
      throw new HttpsError("failed-precondition", "This simulated message " +
        "has no customer link (no address was configured when it was " +
        "sent).");
    }
    return {url};
  });
}

export const openSimulatedCustomerPage = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 30,
}, async (request) => {
  assertLocalDemo();
  const uid = requireSignedIn(request);
  return simulatedLink(getFirestore(), uid, request.data);
});

export const createCustomerLink = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 30,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  return createLink(getFirestore(), uid, request.data, Date.now());
});

export const revokeCustomerLinks = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 30,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  return revokeLinks(getFirestore(), uid, request.data, Date.now());
});
