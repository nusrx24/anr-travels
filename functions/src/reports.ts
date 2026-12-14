import {AggregateField, getFirestore, Query, Timestamp}
  from "firebase-admin/firestore";
import {onCall, HttpsError} from "firebase-functions/v2/https";
import {shortRef} from "./booking_search";
import {belongsHere} from "./environment";
import {assertEnabledEnvironment, assertPermission, requireSignedIn}
  from "./guards";
import {summarizeExpenses} from "./trip_finance";

// Reports read the EXISTING records only (no second money ledger):
// - payment receipts  trips/*/bookings/*/payments/*  (amountMinor, method,
//   recordedAt) — money received;
// - refund receipts   trips/*/bookings/*/refunds/*   (same fields, including
//   earlier "full_refund" receipts) — money actually returned;
// - booking totals    trips/*/bookings/*             — per-trip figures.
// All money is integer minor units; days are Sri Lankan calendar days.

export const SL_OFFSET_MS = (5 * 60 + 30) * 60 * 1000;
export const MAX_CASH_DAYS = 62;
export const MAX_REPORT_TRIPS = 400;
const DAY_MS = 86400000;

/**
 * The instant a Sri Lankan calendar day starts.
 * @param {unknown} day "YYYY-MM-DD".
 * @return {number} UTC milliseconds. Throws when invalid.
 */
export function sriLankaDayStart(day: unknown): number {
  const m = typeof day === "string" ?
    /^(\d{4})-(\d{2})-(\d{2})$/.exec(day) : null;
  if (!m) throw new Error("Use dates like 2026-12-08.");
  const utc = Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3]));
  if (new Date(utc).toISOString().slice(0, 10) !== day) {
    throw new Error("That date does not exist.");
  }
  return utc - SL_OFFSET_MS;
}

/**
 * "YYYY-MM-DD" Sri Lankan day containing an instant.
 * @param {number} ms UTC milliseconds.
 * @return {string} Day.
 */
export function sriLankaDayOf(ms: number): string {
  return new Date(ms + SL_OFFSET_MS).toISOString().slice(0, 10);
}

/**
 * Validated range: every Sri Lankan day from `fromDay` to `toDay` inclusive.
 * @param {unknown} fromDay First day.
 * @param {unknown} toDay Last day.
 * @param {number} maxDays Longest allowed range.
 * @return {Object} Start/end instants and the list of days.
 */
export function dayRange(fromDay: unknown, toDay: unknown, maxDays: number) {
  const start = sriLankaDayStart(fromDay);
  const lastStart = sriLankaDayStart(toDay);
  if (lastStart < start) throw new Error("The end date is before the start.");
  const count = Math.round((lastStart - start) / DAY_MS) + 1;
  if (count > maxDays) {
    throw new Error(`Choose at most ${maxDays} days.`);
  }
  const days = Array.from({length: count}, (_, i) =>
    sriLankaDayOf(start + i * DAY_MS));
  return {start, end: lastStart + DAY_MS, days};
}

export type CashLine = {
  receivedCashMinor: number; receivedBankMinor: number;
  receivedOtherMinor: number; receivedMinor: number; paymentsCount: number;
  returnedCashMinor: number; returnedBankMinor: number;
  returnedOtherMinor: number; returnedMinor: number; refundsCount: number;
  netMinor: number;
  expensesMinor: number; crewExpensesMinor: number;
  otherExpensesMinor: number; netProfitMinor: number;
};

/** @return {CashLine} All zero. */
export function emptyCashLine(): CashLine {
  return {receivedCashMinor: 0, receivedBankMinor: 0, receivedOtherMinor: 0,
    receivedMinor: 0, paymentsCount: 0, returnedCashMinor: 0,
    returnedBankMinor: 0, returnedOtherMinor: 0, returnedMinor: 0,
    refundsCount: 0, netMinor: 0, expensesMinor: 0, crewExpensesMinor: 0,
    otherExpensesMinor: 0, netProfitMinor: 0};
}

/**
 * Add one receipt to a line. Net collected = received − returned.
 * @param {CashLine} line Line to update.
 * @param {string} kind "payment" or "refund".
 * @param {unknown} method Receipt method.
 * @param {number} amount Minor units.
 * @param {number} count Number of receipts (1, or an aggregate count).
 */
