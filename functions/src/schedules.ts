// Recurring schedule templates (`service_templates/{id}`) and duplicate-free
// trip draft generation (`trip_drafts/sched_{templateId}_{YYYY-MM-DD}`).
//
// Editing or deactivating a template never alters existing trip drafts or
// opened trips/bookings. Generating twice over the same date range skips
// dates that already have a draft or opened trip.
import {FieldValue, getFirestore, Timestamp} from "firebase-admin/firestore";
import {onCall, HttpsError} from "firebase-functions/v2/https";
import {assertEnabledEnvironment, requirePermission, requireSignedIn}
  from "./guards";
import {belongsHere, demoData} from "./environment";
import {planScheduleTrips, validateScheduleTemplate}
  from "./schedules_validation";

const ID = /^[A-Za-z0-9_-]{1,128}$/;

/**
 * Create or update a recurring schedule template (permission: manageFleet).
 */
export const saveScheduleTemplate = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  let input;
  try {
    input = validateScheduleTemplate(request.data);
  } catch (e) {
    throw new HttpsError("invalid-argument",
      e instanceof Error ? e.message : "Invalid schedule details.");
  }
  const db = getFirestore();
  const templateRef = input.templateId ?
    db.collection("service_templates").doc(input.templateId) :
    db.collection("service_templates").doc();
  const isUpdate = input.templateId !== null;

  return db.runTransaction(async (tx) => {
    const staff = await requirePermission(tx, db, uid, "manageFleet");
    const [existingSnap, routeSnap, busSnap] = await tx.getAll(
      templateRef,
      db.collection("routes").doc(input.routeId),
      db.collection("buses").doc(input.busId),
    );
    if (isUpdate) {
      const existing = existingSnap.data();
      if (!existing || !belongsHere(existing)) {
        throw new HttpsError("not-found", "Schedule not found.");
      }
    }
    const route = routeSnap.data();
    if (!route || route.active !== true) {
      throw new HttpsError("failed-precondition",
        "Choose an active route.");
    }
    const bus = busSnap.data();
    if (!bus) {
      throw new HttpsError("failed-precondition",
        "Choose a saved bus profile.");
    }
    const now = FieldValue.serverTimestamp();
    const actorName = typeof staff.name === "string" && staff.name.trim() ?
      staff.name : null;
    const fields = {
      name: input.name,
      routeId: input.routeId,
      routeName: typeof route.name === "string" ? route.name : "",
      busId: input.busId,
      busRegistration: typeof bus.registration === "string" ?
        bus.registration : input.busId,
      busName: typeof bus.name === "string" ? bus.name : "",
      busIsAc: bus.isAc === true,
      daysOfWeek: input.daysOfWeek,
      departureMinutes: input.departureMinutes,
      durationMinutes: input.durationMinutes,
      fareMinor: input.fareMinor,
      active: input.active,
      updatedBy: uid,
      updatedByName: actorName,
      updatedAt: now,
    };
    if (isUpdate) {
      tx.update(templateRef, fields);
    } else {
      tx.create(templateRef, {
        ...fields,
        createdBy: uid,
        createdByName: actorName,
        createdAt: now,
        testOnly: demoData(),
      });
    }
    tx.create(db.collection("activity_logs").doc(), {
      category: "schedule",
      action: isUpdate ? "schedule_updated" : "schedule_created",
      templateId: templateRef.id,
      name: input.name,
      routeId: input.routeId,
      busId: input.busId,
      fareMinor: input.fareMinor,
      active: input.active,
      actorUid: uid,
      actorName,
      at: now,
      testOnly: demoData(),
    });
    return {templateId: templateRef.id, updated: isUpdate};
  });
});

/**
 * Activate or deactivate a schedule template without altering existing trips.
 */
export const toggleScheduleTemplate = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  const d = (request.data ?? {}) as Record<string, unknown>;
  if (typeof d.templateId !== "string" || !ID.test(d.templateId) ||
      typeof d.active !== "boolean") {
    throw new HttpsError("invalid-argument", "Choose a schedule.");
  }
  const db = getFirestore();
  const ref = db.collection("service_templates").doc(d.templateId);
  return db.runTransaction(async (tx) => {
    const staff = await requirePermission(tx, db, uid, "manageFleet");
    const snap = await tx.get(ref);
    const current = snap.data();
    if (!current || !belongsHere(current)) {
      throw new HttpsError("not-found", "Schedule not found.");
    }
    const now = FieldValue.serverTimestamp();
    const actorName = typeof staff.name === "string" && staff.name.trim() ?
      staff.name : null;
    tx.update(ref, {
      active: d.active,
      updatedBy: uid,
      updatedByName: actorName,
      updatedAt: now,
    });
    tx.create(db.collection("activity_logs").doc(), {
      category: "schedule",
      action: d.active ? "schedule_activated" : "schedule_deactivated",
      templateId: ref.id,
      name: current.name ?? null,
      actorUid: uid,
      actorName,
      at: now,
      testOnly: demoData(),
    });
    return {templateId: ref.id, active: d.active};
  });
});

