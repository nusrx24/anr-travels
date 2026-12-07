# ANR Travels — Implementation Plan

Goal: a usable first release for ANR's owner and coworkers, built on the
existing code. No rewrite. Current status lives in `PROJECT_STATUS.md`.

## Ground rules

- Business rules run in Cloud Functions inside Firestore transactions
  (all reads before writes). The client is never trusted for totals, fares,
  roles, permissions or seat availability.
- Firestore rules deny every direct client write to trips, bookings,
  reservations, payments, refunds, staff and logs.
- Money is integer minor units (`160000` = Rs. 1,600.00).
  `paidMinor` only ever increases. No payment reversals or reopening bookings
  without redesigning the `received_<previousPaid>` idempotency key.
- Timestamps are stored as Firestore `Timestamp` (UTC). Everything shown to
  staff is Asia/Colombo (UTC+05:30) via one shared formatter, never the
  computer's timezone.
- Existing collection names and document shapes stay. New fields are optional
  when read, so the current emulator data keeps working.
- Each phase ends with tests, a `PROJECT_STATUS.md` update and a git commit.

## Phase A — finish and verify the existing booking flow (in progress)

| # | Work | Files |
|---|---|---|
| A1 | Cleanup: remove stray `functions/lib/*.ts`, fix lint, replace broken template widget test | `functions/lib`, `functions/src/*`, `test/` |
| A2 | Shared server guards: one `assertLocalDemo()` and one `requireOwner()` instead of five copies (prepares Phase C) | `functions/src/guards.ts`, all callables |
| A3 | Shared client helpers: money parse/format, Sri Lanka time, readable status labels, typed `Booking` model | `lib/common/format.dart`, `lib/models/booking.dart` |
| A4 | Booking retry survives browser refresh (same request ID saved in browser storage, like payments) | `lib/booking_screen.dart` |
| A5 | Clear controls: readable statuses, cancellation reason and refund state on every card, a stated reason whenever an action is unavailable, unknown-result states | `booking_screen.dart`, `payment_screen.dart`, `refund_screen.dart` |
| A6 | Server tests for the remaining edge cases (see list) | `functions/test/booking_flow_emulator.test.cjs` |
| A7 | One-command test scripts using an isolated emulator (never your working data) | `functions/package.json`, `firebase.test.json` |

A6 edge cases: duplicate/concurrent booking of the same seat; a multi-seat
request with one taken seat creates nothing; non-contiguous labels (55) and
unknown seats; concurrent payments from the same balance; payment retry
recorded once; overpayment; past-departure booking/cancellation refused;
inactive, coworker and signed-out users refused; `openTrip` idempotency and
overlap/turnaround rejection.

**Done when:** all automated suites pass, lint and `flutter analyze` are clean,
and the manual checklist in `docs/TESTING.md` has been walked through in Chrome.

## Phase B: daily operations / Bookings tab (DONE 2026-12-07; see PROJECT_STATUS.md)

The design below was implemented as planned, with these differences:
search uses one `searchTokens` array (name prefixes, phone, short reference,
full ID) instead of separate fields; the owner runs the backfill from the
Bookings tab ("Update search"); the "All" view pages through active bookings
before cancelled history.

- Bookings tab lists bookings across trips with **bounded, paginated**
  collection-group queries (`limit 25` + "Load more"). No client-side download
  of all history.
- Search: phone (exact, normalised to `+94…`), booking reference (short code),
  passenger name (prefix, case-insensitive).
- Filters: departure date (Sri Lanka day), status: active / cancelled /
  refund pending.
- New **denormalised fields on the booking document itself** (source of truth
  remains the same document, so nothing can drift):
  `departureAt` (copied from the trip at booking time, trips' times are
  immutable after opening), `passengerNameLower`, `shortRef`.
  Written by `bookSeats`. Existing bookings are backfilled by a one-off
  owner-only callable `backfillBookingSearchFields` (idempotent).
- `firestore.indexes.json`: collection-group composite indexes for
  (status, departureAt), (refundStatus, departureAt), (phone, departureAt),
  (shortRef), (passengerNameLower, departureAt), plus collection-group
  single-field overrides.
- Rules: add a `/{path=**}/bookings/{id}` read rule so collection-group
  queries work.
