import test from "node:test";
import assert from "node:assert/strict";
import {
  validateCrewMemberInput,
  validateAttendanceInput,
  validateExpenseInput,
  summarizeExpenses,
} from "../lib/trip_finance.js";

test("validateCrewMemberInput normalizes Sri Lankan phone and wages", () => {
  const res = validateCrewMemberInput({
    requestId: "req-crew-1",
    role: "driver",
    name: "  Kamal Perera  ",
    phone: "077 123 4567",
    licenseNo: "B1234567",
    defaultTripWageMinor: 350000,
    active: true,
  });
  assert.equal(res.role, "driver");
  assert.equal(res.name, "Kamal Perera");
  assert.equal(res.phone, "0771234567");
  assert.equal(res.defaultTripWageMinor, 350000);
  assert.equal(res.licenseNo, "B1234567");
  assert.equal(res.active, true);
});

test("validateCrewMemberInput rejects invalid role or negative wage", () => {
  assert.throws(() => validateCrewMemberInput({
    requestId: "req-crew-2",
    role: "manager",
    name: "Kamal",
    phone: "0771234567",
  }));
  assert.throws(() => validateCrewMemberInput({
    requestId: "req-crew-3",
    role: "conductor",
    name: "Nimal",
    phone: "0771234567",
    defaultTripWageMinor: -100,
  }));
});

test("validateAttendanceInput validates status, wage, and allowance", () => {
  const res = validateAttendanceInput({
    tripId: "trip_1",
    role: "conductor",
    name: "Nimal",
    phone: "0779876543",
    status: "present",
    wageMinor: 250000,
    allowanceMinor: 30000,
    method: "cash",
    paid: true,
    requestId: "req-att-1",
  });
  assert.equal(res.tripId, "trip_1");
  assert.equal(res.role, "conductor");
  assert.equal(res.phone, "0779876543");
  assert.equal(res.wageMinor, 250000);
  assert.equal(res.allowanceMinor, 30000);
  assert.equal(res.paid, true);
});

test("validateExpenseInput rejects zero amount and invalid category", () => {
  assert.throws(() => validateExpenseInput({
    tripId: "trip_1",
    category: "fuel",
    amountMinor: 0,
    requestId: "req-exp-1",
  }));
  assert.throws(() => validateExpenseInput({
    tripId: "trip_1",
    category: "snacks",
    amountMinor: 50000,
    requestId: "req-exp-2",
  }));
});

test("summarizeExpenses separates driver, conductor, crew, and other", () => {
  const summary = summarizeExpenses([
    {category: "driver_wage", amountMinor: 350000, voided: false},
    {category: "conductor_wage", amountMinor: 250000, voided: false},
    {
      category: "crew_allowance",
      crewRole: "driver",
      amountMinor: 50000,
      voided: false,
    },
    {category: "fuel", amountMinor: 1200000, voided: false},
    {category: "toll", amountMinor: 40000, voided: false},
    {category: "repair", amountMinor: 999999, voided: true},
  ]);
  assert.equal(summary.driverSpendMinor, 400000);
  assert.equal(summary.conductorSpendMinor, 250000);
  assert.equal(summary.crewSpendMinor, 650000);
  assert.equal(summary.otherExpenseMinor, 1240000);
  assert.equal(summary.totalExpenseMinor, 1890000);
});

test("validateExpenseInput refuses driver and conductor wages", () => {
  for (const category of ["driver_wage", "conductor_wage"]) {
    assert.throws(() => validateExpenseInput({tripId: "trip_1", category,
      amountMinor: 350000, requestId: "req-wage"}), /Crew & Attendance/);
  }
  assert.equal(validateExpenseInput({tripId: "trip_1",
    category: "crew_allowance", amountMinor: 50000,
    requestId: "req-food"}).category, "crew_allowance");
});
