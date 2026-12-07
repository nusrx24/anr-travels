import {FieldPath, FieldValue, getFirestore, Timestamp}
  from "firebase-admin/firestore";
import {onCall, HttpsError} from "firebase-functions/v2/https";
import {assertActiveOwner, assertLocalDemo, requireSignedIn}
  from "./guards";
import {bookingSearchFields, SEARCH_VERSION} from "./booking_search";

const TRIPS_PER_CALL = 10;
const WRITES_PER_BATCH = 400;

/**
 * Adds search fields to bookings created before search existed.
 *
 * Safe to repeat: fields are derived only from values that never change, a
 * booking already holding identical fields is not written, and ONLY the
 * search fields are updated (never status, money, seats or history). Each
 * call handles a bounded page of trips and returns a cursor; when the last
 * page is done, `app_meta/booking_search` records completion.
 */
export const backfillBookingSearch = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 120,
}, async (request) => {
  assertLocalDemo();
  const uid = requireSignedIn(request);
  const after = request.data?.afterTripId;
  if (after !== undefined && after !== null &&
      (typeof after !== "string" || !/^[A-Za-z0-9_-]{1,128}$/.test(after))) {
    throw new HttpsError("invalid-argument", "Invalid progress cursor.");
  }
  const db = getFirestore();
  await assertActiveOwner(db, uid);

  let query = db.collection("trips").orderBy(FieldPath.documentId())
    .limit(TRIPS_PER_CALL);
  if (after) query = query.startAfter(after);
  const trips = await query.get();

  let bookingsUpdated = 0;
  let bookingsSkipped = 0;
  for (const trip of trips.docs) {
    const departureAt = trip.get("departureAt");
    const bookings = await trip.ref.collection("bookings").get();
    if (!(departureAt instanceof Timestamp)) {
      bookingsSkipped += bookings.size;
      continue;
    }
    let batch = db.batch();
    let pending = 0;
    for (const booking of bookings.docs) {
      const d = booking.data();
      if (typeof d.passengerName !== "string" || typeof d.phone !== "string") {
        bookingsSkipped++;
        continue;
      }
      const fields = bookingSearchFields(booking.id, d.passengerName, d.phone,
        departureAt, departureAt.toMillis());
      const current = d.departureAt instanceof Timestamp &&
        d.departureAt.isEqual(departureAt) &&
        d.departureDay === fields.departureDay &&
        d.searchVersion === SEARCH_VERSION &&
        JSON.stringify(d.searchTokens) === JSON.stringify(fields.searchTokens);
      if (current) continue;
      batch.update(booking.ref, fields);
      bookingsUpdated++;
      if (++pending === WRITES_PER_BATCH) {
        await batch.commit();
        batch = db.batch();
        pending = 0;
      }
    }
    if (pending > 0) await batch.commit();
  }

  const done = trips.size < TRIPS_PER_CALL;
  if (done) {
    await db.collection("app_meta").doc("booking_search").set({
      version: SEARCH_VERSION, completedAt: FieldValue.serverTimestamp(),
      completedBy: uid,
    });
  }
  return {
    tripsScanned: trips.size, bookingsUpdated, bookingsSkipped, done,
    nextAfterTripId: done ? null : trips.docs[trips.size - 1].id,
  };
});
