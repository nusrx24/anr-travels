// Driver & conductor profiles, per-trip crew attendance, trip expenses, and
// real-time trip finance summaries. All money is exact integer minor units
// (LKR cents); no financial entry is ever deleted (mistakes are voided).
import {
  DocumentReference,
  DocumentSnapshot,
  FieldValue,
  getFirestore,
  QueryDocumentSnapshot,
  Timestamp,
  Transaction,
} from "firebase-admin/firestore";
import {HttpsError, onCall} from "firebase-functions/v2/https";
import {optionalCrewName, optionalCrewPhone} from "./bus_crew";
import {belongsHere, demoData} from "./environment";
import {assertEnabledEnvironment, requirePermission, requireSignedIn}
  from "./guards";

export const CREW_ROLES = ["driver", "conductor"] as const;
export type CrewRole = typeof CREW_ROLES[number];

export const ATTENDANCE_STATUSES = [
  "present", "absent", "substitute",
] as const;
export type AttendanceStatus = typeof ATTENDANCE_STATUSES[number];

export const EXPENSE_CATEGORIES = [
  "driver_wage", "conductor_wage", "crew_allowance",
  "fuel", "toll", "stand_fee", "repair", "other",
] as const;
export type ExpenseCategory = typeof EXPENSE_CATEGORIES[number];

const CREW_CATEGORIES = new Set<string>([
  "driver_wage", "conductor_wage", "crew_allowance",
]);
/** Driver and conductor pay comes only from attendance (counted once). */
const ATTENDANCE_ONLY = new Set<string>(["driver_wage", "conductor_wage"]);
const ID = /^[A-Za-z0-9_-]{1,128}$/;
const MAX_AMOUNT = 100000000; // Rs. 1,000,000.00 per entry

export type TripFinanceSummary = {
  driverSpendMinor: number;
  conductorSpendMinor: number;
  crewSpendMinor: number;
  otherExpenseMinor: number;
  totalExpenseMinor: number;
};

/**
 * Parse a required non-negative integer minor amount within bounds.
 * @param {unknown} raw Untrusted input.
 * @param {string} label Human label.
 * @param {boolean} allowZero Whether 0 is valid.
 * @return {number} Integer minor currency units.
 */
function parseMinor(raw: unknown, label: string, allowZero: boolean): number {
  if (typeof raw !== "number" || !Number.isSafeInteger(raw) ||
      (allowZero ? raw < 0 : raw <= 0) || raw > MAX_AMOUNT) {
    throw new Error(
      `${label} must be ${allowZero ? "zero or " : ""}a valid rupee amount.`);
  }
  return raw;
}

/**
 * Optional short trimmed text with max length.
 * @param {unknown} raw Untrusted value.
 * @param {number} max Maximum characters.
 * @param {string} label Human label.
 * @return {string} Trimmed string (empty when omitted).
 */
function optText(raw: unknown, max: number, label: string): string {
  if (raw === undefined || raw === null) return "";
  if (typeof raw !== "string") throw new Error(`${label} must be text.`);
  const trimmed = raw.trim();
  if (trimmed.length > max) {
    throw new Error(`${label} must be at most ${max} characters.`);
  }
  return trimmed;
}

/**
 * Compute exact expense totals from a trip's expense documents, skipping
 * voided entries.
 * @param {Array<Record<string, unknown>>} docs Expense records.
 * @return {TripFinanceSummary} Exact integer totals.
 */
