import {DocumentReference, FieldValue, Firestore, getFirestore, Timestamp,
  Transaction} from "firebase-admin/firestore";
import {onCall, HttpsError} from "firebase-functions/v2/https";
import {assertEnabledEnvironment, requirePermission, requireSignedIn}
  from "./guards";
import {SL_OFFSET_MS} from "./reports";

// Bus maintenance / unavailability periods: bus_maintenance/{blockId}.
//
// This records MAINTENANCE availability only. A bus that is operational may
// still be busy with another trip (checked by openTrip's overlap and
// turnaround rules), and its physical location / repositioning time remain
// manual checks. Every function here, and openTrip, reads and writes the
// bus's bus_assignment_locks/{busId} document, so they run one at a time per
// bus and cannot bypass each other's checks.
//
// A block never cancels bookings, refunds money, moves passengers or
// releases seats. Open trips it overlaps get `maintenanceBlockIds`, which
// pauses NEW bookings (bookSeats) while the block applies; cancellations
// and refunds keep working. Resolving removes the hold; it never changes a
// trip's status.

const ID = /^[A-Za-z0-9_-]{1,128}$/;
const DAY_MS = 86400000;

/**
 * Whether a block [start, end) overlaps a trip [departure, arrival].
 * @param {number} start Block start.
 * @param {number|null} end Block end, or null for "until returned".
 * @param {number} departure Trip departure.
 * @param {number} arrival Trip arrival.
 * @return {boolean} True when they overlap.
 */
export function blockOverlaps(start: number, end: number | null,
  departure: number, arrival: number): boolean {
  return start < Math.max(arrival, departure + 1) &&
    (end === null || end > departure);
}

/**
 * "08/12/2026 14:30" in Sri Lankan time, for messages.
 * @param {number} ms UTC milliseconds.
 * @return {string} Text.
 */
export function sriLankaText(ms: number): string {
  const d = new Date(ms + SL_OFFSET_MS).toISOString();
  return `${d.slice(8, 10)}/${d.slice(5, 7)}/${d.slice(0, 4)} ` +
    `${d.slice(11, 16)}`;
}

/**
 * Validate a requested period.
 * @param {unknown} startMs Start, UTC ms.
 * @param {unknown} endMs End, UTC ms, or null.
 * @param {number} now Server time.
 * @return {Object} Validated start and end.
 */
export function validatePeriod(startMs: unknown, endMs: unknown,
  now: number): {start: number; end: number | null} {
  if (!Number.isSafeInteger(startMs) ||
      Number(startMs) < now - 30 * DAY_MS ||
      Number(startMs) > now + 366 * DAY_MS) {
    throw new Error("Choose a start within the last 30 days or the next " +
      "year.");
  }
  if (endMs === null || endMs === undefined) {
    return {start: Number(startMs), end: null};
  }
  if (!Number.isSafeInteger(endMs) || Number(endMs) <= Number(startMs) ||
      Number(endMs) <= now || Number(endMs) > now + 2 * 366 * DAY_MS) {
    throw new Error("The end must be after the start and in the future.");
  }
  return {start: Number(startMs), end: Number(endMs)};
}

type Affected = {tripId: string; departureMs: number; arrivalMs: number;
  routeName: string | null};

/**
 * Open trips of a bus that a period overlaps (read inside the transaction).
 * @param {Transaction} tx Transaction.
 * @param {Firestore} db Firestore.
 * @param {string} busId Bus.
 * @param {number} start Period start.
 * @param {number|null} end Period end.
 * @return {Promise<Affected[]>} Affected trips, by departure.
 */
async function affectedTrips(tx: Transaction, db: Firestore, busId: string,
  start: number, end: number | null): Promise<Affected[]> {
  const trips = await tx.get(db.collection("trips")
    .where("busId", "==", busId));
  const result: Affected[] = [];
  for (const t of trips.docs) {
    const dep = t.get("departureAt");
    const arr = t.get("arrivalAt");
    if (t.get("status") !== "open" || !(dep instanceof Timestamp)) continue;
    const arrival = arr instanceof Timestamp ? arr.toMillis() :
      dep.toMillis();
    if (blockOverlaps(start, end, dep.toMillis(), arrival)) {
      result.push({tripId: t.id, departureMs: dep.toMillis(),
        arrivalMs: arrival, routeName: t.get("route")?.name ?? null});
    }
  }
  return result.sort((a, b) => a.departureMs - b.departureMs);
}

const sameSet = (a: string[], b: unknown) => Array.isArray(b) &&
  b.length === a.length && [...a].sort().join("|") ===
    [...(b as string[])].sort().join("|");

/**
 * Confirmed booking counts for the acknowledgement screen (outside the
 * transaction; informational).
 * @param {Firestore} db Firestore.
 * @param {Affected[]} trips Trips.
 * @return {Promise<Object[]>} Trips with counts.
 */
