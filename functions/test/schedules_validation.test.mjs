import test from "node:test";
import assert from "node:assert/strict";
import {
  isoWeekday,
  planScheduleTrips,
  validateScheduleTemplate,
} from "../src/schedules_validation.ts";

test("Schedule template validation accepts valid daily & overnight schedules", () => {
  const valid = validateScheduleTemplate({
    name: "  Eravur → Colombo Night  ",
    routeId: "route_1",
    busId: "BUS1",
    daysOfWeek: [7, 1, 5, 1],
    departureMinutes: 19 * 60 + 30,
    durationMinutes: 9 * 60,
    fareMinor: 250000,
  });
  assert.equal(valid.name, "Eravur → Colombo Night");
  assert.deepEqual(valid.daysOfWeek, [1, 5, 7]);
  assert.equal(valid.departureMinutes, 1170);
  assert.equal(valid.durationMinutes, 540);
  assert.equal(valid.active, true);
});

test("Schedule template validation rejects bad days, times, and fares", () => {
  assert.throws(() => validateScheduleTemplate({
    name: "", routeId: "r1", busId: "b1", daysOfWeek: [1],
    departureMinutes: 600, durationMinutes: 120, fareMinor: 100000,
  }));
  assert.throws(() => validateScheduleTemplate({
    name: "Night", routeId: "r1", busId: "b1", daysOfWeek: [],
    departureMinutes: 600, durationMinutes: 120, fareMinor: 100000,
  }));
  assert.throws(() => validateScheduleTemplate({
    name: "Night", routeId: "r1", busId: "b1", daysOfWeek: [8],
    departureMinutes: 600, durationMinutes: 120, fareMinor: 100000,
  }));
  assert.throws(() => validateScheduleTemplate({
    name: "Night", routeId: "r1", busId: "b1", daysOfWeek: [1],
    departureMinutes: 1440, durationMinutes: 120, fareMinor: 100000,
  }));
  assert.throws(() => validateScheduleTemplate({
    name: "Night", routeId: "r1", busId: "b1", daysOfWeek: [1],
    departureMinutes: 600, durationMinutes: 10, fareMinor: 100000,
  }));
  assert.throws(() => validateScheduleTemplate({
    name: "Night", routeId: "r1", busId: "b1", daysOfWeek: [1],
    departureMinutes: 600, durationMinutes: 120, fareMinor: 0,
  }));
});

test("planScheduleTrips matches Sri Lankan weekdays, crosses midnight, skips past", () => {
  // 2026-12-14 is Monday (ISO 1), 2026-12-15 is Tuesday (2), 2026-12-16 Wed (3)
  assert.equal(isoWeekday("2026-12-14"), 1);
  assert.equal(isoWeekday("2026-12-15"), 2);
  assert.equal(isoWeekday("2026-12-20"), 7);

  // Now = 2026-12-14 20:00 Sri Lankan time (14:30 UTC)
  const nowMs = Date.UTC(2026, 11, 14, 14, 30, 0);
  const trips = planScheduleTrips({
    templateId: "tplA",
    daysOfWeek: [1, 3], // Mon & Wed
    departureMinutes: 19 * 60 + 30, // 19:30 SL time -> Mon already passed!
    durationMinutes: 8 * 60, // Arrives 03:30 next day (overnight)
    fromDay: "2026-12-14",
    toDay: "2026-12-16",
    nowMs,
  });
  assert.equal(trips.length, 1);
  assert.equal(trips[0].day, "2026-12-16");
  assert.equal(trips[0].draftId, "sched_tplA_2026-12-16");
  // 2026-12-16 19:30 +05:30 = 2026-12-16 14:00 UTC
  assert.equal(trips[0].departureMs, Date.UTC(2026, 11, 16, 14, 0, 0));
  // +8h = 2026-12-16 22:00 UTC = 2026-12-17 03:30 +05:30
  assert.equal(trips[0].arrivalMs, Date.UTC(2026, 11, 16, 22, 0, 0));
});

test("planScheduleTrips enforces max 31 days and valid order", () => {
  assert.throws(() => planScheduleTrips({
    templateId: "t1", daysOfWeek: [1], departureMinutes: 600,
    durationMinutes: 120, fromDay: "2026-12-20", toDay: "2026-12-15", nowMs: 0,
  }));
  assert.throws(() => planScheduleTrips({
    templateId: "t1", daysOfWeek: [1], departureMinutes: 600,
    durationMinutes: 120, fromDay: "2026-12-01", toDay: "2027-01-05", nowMs: 0,
  }));
});