export function summarizeExpenses(
  docs: Array<Record<string, unknown>>,
): TripFinanceSummary {
  let driverSpendMinor = 0;
  let conductorSpendMinor = 0;
  let crewSpendMinor = 0;
  let otherExpenseMinor = 0;
  for (const d of docs) {
    if (d.voided === true) continue;
    const amt = d.amountMinor;
    if (typeof amt !== "number" || !Number.isSafeInteger(amt) || amt <= 0) {
      continue;
    }
    const cat = String(d.category ?? "other");
    if (cat === "driver_wage") {
      driverSpendMinor += amt;
      crewSpendMinor += amt;
    } else if (cat === "conductor_wage") {
      conductorSpendMinor += amt;
      crewSpendMinor += amt;
    } else if (cat === "crew_allowance") {
      if (d.crewRole === "driver") driverSpendMinor += amt;
      else if (d.crewRole === "conductor") conductorSpendMinor += amt;
      crewSpendMinor += amt;
    } else if (CREW_CATEGORIES.has(cat)) {
      crewSpendMinor += amt;
    } else {
      otherExpenseMinor += amt;
    }
  }
  return {
    driverSpendMinor,
    conductorSpendMinor,
    crewSpendMinor,
    otherExpenseMinor,
    totalExpenseMinor: crewSpendMinor + otherExpenseMinor,
  };
}

/**
 * Validate a crew member profile payload.
 * @param {unknown} input Untrusted callable payload.
 * @return {Object} Normalized profile data.
 */
export function validateCrewMemberInput(input: unknown): {
  crewId?: string;
  requestId: string;
  name: string;
  role: CrewRole;
  phone: string;
  defaultTripWageMinor: number;
  licenseNo: string;
  notes: string;
  active: boolean;
} {
  if (!input || typeof input !== "object" || Array.isArray(input)) {
    throw new Error("Enter the crew member details.");
  }
  const d = input as Record<string, unknown>;
  if (typeof d.requestId !== "string" || !ID.test(d.requestId)) {
    throw new Error("Invalid request reference.");
  }
  let crewId: string | undefined;
  if (d.crewId !== undefined && d.crewId !== null && d.crewId !== "") {
    if (typeof d.crewId !== "string" || !ID.test(d.crewId)) {
      throw new Error("Invalid crew profile reference.");
    }
    crewId = d.crewId;
  }
  const name = optionalCrewName(d.name, "Name");
  if (!name) throw new Error("Enter a name.");
  if (typeof d.role !== "string" ||
      !(CREW_ROLES as readonly string[]).includes(d.role)) {
    throw new Error("Choose Driver or Conductor.");
  }
  const phone = optionalCrewPhone(d.phone, "Phone number");
  const defaultTripWageMinor = d.defaultTripWageMinor === undefined ||
      d.defaultTripWageMinor === null ? 0 :
    parseMinor(d.defaultTripWageMinor, "Default trip wage", true);
  const licenseNo = optText(d.licenseNo, 40, "License number");
  const notes = optText(d.notes, 300, "Notes");
  const active = d.active === undefined ? true : Boolean(d.active);
  return {
    crewId,
    requestId: d.requestId,
    name,
    role: d.role as CrewRole,
    phone,
    defaultTripWageMinor,
    licenseNo,
    notes,
    active,
  };
}

/**
 * Validate a per-trip crew attendance + pay payload.
 * @param {unknown} input Untrusted callable payload.
 * @return {Object} Normalized attendance data.
 */