async function withCounts(db: Firestore, trips: Affected[]) {
  return Promise.all(trips.map(async (t) => ({
    ...t,
    confirmedBookings: (await db.collection("trips").doc(t.tripId)
      .collection("bookings").where("status", "==", "confirmed").count()
      .get()).data().count,
  })));
}

/**
 * Read, then (later) write, the bus lock that serialises bus assignments.
 * @param {Transaction} tx Transaction.
 * @param {Firestore} db Firestore.
 * @param {string} busId Bus.
 * @return {Promise<Function>} Call before other writes to bump the lock.
 */
async function lockBus(tx: Transaction, db: Firestore, busId: string) {
  const ref = db.collection("bus_assignment_locks").doc(busId);
  const lock = await tx.get(ref);
  return () => tx.set(ref, {
    revision: Number(lock.get("revision") || 0) + 1,
    updatedAt: FieldValue.serverTimestamp(),
  });
}

/**
 * The staff member's name at the time of the action.
 * @param {Object} staff Staff profile (read on the server).
 * @return {string|null} Name, or null when not set.
 */
function actorName(staff: Record<string, unknown>): string | null {
  return typeof staff.name === "string" && staff.name.trim() ?
    staff.name : null;
}

/**
 * Idempotency for a maintenance request: the activity log entry ID.
 * @param {Transaction} tx Transaction.
 * @param {DocumentReference} logRef Log entry for this request ID.
 * @param {string} fingerprint Request details.
 * @return {Promise<Object|null>} Earlier result, or null when new.
 */
async function earlier(tx: Transaction, logRef: DocumentReference,
  fingerprint: string): Promise<Record<string, unknown> | null> {
  const log = await tx.get(logRef);
  if (!log.exists) return null;
  if (log.get("fingerprint") !== fingerprint) {
    throw new HttpsError("already-exists",
      "This request was already used for different details.");
  }
  return {blockId: log.get("blockId"), alreadyRecorded: true};
}

/** Mark a bus unavailable (maintenance) for a period. */
export const setBusMaintenance = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  const d = request.data || {};
  let period;
  try {
    if (typeof d.requestId !== "string" || !ID.test(d.requestId) ||
        typeof d.busId !== "string" || !ID.test(d.busId)) {
      throw new Error("Choose a bus.");
    }
    if (typeof d.reason !== "string" || !d.reason.trim() ||
        d.reason.trim().length > 200) {
      throw new Error("Enter a reason (1–200 characters).");
    }
    period = validatePeriod(d.startAtMs, d.endAtMs, Date.now());
  } catch (e) {
    throw new HttpsError("invalid-argument",
      e instanceof Error ? e.message : "Invalid maintenance period.");
  }
  const reason = d.reason.trim();
  const db = getFirestore();
  const blockRef = db.collection("bus_maintenance").doc(d.requestId);
  const logRef = db.collection("activity_logs").doc("maint_" + d.requestId);
  const fingerprint = JSON.stringify({uid, busId: d.busId, ...period,
    reason});
  const result: Record<string, unknown> =
    await db.runTransaction(async (tx) => {
      const staff = await requirePermission(tx, db, uid, "manageFleet");
      const previous = await earlier(tx, logRef, fingerprint);
      if (previous) return previous;
      const bumpLock = await lockBus(tx, db, d.busId);
      const bus = (await tx.get(db.collection("buses").doc(d.busId))).data();
      if (!bus) throw new HttpsError("not-found", "Bus not found.");
      const affected = await affectedTrips(tx, db, d.busId, period.start,
        period.end);
      const ids = affected.map((a) => a.tripId);
      if (ids.length && !sameSet(ids, d.acknowledgedTripIds)) {
        return {needsAcknowledgement: true, affected};
      }
      bumpLock();
      const now = Timestamp.now();
      const who = {actorUid: uid, actorName: actorName(staff)};
      tx.create(blockRef, {
        busId: d.busId, busRegistration: bus.registration ?? null,
        startAt: Timestamp.fromMillis(period.start),
        endAt: period.end === null ? null : Timestamp.fromMillis(period.end),
        reason, status: "active", affectedTripIds: ids,
        createdBy: uid, createdByName: who.actorName, createdAt: now,
        revision: 1,
        changes: [{action: "created", ...who, at: now,
          endAt: period.end === null ? null : Timestamp.fromMillis(period.end),
          affectedTripIds: ids}],
      });
      for (const id of ids) {
        tx.update(db.collection("trips").doc(id),
          {maintenanceBlockIds: FieldValue.arrayUnion(d.requestId)});
      }
      tx.create(logRef, {category: "maintenance",
        action: "maintenance_created", busId: d.busId, blockId: d.requestId,
        startAt: Timestamp.fromMillis(period.start),
        endAt: period.end === null ? null : Timestamp.fromMillis(period.end),
        reason, affectedTripIds: ids, ...who,
        at: FieldValue.serverTimestamp(), fingerprint});
      return {blockId: d.requestId, alreadyRecorded: false,
        affectedTripIds: ids};
    });
  if (result.needsAcknowledgement) {
    return {needsAcknowledgement: true,
      affected: await withCounts(db, result.affected as Affected[])};
  }
  return result;
});