export function addToLine(line: CashLine, kind: "payment" | "refund",
  method: unknown, amount: number, count = 1): void {
  const key = method === "cash" ? "Cash" : method === "bank" ? "Bank" :
    "Other";
  if (kind === "payment") {
    line[`received${key}Minor` as keyof CashLine] += amount;
    line.receivedMinor += amount;
    line.paymentsCount += count;
  } else {
    line[`returned${key}Minor` as keyof CashLine] += amount;
    line.returnedMinor += amount;
    line.refundsCount += count;
  }
  line.netMinor = line.receivedMinor - line.returnedMinor;
  line.netProfitMinor = line.netMinor - line.expensesMinor;
}

/**
 * Add one non-voided expense to a cash line.
 * @param {CashLine} line Line to update.
 * @param {string} category Expense category.
 * @param {number} amount Minor units.
 */
function addExpenseToLine(
  line: CashLine,
  category: string,
  amount: number,
): void {
  const isCrew = category === "driver_wage" ||
    category === "conductor_wage" || category === "crew_allowance";
  if (isCrew) line.crewExpensesMinor += amount;
  else line.otherExpensesMinor += amount;
  line.expensesMinor += amount;
  line.netProfitMinor = line.netMinor - line.expensesMinor;
}

/**
 * Exact sum and count of receipts in [start, end) for one method (or the
 * others), using aggregation queries (no paging, no sampling).
 * @param {Query} base Collection-group query.
 * @param {number} start Start instant.
 * @param {number} end End instant.
 * @param {string|null} method "cash", "bank", or null for all methods.
 * @return {Promise<Object>} {sum, count}.
 */
async function aggregate(base: Query, start: number, end: number,
  method: string | null): Promise<{sum: number; count: number}> {
  let q = base.where("recordedAt", ">=", Timestamp.fromMillis(start))
    .where("recordedAt", "<", Timestamp.fromMillis(end));
  if (method) q = q.where("method", "==", method);
  const snap = await q.aggregate({
    sum: AggregateField.sum("amountMinor"), count: AggregateField.count(),
  }).get();
  const d = snap.data();
  return {sum: Number(d.sum ?? 0), count: Number(d.count ?? 0)};
}

const ID = /^[A-Za-z0-9_-]{1,128}$/;

/**
 * Money received and returned by payment/refund date (Sri Lankan days).
 */
export const cashReport = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 120,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  const d = request.data || {};
  let range;
  try {
    range = dayRange(d.fromDay, d.toDay, MAX_CASH_DAYS);
    if (d.tripId !== undefined && d.tripId !== null &&
        (typeof d.tripId !== "string" || !ID.test(d.tripId))) {
      throw new Error("Invalid trip.");
    }
  } catch (e) {
    throw new HttpsError("invalid-argument",
      e instanceof Error ? e.message : "Invalid report range.");
  }
  const db = getFirestore();
  await assertPermission(db, uid, "viewReports");

  const byDay = new Map(range.days.map((day) => [day, emptyCashLine()]));
  if (d.tripId) {
    // One trip: read its receipts and expenses in full.
    const tripRef = db.collection("trips").doc(d.tripId);
    const [bookings, expSnap] = await Promise.all([
      tripRef.collection("bookings").get(),
      tripRef.collection("expenses").get(),
    ]);
    await Promise.all(bookings.docs.map(async (b) => {
      for (const [kind, sub] of [["payment", "payments"],
        ["refund", "refunds"]] as const) {
        for (const r of (await b.ref.collection(sub).get()).docs) {
          const at = r.get("recordedAt");
          const amount = r.get("amountMinor");
          if (!(at instanceof Timestamp) || !Number.isSafeInteger(amount)) {
            continue;
          }
          const ms = at.toMillis();
          if (ms < range.start || ms >= range.end) continue;
          addToLine(byDay.get(sriLankaDayOf(ms))!, kind, r.get("method"),
            amount);
        }
      }
    }));
    for (const e of expSnap.docs) {
      const ed = e.data();
      if (!belongsHere(ed) || ed.voided === true) continue;
      const at = ed.recordedAt;
      const amount = ed.amountMinor;
      if (!(at instanceof Timestamp) || !Number.isSafeInteger(amount) ||
          amount <= 0) continue;
      const ms = at.toMillis();
      if (ms < range.start || ms >= range.end) continue;
      addExpenseToLine(byDay.get(sriLankaDayOf(ms))!,
        String(ed.category ?? "other"), amount);
    }
  } else {
    // All bookings: exact aggregates per day, per method, plus expenses.
    const sources = [["payment", db.collectionGroup("payments")],
      ["refund", db.collectionGroup("refunds")]] as const;
    const [expSnap] = await Promise.all([
      db.collectionGroup("expenses")
        .where("recordedAt", ">=", Timestamp.fromMillis(range.start))
        .where("recordedAt", "<", Timestamp.fromMillis(range.end))
        .get(),
      Promise.all(range.days.map(async (day) => {
        const start = sriLankaDayStart(day);
        const line = byDay.get(day)!;
        await Promise.all(sources.map(async ([kind, base]) => {
          const [all, cash, bank] = await Promise.all([
            aggregate(base, start, start + DAY_MS, null),
            aggregate(base, start, start + DAY_MS, "cash"),
            aggregate(base, start, start + DAY_MS, "bank"),
          ]);
          addToLine(line, kind, "cash", cash.sum, cash.count);
          addToLine(line, kind, "bank", bank.sum, bank.count);
          addToLine(line, kind, "other", all.sum - cash.sum - bank.sum,
            all.count - cash.count - bank.count);
        }));
      })),
    ]);
    for (const e of expSnap.docs) {
      const ed = e.data();
      if (!belongsHere(ed) || ed.voided === true) continue;
      const at = ed.recordedAt;
      const amount = ed.amountMinor;
      if (!(at instanceof Timestamp) || !Number.isSafeInteger(amount) ||
          amount <= 0) continue;
      const line = byDay.get(sriLankaDayOf(at.toMillis()));
      if (line) addExpenseToLine(line, String(ed.category ?? "other"), amount);
    }
  }
  const totals = emptyCashLine();
  const days = range.days.map((day) => {
    const line = byDay.get(day)!;
    for (const key of Object.keys(totals) as (keyof CashLine)[]) {
      totals[key] += line[key];
    }
    return {day, ...line};
  });
  return {basis: "transaction_date", fromDay: d.fromDay, toDay: d.toDay,
    tripId: d.tripId ?? null, days, totals};
});