export function validateAttendanceInput(input: unknown): {
  tripId: string;
  requestId: string;
  role: CrewRole;
  crewMemberId: string | null;
  name: string;
  phone: string;
  status: AttendanceStatus;
  wageMinor: number;
  allowanceMinor: number;
  paid: boolean;
  method: "cash" | "bank";
  note: string;
} {
  if (!input || typeof input !== "object" || Array.isArray(input)) {
    throw new Error("Enter attendance details.");
  }
  const d = input as Record<string, unknown>;
  if (typeof d.tripId !== "string" || !ID.test(d.tripId) ||
      typeof d.requestId !== "string" || !ID.test(d.requestId)) {
    throw new Error("Invalid trip or request reference.");
  }
  if (typeof d.role !== "string" ||
      !(CREW_ROLES as readonly string[]).includes(d.role)) {
    throw new Error("Choose Driver or Conductor.");
  }
  let crewMemberId: string | null = null;
  if (d.crewMemberId !== undefined && d.crewMemberId !== null &&
      d.crewMemberId !== "") {
    if (typeof d.crewMemberId !== "string" || !ID.test(d.crewMemberId)) {
      throw new Error("Invalid crew profile reference.");
    }
    crewMemberId = d.crewMemberId;
  }
  const name = optionalCrewName(d.name, "Crew member name");
  if (!name) throw new Error("Enter the driver or conductor name.");
  const phone = optionalCrewPhone(d.phone, "Phone number");
  if (typeof d.status !== "string" ||
      !(ATTENDANCE_STATUSES as readonly string[]).includes(d.status)) {
    throw new Error("Choose Present, Absent, or Substitute.");
  }
  const wageMinor = parseMinor(d.wageMinor ?? 0, "Trip wage", true);
  const allowanceMinor = parseMinor(d.allowanceMinor ?? 0, "Allowance", true);
  const method = d.method === "bank" ? "bank" : "cash";
  const paid = d.paid === true;
  const note = optText(d.note, 200, "Note");
  return {
    tripId: d.tripId,
    requestId: d.requestId,
    role: d.role as CrewRole,
    crewMemberId,
    name,
    phone,
    status: d.status as AttendanceStatus,
    wageMinor,
    allowanceMinor,
    paid,
    method,
    note,
  };
}

/**
 * Validate a per-trip expense payload.
 * @param {unknown} input Untrusted callable payload.
 * @return {Object} Normalized expense data.
 */
export function validateExpenseInput(input: unknown): {
  tripId: string;
  requestId: string;
  category: ExpenseCategory;
  amountMinor: number;
  method: "cash" | "bank";
  note: string;
  crewMemberId: string | null;
  crewName: string;
  crewRole: CrewRole | null;
} {
  if (!input || typeof input !== "object" || Array.isArray(input)) {
    throw new Error("Enter expense details.");
  }
  const d = input as Record<string, unknown>;
  if (typeof d.tripId !== "string" || !ID.test(d.tripId) ||
      typeof d.requestId !== "string" || !ID.test(d.requestId)) {
    throw new Error("Invalid trip or request reference.");
  }
  if (typeof d.category !== "string" ||
      !(EXPENSE_CATEGORIES as readonly string[]).includes(d.category)) {
    throw new Error("Choose a valid expense category.");
  }
  if (ATTENDANCE_ONLY.has(d.category)) {
    throw new Error("Record driver and conductor pay under Crew & " +
      "Attendance, so it is counted once.");
  }
  const amountMinor = parseMinor(d.amountMinor, "Expense amount", false);
  const method = d.method === "bank" ? "bank" : "cash";
  const note = optText(d.note, 200, "Note");
  let crewMemberId: string | null = null;
  if (d.crewMemberId !== undefined && d.crewMemberId !== null &&
      d.crewMemberId !== "") {
    if (typeof d.crewMemberId !== "string" || !ID.test(d.crewMemberId)) {
      throw new Error("Invalid crew reference.");
    }
    crewMemberId = d.crewMemberId;
  }
  const crewName = optionalCrewName(d.crewName, "Crew name");
  const crewRole: CrewRole | null = d.crewRole === "driver" ||
      d.crewRole === "conductor" ? d.crewRole : null;
  return {
    tripId: d.tripId,
    requestId: d.requestId,
    category: d.category as ExpenseCategory,
    amountMinor,
    method,
    note,
    crewMemberId,
    crewName,
    crewRole,
  };
}

/**
 * A trip's expense documents, read inside the transaction.
 * @param {Transaction} tx Firestore transaction.
 * @param {DocumentReference} tripRef Trip document reference.
 * @return {Promise<QueryDocumentSnapshot[]>} Expense documents.
 */
async function readExpenses(tx: Transaction, tripRef: DocumentReference):
  Promise<QueryDocumentSnapshot[]> {
  return (await tx.get(tripRef.collection("expenses"))).docs;
}