/** Change the end of an active block (extend, shorten or make open-ended). */
export const changeBusMaintenanceEnd = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  const d = request.data || {};
  if (typeof d.requestId !== "string" || !ID.test(d.requestId) ||
      typeof d.blockId !== "string" || !ID.test(d.blockId)) {
    throw new HttpsError("invalid-argument", "Choose a maintenance period.");
  }
  const db = getFirestore();
  const blockRef = db.collection("bus_maintenance").doc(d.blockId);
  const logRef = db.collection("activity_logs").doc("maint_" + d.requestId);
  const fingerprint = JSON.stringify({uid, blockId: d.blockId,
    endAtMs: d.endAtMs ?? null});
  const result: Record<string, unknown> =
    await db.runTransaction(async (tx) => {
      const staff = await requirePermission(tx, db, uid, "manageFleet");
      const previous = await earlier(tx, logRef, fingerprint);
      if (previous) return previous;
      const block = (await tx.get(blockRef)).data();
      if (!block) throw new HttpsError("not-found", "Period not found.");
      if (block.status !== "active") {
        throw new HttpsError("failed-precondition",
          "This period has already ended or been resolved.");
      }
      let period;
      try {
        period = validatePeriod(block.startAt.toMillis(), d.endAtMs,
          block.startAt.toMillis());
        if (period.end !== null && period.end <= Date.now()) {
          throw new Error("The new end must be in the future. To end it now, " +
          "use Return to service.");
        }
      } catch (e) {
        throw new HttpsError("invalid-argument",
          e instanceof Error ? e.message : "Invalid end.");
      }
      const bumpLock = await lockBus(tx, db, block.busId);
      const affected = await affectedTrips(tx, db, block.busId, period.start,
        period.end);
      const ids = affected.map((a) => a.tripId);
      const before: string[] = Array.isArray(block.affectedTripIds) ?
        block.affectedTripIds : [];
      const added = affected.filter((a) => !before.includes(a.tripId));
      const removed = before.filter((id) => !ids.includes(id));
      if (added.length && !sameSet(added.map((a) => a.tripId),
        d.acknowledgedTripIds)) {
        return {needsAcknowledgement: true, affected: added};
      }
      bumpLock();
      const now = Timestamp.now();
      const who = {actorUid: uid, actorName: actorName(staff)};
      const endAt = period.end === null ? null :
        Timestamp.fromMillis(period.end);
      tx.update(blockRef, {endAt, affectedTripIds: ids,
        revision: Number(block.revision || 1) + 1,
        changes: FieldValue.arrayUnion({action: "end_changed", ...who, at: now,
          endAtBefore: block.endAt ?? null, endAt, addedTripIds:
          added.map((a) => a.tripId), removedTripIds: removed})});
      for (const a of added) {
        tx.update(db.collection("trips").doc(a.tripId),
          {maintenanceBlockIds: FieldValue.arrayUnion(d.blockId)});
      }
      for (const id of removed) {
        tx.update(db.collection("trips").doc(id),
          {maintenanceBlockIds: FieldValue.arrayRemove(d.blockId)});
      }
      tx.create(logRef, {category: "maintenance",
        action: "maintenance_end_changed", busId: block.busId,
        blockId: d.blockId, endAtBefore: block.endAt ?? null, endAt,
        addedTripIds: added.map((a) => a.tripId), removedTripIds: removed,
        ...who, at: FieldValue.serverTimestamp(), fingerprint});
      return {blockId: d.blockId, alreadyRecorded: false,
        affectedTripIds: ids};
    });
  if (result.needsAcknowledgement) {
    return {needsAcknowledgement: true,
      affected: await withCounts(db, result.affected as Affected[])};
  }
  return result;
});

/**
 * Return a bus to service now (or cancel a period that has not started).
 * Removes the booking pause from affected trips; never changes trip status.
 */
