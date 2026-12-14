import {cert, initializeApp} from "firebase-admin/app";
import {FieldValue, getFirestore, Timestamp} from "firebase-admin/firestore";
import {onCall, HttpsError} from "firebase-functions/v2/https";
import {validateLayout, validateTrip, conflicts,
  TURNAROUND_MINUTES} from "./validation";
import {assertEnabledEnvironment, requirePermission, requireSignedIn}
  from "./guards";
import {maintenanceConflict} from "./maintenance";
import {belongsHere, demoData} from "./environment";
import {busCrewSnapshot, NormalizedCrew, parseCrewFields} from "./bus_crew";

/**
 * Initialize Firebase Admin using GOOGLE_SERVICE_ACCOUNT_JSON when present.
 */
function initializeAdminApp(): void {
  const raw = process.env.GOOGLE_SERVICE_ACCOUNT_JSON;
  if (!raw) {
    initializeApp();
    return;
  }
  const parsed: unknown = JSON.parse(raw);
  if (typeof parsed !== "object" || parsed === null ||
      !("project_id" in parsed) || typeof parsed.project_id !== "string" ||
      !("client_email" in parsed) || typeof parsed.client_email !== "string" ||
      !("private_key" in parsed) || typeof parsed.private_key !== "string") {
    throw new Error("GOOGLE_SERVICE_ACCOUNT_JSON is not a service account.");
  }
  initializeApp({
    credential: cert({
      projectId: parsed.project_id,
      clientEmail: parsed.client_email,
      privateKey: parsed.private_key,
    }),
    projectId: parsed.project_id,
  });
}

initializeAdminApp();
const db = getFirestore();

/**
 * Only accept a single document ID, never a path.
 * @param {unknown} value Candidate ID.
 * @return {boolean} Whether the ID is valid.
 */
function validId(value: unknown): value is string {
  return typeof value === "string" && /^[A-Za-z0-9_-]{1,128}$/.test(value);
}

