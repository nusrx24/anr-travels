# ANR Travels — Project Status

Last updated: 2026-12-07 (Phase C). This file is the honest status of the app.
**The application is NOT production-ready.** Every server action is
deliberately restricted to the local emulator (`demo-anr-travels`).

Status words used below:

| Word | Meaning |
|---|---|
| **Tested** | Automated tests exercise it against the installed code. |
| **Integrated** | Reachable from the app's navigation. |
| **Implemented** | Code exists but is not reachable, or only partly reachable. |
| **Missing** | Not built yet. |

## 1. Audit summary (2026-12-07)

- No git repository existed. A baseline commit was created
  (`Baseline: project as found before audit`), and a file copy was saved at
  `..\_backups\20261207-150817\` (emulator data, `lib`, functions source/tests).
- The paid-cancellation / full-refund update **is installed**: `functions/src`
  and `lib/` contain the refund code, and its tests pass (see section 3).
- `functions/lib/` contained six stray `.ts` files identical to `functions/src`
  (copied into the build-output folder by mistake). Removed in the cleanup commit.
- `supabase_flutter` (pubspec) and `@supabase/*` (root `package.json`) were
  installed but not used by any code, initialization or configuration.
  Removed with owner approval (separate cleanup commit).
- `functions` lint failed (6 line-length errors). Lint runs before every
  `firebase deploy`, so deploys would fail. Fixed in Phase A.
- `test/widget_test.dart` was the unmodified Flutter template and did not compile.

## 2. Feature status

| Area | Status | Notes |
|---|---|---|
| Staff login (email/password) and sign-out | Integrated, browser-tested | Owners and coworkers |
| Staff profile gate (`staff/{authUid}`) | Integrated, browser-tested | Live; closes open screens when access is turned off |
| Bus profiles (create, list) | Integrated | No edit/delete (rules deny). No serviceability field |
| Seat-layout drafts | Integrated | 6-column grid, custom seat labels (e.g. 55 for 08) |
| Routes with ordered stops | Integrated | No edit/deactivate |
| Trip drafts | Integrated | Sri Lankan time entry, overnight allowed |
| Open trip (`openTrip`) | Integrated, tested (validation + handler) | Layout snapshot, idempotent, bus lock, 30-min buffer |
| Seat booking (`bookSeats`) | Integrated, tested | Atomic multi-seat, server fare, retry-safe |
| Unpaid / paid cancellation (`cancelBooking`) | Integrated, tested | Entire booking only; before departure only |
| Payment recording (`recordPayment`) | Integrated, tested | Cash/bank, advance/full, overpayment rejected |
| Refund recording (`recordRefund`) | Integrated, tested (server, HTTP, browser) | Instalments: "Return part" / "Return full balance" (Phase C) |
| Bookings tab (search, filters) | Integrated, tested (server, rules, browser) | Phase B |
| Search update for older bookings (`backfillBookingSearch`) | Integrated, tested | Owner-only, repeatable |
| Seats available on trip cards | Integrated | Server-side count |
| Coworker accounts and permissions | Integrated, tested (server, rules, HTTP, browser) | Phase C |
| Staff change history (audit) | Integrated | Owner only |
| Booking confirmation (print / PDF) | Integrated, tested (unit, rules, browser) | Phase D; public link deferred |
| Company details for tickets | Integrated | Owner: More → Settings |
| Reports: cash movement and trips | Integrated, tested (server, rules, browser) | Phase E; "View reports" |
| Bus maintenance / availability | Integrated, tested (server, rules, browser) | Phase E; "Manage buses, routes and trips" |
| Text messages (SMS) | Integrated, tested with the SIMULATED provider (server, rules, HTTP, browser); real Notify.lk sending not yet tested | Phase F; resend needs "Resend customer text messages" |
| Production configuration | **Missing** | Callables refuse non-emulator execution (Phase G) |

Phase-by-phase progress is recorded in section 4.

## 3. Verification results

Run on 2026-12-07 against the installed project (not historical results).

| Check | Result |
|---|---|
| `npm run build` (strict TypeScript) | Pass |
| `npm run lint` | **Fail at audit** (6 × max-len) — fixed in Phase A |
| Pure validation tests (`node --test test/*.test.mjs`) | 39 / 39 pass |
| Handler + transaction tests, isolated emulator | 10 / 10 pass |
| Client security-rule tests, isolated emulator | 4 / 4 pass |
| `flutter analyze` | **1 error** (template widget test), 4 info — fixed in Phase A |

Handler tests call each callable's `.run()` with a supplied auth context, using
real Firestore transactions. They did **not** test HTTP transport or Auth
tokens at audit time. Phase B added HTTP and browser tests (see below).

## 4. Phase log

### Phase A — finish and verify the booking flow (2026-12-07)

**Status: code complete; automated tests pass; manual Chrome checklist not
yet walked through.**

What changed:
- Cleanup: stray `functions/lib/*.ts` removed; lint errors fixed; broken
  template widget test replaced with real Dart tests.
- `functions/src/guards.ts`: one emulator guard and one owner check used by
  all five callables (same behaviour; prepares coworker permissions).
- `lib/common/format.dart`: one Sri Lankan time formatter (UTC+05:30,
  independent of the computer's timezone), integer-only money formatting
  with thousands separators, strict rupee parsing, readable status labels.
- `lib/models/booking.dart`: typed booking record; damaged money fields are
  reported instead of shown as zero; older records without refund fields load.
- Booking screen: an unconfirmed booking request is saved in browser storage,
  so after a refresh the **same** request is retried (no duplicate booking).
  Trip header with seats available; cards show status, reason, received
  amount and refund state; labelled "Payments & refund" / "Cancel booking"
  buttons, with the reason shown whenever cancelling is unavailable.
- Payment and refund screens: readable statuses, "Not available: <reason>"
  when recording is blocked, retry results say when nothing was double-counted.
- `npm test` runs everything against an isolated emulator (port 8185).

What was tested (2026-12-07, installed project):

| Suite | Result |
|---|---|
| `npm run build`, `npm run lint` | Pass |
| Pure validation tests | 39 / 39 |
| Handler/transaction tests (isolated emulator) | 23 / 23 (13 new) |
| Client rules tests (isolated emulator) | 4 / 4 |
| `flutter analyze` | No issues |
| `flutter test` (time, money, booking record) | 11 / 11 |
| `flutter build web` | Builds |
| Existing emulator data (9 bookings) parse with the new model | Checked read-only |

New handler tests cover: same-seat contention between two staff, a
multi-seat request with one taken seat (nothing booked), seat label 55 and
unknown seats, server-side fare ignoring forged totals, booking and
cancellation after departure, concurrent payments from one balance, a lost
payment response retried, overpayment/zero/fractional/bank-without-reference,
inactive/coworker/no-profile/signed-out callers, `openTrip` idempotency,
layout snapshot after editing the draft, overnight overlap, 15-minute vs
36-minute turnaround, and coworker trip opening.

Still unverified at the end of Phase A (since covered in Phase B):
- The Flutter screens had not been clicked through → now covered by the
  browser test (`e2e/ui_flow.mjs`).
- HTTP/Auth-token transport → now covered by `e2e/http_flow.test.mjs`,
  except forged-token rejection (see Phase B).
- Payment after departure → kept, provisional (see Phase B).

### Phase B: daily operations / Bookings tab (2026-12-07)

**Status: complete for the local emulator. Automated server, rules, HTTP
and browser tests pass.**

Cleanup (separate commit): Supabase was removed after confirming no imports,
initialization, configuration or features used it.

What changed:
- **Bookings tab** (`lib/bookings_screen.dart`): search by passenger name,
  phone or booking reference; filters for departure date (Sri Lankan day),
  trip, and Active / Refund pending / Cancelled / All. "All" lists active
  bookings first, then cancelled history. Each result opens booking details
  and payments (with refund recording) or the trip's seat map (where
  cancelling happens). Results load 25 at a time with "Load 25 more"; the
  screen explains what each search matches. The tab reloads every time it
  is opened.
- **Search fields** on each booking (`functions/src/booking_search.ts`):
  `searchTokens`, `departureAt`, `departureDay`, `searchVersion`. They are
  derived only from values that never change (passenger name, phone, booking
  ID, the opened trip's departure). The source of truth is the booking
  itself; status filters use its live `status` / `refundStatus`. `bookSeats`
  writes them for every new booking.
- **Search update** (`backfillBookingSearch`): an owner-only, repeatable
  backfill for bookings made before search existed. It works through trips in
  pages of 10 and updates **only** search fields, never status, money, seats
  or history. A booking that is already current is not written. The owner
  runs it once from the Bookings tab ("Update search").
- **Indexes**: 12 collection-group composite indexes
  (`firestore.indexes.json`, now referenced by `firebase.json`). A Dart test
  fails if any query the tab can send lacks an index.
- **Rules**: owners may read bookings across trips (collection-group) and
  `app_meta`; every client write is still denied.
- Trip cards and the Bookings trip filter show "X of Y seats available".
- **Payment after departure** kept as a provisional policy: allowed for
  confirmed bookings on an open trip; cancelled bookings are rejected. A
  test locks this in. Waiting for ANR's confirmation.
- Hardening: a malformed sign-in token now gets "Please sign in again"
  instead of an internal error.
- Accessibility: confirmation messages and result counts are now exposed to
  screen readers (they were invisible to assistive technology).

What was tested (2026-12-07):

| Suite | Result |
|---|---|
| `npm run lint`, `npm run build` | Pass |
| Unit tests (incl. shared search vectors) | 44 / 44 |
| Emulator handler + rules tests | 38 / 38 |
| `flutter analyze` / `flutter test` | No issues / 18 / 18 |
| `flutter build web` | Builds |
| HTTP + real Auth-emulator tokens (`e2e`, `npm run http`) | 4 / 4 |
| Browser, real app in Chrome (`e2e`, `npm run ui`) | 13 / 13, passed twice in a row |

The browser test signs in, opens a trip through the review screen, books
seats 01 and 55, records the full payment, cancels it, rebooks the released
seat for another passenger, records the refund, then uses the Bookings tab:
the search update makes an old-format booking searchable, phone search, name
search, the "All" view with cancelled history, the Refund pending filter,
and opening details from a result.

Bugs found and fixed by the browser test:
- The Bookings tab kept results from app start-up, so new bookings did not
  appear until Refresh.
- The search-update confirmation disappeared together with its banner.
- Booking/payment confirmations were invisible to screen readers.

Still unverified / limitations:
- **Forged sign-in tokens.** The Functions *emulator* skips token signature
  checks, so an unsigned token naming a real UID is accepted locally.
  Production verifies signatures. This must be checked on a staging project
  before release (Phase G).
- **Indexes** are not enforced by the emulator. They are checked by a test
  against `firestore.indexes.json`, but must be deployed (and finish
  building) before searches work on a real project.
- Name search matches the start of the full name or of any one word, not
  text in the middle of a word. Phone search needs the full number.
- Two bookings can share a 6-character reference (about 1 in 2 billion
  chance with random IDs). The tab lists every match, and the full ID is
  shown on the details screen.
- The trip filter lists the latest 50 trips; older trips are found with the
  date filter.
- Manual check still recommended on a phone-sized browser window.

**Your working emulator data:** the 9 existing bookings appear in the
Bookings tab after you press **Update search** once (owner login).

### Phase C: refund instalments, coworkers and permissions (2026-12-07)

**Status: complete for the local emulator. Server, rules, HTTP and browser
tests pass (desktop and phone-sized screens).**

Commits, in the requested order:
1. Refund instalments (backend) with legacy compatibility.
2. "Return part" / "Return full balance", refund history, search filter.
3. Coworker accounts and per-operation permissions (server + rules).
4. Coworker screens, end-to-end checks and documentation.

**Refunds.** A cancellation still creates a refund entitlement equal to the
full amount received (no fee), and the seats are released at once. Staff
can now return it in instalments. Each instalment is a permanent entry
(`refunds/{requestId}`) with amount, method, reference, Sri Lankan time and
who recorded it. Status: Refund pending → Partially refunded → Refunded
(or "No refund required" if nothing was received). The entitlement, money
received and payment receipts are never changed. The Bookings tab "Refund
pending" filter includes partially refunded bookings.

**Migration: none needed.** Existing data keeps working unchanged:
- The 3 `full_refund` receipts in your emulator stay valid, are shown as
  instalments, and those bookings stay "Refunded".
- Pending refunds work with the new buttons.
- An unconfirmed refund saved by the old screen can still be retried and
  matches its original record.

**Permissions.** Owners can do everything. A new coworker can do nothing
until the owner ticks permissions:

| Permission | Allows | Also needs |
|---|---|---|
| View trips and bookings | Trips, seat maps, bookings, search, payment and refund history | — |
| Create bookings | Booking seats | View |
| Cancel bookings | Cancelling (creates refund liability; does **not** allow recording refunds) | View |
| Record customer payments | Recording money received | View |
| Record refunds (part or full) | Both refund buttons | View |
| Manage buses, routes and trips | Buses, layouts, routes, trip drafts, opening trips | — |
| View reports | Reports (Phase E; screen not built yet) | View |
| Staff management, "Update search" | Owner only | — |

Each Cloud Function checks its own permission inside its transaction, so
retries and already-open screens are re-checked. Firestore rules check the
same permissions for every read, including search and money history.

**Staff accounts.** The owner adds a coworker (name + email). The app
shows a one-time **password setup link** for the owner to give the
coworker privately; no email is sent and no password is stored by the
app. A retried request can never create a second account. The owner can
turn access off (it applies immediately, even to open screens), change
permissions, promote/demote owners (never themselves; at least one active
owner always remains), and see the staff change history.

Tests (2026-12-07, final run):

| Suite | Result |
|---|---|
| `npm run lint`, `npm run build` | Pass |
| Unit tests (`npm run test:unit`) | 55 / 55 |
| Emulator handler + rules tests (`npm run test:emulator`) | 85 / 85 |
| `flutter analyze` / `flutter test` | No issues / 30 / 30 |
| `flutter build web` | Builds |
| HTTP with real sign-in tokens (`e2e`: `npm run http`) | 5 / 5 |
| Real app in Chrome (`e2e`: `npm run ui`) | 24 / 24 |

New coverage includes: part + part + rest; full in one step; advance-only
refunds; zero/negative/fractional/excessive amounts; concurrent refunds;
retried and lost responses; same request ID with other details; stale
"Return full balance"; legacy `full_refund` data and payloads; refund
pending search; cancel → rebook → several refunds; each permission allowed
and denied on its own; cancel without refund permission; permission removed
while the refund dialog is open; disabled coworker retrying; duplicate
account creation; self-change and last-owner protection; per-permission
rules; owner creates a coworker who sets a password with the link, signs in,
can book but not cancel or take payments, and is locked out live when the
owner turns access off; phone-sized Bookings, refund and staff screens.

Found and fixed during browser testing: the setup link was not readable by
screen readers (shown as plain text now).

Still unverified / limitations:
- **Forged sign-in tokens** cannot be tested on the emulator (it skips
  signature checks); must be checked on a staging project (Phase G).
- **Setup links** come from the Auth emulator here, which has no password
  page (add `&newPassword=...` to the link; see docs/TESTING.md). In
  production the same
  link comes from Firebase Auth; its expiry and the sign-in page must be
  checked on staging. A new link can be made from the staff page only for
  accounts the same owner created in the app.
- **Disabled login:** turning access off also disables the Auth login and
  ends sessions; if that extra step fails, the app says so, and the staff
  profile already blocks every protected action.
- "View reports" has no screen yet (Phase E).
- Firestore indexes for search and staff history must be deployed before
  real use (`firestore.indexes.json`, 13 indexes).
- Android not tested.

### Before Phase D: activity history and easy password setup (2026-12-07)

**Status: complete for the local emulator; server, rules, HTTP and browser
tests pass (desktop and phone).** Two commits: activity history, then
password setup.

**Booking activity history.**
- Booking details → **Activity history** (anyone allowed to view
  bookings): plain-language entries, newest first, e.g. "Kamal cancelled
  this booking · Reason: Passenger changed plans · Seats 01 and 02 released
  · Refund owed: Rs. 3,200.00", "Nusair recorded a cash refund of
  Rs. 1,000.00 · Refund remaining: Rs. 2,200.00", with Sri Lankan time,
  staff name and staff ID. "Recorded a refund" means staff recorded money
  returned outside the app; the app moves no money.
- More → **Activity history** (owners only): all booking activity, 25 per
  page, filtered by Sri Lankan date range, staff member (including staff
  whose access is off) and action; a booking reference shows that
  booking's full history; each entry opens its booking.
- The existing booking `events` remain the single history. Each new event
  stores, from the server only, the actor's UID **and their name at the
  time**, the booking reference and passenger, and the amounts, seats,
  reason, reference and before/after values. It is written in the same
  transaction as the change under a fixed ID, so retries and double clicks
  never duplicate it and failed actions never appear. Clients cannot write
  history; a coworker can read a booking's history only with "View trips
  and bookings", and only owners see company-wide history.
- **Older records** (your 30 existing events have a staff ID and time but
  no name) are shown as recorded, completed from payment/refund receipts;
  missing names read "Name not recorded". Nothing is guessed. No
  migration needed.

**Easy coworker password setup.**
- The setup link now opens an ANR **Set your password** page (new and
  confirm password, show/hide, requirements: 8+ characters with a letter
  and a number, clear messages for invalid / expired / used / turned-off
  links, then **Go to sign in**). It uses Firebase's supported password
  action flow, so it works the same on the emulator and in production.
- The one-time code is removed from the address bar immediately and is
  never stored, logged or written to history.
- Staff page → **New password setup link**: owner only, for any active
  coworker (lost link or forgotten password); creates no account and
  changes no permissions. Setting a password never turns access back on.
  The staff change history records who issued a link, not the link.

Tests (final runs, 2026-12-07):

| Suite | Result |
|---|---|
| `npm run lint`, `npm run build` | Pass |
| Unit tests | 55 / 55 |
| Emulator handler + rules tests | 95 / 95 |
| `flutter analyze` / `flutter test` | No issues / 40 / 40 |
| `flutter build web` | Builds |
| HTTP with real sign-in tokens | 5 / 5 |
| Real app in Chrome (desktop + phone) | 30 / 30 (one earlier run failed on a network timeout loading a font; rerun passed) |

Found and fixed by tests: a coworker asking for their own setup link got
"use your own sign-in" instead of "permission denied" (owner check now
runs first).

Staging checks still needed (cannot be proven on the emulator):
- The setup link on the real hosting address: opens the page, code
  expiry (Firebase default for password links), and Firebase's password
  policy set to at least the app's rules (8+, letter, number).
- Optionally point Firebase's email action URL at the app's address, for
  any password emails sent by Firebase itself.
- Firestore indexes deployed (16 composite + 1 field override).

### Phase D: booking confirmation / ticket (2026-12-07)

**Status: complete for the local emulator (public ticket link deferred).**

- Booking details → **Booking confirmation**: ANR name, company phone and
  address (when set), booking reference, passenger name, partly hidden
  phone, route and stops, departure in Sri Lankan time, bus registration
  and AC/Non-AC, seats, fare, total, received, balance, and status.
- **Not proof of payment** unless fully paid: it always says "Booking
  confirmation"; "FULLY PAID" appears only when the balance is zero,
  otherwise "This is a booking confirmation, not a payment receipt.
  Balance due: …". Cancelled bookings show CANCELLED, "not valid for
  travel" and the refund state.
- Never shown: internal notes, cancellation reasons, staff names, payment
  or refund references.
- **Print** and **Download PDF** (A5). The ticket is drawn by Flutter and
  placed in the PDF as a high-resolution image, because the PDF library
  cannot shape Tamil/Sinhala text correctly; Flutter can. (Text in the PDF
  is therefore not selectable.)
- More → **Settings** (owner): business name, phone, address, footer.
  Nothing is invented: until filled in, the phone/address are left off the
  ticket and staff see a reminder that is not printed. Rules: owner-only,
  validated writes; readable by anyone who can view bookings.
- New packages: `pdf` 3.13.1 and `printing` 5.15.1 (same maintainer),
  `web` 1.1.1 (already present, now direct).

Tests: unit (ticket content, payment wording, cancelled tickets, no
internal reason, phone masking, missing company details, Tamil name at
phone width), rules (company details), browser (owner enters company
details; unpaid confirmation wording; PDF downloaded is a real PDF with
the expected file name; cancelled confirmation without the reason).
Final run: 55 unit, 96 emulator, 46 Flutter, 5 HTTP, 33 browser — all
pass.

**Needs from ANR:** the real phone number, address, footer wording, and a
logo file (the ticket uses a bus icon until then). Also decide whether a
public ticket link (customer opens it on their phone) is wanted; it needs
the hosting address first.

### Phase E: reports and bus maintenance (2026-12-08)

**Status: complete for the local emulator. Server, rules, HTTP and browser
tests pass (desktop and phone).**

**Reports** (More → Reports; needs "View reports", checked by the server
on every request):
- **Cash movement — basis: payment and refund dates.** Money received and
  money actually returned per Sri Lankan day and for the period, split
  cash / bank, and **net collected = received − returned**. It is labelled
  as cash movement, not profit. A cancellation counts as returned money
  only once a refund is recorded. Up to 62 days; optional trip filter.
- **Trips — basis: departure dates.** For every trip departing in the
  range: confirmed and cancelled bookings (separately), occupied seats,
  active booking value, what customers still owe (confirmed bookings
  only), money received, refunds returned and refunds still owed. Totals
  cover every trip in the range (up to 400; otherwise "choose a shorter
  range"); the screen lists 25 trips at a time.
- No second money ledger: figures come from the existing payment and
  refund receipts (including earlier `full_refund` receipts) and booking
  totals, using exact server-side sum/count queries in integer minor
  units. Staff cannot query receipts across bookings directly.

**Bus maintenance** (Buses & Seats → Maintenance & availability; editing
needs "Manage buses, routes and trips"):
- Record a period (start, end or "until returned to service", reason),
  change its end, or return the bus to service with a note. Every record
  keeps who did it and when (server-side); history is never deleted.
- Opening a trip during maintenance is refused. Maintenance changes and
  trip opening share the bus's existing lock, so simultaneous requests
  cannot bypass each other. The overlap and 30-minute turnaround rules
  are unchanged.
- If a period overlaps open trips, they are listed with their confirmed
  bookings and must be acknowledged. Those trips show **NEEDS ATTENTION**
  and **new bookings are paused** while the bus is unavailable. Nothing is
  cancelled, refunded, moved or released; cancelling and refunds keep
  working. Returning to service lifts the pause and never reopens a
  cancelled trip.
- This is maintenance availability only. The bus's location and
  repositioning time remain manual checks.

**Phase D follow-up:** a fully paid confirmation says "FULLY PAID. This
is a booking confirmation, not a payment receipt." PDFs were rendered and
inspected visually (Tamil name with 20 seats, long Sinhala name, very long
English name, cancelled with a partial refund): text is shaped correctly
and each fits one A5 page. Two layout faults found this way were fixed
(an amount wrapping after "Rs."; "seats are held" on cancelled tickets).
PDF errors now show a short, non-sensitive diagnostic.

**Accessibility limitation:** the PDF holds the ticket as an image (needed
for correct Tamil/Sinhala shaping), so its text cannot be selected,
searched or read aloud by screen readers. The on-screen confirmation in
the app stays readable by assistive technology.

**Found and fixed while testing:** the Trips tab showed seat counts and
maintenance holds from app start-up; it now reloads each time it opens.

Tests (final run, 2026-12-08):

| Suite | Result |
|---|---|
| `npm run lint`, `npm run build`, `flutter build web` | Pass |
| Unit tests | 58 / 58 |
| Emulator handler + rules tests | 111 / 111 |
| `flutter analyze` / `flutter test` | No issues / 51 / 51 |
| HTTP with real sign-in tokens | 5 / 5 |
| Real app in Chrome (desktop, phone, PDF rendering) | 43 / 43 |

Covered: payments and refunds on different days; partial and earlier
full-refund receipts; Sri Lankan midnight (23:59:59.999 vs 00:00);
63 receipts and 30 trips (beyond one page); cancelled then rebooked
seats; cancellation without refund; permission missing / revoked /
disabled for reports and maintenance; opening a trip during maintenance;
acknowledgement of affected trips; paused bookings with cancellation and
refund still working; resolution without reopening cancelled trips;
extend / shorten / open-ended periods; concurrent maintenance and trip
opening (4 races); idempotent retries and actor history; rules for
maintenance periods and receipts.

Limitations:
- Report ranges are capped (62 days for cash, 400 trips); longer periods
  must be run in parts.
- Production needs the new indexes deployed (18 composite, 3 field
  overrides).
- Maintenance does not track where a bus is. A period whose end has
  passed stops applying automatically but stays listed as active until
  someone returns the bus to service.

### Phase F: text messages (SMS) with Notify.lk (2026-12-08)

**Status: complete for the local emulator with the SIMULATED provider.
No real SMS has been sent. Real Notify.lk sending and delivery are NOT
verified** (needs the controlled test in docs/TESTING.md §12).

**What happens now:**
- Each booking, cancellation and refund queues exactly one text message
  in the same transaction as the change (one message per booking, with all
  seats; never per seat; nothing for failed operations; nothing for
  bookings made before this version).
- Wording: confirmation says what is paid ("No payment received yet");
  cancellation says the refund **owed** "(not yet returned)"; refund says
  the amount **recorded as returned** and what is still owed. Sri Lankan
  time, `Rs. 3,200.00`, no links. A typical confirmation is one SMS; Tamil
  or Sinhala names use Unicode and take more parts. The app shows an
  estimate, not a promise.
- Sending happens after the change is saved. With the default settings
  the simulated provider answers and the app shows "Simulated (not sent)".
- Booking details → **Text messages**: type, masked number, status, times,
  explanation, provider reference; details show the exact text, the SMS-part
  estimate and each attempt.
- Owner: More → **Text Messages**: masked settings, filters, pagination,
  "Process due messages now" and, in test mode, "Check Notify.lk account"
  (no message sent). The owner records what the Notify.lk log shows for
  "Outcome unknown" messages.
- "Send again…" needs the new permission **Resend customer text messages**
  (off for coworkers by default). It warns that the passenger may get
  another copy, creates a new linked message, and records who and when.

**Notify.lk limitations (from its official docs):** no message ID, no
delivery reports or callbacks, no idempotency key, no documented error
format or rate limits. So "Accepted by provider" is the strongest status;
"Delivered" is never shown; a timeout or lost answer is "Outcome unknown"
and is not retried automatically (it might duplicate). Failure answers are
recognised by wording, which must be confirmed in the controlled test.

**Found and fixed while testing:** the resend dialog overflowed on a phone
screen (now scrolls).

**Phase E follow-up:** maintenance periods now read "Scheduled",
"Currently unavailable", "Period ended" (end passed; no longer blocks
anything; record can be closed) or "Returned to service". Reports clear the
previous totals when a new range is requested, so a refused range (over 62
days or 400 trips) shows only the "choose a shorter range" message.

Tests (final run, 2026-12-08). All automated tests use the simulated
provider or fakes; the network is blocked in the server tests.

| Suite | Result |
|---|---|
| `npm run lint`, `npm run build`, `flutter analyze` | Pass / no issues |
| Unit tests | 72 / 72 |
| Emulator handler + rules tests | 131 / 131 |
| `flutter test` | 59 / 59 |
| HTTP with real sign-in tokens | 6 / 6 |
| Real app in Chrome (desktop, phone, PDF) | 47 / 47 |

Covered: one message per booking/cancellation/part and full refund;
repeated calls; failed bookings; five concurrent workers (one send); worker
crash after claiming (→ unknown, never resent; a late real answer still
recorded; stale answers ignored); accepted-but-answer-lost (unknown, no
retry, owner review recorded); invalid number and missing credit (no
retry); rate limit (retried once, then accepted); downtime (3 attempts,
then failed); a throwing provider never undoes the booking; cancellation
before the confirmation is sent (skipped, cancellation sent in order); old
messages; landlines; test-mode allowlist and daily limit; production and
invalid settings send nothing; resend permission missing, disabled,
revoked, unacknowledged, cancelled booking, newer message; rules (no
client writes, e.g. forging "delivered"); no delivery-callback endpoint
exists; Notify.lk request format, credentials never in a URL, and every
documented/likely answer classified (fake fetch, no network); simulated
trigger after commit over HTTP; desktop and phone screens.

Limitations:
- Real Notify.lk sending, charging and delivery are unverified.
- Delivery cannot be confirmed by the app (Notify.lk does not report it).
- The emulator does not run the 5-minute retry schedule; use "Process due
  messages now".
- Production needs the 3 new indexes deployed (21 composite and 3 field overrides in total).

### Phase F hardening and Phase G readiness (2026-12-08)

**Status: ready for ONE controlled Notify.lk test. No real SMS has been
sent. Production sending stays disabled in code.**

Found in the retry and mode review, and fixed:
- HTTP 503 was retried, but a gateway can return it after the message
  reached Notify.lk → now "Outcome unknown".
- Refusal wording such as "too many requests" caused a retry → now only
  an explanation, never a retry.
- Unrecognised answers (unreadable non-2xx, JSON without a clear status,
  an unexpected status such as "queued", "success" with an error code)
  were "failed" → now "Outcome unknown".
- Switching to test mode could have sent older queued messages, including
  ones waiting after a SIMULATED failure → every message now records the
  mode it was created in and is only sent in that mode.
- Automated end-to-end tests would have followed a `.env.local` test mode
  → they now refuse to run unless the mode is simulated.

New safeguard: in test mode each message is **held** until the owner
presses "Send this test message…" for it and ticks an authorisation box;
approving twice never sends twice. Retries now happen only when the
connection was never made or Notify.lk answered HTTP 429.

Tests (final run, 2026-12-08; simulated provider and fakes only):

| Suite | Result |
|---|---|
| `npm run lint`, `npm run build`, `flutter analyze` | Pass / no issues |
| Unit tests | 73 / 73 |
| Emulator handler + rules tests | 134 / 134 |
| `flutter test` | 61 / 61 |
| HTTP with real sign-in tokens | 6 / 6 |
| Real app in Chrome (desktop, phone, PDF) | 47 / 47 |

New coverage: every HTTP status 100-599 with sample bodies may retry only
on 429; connection resets and socket/body timeouts are unknown; a crash
after Notify.lk accepted (redelivered trigger, two sweeps) sends once;
switching to test mode never sends untouched, simulated-failure or
pre-mode messages, even if approved; test messages are not simulated after
switching back; owner-only approval, explicit confirmation, no second
send, daily limit 1; approval dialog on a phone screen.

**Simulated features verified (local emulator):**
- One message per booking, cancellation and refund, written with the
  change; no duplicates on retries; nothing for failed operations or for
  bookings made before Phase F.
- Wording: confirmation vs payment, refund owed vs refund returned; Sri
  Lankan time; rupee format; no links; Unicode detection and SMS-part
  estimate.
- Sending after commit; per-booking order; cancelled-before-sent
  confirmations skipped; old messages not sent; concurrent workers; crash
  recovery as "unknown"; bounded retries; owner review of unknown results.
- Test-mode allowlist, daily limit, owner approval, mode separation;
  production and invalid settings send nothing.
- Resend with permission, warning and history; owner queue and settings
  screens on desktop and phone; Firestore rules (no client writes).

**Real Notify.lk checks: all PENDING (controlled test not run yet):**
- [ ] Credentials accepted (account check, no SMS).
- [ ] The send endpoint accepts the POST form body (the docs allow GET or
      POST but show only GET examples).
- [ ] One confirmation received on the approved phone; Notify.lk log shows
      "Sent"; the app shows "Accepted by provider".
- [ ] Credits used per standard SMS.
- [ ] Unicode charging (only if a Tamil/Sinhala test is approved later).
- [ ] Real failure answers (low balance, invalid number, unapproved
      sender): not tested, so their wording-based explanations are
      unconfirmed; they never cause a retry.
- Delivery to the phone can never be confirmed by the app: Notify.lk does
  not report it.

**Controlled test result:** not run yet. Record it with the table in
docs/TESTING.md §12 (masked number, no credentials).

**Remaining staging and production blockers** (details and order in
docs/PHASE_G_CHECKLIST.md):
1. Owner decisions: Blaze plan and budget alerts, separate staging
   project, region, first owner, company details, public ticket links.
   (Payment after departure: confirmed by ANR on 2026-12-08.)
2. Code still runs only on the local emulator (`assertLocalDemo`,
   `testOnly`); an explicit environment setting and an owner bootstrap
   script are needed.
3. Staging checks: forged/expired tokens, disabled accounts, password
   setup links on the real host, rules and 21 + 3 indexes deployed.
4. Hosting, backups with a rehearsed restore, Secret Manager (with a NEW
   Notify.lk key), monitoring and alerts.
5. Text messages: controlled test, paid account, approved ANR sender ID,
   approved wording, reviewed change to allow production sending.
6. Customer acceptance with ANR staff: real seat layouts, a full working
   day, cash report vs cash book, printing, phones, sign-off.
7. Android and real printers not tested.

### Controlled Notify.lk test: result (2026-12-08)

One real SMS was sent, approved by the owner. Recorded from the app's own
message record and the owner's report; no credentials, number masked.

| Check | Result |
|---|---|
| Message | Booking confirmation for KUN7UX (seats 50 and 51), an owner-requested "Send again" copy created in test mode |
| Mode, test number, daily limit | Test; only +94 77 *** 7424; limit 1 (counter 1 of 1) |
| Approved / accepted (Sri Lankan time) | Approved by Nusair 6:09:18 AM; Notify.lk API answered "success" 6:09:20 AM; 1 attempt |
| App status | "Accepted by provider" (Notify.lk gives no message reference) |
| Length | 140 characters, standard text, estimated 1 SMS part |
| Phone receipt | **Received: manually verified by the owner** |
| Notify.lk dashboard log | Not verified (not checked in this session) |
| Credits used | Not verified |
| Account check before sending | Not recorded |
| Safeguards observed | Daily limit stopped 5 other approved test messages; the allowlist stopped 7 messages to other numbers; older simulated messages were never sent. Exactly one message ever reached Notify.lk. |
| Back to simulated | Verified: `.env.local` removed, the three secrets reset to `not-set`, emulator data exported first; a server built from these files reports "simulated" (HTTP suite 6/6) |

Now verified with the real provider: Notify.lk accepts the POST form body
and the credentials; a standard-text booking confirmation reaches the
phone. **Still unverified:** cancellation and refund SMS delivery (never
sent for real), Unicode (Tamil/Sinhala) messages and their charging,
credits per SMS, the dashboard log entry, and real failure answers.

### Phase G: local preparation (2026-12-08)

Nothing deployed; production text messages stay disabled.

- **Environment switch** (`APP_ENV`: demo / staging / production) replaces
  the scattered `testOnly` checks on the server and in the app. Demo
  behaviour is unchanged; a record only counts in the environment that
  wrote it. Staging and production are still REFUSED by every callable
  (tested for all 20) and the text message worker does nothing there.
- **Owner bootstrap script** `functions/scripts/bootstrap_owner.cjs`:
  creates the first owner once (refuses if an active owner exists), no
  password; prints a one-time setup link; a real project needs the ID
  typed twice. Tested as a real process on the isolated emulators.
- **Hosting settings** in `firebase.json` (release build folder, single-page
  routing, security and no-cache headers). Routing checked on the local
  Hosting emulator; that emulator ignores custom headers, so the headers
  must be checked on a staging preview. The release web build compiles;
  page title "ANR Travels".
- **Logs reviewed:** only staff IDs, message IDs, outcome codes and masked
  provider details; no names, phone numbers, message text, setup codes or
  keys.
- `firebase.json` no longer uploads `functions/scripts` or tests with the
  Functions.
- The repository's default Firebase project (`.firebaserc`) is the real
  project `anrbus-bd70a`. Nothing was deployed to it; see
  docs/STAGING_RUNBOOK.md before any command that names a project.

Tests (final run, 2026-12-08):

| Suite | Result |
|---|---|
| `npm run lint`, `npm run build`, `flutter analyze` | Pass / no issues |
| Unit tests | 76 / 76 |
| Emulator handler + rules + script tests | 139 / 139 |
| `flutter test` | 63 / 63 |
| HTTP with real sign-in tokens | 6 / 6 |
| Real app in Chrome (desktop, phone, PDF) | 47 / 47 |
| Release web build | Compiles |

### Payment after departure: policy confirmed (2026-12-08)

ANR confirmed the policy that was provisional since Phase B: **authorised
staff may record outstanding payments after departure, including after
arrival, for confirmed bookings.** The code already behaved this way, so
no rule changed; only the "provisional" notes were updated.

Unchanged: the "Record customer payments" permission, no overpayment, one
payment per prior balance (retries are never counted twice), the payment
history event with who recorded it, and **cancelled bookings still reject
payments** (refunds remain available after departure).

Test: the emulator test now uses a trip that has departed AND arrived and
checks the missing permission, a part payment, a retried request, an
overpayment, the final payment, the history events and a cancelled
booking (server tests 76/76 unit, 139/139 emulator).

### Customer confirmation links (2026-12-08)

**Status: built and tested on the local emulator. Required for launch. Not
deployed; the hosting domain is NOT decided (outstanding decision); real
customer access must be verified on staging.**

What works locally:
- The owner can create a link for a booking ("Create a link to share…",
  shown once) or revoke all its links. Text messages include a link once a
  public address is configured (`CUSTOMER_LINK_BASE_URL`); none is
  configured yet, so messages currently have no link (never a broken one).
- The passenger page (phone-friendly, no sign-in) shows the CURRENT
  booking: status (big CANCELLED when cancelled), route, bus, times, seats
  (released when cancelled), fare, payments, balance, refunds owed and
  returned. Print or save the confirmation ("not a payment receipt") and
  a receipt for each recorded payment; both show when they were generated.
- Privacy: 128-bit token after "#" (never sent to servers, so not in
  request logs or referrers); only its hash stored; Firestore stays closed
  to clients; only customer-facing values returned; no third-party content;
  not cached or indexed; uniform "not valid" answer; request limit; expiry
  30 days after the trip; revocation.

Found and fixed while testing: opening a second link in the same browser
tab kept showing the first booking (only the "#…" part changed); the page
now reloads the new booking.

Tests (final run, 2026-12-08):

| Suite | Result |
|---|---|
| `npm run lint`, `npm run build`, `flutter analyze` | Pass / no issues |
| Unit tests | 83 / 83 |
| Emulator handler + rules tests | 148 / 148 |
| `flutter test` | 66 / 66 |
| HTTP with real sign-in tokens | 7 / 7 |
| Real app in Chrome (desktop, phone, PDF, customer page) | 50 / 50 |

Covered: valid, malformed, unknown, expired, revoked and other-environment
links (same answer); a link opens only its own booking; unpaid, partly
paid, paid, cancelled with refund owed, part and full refund; payments,
cancellation and refunds after the page was opened (also in the browser,
with Refresh); no full phone, reasons, staff, bank references or internal
IDs in the answer or on the page; headers (no-store, noindex, CSP,
no-referrer); no third-party requests; phone layout; print views and a
saved PDF; SMS length with the full link (2 parts for a typical
confirmation); links made at send time and withdrawn when the send is
refused or retried; owner-only create/revoke; rules; request limit.

Limitations / still to do:
- Hosting domain undecided; `CUSTOMER_LINK_BASE_URL` unset.
- The page, like every function, is refused outside the local demo until
  the reviewed staging change (Phase G).
- The request limit is per server instance (best effort); stronger limits
  (e.g. Cloud Armor / App Check) to be considered on staging.
- Links make the confirmation SMS longer (usually 2 SMS parts).
- Staff can see that a message has a link, never the token; only the owner
  can create or revoke links.
- Payment-after-departure policy (confirmed 2026-12-08) unchanged.

### Customer links: main workflow confirmed (2026-12-08)

Staff confirm a booking ONCE. The backend queues the confirmation SMS in
the same transaction, creates the private link when the message is sent
and puts it in the text. Staff never press "Create a link to share", copy
a link or approve messages in normal operation; owner approval exists
only in the controlled SMS test mode (production sending is still
disabled). The same link shows later payments and receipts after
Refresh; payments never change or revoke it. "Create a link to share"
remains an optional fallback.

New: "Open test customer page" (owner, simulated mode on the local demo
only) opens the link the simulated SMS itself carried, from a
server-only `simulated_inbox` (never written for real sends; rules deny
all client access).

Verified on throwaway emulators through the Hosting route: one booking →
automatic simulated SMS with a link, no approval → that link opens the
page → after Rs. 500 and Rs. 1,100 payments the same page shows "Fully
paid" with receipts P1 and P2; one link only for the booking; the token
did not appear in the emulator output or debug log.

| Suite | Result |
|---|---|
| Unit tests | 83 / 83 |
| Emulator handler + rules tests | 150 / 150 |
| `flutter analyze` / `flutter test` | No issues / 67 / 67 |
| HTTP with real sign-in tokens | 7 / 7 |
| Real app in Chrome | 50 / 50 |

### Presentation and local acceptance (2026-12-08)

**Customer page and documents:** "ANR TRAVELS" text heading (company
name from Settings), prominent reference and status, route with date
and departure time, seat chips (struck through when released), aligned
money table, clear refund block; phone and desktop layouts; Tamil and
Sinhala names render correctly. Print/PDF: a booking confirmation ("not
a payment receipt") and separate PAYMENT RECEIPT documents, black on
white, A5, with the generation time. Same privacy allow-list as before.

**Logo (optional, replaceable):** Settings → Logo: an embedded PNG, JPEG
or WebP of at most 150 KB (never SVG or a web address; checked by the
rules, the server and the app). Used on the customer page, its
documents and the staff ticket; without it the text heading is used.
No official logo has been supplied, so none is configured.

**SMS:** wording reviewed (concise; confirmation vs payment, refund owed
vs returned; Sri Lankan time; rupee format; private link at the end).
Fixed: a Tamil/Sinhala name alone made the confirmation Unicode (4 SMS
parts); it is now left out of the SMS when it is the only reason
(2 parts). Typical messages with the link are 2 parts.

**Local acceptance rehearsal** (`cd e2e; npm run acceptance`, throwaway
emulators): all 16 steps passed — see docs/ACCEPTANCE_CHECKLIST.md.
Reports reconciled with receipts (received Rs. 6,100 = cash 3,100 + bank
3,000; returned Rs. 500; net Rs. 5,600).

| Suite | Result |
|---|---|
| Unit tests | 85 / 85 |
| Emulator handler + rules tests | 151 / 151 |
| `flutter analyze` / `flutter test` | No issues / 68 / 68 |
| HTTP with real sign-in tokens | 7 / 7 |
| Real app in Chrome | 50 / 50 |
| Acceptance rehearsal | 16 / 16 steps |

**Missing business assets:** official logo; phone number; address;
footer text (optional). Until supplied, they are simply left off.

Staging readiness: docs/STAGING_READINESS.md.

### ANR logo supplied (2026-12-08)

- Original kept unchanged: `anr_logo.jpg` (1080 x 1207, 165 KB; not in
  Git).
- Optimized copy: `branding/anr_logo_settings.jpg` (600 x 671, 92 KB,
  same proportions and artwork; high-quality downscale, JPEG quality 88).
- Applied through the existing Settings → Logo field to the local
  emulator's company settings (business name "ANR Travels"; phone,
  address and footer left blank until supplied). A safety export was made
  first; bookings and payments untouched.
- Verified: customer page, booking confirmation and payment receipts
  (actual A5 PDFs, colour and grayscale) and the staff ticket PDFs. The
  logo is about 15 mm in print beside a readable "ANR TRAVELS" heading;
  one page each; Tamil/Sinhala unaffected.
- Runs: acceptance rehearsal all steps passed (with logo); browser
  suite 50 / 50 (with logo on the staff tickets).

**Still missing business assets:** phone number, address, footer text.

### Short customer links with TinyURL (2026-12-08)

ANR approved TinyURL for the links in booking text messages. The flow
stays automatic: booking → secure customer link (made when the SMS is
sent) → short link → SMS.

- Only a public HTTPS customer link is shortened; local links never are.
- Simulated text messages use a simulated shortener (no network). TinyURL
  is called only for messages actually sent in the controlled test mode,
  each approved by the owner; production sending stays disabled.
- A shortening failure sends the full link (never blocked, never broken)
  and records the reason.
- The short link, the full link and the token are never stored in
  message records or logs; staff see only "sent as a short link".
- Secret `TINYURL_API_TOKEN`: `functions\.secret.local` locally
  (placeholder `not-set`, Git-ignored; enter it with
  `scripts\set-local-secret.ps1`), Secret Manager on staging.
- TinyURL API used as documented in its OpenAPI spec (2.4.2): POST
  /create, Bearer token header, `data.tiny_url`. No expiry is sent
  (format and plan limits unclear); the app's own expiry and revocation
  still apply.
- **Trade-off:** TinyURL stores the full link (with its token) as the
  redirect target, and anyone with the short link can open the page; its
  codes are far easier to guess than the 128-bit token. Revoking or
  expiring the app's link stops the page. Recorded for ANR's decision.
- The token that was exposed in chat must be revoked in TinyURL and
  replaced; it was not used anywhere.

| Suite | Result |
|---|---|
| Unit tests | 90 / 90 |
| Emulator handler + rules tests | 153 / 153 |
| `flutter analyze` / `flutter test` | No issues / 69 / 69 |
| HTTP with real sign-in tokens | 7 / 7 |
| Real app in Chrome | 50 / 50 |
| Acceptance rehearsal | all steps passed |

**Blocked until staging:** a real TinyURL test needs a public HTTPS
customer page (domain + staging), which does not exist yet.

### TinyURL review before any real test (2026-12-08)

**1. Evidence.** The previous report relied on third-party sources (a
GitHub copy of an OpenAPI file and blogs). Now checked against TinyURL's
OFFICIAL sources: the OpenAPI file `https://tinyurl.com/openapi/v2.json`
(2.4.2) and tinyurl.com help/plan pages.
- Confirmed (official): `POST https://api.tinyurl.com/create`; only `url`
  required, `domain` optional; short link at `data.tiny_url`, `code` 0 =
  OK; errors 401, 405 (permission denied), 422, 5xx; Bearer token (the
  official example uses the header only); token needs the "Create
  TinyURL" permission; free plan may use the API.
- Plan limits (official help pages): `expires_at`, `tags` and
  `description` work only on paid plans (we send none of them); free
  links never expire; editing/deleting links is a paid (Pro) feature.
- NOT documented anywhere: rate limits (429 kept as a precaution),
  monthly caps, the auto-generated code length/characters, and whether a
  preview page reveals the destination.
- Fixed: HTTP 405 is now reported as "not permitted" (was "unexpected").

**2. Security of the short link.** A TinyURL link redirects to the full
link and is therefore itself a bearer credential. Its code length and
randomness are undocumented, it is stored by a third party and, on the
free plan, it can never be deleted. The 128-bit token does not protect
access once a short redirect exposes it. Mitigation implemented: a link
that was sent SHORT also needs the last 4 digits of the booking's
mobile number; five wrong tries (counted in a transaction) revoke the
link for good; nothing about the booking is returned before. Full-length
links (local, or shared by the owner) are unchanged. Alternative for
ANR to consider: an app-owned short route on its own domain.

**3. Expiry, revocation, unknown outcomes.** The short link only reaches
the app's page, which checks the app's link: expired, revoked and
locked links stay closed even with the right digits (tested). Messages
with an unknown outcome (timeout, lost answer, interrupted attempt) keep
their link valid, since the passenger may have it (tested).

**4. Links across retries.** Before: each attempt made a new link and
shortened again. Now the short link of a message is kept in a
server-only record (`message_links`, rules deny all clients, never
logged); a retry reuses the same link and short link (shortened once,
tested). The link is withdrawn and the record removed only when the
message finally fails. Full-length links (no shortener) still get a
fresh link per attempt, as the token itself is never stored.

**5. "Open test customer page"** opens the original local page
(`http://127.0.0.1:5000/t/#…`), never a simulated short link (tested);
local links are never shortened and need no digits.

| Suite | Result |
|---|---|
| Unit tests | 90 / 90 |
| Emulator handler + rules tests | 157 / 157 |
| HTTP with real sign-in tokens | 7 / 7 |
| Real app in Chrome (incl. the 4-digit step on a phone) | 51 / 51 |
| Acceptance rehearsal | all steps passed |

Nothing deployed; TinyURL not called; no SMS sent.

### Customer-friendly SMS layout and payment messages (2026-12-08)

**What changed**
- New SMS layout agreed with ANR: a title ("Booking confirmed!",
  "Thank you for your payment!", "Booking cancelled", "Refund
  recorded"), a ruled block of facts, the link alone on its own line
  under "View your booking:" / "View your receipt:", and "Thank you for
  travelling with ANR!". Templates: functions/src/sms_text.ts; examples
  in IMPLEMENTATION_PLAN.md ("SMS layout").
- **New: one "Payment received" SMS per payment**, queued in the same
  transaction as the payment. Its key is the immutable payment ID, so a
  retried or double-tapped payment never creates a second message, and
  of two payments recorded at once from the same balance only one is
  saved and messaged. It shows Amount Received (this payment only),
  Date, Method, Booking Total, Total Received (including this one) and
  Balance Due, captured at the moment of payment: later payments never
  change an earlier message.
- Its link opens the customer page with **"Your payment"** first (that
  payment's amount, receipt number, Print this receipt), above the full
  booking and every receipt with the amounts as recorded.
- Confirmation shows Booking Total / Amount Paid / Balance Due. It is
  never called a receipt. (Booking numbers: see "ANR company details"
  below.)
- Cancellation: "Seats released", Amount Paid, "Refund Owed: … (not yet
  returned)" or "Refund: none due (nothing was paid)". Refund: Refund
  Returned (this time), Total Returned, Refund Still Owed / "Refund
  complete: nothing more owed".
- Optional "Earlier payments" block (latest 3 earlier payments) behind
  `SMS_SHOW_EARLIER_PAYMENTS=true`; **off by default**.
- Staff app: the message list shows "Payment received".

**Length (honest estimates).** These messages are longer than before,
so each costs more credits. Measured with a TinyURL link: confirmation
379 characters (3 parts; 339 without the "Bookings:" line, still 3),
payment 411 (3), cancellation 342 (3), refund 306 (2), payment with the
optional earlier-payments block 540 (4). With the full local link they
are all 3 parts. The app shows the estimate per message; Notify.lk may
count differently. Amounts, references and the link are
never cut; if a message would exceed Notify.lk's limit the optional
block, then the rules and closing line, then the route are dropped. A
Tamil/Sinhala route name would turn the whole message Unicode (6+ parts),
so it is left out of the SMS and stays on the customer page.

**Not verified yet:** how Notify.lk shows line breaks on a real phone
(the controlled test checks it). Customer phones need the public HTTPS
link; the local `http://127.0.0.1` and simulated `tinyurl.invalid` links
only work for testing on this computer.

**New tests:** exact layouts of all four message types; earlier-payments
block off by default and limited to 3; Unicode route fallback never cuts
amounts or the link; one message per payment, none for a retried
payment, one for two concurrent payments from the same balance; amounts
captured at payment time; delayed messages sent in order (payment
receipt, then cancellation, with the unsent confirmation skipped); a
payment link opens that payment's receipt with the full history;
SMS-part estimates. Acceptance report (e2e/screenshots/
acceptance-report.txt) previews: unpaid booking, partial and final
payment, cancellation with refund pending, partial and final refund.

| Suite | Result |
|---|---|
| Lint, Flutter analyze | clean |
| Unit tests | 90 / 90 |
| Emulator handler + rules tests | 160 / 160 |
| Flutter tests | 69 / 69 |
| HTTP with real sign-in tokens | 7 / 7 |
| Real app in Chrome | 51 / 51 |
| Acceptance rehearsal | all steps passed (13 simulated messages) |

`functions/.env.local` had `SMS_MODE=test`; the automated runs switched
it to simulated temporarily and restored it unchanged afterwards.

Nothing deployed; TinyURL not called; no SMS sent.

### ANR company details applied (2026-12-09)

**Local settings (Settings → Company, local emulator only):** business
name "ANR Travels", phone "077 93 93 967 / 076 01 62 610", address "CITY
OF ERAVUR", footer blank, existing ANR logo kept. The same fields and
limits as the Settings screen were used (phone ≤ 40 characters; owner
recorded as the editor). A safety copy of all local data was exported
first to `..\anr_safety_exports\before-company-details-2026-12-09`.
Bookings (25), payments (13), refunds (4), history events (70), trips
(4) and text messages (27) were counted before and after: unchanged.

**Where the numbers appear**
- Every SMS (confirmation, payment, cancellation, refund) now ends with
  "Bookings: 077 93 93 967 / 076 01 62 610" and the thank-you line.
  Blank phone → the line is left out.
- Customer page, printed confirmation and payment receipts: "Bookings:
  077 93 93 967 / 076 01 62 610" on its own line under the name, address
  on the next line. Each number is kept whole; on a narrow screen the
  line can break only between the two numbers. Staff app confirmation
  (screen, print, PDF): the same line (was "Tel:").

**SMS length with the contact line (measured, TinyURL link, standard
text; 3 parts hold 459 characters):**

| Message | Characters | Parts |
|---|---|---|
| Confirmation | 379 | 3 |
| Payment, small cash payment | 451 | 3 |
| Payment, bank transfer | 460 | 4 |
| Payment, 4 seats / Rs. 16,000 | 466 | 4 |
| Cancellation | 382 | 3 |
| Refund | 346 | 3 (was 2) |

With the full local link (testing only) payments are 4 parts. Payment
messages sit right at the 3/4-part boundary; shortening the two dividing
lines would bring them back to 3 parts if ANR wants (not changed).

**Restart command corrected:** the emulators use `.\emulator-backup`
(there is no `emulator-data` folder) — docs/TESTING.md §2.

| Suite | Result |
|---|---|
| Lint, Flutter analyze | clean |
| Unit tests | 91 / 91 |
| Emulator handler + rules tests | 160 / 160 |
| Flutter tests | 70 / 70 |
| HTTP with real sign-in tokens | 7 / 7 |
| Real app in Chrome (types both numbers in Settings) | 51 / 51 |
| Acceptance rehearsal (ANR details and logo) | all steps passed |

SMS simulated throughout; TinyURL not called; nothing deployed.

### Priority: real SMS → TinyURL → receipt on staging (prepared 2026-12-09)

ANR made the end-to-end test on a real phone the priority (before
Android, desktop or more visual work). **Prepared locally; nothing is
deployed, no project created, no billing enabled, no SMS sent.**

**Code changes (reviewed by tests)**
- Staging is allowed only in the ONE project named by
  `STAGING_PROJECT_ID` (with `APP_ENV=staging`, deployed, not an
  emulator). Never the production project `anrbus-bd70a`, never a
  `demo-*` project. Production and `SMS_MODE=production` stay refused.
- All callables, the SMS worker and the customer page use that rule;
  the simulated inbox and the search backfill stay local-only.
- New owner action in test mode: **"Don't send…"** leaves a held test
  message unsent (no credit), so the booking's held confirmation does not
  block its payment SMS when only one message is allowed.
- Staff app: `--dart-define=APP_ENV=staging` uses only the staging
  project's settings (`lib/firebase_options_staging.dart`, empty until
  the project exists; the build refuses to start rather than fall back
  to production) and shows "STAGING test". Bookings, payments, refunds
  and opening trips work in local and staging builds only.
- Scripts: `scripts/staging-copy-secrets.ps1` (copies the 4 secrets from
  `functions\.secret.local` to Secret Manager through standard input,
  values never shown); `functions/scripts/staging_seed.cjs` (fresh
  staging records: company details + logo, test bus, route, trip draft).
- Runbook with the exact steps and the controlled test:
  docs/STAGING_RUNBOOK.md.

**Estimate for the planned test SMS** (1 seat Rs. 1,000, cash payment
Rs. 500, TinyURL link): about 445 characters, 3 SMS parts. Actual
Notify.lk result and credits will be recorded separately after the test.

| Suite | Result |
|---|---|
| Lint, Flutter analyze | clean |
| Unit tests (incl. staging rule) | 92 / 92 |
| Emulator tests (incl. decline + one approved payment SMS, staging-only sending) | 162 / 162 |
| Flutter tests | 70 / 70 |
| HTTP with real sign-in tokens | 7 / 7 |
| Real app in Chrome | 51 / 51 |
| Staging web build compiles (refuses to start without staging settings) | yes |

### Proposal demonstration: branded UI, Android build, real-SMS mode (2026-12-09)

ANR's order: **proposal demonstration → scope approval → staging → launch.**
Staging is paused (project `anr-travels-staging` exists on the free Spark
plan unless the Blaze upgrade was completed; only an empty database with
rules and indexes is deployed, so nothing billable runs). Guide:
docs/PROPOSAL_DEMO.md.

**Demo dataset.** `scripts/demo-build.ps1` builds `demo-data` on isolated
emulator ports (two sample coaches, 14 trips over 7 days, 5 sample
bookings, ANR details and logo); one demo password typed hidden, never in
a tracked file. `scripts/demo-start.ps1` runs it (saves to
`demo-session`); `emulator-backup` is never used. A first attempt
exported the WORKING emulators by mistake (`--export-on-exit` found their
hub): that copy was deleted, nothing was written to the working data, and
the builder now exports from its own hub only.

**Branded staff interface** (one theme for phone and desktop): navy app
bar with the ANR logo, navy/blue/cyan accents, white cards, 48 dp touch
targets, sign-in with the logo; seat map with a legend and three states
shown by colour + icon + text (available seat icon, selected cyan with a
tick, booked grey with a lock) and screen-reader labels
("Seat 03, available"). Trips list: upcoming first, soonest at the top.
Booking, payment, refund, permission and audit logic unchanged.

**Android** (debug demo APK, "ANR Travels", logo icon), checked on an
Android 17 / API 37 emulator (the newest image installed; Android 16 =
API 36 not yet checked — needs the owner's phone or a 1.5 GB image).
Real problems found and fixed:
- App stuck on the splash screen: the google-services Gradle plugin
  auto-created a Firebase app for the PRODUCTION project before Dart ran
  ("duplicate-app"). Plugin removed; settings come from Dart.
- Every server call failed ("Please set a valid API key"): the native SDK
  rejects the web-style placeholder; Android gets format-valid fakes for
  the local demo project only.
- FlutterFire rewrote 127.0.0.1 to 10.0.2.2 (emulator-only; breaks USB
  phones and pointed the app at the working emulators): rewrite off;
  `adb reverse` serves emulator and USB phone alike.
- Last buttons sat under the gesture/navigation bar (edge-to-edge): all
  content now stays above it; status-bar icons light over dark bars.
- Receipt/customer-page buttons did nothing outside a web browser: open
  in the phone's browser (url_launcher). Local HTTP allowed in
  debug/profile builds only, to this computer's addresses only.

`e2e/android_check.mjs` (run by `scripts/android-check.ps1`, fresh demo
data each time) — 17 / 17 on the emulator: sign-in, keyboard open while
typing, trips, seat selection (saved seats match taps), booking, booking
details, part payment, payment SMS, **receipt opens in the phone's
browser with "Your payment" Rs. 1,000.00**, back to the app, system Back
navigation, confirmation **print dialog** and **share sheet** (PDF),
720×1280 small screen. Screenshots: e2e/screenshots/android/.

**Real SMS for the presentation.** Notify.lk account checked read-only
(no SMS): active, balance **7** (unit not given by the API; check the
dashboard). The demo's two real messages estimate **3 SMS parts each**
(confirmation 327 characters, payment about 400; no link, since a local
link cannot open on a phone): 6 of 7 if charged per part. Presentation
mode `demo-start.ps1 -Sms real`: test mode, approved number only, limit
2, owner approval per message showing the exact text and estimate.
Rehearsals stay simulated. **The current Notify.lk API key appears in
chat history and is still active: regenerate it before presenting.**
Actual credits used will be recorded after the presentation.

**SMS → TinyURL → receipt** still needs the online staging backend (the
page behind a TinyURL must be public and read the online booking);
minimum setup and costs: docs/PROPOSAL_DEMO.md §5. Nothing deployed,
billing not enabled, TinyURL not called, no SMS sent.

| Suite (2026-12-09, final code) | Result |
|---|---|
| Lint, Flutter analyze | clean |
| Flutter tests | 70 / 70 |
| Unit tests | 92 / 92 |
| Emulator handler + rules tests | 162 / 162 |
| HTTP with real sign-in tokens | 7 / 7 |
| Real app in Chrome (branded UI) | 51 / 51 |
| Demo presentation rehearsal, Chrome (`e2e/demo_rehearsal.mjs`) | 13 / 13 |
| Android emulator, API 37 (`scripts/android-check.ps1`) | 17 / 17 |
| Android 16 (API 36) device | not yet tested |
| Real SMS during the demo | not sent yet (owner approves each) |

### Real SMS without a link; staging resumed for the TinyURL receipt (2026-12-09)

- **Real SMS sent (local demo, owner-approved):** one booking
  confirmation reached the owner's phone. It had **no link** (correct:
  a local address cannot open on a phone). **Notify.lk balance 7 → 4:**
  the app estimated 3 SMS parts, and Notify.lk charged **1 credit per
  part**; the balance is in SMS credits. ANR: not complete without the
  TinyURL → receipt; no further real sends until the public link works.
- **New: "Prepare receipt link (no SMS)…"** (owner, test mode,
  `prepareTestLink`): makes the private receipt link and the REAL
  TinyURL for a waiting message without sending it, shows the exact
  outgoing text and its true SMS-part count; the send later reuses that
  same TinyURL (no second one); "Don't send…" withdraws it. The approval
  dialog now shows the exact outgoing text with the real short link.
  Emulator tests 163 / 163 (new: prepared link made once, phone digits
  required, focus on this payment's receipt, send reuses it, refused for
  coworkers, simulated mode, local addresses and when TinyURL is off).
- **Staging status (checked):** project, database (us-central1), rules,
  indexes and web app exist; `.env.anr-travels-staging` ready (test mode,
  limit 1, `https://anr-travels-staging.web.app/t`, TinyURL on); staging
  web build compiles. **Blaze is NOT active:** a billing account ("My
  Billing Account") is linked but it is **closed**, so billing is
  disabled. **Authentication is not set up** (Email/Password off). No
  secrets, functions or website deployed.

### Physical phone, shared data, staff design, passenger gender (2026-12-09)

Staging, Blaze billing and the public TinyURL receipt are **on hold**
until the owner has discussed the proposal with ANR's owner (Firebase
kept; no Supabase). Nothing deployed, no billing, no TinyURL call, no
real SMS; all checks used isolated demo data and simulated SMS.

- **Owner's phone tested:** OnePlus 13s (CPH2723), **Android 16 / API
  36**, 1080×2344, large display size, Chrome default. Demo APK now a
  profile build (`build\app\outputs\flutter-apk\app-profile.apk`);
  `demo-android.ps1` checks the device and has `-Reconnect`.
- **Found on the phone and fixed:**
  - App: seat map stale on a second device → reloads on any booking
    change (new booking, cancellation, payment) without Refresh; a seat
    being selected that is booked elsewhere is removed with a message;
    "Booking deta…" titles cut off → shrink to fit; keyboard "next"
    from passenger name to phone number; "Create trip draft" button
    covered a trip card → moved to the page title; booking messages were
    merged into one long screen-reader label → kept separate (announced).
  - Checks: OnePlus refuses `pm clear` over USB (app data cleared via
    `run-as`); taps/swipes sized from the screen; fling-free swipes; the
    trip is chosen by its card (list order changes with the time of day).
- **Staff design:** navy header and navigation, cyan primary actions
  (navy text for contrast), rounded cards; trip cards (route, departure →
  arrival, AC/non-AC, fare, free seats, **Book seats**); seat map with
  driver/front marker, aisle lanes, large seats and legend; desktop seat
  map and passenger panel side by side; booking details summary card.
  Bus layouts and seat numbers unchanged.
- **Per-seat passenger gender** (information only; Male / Female / Not
  specified, default Not specified): server-validated, stored on the
  booking and seat lock, M/F markers for staff, Not specified for older
  bookings, removed on cancellation; never in SMS, customer page,
  receipts, activity history or logs; no restrictions or price changes.

Verification (2026-12-09, final build):

| Check | Result |
|---|---|
| `flutter analyze` | No issues |
| Flutter tests | 77 / 77 (7 new: per-seat gender, old bookings) |
| Functions unit tests | 95 / 95 (3 new: gender validation, customer page) |
| Functions emulator tests | 168 / 168 (5 new: mixed genders, invalid values, retry fingerprint, cancel/rebook, two staff same seat) |
| Android checks on the owner's OnePlus 13s (Android 16) | 19 / 19 |
| Phone + laptop (Chrome) together | 9 / 9 (live updates both ways, markers, same-moment race booked once, cancel/rebook clears marker) |
| Demo rehearsal (Chrome) | 13 / 13 |
| Chrome UI flow (51) and HTTP (7) | **Not re-run**: they refuse to start while `functions\.env.local` sets `CUSTOMER_LINK_BASE_URL` (the running demo needs it) |

Before/after screenshots: `e2e\screenshots\before\` and
`e2e\screenshots\after\` (phone and desktop).

### Staff homepage (2026-12-09)

Stage 1 (prototype, isolated preview with sample data:
`lib/preview/home_preview.dart`) approved by the owner; Stage 2 replaced
the working homepage (`lib/home/home_screen.dart` +
`lib/home/home_dashboard.dart`). No server code, index, rule or
deployment change; existing reads only:

- **Bookings desk:** next departure with free seats; **Book seats** →
  Trips, **Find booking** → Bookings (each only for staff allowed to).
- **Today** (Sri Lankan date): active bookings and seats on today's
  departures (Bookings-tab day query); received / returned / net from the
  existing `cashReport` (report viewers only).
- **Next departures:** the next 4 open trips (route, bus, AC, fare, free
  seats; maintenance holds show "Bookings paused"); **Book** opens the
  seat map.
- **Needs attention**, only for those who can act: balances still owed on
  today's departures (payments), refunds to return (refunds), text
  messages with an unknown outcome (owner), maintenance holds and trip
  drafts waiting (fleet managers).
- Reloads when Home is opened, after returning from a screen opened from
  it, and on Refresh; a part that cannot load is named, the rest shows.

Verification: `flutter analyze` clean; Flutter tests 81/81 (4 new:
permission filtering, unavailable parts); homepage check on the owner's
OnePlus 13s + Chrome 8/8 (`android-check.ps1 -Check home`: figures match
the database, Book/Find/attention navigation, Home updates after a
booking, clerk sees no money, desktop same figures); Android checks 19/19;
demo rehearsal 13/13 (one earlier run failed at sign-in with a blank page
that did not repeat). Screenshots: `e2e\screenshots\home\`.

### Partial seat cancellation, "Full balance" shortcut, named demo APK (2026-12-09)

- **Cancel some seats** (permission: cancel bookings): "Cancel seats…" on a
  booking with 2+ seats → choose seats + reason → review summary (seats
  released/kept, total at the booking's own fare, received, balance or
  refund after) → confirm. New server action `cancelSeats`: one
  transaction; releases only those seats; keeps the reference, the other
  seats and their passenger details, `originalSeats`/`originalTotalMinor`,
  `cancelledSeats`; records who/when/why (`seats_cancelled` event, policy
  name); one "Seats cancelled" SMS (simulated in development); idempotent
  per request (a retry after a lost response changes nothing) and refused
  if seats or payments changed meanwhile. Choosing every remaining seat
  uses the existing full cancellation, which now keeps refunds already
  returned. Receipts are never changed or deleted.
- **Money policy: CONFIRMED by the owner (2026-12-09)**
  (`SEAT_CANCELLATION_POLICY` = `retain-against-remaining-v1` in
  functions/src/cancellation_validation.ts, one function): money received
  stays against the remaining seats; only the excess is refundable, less
  refunds already returned; what is due never goes down. Cancelling the
  whole booking refunds all money received, less refunds already
  returned. Original payment/refund receipts and history are never
  changed (records made before confirmation keep the name
  `proposed-retain-against-remaining-v1`; same rule). Refunds can be
  recorded on a confirmed booking for that excess.
- Customer page, booking confirmation, Bookings tab, booking details,
  activity history, trip reports (outstanding, refund liability) and the
  Home "refunds to return" item all distinguish cancelled seats from a
  cancelled booking. Fares come from the booking, not today's trip fare.
- **"Full balance — Rs. …"** beside Amount received: fills the exact
  balance only; staff still choose the method and confirm. The server
  rechecks it (`fullBalance`); if another payment or a seat cancellation
  changed the balance, nothing is recorded and the app shows the new
  balance for review. Duplicate-payment protection unchanged.
- **APK:** `dist\ANR-Travels-LOCAL-DEMO-needs-laptop.apk` (profile build;
  local demo only, needs this laptop's demo and the USB cable).

Verification: functions unit 104/104, emulator 179/179 (11 new: 5→cancel
2→3 kept, only cancelled seats rebookable, unpaid/partly/fully paid,
repeated cancellations with refunds returned then full cancellation,
payment vs cancellation at once, cancellation vs rebooking at once, retry
after a lost response, every-seat refusal, permission, full balance with a
changed balance, trip report); Flutter 81→85/85; phone check on the
OnePlus 13s and the API 37 emulator 9/9 each
(`android-check.ps1 -Check partial`). The standard 19 phone checks and
the Chrome rehearsal were not re-run at first: they rely on the first
sample trip, which had departed (see below).

### Policy confirmed; demo data rebuilt; checks re-run (2026-12-09)

- The owner **confirmed the refund policy** (see above): server constant
  `retain-against-remaining-v1`, the review dialog says "Refund rule
  (confirmed by ANR)", docs updated. Calculation unchanged.
- `demo-data` rebuilt with trips from 10/12 for 7 days:
  `demo-build.ps1 -KeepLogins` (new switch: same two demo logins and
  password, saved login file put back unchanged; nothing to type).
  `emulator-backup` checked unchanged (file hashes before/after).
- Fixed: the "Amount received" field's accessibility node also covered the
  "Full balance" button below it (a tap on its centre missed the field;
  screen readers saw one element). The field now has its own node.
- `partial_check.mjs` picks seven free seats in a row (after a late
  rebuild, tomorrow's trip holds the sample bookings).
- Results: Chrome rehearsal 13/13; standard phone checks 19/19 and
  cancel-seats check 9/9 on the OnePlus 13s (new APK installed 21:20);
  functions unit 104/104, emulator 179/179; Flutter 85/85, analyze clean.

### Production trial: Phase 1 prepared on the laptop (2026-12-10)

ANR's owner accepted the demo and asked for a production trial: iPhone
web app for the owner, Android APK for staff, at most 10 Notify.lk
messages a day, no link in messages, trial on `anrbus-bd70a`, app ID
`lk.anrtravels.staff` (docs/PRODUCTION_PLAN.md). Nothing deployed.

- Server: production enabled ONLY in `anrbus-bd70a`, deployed, with
  `APP_ENV=production` (`productionAllowed`); `SMS_MODE=production` sends
  there only, without per-message approval, with a hard daily limit
  (`SMS_DAILY_LIMIT`, default 10, max 200; all staff; counted when
  claimed, also SMS parts) → "daily_limit_reached". Test mode may also run
  in the real project (for the one-message check). `smsSettingsStatus`
  adds today's and this month's use; `checkSmsAccount` works in production.
- App: production only with `APP_ENV=production`
  (lib/firebase_options_production.dart); a build without an environment
  refuses to start (it used to fall back to the real project);
  `lib/firebase_options.dart` removed. Owner's Home: "Text messages 3 of
  10" tile. Message screen: live usage, Notify.lk balance check.
- `.firebaserc` has no default project; `firebase.json` FlutterFire block
  removed. Android: `lk.anrtravels.staff` + ANR key for production builds
  only. `scripts/android-keystore.ps1`, `scripts/build-production.ps1`
  (`build\web_production` + `firebase.production.json`, signed
  `dist\ANR-Travels-Staff.apk`). `functions/.env.anrbus-bd70a` (not in
  Git). Go-live steps: docs/PRODUCTION_RUNBOOK.md.
- Results: functions unit 106/106, emulator 180/180 (new: production only
  in the real project; daily limit holds with simultaneous sends); Flutter
  86/86, analyze clean; Chrome rehearsal 13/13; WebKit (Safari engine)
  rehearsal 13/13; production web build compiles and uses only the real
  project; demo APK still `com.example.anr_travels`; a production APK
  built with a throwaway key was `lk.anrtravels.staff` (then deleted).
- Not yet: phone checks after these changes (phone in use); real iPhone
  check; everything in the runbook (needs the owner's go per step).