/**
 * The trip's totals once [changes] (expense ID → its new data, new or
 * existing) are applied to the expenses read in this transaction.
 * @param {QueryDocumentSnapshot[]} docs Expenses read in the transaction.
 * @param {Map} changes New data by expense ID.
 * @return {TripFinanceSummary} Exact integer totals.
 */
function summaryAfter(docs: QueryDocumentSnapshot[],
  changes: Map<string, Record<string, unknown>>): TripFinanceSummary {
  const list = docs.map((d) => changes.get(d.id) ?? d.data());
  for (const [id, data] of changes) {
    if (!docs.some((d) => d.id === id)) list.push(data);
  }
  return summarizeExpenses(list);
}

/**
 * A request ID seen before: fine when the details match (a retry after a
 * lost answer), refused when it carried different details (the first save
 * went through, so nothing is recorded twice).
 * @param {DocumentSnapshot} log The earlier request's activity entry.
 * @param {string} fingerprint This request's details.
 */
function sameRequest(log: DocumentSnapshot, fingerprint: string): void {
  const saved = log.get("fingerprint");
  if (typeof saved === "string" && saved !== fingerprint) {
    throw new HttpsError("already-exists", "This entry was already saved " +
      "with different details. Close this form and check the list before " +
      "adding it again.");
  }
}

/**
 * Create or update a reusable Driver or Conductor profile.
 */
export const saveCrewMember = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  let input;
  try {
    input = validateCrewMemberInput(request.data);
  } catch (e) {
    throw new HttpsError("invalid-argument",
      e instanceof Error ? e.message : "Invalid crew details.");
  }
  const db = getFirestore();
  const col = db.collection("crew_members");
  const ref = input.crewId ? col.doc(input.crewId) : col.doc();
  const logRef = db.collection("activity_logs")
    .doc(`crew_member_${input.requestId}`);
  const actorNameOf = (staff: Record<string, unknown>) =>
    typeof staff.name === "string" && staff.name.trim() ?
      staff.name.trim() : null;
  const fingerprint = JSON.stringify({uid, ...input});

  return db.runTransaction(async (tx) => {
    const staff = await requirePermission(tx, db, uid, "manageFleet");
    const [prevLog, existing] = await tx.getAll(logRef, ref);
    if (prevLog.exists) {
      sameRequest(prevLog, fingerprint);
      return {crewId: prevLog.get("crewId") ?? ref.id, alreadySaved: true};
    }
    if (input.crewId && (!existing.exists || !belongsHere(existing.data()))) {
      throw new HttpsError("not-found", "Crew profile not found.");
    }
    const now = FieldValue.serverTimestamp();
    const payload = {
      name: input.name,
      role: input.role,
      phone: input.phone,
      defaultTripWageMinor: input.defaultTripWageMinor,
      licenseNo: input.licenseNo,
      notes: input.notes,
      active: input.active,
      updatedBy: uid,
      updatedAt: now,
      testOnly: demoData(),
    };
    if (existing.exists) {
      tx.update(ref, payload);
    } else {
      tx.create(ref, {...payload, createdBy: uid, createdAt: now});
    }
    tx.create(logRef, {
      category: "fleet",
      action: existing.exists ? "crew_member_updated" : "crew_member_created",
      crewId: ref.id,
      name: input.name,
      role: input.role,
      active: input.active,
      actorUid: uid,
      actorName: actorNameOf(staff),
      at: now,
      testOnly: demoData(),
      fingerprint,
    });
    return {crewId: ref.id, alreadySaved: false};
  });
});

/**
 * Record Driver or Conductor attendance and per-trip wage/allowance for a
 * trip, automatically syncing the linked trip expense and trip finance summary.
 */