// This first implementation is deliberately restricted to the demo emulator.
// Booking, cancellation, payment and refund records follow, then the customer
// text message queue (sms_queue.ts).
export const openTrip = onCall({
  region: "us-central1",
  maxInstances: 1,
  timeoutSeconds: 60,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  const payload = request.data || {};
  if (!validId(payload.tripId) ||
      !Number.isInteger(payload.layoutRevision) ||
      payload.layoutRevision < 1 ||
      payload.confirmedLayout !== true ||
      payload.confirmedAvailability !== true) {
    throw new HttpsError("invalid-argument",
      "Review the layout and confirm both checks before opening.");
  }

  let crewOverride: NormalizedCrew | undefined;
  if (payload.crew !== undefined && payload.crew !== null) {
    try {
      crewOverride = parseCrewFields(payload.crew);
    } catch (error) {
      throw new HttpsError("invalid-argument",
        error instanceof Error ? error.message : "Review the crew details.");
    }
  }

  const tripId: string = payload.tripId;
  const draftRef = db.collection("trip_drafts").doc(tripId);
  const tripRef = db.collection("trips").doc(tripId);

  return db.runTransaction(async (tx) => {
    // Re-read authorization within the transaction, including on retries.
    await requirePermission(tx, db, uid, "manageFleet");
    const existing = await tx.get(tripRef);
    if (existing.exists) {
      // Same draft ID is the idempotency key. Never allocate a second trip.
      return {tripId, status: existing.get("status"), alreadyOpen: true};
    }
    const draftSnapshot = await tx.get(draftRef);
    const draft = draftSnapshot.data();
    if (!draft || draft.status !== "draft" ||
        !validId(draft.busId) || !validId(draft.routeId)) {
      throw new HttpsError("failed-precondition",
        "This trip draft is invalid.");
    }
    if (!(draft.departureAt instanceof Timestamp) ||
        !(draft.arrivalAt instanceof Timestamp)) {
      throw new HttpsError("failed-precondition", "Trip times are invalid.");
    }
    const busRef = db.collection("buses").doc(draft.busId);
    const layoutRef = db.collection("bus_layout_drafts").doc(draft.busId);
    const routeRef = db.collection("routes").doc(draft.routeId);
    // All assignment writers must read AND write this bus lock document.
    // It serializes two requests even when their trip query is initially empty.
    const lockRef = db.collection("bus_assignment_locks").doc(draft.busId);
    const lock = await tx.get(lockRef);
    const bus = (await tx.get(busRef)).data();
    const route = (await tx.get(routeRef)).data();
    const layoutDraft = (await tx.get(layoutRef)).data();
    if (!bus || !layoutDraft || !route || route.active !== true) {
      throw new HttpsError("failed-precondition",
        "Save the bus, layout draft, and active route first.");
    }
    if (typeof bus.registration !== "string" || typeof bus.name !== "string" ||
        typeof bus.isAc !== "boolean" || typeof route.name !== "string" ||
        !Array.isArray(route.stops) || route.stops.length < 2 ||
        route.stops.length > 12 || route.stops.some((s: unknown) =>
      typeof s !== "string" || s.trim().length === 0 || s.length > 100)) {
      throw new HttpsError("failed-precondition",
        "Bus or route data is invalid.");
    }
    let layout;
    try {
      validateTrip(draft.departureAt.toMillis(), draft.arrivalAt.toMillis(),
        draft.fareMinor, Date.now());
      layout = validateLayout(
        layoutDraft, bus.seatCount, payload.layoutRevision);
    } catch (error) {
      throw new HttpsError("failed-precondition",
        error instanceof Error ? error.message : "Review the trip details.");
    }
    // Single-field query; no composite index needed. Suitable for this small
    // demo fleet. A production scheduling service will use bounded queries.
    const assigned = await tx.get(db.collection("trips")
      .where("busId", "==", draft.busId));
    const proposed = {
      departureMs: draft.departureAt.toMillis(),
      arrivalMs: draft.arrivalAt.toMillis(),
    };
    for (const document of assigned.docs) {
      const other = document.data();
      if (other.status === "cancelled") continue;
      if (!(other.departureAt instanceof Timestamp) ||
          !(other.arrivalAt instanceof Timestamp)) {
        throw new HttpsError("failed-precondition",
          "An existing bus assignment has invalid times. Review it first.");
      }
      if (conflicts(proposed, {
        departureMs: other.departureAt.toMillis(),
        arrivalMs: other.arrivalAt.toMillis(),
      })) {
        throw new HttpsError("failed-precondition",
          "This bus already has an overlapping trip or less than " +
          "30 minutes between trips. Choose another time or bus.");
      }
    }
    // Maintenance availability (separate from the scheduling checks above).
    const unavailable = await maintenanceConflict(tx, db, draft.busId,
      proposed.departureMs, proposed.arrivalMs);
    if (unavailable) throw new HttpsError("failed-precondition", unavailable);
    // All reads precede these writes. Admin SDK bypasses client security rules,
    // so ownership and every business check are enforced above.
    const now = FieldValue.serverTimestamp();
    tx.set(lockRef, {
      revision: Number(lock.get("revision") || 0) + 1,
      updatedAt: now,
    });
    const validOffsets = Array.isArray(route.stopOffsets) &&
      route.stopOffsets.length === route.stops.length &&
      route.stopOffsets.every((m: unknown) =>
        Number.isInteger(m) && (m as number) >= 0 && (m as number) <= 2880);
    tx.create(tripRef, {
      sourceDraftId: tripId,
      busId: draft.busId,
      routeId: draft.routeId,
      departureAt: draft.departureAt,
      arrivalAt: draft.arrivalAt,
      fareMinor: draft.fareMinor,
      status: "open",
      testOnly: demoData(),
      bus: {
        registration: bus.registration,
        name: bus.name,
        isAc: bus.isAc,
        ...busCrewSnapshot(bus, crewOverride),
      },
      route: {
        name: route.name,
        stops: route.stops,
        ...(validOffsets ? {stopOffsets: route.stopOffsets} : {}),
      },
      layout,
      seatNumbers: layout.cells.filter((n) => n > 0),
      seatCount: layout.seatCount,
      turnaroundMinutes: TURNAROUND_MINUTES,
      verification: {
        layoutConfirmed: true,
        availabilityConfirmed: true,
        verifiedBy: uid,
        verifiedAt: now,
        note: "Local owner review; maintenance/location checked manually",
      },
      openedBy: uid,
      openedAt: now,
    });
    tx.update(draftRef, {status: "open", openedTripId: tripId, openedAt: now});
    tx.create(db.collection("activity_logs").doc("open_" + tripId), {
      action: "trip_opened", tripId, busId: draft.busId,
      actorUid: uid, at: now, testOnly: demoData(),
    });
    return {tripId, status: "open", alreadyOpen: false};
  });
});

