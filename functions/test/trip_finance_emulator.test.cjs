const test = require('node:test');
const assert = require('node:assert/strict');
const host = process.env.FIRESTORE_EMULATOR_HOST || '';
if (!/^(127\.0\.0\.1|localhost):\d+$/.test(host) ||
    process.env.GCLOUD_PROJECT !== 'demo-anr-travels') {
  throw new Error('Use a local demo-anr-travels Firestore emulator only.');
}
process.env.FUNCTIONS_EMULATOR = 'true';
process.env.FIREBASE_AUTH_EMULATOR_HOST ||= '127.0.0.1:9399';
globalThis.fetch = async () => {
  throw new Error('Network requests are not allowed in tests.');
};

const {getFirestore, Timestamp} = require('firebase-admin/firestore');
const index = require('../lib/index.js');
const db = getFirestore();
const run = Date.now().toString(36);
const ownerUid = `tf_owner_${run}`;
const viewerUid = `tf_viewer_${run}`;
const tripId = `tf_trip_${run}`;

function callAs(uid, fn, data) {
  return fn.run({auth: {uid}, data});
}

test('Crew profiles, per-trip attendance, expenses, voiding & profit reports',
    async () => {
      // Seed owner, viewer-only staff, and an open trip with 1 paid booking
      await db.collection('staff').doc(ownerUid).set({
        name: 'Owner',
        role: 'owner',
        active: true,
        permissions: {},
      });
      await db.collection('staff').doc(viewerUid).set({
        name: 'Counter Clerk',
        role: 'coworker',
        active: true,
        permissions: {viewBookings: true},
      });
      const now = Timestamp.now();
      const dep = Timestamp.fromMillis(Date.now() + 3600_000);
      await db.collection('trips').doc(tripId).set({
        status: 'open',
        departureAt: dep,
        arrivalAt: Timestamp.fromMillis(dep.toMillis() + 18000_000),
        fareMinor: 100000,
        seatCount: 40,
        route: {name: 'Eravur → Colombo'},
        bus: {registration: 'NB-5226', isAc: true},
        testOnly: true,
      });
      const bookingRef = db.collection('trips').doc(tripId)
          .collection('bookings').doc(`bk_${run}`);
      await bookingRef.set({
        status: 'confirmed',
        seats: [1, 2, 3, 4],
        activeSeatsCount: 4,
        totalMinor: 400000,
        paidMinor: 300000,
        balanceMinor: 100000,
        refundedMinor: 0,
        refundDueMinor: 0,
        testOnly: true,
      });
      await bookingRef.collection('payments').doc(`pmt_${run}`).set({
        tripId,
        amountMinor: 300000,
        method: 'cash',
        recordedAt: now,
        recordedBy: ownerUid,
        testOnly: true,
      });

      // 1. Permission check: clerk without manageFleet cannot save crew or expense
      await assert.rejects(
          () => callAs(viewerUid, index.saveCrewMember, {
            requestId: `req_crew_denied_${run}`,
            role: 'driver',
            name: 'Kamal',
            phone: '0771112222',
          }),
          (e) => e.code === 'permission-denied',
      );
      await assert.rejects(
          () => callAs(viewerUid, index.recordTripExpense, {
            tripId,
            category: 'fuel',
            amountMinor: 50000,
            requestId: `req_denied_${run}`,
          }),
          (e) => e.code === 'permission-denied',
      );

      // 2. Owner saves driver & conductor profiles
      const drv = await callAs(ownerUid, index.saveCrewMember, {
        requestId: `req_drv_${run}`,
        role: 'driver',
        name: 'Kamal Perera',
        phone: '0771112222',
        defaultTripWageMinor: 35000,
      });
      assert.ok(drv.crewId);
      const cond = await callAs(ownerUid, index.saveCrewMember, {
        requestId: `req_cond_${run}`,
        role: 'conductor',
        name: 'Nimal Silva',
        phone: '0773334444',
        defaultTripWageMinor: 25000,
      });
      assert.ok(cond.crewId);

      // 3. Record driver & conductor attendance (present) -> auto-syncs expenses
      const attD = await callAs(ownerUid, index.recordTripCrewAttendance, {
        tripId,
        role: 'driver',
        crewMemberId: drv.crewId,
        name: 'Kamal Perera',
        phone: '0771112222',
        status: 'present',
        wageMinor: 35000,
        allowanceMinor: 5000,
        method: 'cash',
        paid: true,
        requestId: `att_d_${run}`,
      });
      assert.equal(attD.financeSummary.driverSpendMinor, 40000);
      assert.equal(attD.financeSummary.totalExpenseMinor, 40000);

      const attC = await callAs(ownerUid, index.recordTripCrewAttendance, {
        tripId,
        role: 'conductor',
        crewMemberId: cond.crewId,
        name: 'Nimal Silva',
        phone: '0773334444',
        status: 'present',
        wageMinor: 25000,
        allowanceMinor: 5000,
        method: 'cash',
        paid: true,
        requestId: `att_c_${run}`,
      });
      assert.equal(attC.financeSummary.conductorSpendMinor, 30000);
      assert.equal(attC.financeSummary.crewSpendMinor, 70000);

      // 4. Record fuel expense + verify idempotency retry
      const fuel1 = await callAs(ownerUid, index.recordTripExpense, {
        tripId,
        category: 'fuel',
        amountMinor: 100000,
        method: 'cash',
        paid: true,
        note: 'Diesel Eravur',
        requestId: `fuel_${run}`,
      });
      const fuel2 = await callAs(ownerUid, index.recordTripExpense, {
        tripId,
        category: 'fuel',
        amountMinor: 100000,
        method: 'cash',
        paid: true,
        note: 'Diesel Eravur',
        requestId: `fuel_${run}`,
      });
      assert.equal(fuel1.expenseId, fuel2.expenseId);
      assert.equal(fuel2.alreadyRecorded, true);
      assert.equal(fuel1.financeSummary.totalExpenseMinor, 170000);

      // 5. Record a mistake expense and void it
      const toll = await callAs(ownerUid, index.recordTripExpense, {
        tripId,
        category: 'toll',
        amountMinor: 10000,
        requestId: `toll_${run}`,
      });
      assert.equal(toll.financeSummary.totalExpenseMinor, 180000);
      const voided = await callAs(ownerUid, index.voidTripExpense, {
        tripId,
        expenseId: toll.expenseId,
        requestId: `void_toll_${run}`,
        reason: 'Entered twice',
      });
      assert.equal(voided.financeSummary.totalExpenseMinor, 170000);

      // 6. Verify tripReport & cashReport live profit math
      const slNow = new Date(Date.now() + 330 * 60_000);
      const day = `${slNow.getUTCFullYear()}-${String(slNow.getUTCMonth() + 1)
          .padStart(2, '0')}-${String(slNow.getUTCDate()).padStart(2, '0')}`;
      const depSl = new Date(dep.toMillis() + 330 * 60_000);
      const depDay = `${depSl.getUTCFullYear()}-${String(depSl.getUTCMonth() + 1)
          .padStart(2, '0')}-${String(depSl.getUTCDate()).padStart(2, '0')}`;

      const tr = await callAs(ownerUid, index.tripReport, {
        fromDay: depDay,
        toDay: depDay,
        tripId,
      });
      assert.equal(tr.rows.length, 1);
      const row = tr.rows[0];
      assert.equal(row.driverSpendMinor, 40000);
      assert.equal(row.conductorSpendMinor, 30000);
      assert.equal(row.crewSpendMinor, 70000);
      assert.equal(row.otherExpenseMinor, 100000);
      assert.equal(row.totalExpenseMinor, 170000);
      // Net collected = 300000, Total expenses = 170000 -> Net profit = 130000
      assert.equal(row.netProfitMinor, 130000);
      // Active booking value = 400000, Total expenses = 170000 -> Projected = 230000
      assert.equal(row.projectedProfitMinor, 230000);

      const cr = await callAs(ownerUid, index.cashReport, {
        fromDay: day,
        toDay: day,
        tripId,
      });
      assert.equal(cr.totals.receivedMinor, 300000);
      assert.equal(cr.totals.expensesMinor, 170000);
      assert.equal(cr.totals.crewExpensesMinor, 70000);
      assert.equal(cr.totals.otherExpensesMinor, 100000);
      assert.equal(cr.totals.netProfitMinor, 130000);

      // 7. Marking conductor absent voids the linked conductor expense
      const attCAbs = await callAs(ownerUid, index.recordTripCrewAttendance, {
        tripId,
        role: 'conductor',
        crewMemberId: cond.crewId,
        name: 'Nimal Silva',
        phone: '0773334444',
        status: 'absent',
        wageMinor: 0,
        allowanceMinor: 0,
        requestId: `att_c_abs_${run}`,
      });
      assert.equal(attCAbs.financeSummary.conductorSpendMinor, 0);
      assert.equal(attCAbs.financeSummary.totalExpenseMinor, 140000);
    });