export const recordTripCrewAttendance = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  let input;
  try {
    input = validateAttendanceInput(request.data);
  } catch (e) {
    throw new HttpsError("invalid-argument",
      e instanceof Error ? e.message : "Invalid attendance details.");
  }
  const db = getFirestore();
  const tripRef = db.collection("trips").doc(input.tripId);
  const attRef = tripRef.collection("crew_attendance").doc(input.role);
  const logRef = db.collection("activity_logs").doc(`att_${input.requestId}`);
  const fingerprint = JSON.stringify({uid, ...input});

  return db.runTransaction(async (tx) => {
    const staff = await requirePermission(tx, db, uid, "manageFleet");
    const [prevLog, tripSnap, prevAtt] = await tx.getAll(
      logRef, tripRef, attRef);
    if (prevLog.exists) {
      sameRequest(prevLog, fingerprint);
      return {tripId: input.tripId, role: input.role, alreadyRecorded: true};
    }
    const trip = tripSnap.data();
    if (!trip || !belongsHere(trip)) {
      throw new HttpsError("not-found", "Trip not found.");
    }
    const expenses = await readExpenses(tx, tripRef);
    const now = Timestamp.now();
    const totalMinor = input.status === "absent" ? 0 :
      input.wageMinor + input.allowanceMinor;
    const actorName = typeof staff.name === "string" && staff.name.trim() ?
      staff.name.trim() : null;

    // This role's current pay entry: the one attendance last pointed to
    // (or `crew_<role>` from before corrections were kept). Pay entries are
    // never rewritten: a change voids the current one (with the reason and
    // its replacement) and adds a new one, so the history shows both.
    const pointer = prevAtt.get("expenseId");
    const currentId = typeof pointer === "string" ? pointer :
      `crew_${input.role}`;
    const current = expenses.find((d) => d.id === currentId &&
      d.get("voided") !== true);
    const pay: Record<string, unknown> = {
      amountMinor: totalMinor,
      wageMinor: input.status === "absent" ? 0 : input.wageMinor,
      allowanceMinor: input.status === "absent" ? 0 : input.allowanceMinor,
      method: input.method,
      paid: input.paid,
      crewMemberId: input.crewMemberId,
      crewName: input.name,
    };
    const unchanged = !!current && Object.entries(pay)
      .every(([k, v]) => (current.get(k) ?? null) === v);
    const changes = new Map<string, Record<string, unknown>>();
    let expenseId: string | null = current?.id ?? null;
    if (!unchanged) {
      const newId = totalMinor > 0 ? `att_${input.requestId}` : null;
      if (current) {
        const voiding = {
          voided: true,
          voidReason: input.status === "absent" ?
            "Corrected: marked absent" : "Corrected: attendance changed",
          voidedBy: uid,
          voidedByName: actorName,
          voidedAt: now,
          replacedBy: newId,
        };
        changes.set(current.id, {...current.data(), ...voiding});
        tx.update(current.ref, voiding);
      }
      if (newId) {
        const entry: Record<string, unknown> = {
          tripId: input.tripId,
          category: input.role === "driver" ? "driver_wage" :
            "conductor_wage",
          ...pay,
          crewRole: input.role,
          note: input.note ||
            `${input.role === "driver" ? "Driver" : "Conductor"}` +
            ` (${input.name}) — ${input.status}`,
          source: "attendance",
          replaces: current?.id ?? null,
          voided: false,
          voidReason: null,
          recordedBy: uid,
          recordedByName: actorName,
          recordedAt: now,
          testOnly: demoData(),
        };
        changes.set(newId, entry);
        tx.create(tripRef.collection("expenses").doc(newId), entry);
      }
      expenseId = newId;
    }
    const financeSummary = summaryAfter(expenses, changes);

    const prevSummary = trip.attendanceSummary &&
      typeof trip.attendanceSummary === "object" ?
      trip.attendanceSummary as Record<string, unknown> : {};
    const nextSummary = {
      ...prevSummary,
      [input.role]: {
        crewMemberId: input.crewMemberId,
        name: input.name,
        status: input.status,
        wageMinor: input.status === "absent" ? 0 : input.wageMinor,
        allowanceMinor: input.status === "absent" ? 0 : input.allowanceMinor,
        totalMinor,
        paid: input.paid,
      },
    };

    const routeName = trip.route && typeof trip.route === "object" &&
      typeof (trip.route as Record<string, unknown>).name === "string" ?
      (trip.route as Record<string, unknown>).name : "";
    const busReg = trip.bus && typeof trip.bus === "object" &&
      typeof (trip.bus as Record<string, unknown>).registration === "string" ?
      (trip.bus as Record<string, unknown>).registration : "";

    tx.set(attRef, {
      tripId: input.tripId,
      routeName,
      busRegistration: busReg,
      departureAt: trip.departureAt ?? null,
      role: input.role,
      crewMemberId: input.crewMemberId,
      name: input.name,
      phone: input.phone,
      status: input.status,
      wageMinor: input.status === "absent" ? 0 : input.wageMinor,
      allowanceMinor: input.status === "absent" ? 0 : input.allowanceMinor,
      totalMinor,
      paid: input.paid,
      method: input.method,
      note: input.note,
      recordedBy: prevAtt.exists ? (prevAtt.get("recordedBy") ?? uid) : uid,
      recordedByName: prevAtt.exists ?
        (prevAtt.get("recordedByName") ?? actorName) : actorName,
      recordedAt: prevAtt.exists && prevAtt.get("recordedAt") instanceof
          Timestamp ? prevAtt.get("recordedAt") : now,
      // The pay entry this attendance stands for (null: none, e.g. absent).
      expenseId,
      updatedBy: uid,
      updatedAt: now,
      testOnly: demoData(),
    });
    tx.update(tripRef, {
      attendanceSummary: nextSummary,
      financeSummary,
      financeUpdatedAt: now,
    });
    tx.create(logRef, {
      category: "trip",
      action: "trip_crew_attendance_recorded",
      tripId: input.tripId,
      role: input.role,
      crewMemberId: input.crewMemberId,
      name: input.name,
      status: input.status,
      totalMinor,
      paid: input.paid,
      expenseId,
      replacedExpenseId: unchanged ? null : current?.id ?? null,
      actorUid: uid,
      actorName,
      at: now,
      testOnly: demoData(),
      fingerprint,
    });
    return {
      tripId: input.tripId,
      role: input.role,
      totalMinor,
      expenseId,
      financeSummary,
      alreadyRecorded: false,
    };
  });
});