/**
 * Update the assigned driver and/or conductor on an existing opened trip.
 * Does not alter the permanent bus profile.
 */
export const updateTripCrew = onCall({
  region: "us-central1",
  maxInstances: 1,
  timeoutSeconds: 60,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  const d = (request.data || {}) as Record<string, unknown>;
  if (!validId(d.tripId) || !validId(d.requestId)) {
    throw new HttpsError("invalid-argument",
      "Invalid trip or request reference.");
  }
  let crew: NormalizedCrew;
  try {
    crew = parseCrewFields(d);
  } catch (error) {
    throw new HttpsError("invalid-argument",
      error instanceof Error ? error.message : "Invalid crew details.");
  }

  const tripId = d.tripId;
  const requestId = d.requestId;
  const tripRef = db.collection("trips").doc(tripId);
  const logRef = db.collection("activity_logs").doc(`crew_${requestId}`);
  const fingerprint = JSON.stringify({uid, tripId, ...crew});

  return db.runTransaction(async (tx) => {
    const staff = await requirePermission(tx, db, uid, "manageFleet");
    const existingLog = await tx.get(logRef);
    if (existingLog.exists) {
      if (existingLog.get("fingerprint") !== fingerprint) {
        throw new HttpsError("already-exists",
          "This request reference was used for different crew details.");
      }
      return {tripId, alreadyUpdated: true};
    }
    const tripSnap = await tx.get(tripRef);
    const trip = tripSnap.data();
    if (!trip || !belongsHere(trip)) {
      throw new HttpsError("not-found", "Trip not found.");
    }
    if (trip.status === "cancelled") {
      throw new HttpsError("failed-precondition",
        "Cannot update crew on a cancelled trip.");
    }
    const prevBus = (trip.bus && typeof trip.bus === "object" ?
      trip.bus : {}) as Record<string, unknown>;
    const before = busCrewSnapshot(prevBus);
    const after = busCrewSnapshot(prevBus, crew);
    const now = FieldValue.serverTimestamp();
    // Replace `bus` cleanly without dotted paths or FieldValue.delete() so
    // the Cloudflare Worker Firestore adapter matches Admin SDK.
    tx.update(tripRef, {
      bus: {
        registration: prevBus.registration ?? null,
        name: prevBus.name ?? null,
        isAc: prevBus.isAc ?? false,
        ...after,
      },
      crewUpdatedBy: uid,
      crewUpdatedAt: now,
    });
    tx.create(logRef, {
      category: "trip",
      action: "trip_crew_updated",
      tripId,
      before,
      after,
      actorUid: uid,
      actorName: typeof staff.name === "string" && staff.name.trim() ?
        staff.name : null,
      at: now,
      testOnly: demoData(),
      fingerprint,
    });
    return {tripId, alreadyUpdated: false};
  });
});

export {bookSeats} from "./book_seats";
export {markBoarded, updateBookingDetails, changeBookingSeats}
  from "./edit_booking";
export {cancelBooking} from "./cancel_booking";
export {cancelSeats} from "./cancel_seats";
export {recordPayment} from "./record_payment";
export {recordRefund} from "./record_refund";
export {backfillBookingSearch} from "./backfill_booking_search";
export {cashReport, tripReport, collectionsReport} from "./reports";
export {saveScheduleTemplate, toggleScheduleTemplate,
  generateTripsFromSchedule} from "./schedules";
export {setBusMaintenance, changeBusMaintenanceEnd, resolveBusMaintenance}
  from "./maintenance";
export {createStaffAccount, updateStaffAccess, issueStaffSetupLink}
  from "./staff_admin";
export {sendQueuedMessage, sweepMessageQueue, resendMessage,
  reviewMessageOutcome, approveTestMessage, declineTestMessage,
  prepareTestLink,
  processMessageQueue,
  smsSettingsStatus, checkSmsAccount} from "./sms_queue";
export {customerPage} from "./customer_page";
export {createCustomerLink, revokeCustomerLinks, openSimulatedCustomerPage}
  from "./customer_links_admin";
export {prepareWhatsAppMessage} from "./whatsapp_message";
export {saveCrewMember, recordTripCrewAttendance, recordTripExpense,
  voidTripExpense} from "./trip_finance";