- Trip cards show seats sold / available (from the trip's reservations).

## Phase C — coworkers and permissions

- `staff/{authUid}` gains `permissions` map. Capabilities:
  `viewBookings`, `createBookings`, `cancelBookings`, `recordPayments`,
  `recordRefunds`, `manageFleet`, `viewReports`, `manageStaff`.
  Active owners implicitly have all of them. `manageStaff` itself is owner-only.
- One server helper `requireCapability(tx, uid, cap)` used by every callable,
  re-read inside the transaction. One rules function `can(cap)` used by every
  read rule.
- Callables `createStaffAccount` (Admin SDK creates the Auth user without a
  password and returns a one-time password-setup link for the owner to share),
  `updateStaffAccess`, `setStaffActive` (also disables the Auth user and revokes
  refresh tokens). Guards: owner-only, no self-escalation, cannot demote or
  disable the last active owner.
- App: permissions delivered from the live `StaffGate` listener, so changes
  apply to open screens immediately; buttons explain missing permission.
- Tests: rules tests per capability; handler tests for escalation and
  last-owner protection.

## Phase D — booking confirmation / ticket

- In-app confirmation view, printable and shareable as a PDF
  (`pdf` + `printing` packages; work on web and Android).
- Clearly titled **Booking confirmation**, with payment shown as
  "Received / Balance". It is not a payment receipt unless fully paid, and
  says so.
- Company name, phone, address and footer come from an owner-editable
  `settings/company` document. **Needs from ANR:** phone number, address,
  logo file, any required wording.
- Public ticket link: **deferred** (needs hosting decision). If added: random
  token document in a separate `public_tickets` collection with only ticket
  fields; staff collections stay private.

## Phase E — operating controls and reports

- Trip summary and daily summary: confirmed / cancelled bookings, seats sold /
  available, payments received, refunds returned, refunds pending,
  **net cash movement** (received − returned; never labelled profit).
- Daily money figures come from collection-group queries on
  `payments.recordedAt` and `refunds.recordedAt` for the Sri Lanka day.
- Bus `serviceStatus` (`available` / `maintenance` / `retired`) set by
  owner-only callable; `openTrip` refuses unavailable buses.
- `cancelTrip` callable allowed only when the trip has no confirmed bookings;
  trips with bookings cannot be deleted or have their bus, times, fare or
  layout changed.

## Phase F — SMS

- Durable `message_outbox/{eventId}` record written **in the same transaction**
  as the booking/cancellation (document ID = event ID, so duplicates are
  impossible). Sending happens later in a separate trigger, outside any
  transaction. Status: `queued → sending → sent | failed`, attempt count,
  capped retries with backoff.
- Provider adapter interface; a fake provider for the emulator.
  A failed SMS never undoes a booking and the UI never says "sent" unless the
  provider call succeeded.
- **Needs from ANR:** provider choice (e.g. Notify.lk, Dialog eSMS, text.lk),
  sender ID approval, API credentials (stored in Secret Manager only).
- **Business decision:** launch the pilot without SMS (staff phone customers
  manually) or wait for the provider. SMS is still in scope either way.

## Phase G — pilot preparation

- Replace the `testOnly === true` checks with an explicit environment mode
  (`demo` / `production`) so the same code serves both. The emulator keeps
  writing `testOnly: true`; production writes `testOnly: false` and refuses
  any `testOnly: true` record.
- Production rules and indexes deployed from this repo; secure owner
  bootstrap script (Admin SDK, run once, no password in source).
- Logging without passenger names/phones; monitoring and budget alerts.
- Backups: Firestore scheduled exports / PITR depends on plan; restore
  procedure documented and rehearsed.
- Release build, deployment and rollback instructions; mobile-browser and
  desktop checks.
- **Nothing is deployed without explicit owner approval.**

## Production blockers (must be resolved before real use)

1. Callables refuse to run outside the emulator; `testOnly` coupling (Phase G).
2. Coworker permissions missing; only owners can act (Phase C).
3. Cloud Functions in production require the **Blaze (pay-as-you-go)** plan —
   owner decision and billing alert.
4. Functions region `us-central1` vs the production Firestore location — must
   be checked; a region near Sri Lanka (e.g. `asia-south1`) would be faster.
5. Real bus seat layouts and daily workflow must be verified with ANR staff.
6. Company branding/contact details for tickets (Phase D).
7. SMS provider and credentials, or an explicit decision to launch without SMS.
8. Forged/expired sign-in tokens must be shown to be rejected on a staging
   project: the Functions emulator skips token signature checks. (HTTP
   transport with real emulator tokens is tested by `e2e/`.)
11. Deploy `firestore.indexes.json` and wait for the indexes to finish
    building before staff use the Bookings tab; then run "Update search"
    once if any bookings existed before search.
12. Payment-after-departure policy is provisional until ANR confirms it.
9. No backup/restore procedure for production data yet.
10. Browser tests cover the main desktop flow only; phone-sized layouts
    and Android still need manual checks.

## Dependencies between phases

A → B (shared model/formatters, search fields) → C (permission helper reused
by every callable and rule) → D/E (read permissions) → F → G.
Phase C's rules change touches every read rule, so it lands before reports
expose more data.