export type TripLine = {
  confirmedBookings: number; cancelledBookings: number;
  occupiedSeats: number; seatCount: number;
  activeValueMinor: number; receivedOnActiveMinor: number;
  outstandingMinor: number; receivedMinor: number;
  refundsReturnedMinor: number; refundLiabilityMinor: number;
  driverSpendMinor: number; conductorSpendMinor: number;
  crewSpendMinor: number; otherExpenseMinor: number;
  totalExpenseMinor: number; netCollectedMinor: number;
  netProfitMinor: number; projectedProfitMinor: number;
};

/**
 * Per-trip figures from the trip's own bookings and expenses, by exact
 * aggregation. Cancelled bookings never count towards balances customers
 * still owe; money counts as returned only when a refund was recorded.
 * @param {FirebaseFirestore.DocumentReference} trip Trip.
 * @param {number} seatCount Seats on the trip.
 * @return {Promise<TripLine>} Figures.
 */
export async function tripLine(
  trip: FirebaseFirestore.DocumentReference, seatCount: number,
): Promise<TripLine> {
  const bookings = trip.collection("bookings");
  const sum = (f: string) => AggregateField.sum(f);
  const [active, activeRefunds, cancelled, seats, expSnap] = await Promise.all([
    bookings.where("status", "==", "confirmed").aggregate({
      n: AggregateField.count(), value: sum("totalMinor"),
      paid: sum("paidMinor")}).get(),
    // Refunds due on cancelled seats of confirmed bookings. A separate
    // query: most bookings have no refund fields, and they must still be
    // counted above.
    bookings.where("status", "==", "confirmed").aggregate({
      due: sum("refundDueMinor"), refunded: sum("refundedMinor")}).get(),
    bookings.where("status", "==", "cancelled").aggregate({
      n: AggregateField.count(), paid: sum("paidMinor"),
      due: sum("refundDueMinor"), refunded: sum("refundedMinor")}).get(),
    trip.collection("seat_reservations").count().get(),
    trip.collection("expenses").get(),
  ]);
  const a = active.data();
  const c = cancelled.data();
  const value = Number(a.value ?? 0);
  const paidActive = Number(a.paid ?? 0);
  // Confirmed bookings with cancelled seats: money received beyond the
  // remaining seats is a refund due (refundDueMinor), never a negative
  // balance. Per booking, total − paid + refundDue = what is still owed.
  const r = activeRefunds.data();
  const dueActive = Number(r.due ?? 0);
  const refundedActive = Number(r.refunded ?? 0);
  const refunded = Number(c.refunded ?? 0) + refundedActive;
  const receivedMinor = paidActive + Number(c.paid ?? 0);
  const netCollectedMinor = receivedMinor - refunded;
  const exp = summarizeExpenses(expSnap.docs.map((doc) => doc.data()));
  return {
    confirmedBookings: Number(a.n ?? 0),
    cancelledBookings: Number(c.n ?? 0),
    occupiedSeats: seats.data().count,
    seatCount,
    activeValueMinor: value,
    receivedOnActiveMinor: paidActive,
    outstandingMinor: value - paidActive + dueActive,
    receivedMinor,
    refundsReturnedMinor: refunded,
    refundLiabilityMinor: Number(c.due ?? 0) + dueActive - refunded,
    ...exp,
    netCollectedMinor,
    netProfitMinor: netCollectedMinor - exp.totalExpenseMinor,
    projectedProfitMinor: value - exp.totalExpenseMinor,
  };
}