export const resolveBusMaintenance = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  const d = request.data || {};
  if (typeof d.requestId !== "string" || !ID.test(d.requestId) ||
      typeof d.blockId !== "string" || !ID.test(d.blockId) ||
      typeof d.note !== "string" || d.note.trim().length > 200) {
    throw new HttpsError("invalid-argument",
      "Choose a period; the note can be up to 200 characters.");
  }
  const note = d.note.trim();
  const db = getFirestore();
  const blockRef = db.collection("bus_maintenance").doc(d.blockId);
  const logRef = db.collection("activity_logs").doc("maint_" + d.requestId);
  const fingerprint = JSON.stringify({uid, blockId: d.blockId, note});
  return db.runTransaction(async (tx) => {
    const staff = await requirePermission(tx, db, uid, "manageFleet");
    const previous = await earlier(tx, logRef, fingerprint);
    if (previous) return previous;
    const block = (await tx.get(blockRef)).data();
    if (!block) throw new HttpsError("not-found", "Period not found.");
    if (block.status !== "active") {
      throw new HttpsError("failed-precondition",
        "This period has already been resolved.");
    }
    const bumpLock = await lockBus(tx, db, block.busId);
    const tripIds: string[] = Array.isArray(block.affectedTripIds) ?
      block.affectedTripIds : [];
    const trips = tripIds.length ? await tx.getAll(...tripIds.map((id) =>
      db.collection("trips").doc(id))) : [];
    bumpLock();
    const now = Timestamp.now();
    const who = {actorUid: uid, actorName: actorName(staff)};
    tx.update(blockRef, {status: "resolved", resolvedAt: now,
      resolvedBy: uid, resolvedByName: who.actorName, resolutionNote: note,
      revision: Number(block.revision || 1) + 1,
      changes: FieldValue.arrayUnion({action: "resolved", ...who, at: now,
        note})});
    for (const t of trips) {
      if (t.exists) {
        // Only the hold is removed; status (open/cancelled) is untouched.
        tx.update(t.ref,
          {maintenanceBlockIds: FieldValue.arrayRemove(d.blockId)});
      }
    }
    tx.create(logRef, {category: "maintenance",
      action: "maintenance_resolved", busId: block.busId,
      blockId: d.blockId, note, affectedTripIds: tripIds, ...who,
      at: FieldValue.serverTimestamp(), fingerprint});
    return {blockId: d.blockId, alreadyRecorded: false};
  });
});

/**
 * Active maintenance that overlaps a trip (used by openTrip, in its
 * transaction, after it has read the bus lock).
 * @param {Transaction} tx Transaction.
 * @param {Firestore} db Firestore.
 * @param {string} busId Bus.
 * @param {number} departure Trip departure.
 * @param {number} arrival Trip arrival.
 * @return {Promise<string|null>} Explanation, or null when none.
 */
export async function maintenanceConflict(tx: Transaction, db: Firestore,
  busId: string, departure: number, arrival: number): Promise<string | null> {
  const blocks = await tx.get(db.collection("bus_maintenance")
    .where("busId", "==", busId).where("status", "==", "active"));
  for (const b of blocks.docs) {
    const start = b.get("startAt").toMillis();
    const end = b.get("endAt") instanceof Timestamp ?
      b.get("endAt").toMillis() : null;
    if (blockOverlaps(start, end, departure, arrival)) {
      return "This bus is marked unavailable (maintenance) from " +
        `${sriLankaText(start)} ` +
        `${end === null ? "until returned to service" :
          "to " + sriLankaText(end)} (Sri Lankan time): ${b.get("reason")}. ` +
        "Choose another bus or time, or return the bus to service first.";
    }
  }
  return null;
}

/**
 * Why new bookings on a trip are paused by maintenance, or null.
 * @param {Transaction} tx Transaction (before any write).
 * @param {Firestore} db Firestore.
 * @param {Object} trip Trip data.
 * @return {Promise<string|null>} Explanation, or null.
 */
export async function maintenanceHold(tx: Transaction, db: Firestore,
  trip: Record<string, unknown>): Promise<string | null> {
  const ids = Array.isArray(trip.maintenanceBlockIds) ?
    (trip.maintenanceBlockIds as unknown[]).filter((x): x is string =>
      typeof x === "string" && ID.test(x)) : [];
  if (!ids.length || !(trip.departureAt instanceof Timestamp)) return null;
  const departure = trip.departureAt.toMillis();
  const arrival = trip.arrivalAt instanceof Timestamp ?
    trip.arrivalAt.toMillis() : departure;
  const blocks = await tx.getAll(...ids.map((id) =>
    db.collection("bus_maintenance").doc(id)));
  for (const b of blocks) {
    if (!b.exists || b.get("status") !== "active") continue;
    const end = b.get("endAt") instanceof Timestamp ?
      b.get("endAt").toMillis() : null;
    if (blockOverlaps(b.get("startAt").toMillis(), end, departure, arrival)) {
      return "New bookings are paused: this trip's bus is marked " +
        `unavailable (maintenance): ${b.get("reason")}. Existing bookings ` +
        "are kept; cancellations and refunds still work.";
    }
  }
  return null;
}