/**
 * Record a trip expense (diesel/fuel, toll, stand fee, repair, crew batta,
 * etc.) and refresh the trip's finance summary atomically.
 */
export const recordTripExpense = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  let input;
  try {
    input = validateExpenseInput(request.data);
  } catch (e) {
    throw new HttpsError("invalid-argument",
      e instanceof Error ? e.message : "Invalid expense details.");
  }
  const db = getFirestore();
  const tripRef = db.collection("trips").doc(input.tripId);
  const expId = `exp_${input.requestId}`;
  const expRef = tripRef.collection("expenses").doc(expId);
  const logRef = db.collection("activity_logs").doc(`exp_${input.requestId}`);
  const fingerprint = JSON.stringify({uid, ...input});

  return db.runTransaction(async (tx) => {
    const staff = await requirePermission(tx, db, uid, "manageFleet");
    const [prevExp, tripSnap, prevLog] = await tx.getAll(expRef, tripRef,
      logRef);
    if (prevExp.exists) {
      if (prevLog.exists) sameRequest(prevLog, fingerprint);
      return {expenseId: expId, alreadyRecorded: true};
    }
    const trip = tripSnap.data();
    if (!trip || !belongsHere(trip)) {
      throw new HttpsError("not-found", "Trip not found.");
    }
    const now = Timestamp.now();
    const actorName = typeof staff.name === "string" && staff.name.trim() ?
      staff.name.trim() : null;
    const expData: Record<string, unknown> = {
      tripId: input.tripId,
      category: input.category,
      amountMinor: input.amountMinor,
      method: input.method,
      note: input.note,
      crewMemberId: input.crewMemberId,
      crewName: input.crewName,
      crewRole: input.crewRole,
      voided: false,
      voidReason: null,
      recordedBy: uid,
      recordedByName: actorName,
      recordedAt: now,
      testOnly: demoData(),
    };
    const financeSummary = summaryAfter(await readExpenses(tx, tripRef),
      new Map([[expId, expData]]));
    tx.create(expRef, expData);
    tx.update(tripRef, {financeSummary, financeUpdatedAt: now});
    tx.create(logRef, {
      category: "trip",
      action: "trip_expense_recorded",
      tripId: input.tripId,
      expenseId: expId,
      expenseCategory: input.category,
      amountMinor: input.amountMinor,
      method: input.method,
      actorUid: uid,
      actorName,
      at: now,
      testOnly: demoData(),
      fingerprint,
    });
    return {expenseId: expId, financeSummary, alreadyRecorded: false};
  });
});