test('Pay is counted once, a retry never records twice, and corrections ' +
  'keep the earlier entry', async () => {
  const trip2 = `tf_trip2_${run}`;
  const tripRef = db.collection('trips').doc(trip2);
  await tripRef.set({status: 'open', departureAt: Timestamp.now(),
    fareMinor: 100000, seatCount: 40, route: {name: 'Eravur → Colombo'},
    bus: {registration: 'NB-5226', isAc: true}, testOnly: true});
  const expenses = async () => (await tripRef.collection('expenses').get())
    .docs.map((d) => ({id: d.id, ...d.data()}));
  const attend = (requestId, over = {}) => callAs(ownerUid,
    index.recordTripCrewAttendance, {tripId: trip2, role: 'driver',
      name: 'Kamal Perera', phone: '0771112222', status: 'present',
      wageMinor: 350000, allowanceMinor: 50000, method: 'cash', paid: true,
      requestId, ...over});

  // Wages only through attendance: the expense form refuses them.
  for (const category of ['driver_wage', 'conductor_wage']) {
    await assert.rejects(() => callAs(ownerUid, index.recordTripExpense, {
      tripId: trip2, category, amountMinor: 350000,
      requestId: `wage_${category}_${run}`}),
    (e) => e.code === 'invalid-argument' && /Crew & Attendance/.test(e.message));
  }

  // A retry after a lost answer: same ID, same details → recorded once.
  const diesel = {tripId: trip2, category: 'fuel', amountMinor: 1500000,
    method: 'cash', note: 'Diesel', requestId: `diesel_${run}`};
  await callAs(ownerUid, index.recordTripExpense, diesel);
  const again = await callAs(ownerUid, index.recordTripExpense, diesel);
  assert.equal(again.alreadyRecorded, true);
  // Same ID, changed amount (the first save went through) → refused.
  await assert.rejects(() => callAs(ownerUid, index.recordTripExpense,
    {...diesel, amountMinor: 1600000}), (e) => e.code === 'already-exists');
  assert.equal((await expenses()).filter((e) => e.category === 'fuel')
    .length, 1);

  // Paid driver, then a correction: the paid entry stays (voided, with the
  // reason and its replacement); only the new amount counts.
  const first = await attend(`att1_${run}`);
  assert.equal(first.financeSummary.driverSpendMinor, 400000);
  const fixed = await attend(`att2_${run}`, {wageMinor: 400000});
  assert.equal(fixed.financeSummary.driverSpendMinor, 450000);
  assert.equal(fixed.financeSummary.totalExpenseMinor, 1950000);
  let list = await expenses();
  const old = list.find((e) => e.id === first.expenseId);
  assert.equal(old.voided, true);
  assert.equal(old.paid, true);
  assert.equal(old.amountMinor, 400000);
  assert.equal(old.voidReason, 'Corrected: attendance changed');
  assert.equal(old.replacedBy, fixed.expenseId);
  assert.equal(list.find((e) => e.id === fixed.expenseId).replaces,
    first.expenseId);

  // Saving the same pay again (only the note differs) adds nothing.
  const same = await attend(`att3_${run}`, {wageMinor: 400000,
    note: 'Paid at Eravur stand'});
  assert.equal(same.expenseId, fixed.expenseId);
  assert.equal((await expenses()).length, list.length);

  // A voided pay entry never comes back: saving attendance again adds a
  // new entry instead.
  await callAs(ownerUid, index.voidTripExpense, {tripId: trip2,
    expenseId: fixed.expenseId, requestId: `void_pay_${run}`,
    reason: 'Paid twice by mistake'});
  const redo = await attend(`att4_${run}`, {wageMinor: 400000});
  assert.notEqual(redo.expenseId, fixed.expenseId);
  list = await expenses();
  assert.equal(list.find((e) => e.id === fixed.expenseId).voidReason,
    'Paid twice by mistake');
  assert.equal(redo.financeSummary.driverSpendMinor, 450000);

  // Marked absent: the current entry is voided, nothing new is added.
  const absent = await attend(`att5_${run}`, {status: 'absent'});
  assert.equal(absent.expenseId, null);
  assert.equal(absent.financeSummary.driverSpendMinor, 0);
  assert.equal(absent.financeSummary.totalExpenseMinor, 1500000);
  assert.equal((await expenses()).find((e) => e.id === redo.expenseId)
    .voidReason, 'Corrected: marked absent');

  // Attendance retried with different details under the same ID: refused.
  await assert.rejects(() => attend(`att5_${run}`, {status: 'present'}),
    (e) => e.code === 'already-exists');
});