/**
 * Trip figures by DEPARTURE date (Sri Lankan days), for every trip in the
 * range (all rows are returned so totals are never from a partial page).
 */
export const tripReport = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 120,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  const d = request.data || {};
  let range;
  try {
    range = dayRange(d.fromDay, d.toDay, 366);
    if (d.tripId !== undefined && d.tripId !== null &&
        (typeof d.tripId !== "string" || !ID.test(d.tripId))) {
      throw new Error("Invalid trip.");
    }
  } catch (e) {
    throw new HttpsError("invalid-argument",
      e instanceof Error ? e.message : "Invalid report range.");
  }
  const db = getFirestore();
  await assertPermission(db, uid, "viewReports");

  let trips;
  if (d.tripId) {
    const one = await db.collection("trips").doc(d.tripId).get();
    trips = one.exists ? [one] : [];
  } else {
    const snap = await db.collection("trips")
      .where("departureAt", ">=", Timestamp.fromMillis(range.start))
      .where("departureAt", "<", Timestamp.fromMillis(range.end))
      .orderBy("departureAt").limit(MAX_REPORT_TRIPS + 1).get();
    if (snap.size > MAX_REPORT_TRIPS) {
      throw new HttpsError("failed-precondition",
        `More than ${MAX_REPORT_TRIPS} trips in this range. Choose a ` +
        "shorter range.");
    }
    trips = snap.docs;
  }
  const rows = await Promise.all(trips.map(async (t) => {
    const data = t.data() ?? {};
    const departure = data.departureAt instanceof Timestamp ?
      data.departureAt.toMillis() : null;
    return {
      tripId: t.id,
      departureMs: departure,
      departureDay: departure === null ? null : sriLankaDayOf(departure),
      routeName: data.route?.name ?? null,
      busRegistration: data.bus?.registration ?? null,
      status: data.status ?? null,
      maintenanceHold: Array.isArray(data.maintenanceBlockIds) &&
        data.maintenanceBlockIds.length > 0,
      attendanceSummary: data.attendanceSummary ?? null,
      ...await tripLine(t.ref, Number(data.seatCount ?? 0)),
    };
  }));
  const keys: (keyof TripLine)[] = ["confirmedBookings", "cancelledBookings",
    "occupiedSeats", "seatCount", "activeValueMinor", "receivedOnActiveMinor",
    "outstandingMinor", "receivedMinor", "refundsReturnedMinor",
    "refundLiabilityMinor", "driverSpendMinor", "conductorSpendMinor",
    "crewSpendMinor", "otherExpenseMinor", "totalExpenseMinor",
    "netCollectedMinor", "netProfitMinor", "projectedProfitMinor"];
  const totals = Object.fromEntries(keys.map((k) =>
    [k, rows.reduce((s, r) => s + r[k], 0)]));
  return {basis: "departure_date", fromDay: d.fromDay, toDay: d.toDay,
    tripId: d.tripId ?? null, tripCount: rows.length, rows, totals};
});

export const MAX_COLLECTIONS_DAYS = 31;
const MAX_COLLECTION_ENTRIES = 100;

export type CollectorRow = CashLine & {
  collectorUid: string;
  collectorName: string | null;
  netCashMinor: number;
};

/**
 * Cash and bank collections grouped by staff collector, plus recent receipt
 * entries, by payment/refund date (Sri Lankan calendar days).
 * Clearly separates cash received/returned from booking value or profit.
 */