/**
 * Auditable void of an erroneous trip expense (never deletes the document).
 */
export const voidTripExpense = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 60,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  const d = (request.data && typeof request.data === "object" ?
    request.data : {}) as Record<string, unknown>;
  if (typeof d.tripId !== "string" || !ID.test(d.tripId) ||
      typeof d.expenseId !== "string" || !ID.test(d.expenseId) ||
      typeof d.requestId !== "string" || !ID.test(d.requestId)) {
    throw new HttpsError("invalid-argument",
      "Invalid trip, expense, or request reference.");
  }
  let reason: string;
  try {
    reason = optText(d.reason, 200, "Reason");
  } catch (e) {
    throw new HttpsError("invalid-argument",
      e instanceof Error ? e.message : "Enter a reason.");
  }
  if (!reason) {
    throw new HttpsError("invalid-argument",
      "Enter a reason for voiding this expense.");
  }
  const db = getFirestore();
  const tripRef = db.collection("trips").doc(d.tripId);
  const expRef = tripRef.collection("expenses").doc(d.expenseId);
  const logRef = db.collection("activity_logs")
    .doc(`void_exp_${d.requestId}`);

  return db.runTransaction(async (tx) => {
    const staff = await requirePermission(tx, db, uid, "manageFleet");
    const [prevLog, tripSnap, expSnap] = await tx.getAll(
      logRef, tripRef, expRef);
    if (prevLog.exists) {
      return {expenseId: d.expenseId, alreadyVoided: true};
    }
    const trip = tripSnap.data();
    const exp = expSnap.data();
    if (!trip || !belongsHere(trip) || !exp || !belongsHere(exp)) {
      throw new HttpsError("not-found", "Expense not found.");
    }
    if (exp.voided === true) {
      return {expenseId: d.expenseId, alreadyVoided: true};
    }
    const now = Timestamp.now();
    const actorName = typeof staff.name === "string" && staff.name.trim() ?
      staff.name.trim() : null;
    const nextData = {
      ...exp,
      voided: true,
      voidReason: reason,
      voidedBy: uid,
      voidedByName: actorName,
      voidedAt: now,
    };
    const financeSummary = summaryAfter(await readExpenses(tx, tripRef),
      new Map([[d.expenseId as string, nextData]]));
    tx.update(expRef, {
      voided: true,
      voidReason: reason,
      voidedBy: uid,
      voidedByName: actorName,
      voidedAt: now,
    });
    tx.update(tripRef, {financeSummary, financeUpdatedAt: now});
    tx.create(logRef, {
      category: "trip",
      action: "trip_expense_voided",
      tripId: d.tripId,
      expenseId: d.expenseId,
      reason,
      actorUid: uid,
      actorName,
      at: now,
      testOnly: demoData(),
    });
    return {expenseId: d.expenseId, financeSummary, alreadyVoided: false};
  });
});