/**
 * Generate dated trip drafts from an active schedule over [fromDay, toDay].
 * Deterministic draft IDs prevent duplicates across repeated runs.
 */
export const generateTripsFromSchedule = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  const d = (request.data ?? {}) as Record<string, unknown>;
  if (typeof d.templateId !== "string" || !ID.test(d.templateId)) {
    throw new HttpsError("invalid-argument", "Choose a schedule.");
  }
  const db = getFirestore();
  const templateRef = db.collection("service_templates").doc(d.templateId);

  return db.runTransaction(async (tx) => {
    const staff = await requirePermission(tx, db, uid, "manageFleet");
    const templateSnap = await tx.get(templateRef);
    const tpl = templateSnap.data();
    if (!tpl || !belongsHere(tpl)) {
      throw new HttpsError("not-found", "Schedule not found.");
    }
    if (tpl.active !== true) {
      throw new HttpsError("failed-precondition",
        "This schedule is inactive. Activate it before generating trips.");
    }
    const [routeSnap, busSnap] = await tx.getAll(
      db.collection("routes").doc(String(tpl.routeId)),
      db.collection("buses").doc(String(tpl.busId)),
    );
    if (!routeSnap.exists || routeSnap.get("active") !== true ||
        !busSnap.exists) {
      throw new HttpsError("failed-precondition",
        "The schedule's route or bus is no longer available.");
    }
    let planned;
    try {
      planned = planScheduleTrips({
        templateId: templateSnap.id,
        daysOfWeek: Array.isArray(tpl.daysOfWeek) ?
          tpl.daysOfWeek.map(Number) : [],
        departureMinutes: Number(tpl.departureMinutes),
        durationMinutes: Number(tpl.durationMinutes),
        fromDay: d.fromDay,
        toDay: d.toDay,
        nowMs: Date.now(),
      });
    } catch (e) {
      throw new HttpsError("invalid-argument",
        e instanceof Error ? e.message : "Invalid date range.");
    }
    if (planned.length === 0) {
      return {
        templateId: templateSnap.id,
        created: 0,
        skippedExisting: 0,
        createdIds: [] as string[],
      };
    }
    const draftRefs = planned.map((p) =>
      db.collection("trip_drafts").doc(p.draftId));
    const tripRefs = planned.map((p) =>
      db.collection("trips").doc(p.draftId));
    const existingSnaps = await tx.getAll(...draftRefs, ...tripRefs);
    const now = FieldValue.serverTimestamp();
    const createdIds: string[] = [];
    let skippedExisting = 0;

    for (let i = 0; i < planned.length; i++) {
      const draftExists = existingSnaps[i].exists;
      const tripExists = existingSnaps[planned.length + i].exists;
      if (draftExists || tripExists) {
        skippedExisting++;
        continue;
      }
      const p = planned[i];
      tx.create(draftRefs[i], {
        routeId: tpl.routeId,
        busId: tpl.busId,
        departureAt: Timestamp.fromMillis(p.departureMs),
        arrivalAt: Timestamp.fromMillis(p.arrivalMs),
        fareMinor: tpl.fareMinor,
        status: "draft",
        scheduleTemplateId: templateSnap.id,
        scheduleDay: p.day,
        createdBy: uid,
        createdAt: now,
      });
      createdIds.push(p.draftId);
    }

    if (createdIds.length > 0) {
      const actorName = typeof staff.name === "string" && staff.name.trim() ?
        staff.name : null;
      tx.create(db.collection("activity_logs").doc(), {
        category: "schedule",
        action: "schedule_trips_generated",
        templateId: templateSnap.id,
        name: tpl.name ?? null,
        fromDay: d.fromDay,
        toDay: d.toDay,
        createdCount: createdIds.length,
        skippedExisting,
        actorUid: uid,
        actorName,
        at: now,
        testOnly: demoData(),
      });
    }
    return {
      templateId: templateSnap.id,
      created: createdIds.length,
      skippedExisting,
      createdIds,
    };
  });
});