export const collectionsReport = onCall({
  region: "us-central1", maxInstances: 1, timeoutSeconds: 120,
}, async (request) => {
  assertEnabledEnvironment();
  const uid = requireSignedIn(request);
  const d = request.data || {};
  let range;
  let collectorFilter: string | null = null;
  try {
    range = dayRange(d.fromDay, d.toDay, MAX_COLLECTIONS_DAYS);
    if (d.collectorUid !== undefined && d.collectorUid !== null &&
        d.collectorUid !== "") {
      if (typeof d.collectorUid !== "string" || !ID.test(d.collectorUid)) {
        throw new Error("Invalid staff member.");
      }
      collectorFilter = d.collectorUid;
    }
  } catch (e) {
    throw new HttpsError("invalid-argument",
      e instanceof Error ? e.message : "Invalid collections range.");
  }
  const db = getFirestore();
  await assertPermission(db, uid, "viewReports");

  const startTs = Timestamp.fromMillis(range.start);
  const endTs = Timestamp.fromMillis(range.end);
  const [paymentsSnap, refundsSnap, staffSnap] = await Promise.all([
    db.collectionGroup("payments")
      .where("recordedAt", ">=", startTs)
      .where("recordedAt", "<", endTs)
      .orderBy("recordedAt", "asc").get(),
    db.collectionGroup("refunds")
      .where("recordedAt", ">=", startTs)
      .where("recordedAt", "<", endTs)
      .orderBy("recordedAt", "asc").get(),
    db.collection("staff").get(),
  ]);

  const staffNames = new Map<string, string>();
  for (const s of staffSnap.docs) {
    const name = s.get("name");
    if (typeof name === "string" && name.trim()) {
      staffNames.set(s.id, name.trim());
    }
  }

  const byCollector = new Map<string, CollectorRow>();
  const totals = emptyCashLine();
  const allEntries: Array<{
    kind: "payment" | "refund";
    receiptId: string;
    tripId: string;
    bookingId: string;
    shortRef: string;
    amountMinor: number;
    method: string;
    reference: string | null;
    recordedAtMs: number;
    day: string;
    collectorUid: string;
    collectorName: string | null;
  }> = [];

  const ensureCollector = (
    cUid: string,
    fallbackName: unknown,
  ): CollectorRow => {
    let row = byCollector.get(cUid);
    if (!row) {
      const name = staffNames.get(cUid) ??
        (typeof fallbackName === "string" && fallbackName.trim() ?
          fallbackName.trim() : null);
      row = {...emptyCashLine(), collectorUid: cUid, collectorName: name,
        netCashMinor: 0};
      byCollector.set(cUid, row);
    }
    return row;
  };

  const ingest = (
    kind: "payment" | "refund",
    docs: typeof paymentsSnap.docs,
  ) => {
    for (const doc of docs) {
      const data = doc.data();
      if (!belongsHere(data)) continue;
      const at = data.recordedAt;
      const amount = data.amountMinor;
      if (!(at instanceof Timestamp) || !Number.isSafeInteger(amount)) {
        continue;
      }
      const cUid = typeof data.recordedBy === "string" && data.recordedBy ?
        data.recordedBy : "unknown";
      if (collectorFilter && cUid !== collectorFilter) continue;
      const row = ensureCollector(cUid, data.recordedByName);
      addToLine(row, kind, data.method, amount);
      row.netCashMinor = row.receivedCashMinor - row.returnedCashMinor;
      addToLine(totals, kind, data.method, amount);
      const parts = doc.ref.path.split("/");
      const tripId = parts.length >= 4 ? parts[1] : "";
      const bookingId = parts.length >= 4 ? parts[3] : "";
      const ms = at.toMillis();
      allEntries.push({
        kind,
        receiptId: doc.id,
        tripId,
        bookingId,
        shortRef: bookingId ? shortRef(bookingId) : "",
        amountMinor: amount,
        method: typeof data.method === "string" ? data.method : "other",
        reference: typeof data.reference === "string" && data.reference.trim() ?
          data.reference.trim() : null,
        recordedAtMs: ms,
        day: sriLankaDayOf(ms),
        collectorUid: cUid,
        collectorName: row.collectorName,
      });
    }
  };

  ingest("payment", paymentsSnap.docs);
  ingest("refund", refundsSnap.docs);

  allEntries.sort((a, b) => b.recordedAtMs - a.recordedAtMs);
  const collectors = [...byCollector.values()].sort((a, b) =>
    (b.receivedMinor + b.returnedMinor) - (a.receivedMinor + a.returnedMinor));
  const staffList = staffSnap.docs
    .map((s) => ({uid: s.id, name: staffNames.get(s.id) ?? s.id,
      active: s.get("active") === true}))
    .sort((a, b) => a.name.localeCompare(b.name));

  return {
    basis: "transaction_date",
    fromDay: d.fromDay,
    toDay: d.toDay,
    collectorUid: collectorFilter,
    totals: {...totals,
      netCashMinor: totals.receivedCashMinor - totals.returnedCashMinor},
    collectors,
    staff: staffList,
    totalEntries: allEntries.length,
    truncated: allEntries.length > MAX_COLLECTION_ENTRIES,
    entries: allEntries.slice(0, MAX_COLLECTION_ENTRIES),
  };
});
