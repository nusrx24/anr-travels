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

## Phase A — finish and verify the existing booking flow (DONE 2026-12-07)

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

## Phase C — refund instalments, coworkers and permissions (DONE 2026-12-07; see PROJECT_STATUS.md)

### C1. Refund instalments ("Return part" / "Return full balance")

Business rule (unchanged): a cancellation creates a refund entitlement equal
to the full amount actually received (`refundDueMinor = paidMinor`), no fee.
New: staff may return that money in several instalments.

Data (no migration needed; existing documents stay valid):

| Field / document | Before | After |
|---|---|---|
| `refunds/{id}` | one fixed `full_refund` document | one **immutable entry per instalment**, ID = client request ID (idempotency key). Legacy `full_refund` documents stay and are shown as an instalment |
| `refundedMinor` | 0 or the full amount | cumulative total returned |
| `refundStatus` | `pending` / `refunded` / `not_required` | adds `partially_refunded` (0 < returned < entitlement) |
| `refundDueMinor` | entitlement | unchanged, never modified |
| `paidMinor`, `payments/*` | money received | never modified by refunds |

`recordRefund` (rewritten, same name):
- Input: `requestId`, `amountMinor`, `expectedRefundedMinor` (the total
  returned that staff reviewed), `kind` (`part` / `full_balance`), method,
  reference (required for bank), `confirmedReturned: true`.
- One transaction: re-check permission, return the existing entry if the
  request ID was already recorded (same details) or reject it (different
  details); reject if the returned total changed since review (stale
  screen, including a stale "full balance"); reject amounts ≤ 0, above the
  remaining balance, or not whole minor units; create the entry; update
  cumulative totals and status; write a booking event. Never reads or
  writes seat reservations.
- Legacy payload (old app, no `requestId`) is still accepted and maps to the
  old `full_refund` entry with the old fingerprint, so an unconfirmed old
  request can still be retried safely.

App: cancelled-booking details get **Return part** and **Return full
balance** buttons. Both open one dialog: the amount (prefilled for full
balance), Cash/Bank, a reference (bank), a "money already returned" tick
box and a summary before **Record**. The exact request is saved in browser
storage before sending; while unresolved, new refund actions are disabled
and "Retry same refund record" is shown. Refund history lists every
instalment with amount, method, reference, Sri Lankan time and who recorded
it. The Bookings tab "Refund pending" filter covers `pending` and
`partially_refunded` (`refundStatus in [...]`, same indexes).

### C2. Permissions

Roles: `owner` (everything, including staff management) and `coworker`
(only the permissions assigned). A new coworker has **no** permissions.

| Permission | Allows | Requires |
|---|---|---|
| `viewBookings` | Read trips, seat maps, bookings, booking search, payment and refund history; read buses/routes/trip drafts (to show trip details) | — |
| `createBookings` | `bookSeats` | `viewBookings` |
| `cancelBookings` | `cancelBooking` (creates refund liability; does NOT allow recording refunds) | `viewBookings` |
| `recordPayments` | `recordPayment` | `viewBookings` |
| `recordRefunds` | `recordRefund` (both shortcuts) | `viewBookings` |
| `manageFleet` | Create buses, layouts, routes, trip drafts; `openTrip`; read trips | — |
| `viewReports` | Reports (Phase E) | `viewBookings` |
| Staff management, "Update search" | Owner only | — |

Enforcement:
- Server: `requireCapability(tx, db, uid, cap)` re-reads `staff/{uid}` inside
  every transaction (so retries and already-open screens are re-checked),
  requires `active == true`, and checks the permission **and** its
  dependencies. Each callable names its own permission; there is no generic
  "is staff" check.
- Rules: `can(p)` (active owner, or active coworker with `permissions[p]`)
  on every read, including the collection-group booking search and the
  payment/refund history. All writes to bookings, money and staff stay
  denied. Client-created buses/routes/drafts need `manageFleet`.
- App: the live staff-profile listener provides permissions to every screen;
  missing permissions hide navigation or disable actions with the reason.

Owner callables:
- `createStaffAccount(requestId, name, email)`: the Auth user gets a
  deterministic UID derived from the request ID (so a retry cannot create a
  second account) and no password; the staff profile is a coworker with no
  permissions; returns a one-time password-setup link that the owner gives
  to the coworker. No email is sent. Reusing a request ID with different
  details, or an email that already has a login, is rejected.
- `updateStaffAccess(uid, role, active, permissions, expectedRevision)`:
  validates permission names and dependencies; an owner cannot change their
  own role or access; at least one active owner must remain; concurrent
  edits are rejected by revision. Disabling also disables the Auth login and
  revokes sessions; the staff profile check blocks protected actions
  immediately, even if that step fails.
- Audit: `activity_logs` entries (category `staff`) for account creation
  and every access change (before/after, actor, server time). Bookings keep
  their `events` history for creation, cancellation, payments and each
  refund instalment (actor UID + server time).

Tests: refund instalments (partial+partial, partial+rest, full, advance,
bad amounts, concurrency, retries, same ID different details, stale full
balance, legacy records, search filter, rebooking); per-permission allow and
deny for every callable and rule; cancel-without-refund; revoked and
disabled users retrying; last-owner protection; duplicate provisioning;
HTTP and browser flows (owner creates coworker, coworker signs in with
limited actions, partial refunds in the UI).

Order of commits: (1) refund backend + tests, (2) refund UI + search
filter, (3) provisioning + server/rules permissions + tests, (4) coworker UI +
end-to-end checks.

## Before Phase D — activity history and easy password setup (DONE 2026-12-07)

### Booking activity history
- Source of truth stays `trips/{t}/bookings/{b}/events/{id}` (already written
  in the same transaction as each change, with deterministic IDs so retries
  never duplicate). No second history collection.
- New events also store, resolved on the server: `actorName` (name at the
  time) with the stable `actorUid`, booking context (`tripId`, `bookingId`,
  `shortRef`, `passengerName`) and the relevant amounts, seats, reason,
  reference and before/after values. Nothing comes from the client.
- Old events (actor UID + time only) and receipts without events are shown
  as recorded; missing names/times read "Not recorded". No migration.
- Booking details → **Activity history** (anyone with `viewBookings`):
  events merged with payment/refund receipts, newest first.
- More → **Activity history** (owners only): collection-group query on
  `events`, newest first, 25 per page; filters: Sri Lankan date range,
  staff member, action; a booking reference shows that booking's full
  history. Indexes: `events.at` collection-group override + 3 composites.
- Rules: per-booking events readable with `viewBookings`; company-wide
  (collection-group) reads owner-only; no client writes.

### Easy coworker password setup
- `createStaffAccount` and a new owner-only `issueStaffSetupLink` return a
  one-time setup code (from Firebase's password-reset action code). The
  owner's app turns it into a link to this app:
  `<app>/?mode=resetPassword&oobCode=…`.
- The app opens an ANR **Set your password** page (Firebase's supported
  custom action handler: `verifyPasswordResetCode` + `confirmPasswordReset`),
  clears the code from the address bar, never stores it, handles invalid /
  expired / used links, and offers **Go to sign in**.
- Setting a password never changes permissions or re-enables staff; links
  are only issued for active staff. Audit records who issued a link, never
  the link itself.

## Phase D — booking confirmation / ticket (DONE 2026-12-07, public link deferred)

- **Company details** (`settings/company`): business name, phone, address
  and footer text, edited by the owner (More → Settings), validated by
  rules (owner writes only; readable with `viewBookings` to print tickets).
  Nothing is invented: until ANR provides them, missing details are left
  off the ticket and staff see a reminder. **Needs from ANR:** phone,
  address, logo file, any required wording.
- **Booking confirmation** (booking details → "Booking confirmation"):
  ANR name, booking reference, passenger name and partly hidden phone,
  route, Sri Lankan departure time, bus registration, seats, fare, total,
  received, balance, and status. Cancelled bookings show CANCELLED (no
  longer valid for travel) and the refund state. Internal notes,
  cancellation reasons, staff names and payment references are not shown.
- **Not proof of payment** unless fully paid: the ticket always says
  "Booking confirmation"; a "FULLY PAID" mark appears only when the balance
  is zero, otherwise it states "This is not a payment receipt".
- **Print / PDF**: the ticket is drawn by Flutter (correct Tamil/Sinhala
  text shaping, which the PDF library cannot do), captured as a
  high-resolution image and placed in an A5 PDF (`pdf` 3.13.1 +
  `printing` 5.15.1) for **Print** and **Download PDF** (web) / share
  (Android).
- Public ticket link: **deferred** (needs hosting decision). If added:
  random token document in a separate `public_tickets` collection with only
  ticket fields; staff collections stay private.

## Phase E — reports and bus maintenance (DONE 2026-12-08)

### Reports (permission `viewReports`; computed by Cloud Functions)
- No new money ledger: figures come from the existing payment and refund
  receipts and booking totals, read by the server with Admin SDK
  aggregation queries (exact `sum`/`count`, integer minor units). Clients
  cannot query receipts across bookings directly.
- **Cash movement — by payment/refund date** (`cashReport`): per Sri
  Lankan day and for the period: received (cash / bank), returned (cash /
  bank), **net collected** = received − returned (never called profit).
  Uses receipt `recordedAt`, not booking dates. A cancellation counts as
  returned money only once a refund is recorded. Optional trip filter.
  Range ≤ 62 days.
- **Trips — by departure date** (`tripReport`): for every trip departing
  in the range (≤ 400 trips, otherwise "choose a shorter range"):
  confirmed bookings, occupied seats, cancelled bookings, active booking
  value, outstanding customer balances (confirmed only), money received,
  refunds returned, remaining refund liability. Totals cover all trips;
  the screen pages rows 25 at a time. Optional trip filter.
- The screen always states which basis is shown.

### Bus maintenance / availability (permission `manageFleet`)
- `bus_maintenance/{blockId}`: bus, start, end (or "until returned to
  service"), reason, status `active` → `resolved`, who/when (server).
  Never deleted; changes and resolution are logged in `activity_logs`
  (category `maintenance`) with actor name/UID and server time.
- Callables `setBusMaintenance`, `changeBusMaintenanceEnd`,
  `resolveBusMaintenance` and `openTrip` all read and write the bus's
  `bus_assignment_locks/{busId}` document, so they serialise.
- `openTrip` refuses a trip overlapping an active block (existing overlap
  and 30-minute turnaround checks unchanged).
- A block overlapping open trips needs explicit acknowledgement of exactly
  those trips (shown with confirmed-booking counts). Affected trips get
  `maintenanceBlockIds` (needs attention); `bookSeats` refuses new
  bookings while an active block overlaps the trip. Nothing is cancelled,
  refunded, moved or released; cancellations and refunds keep working.
  Resolving removes the hold but never reopens cancelled trips.
- Maintenance availability ≠ scheduling availability; physical location
  and repositioning stay manual checks.

### Phase D follow-up
- "Fully paid" confirmations still say they are not payment receipts.
- PDFs rendered and inspected visually (Tamil/Sinhala, long names, many
  seats, cancelled/refund); image-based PDF accessibility limitation
  documented; PDF errors show a short, non-sensitive diagnostic.

## Phase F — SMS (DONE 2026-12-08 for the local emulator, simulated provider)

Provider chosen by ANR: **Notify.lk** (simulated sending for automated
tests; free credits for a controlled manual test; paid account and an
approved ANR sender ID before real customers).

What Notify.lk's official API documents (developer.notify.lk, checked
2026-12-08): `send` (`user_id`, `api_key`, `sender_id`, `to` as
`9471XXXXXXX`, `message`, optional `type=unicode`; GET or POST) answering
`{"status":"success","data":"Sent"}`, and `status` (account active flag
and balance; GET). **Not documented:** message IDs, delivery reports or
callbacks (so nothing to authenticate), idempotency keys, the error format,
rate limits. FAQ: 160 characters per SMS (70 Unicode), up to 621 (268
Unicode); "NotifyDEMO" is the test sender and must not be used for
production messages.

Design (functions/src/sms_*.ts):
- One message per business event, written to
  `message_outbox/{tripId}~{bookingId}~{event}` **in the same transaction**
  (booking → `confirmed`, payment → `payment_{paymentId}`, cancellation →
  `cancelled`, refund → `refund_{requestId}`). Retries add none; failed
  operations add none; an existing message never blocks the business
  change. No messages for existing bookings.
- Templates render at queue time (amounts as at that event; later changes
  never rewrite them): Sri Lankan dates and times, `Rs. 3,200.00`.
  Confirmation ≠ payment; refund owed ≠ refund returned. Unicode
  detected; SMS-part estimate stored and shown. Layout agreed with ANR
  2026-12-08 — see "SMS layout" below.

### SMS layout (agreed with ANR 2026-12-08)

Each message: a title, a ruled block of facts, the link on its own line
under a label, then a closing line. Examples (link shortened):

```
Thank you for your payment!
------------------------------
ANR Travels
Booking: ABC123
Route: Eravur to Colombo
Departure: 10 Dec 2026, 7:30 PM
Seats: 50, 51
Amount Received: Rs. 500.00
Date: 8 Dec 2026
Method: CASH
Booking Total: Rs. 2,000.00
Total Received: Rs. 1,500.00
Balance Due: Rs. 500.00
------------------------------
View your receipt:
https://tinyurl.com/…

Thank you for travelling with ANR!
```

- Every message ends with "Bookings: <company phone>" (from Settings →
  Company; left out when blank, never invented), then "Thank you for
  travelling with ANR!". ANR's numbers: 077 93 93 967 / 076 01 62 610.
- **Booking confirmed!** — Booking Total, Amount Paid, Balance Due; "View
  your booking:". Never called a receipt.
- **Thank you for your payment!** (new, one per payment, key = the
  immutable payment ID `received_<paid before>`) — Amount Received (this
  payment only), Date, Method, Booking Total, Total Received (including
  this one), Balance Due. Its link opens the customer page with THIS
  payment's receipt first ("Your payment", print button) above the full
  booking and every earlier receipt.
- **Booking cancelled** — "Seats released", Amount Paid, "Refund Owed:
  Rs. X (not yet returned)" or "Refund: none due (nothing was paid)".
- **Refund recorded** — Refund Returned (this time), Date, Method, Total
  Returned, "Refund Still Owed" or "Refund complete: nothing more owed".
- Optional "Earlier payments:" block in the payment SMS (latest 3 earlier
  payments, not the current one): server setting
  `SMS_SHOW_EARLIER_PAYMENTS=true`, **off by default**. The full history
  is always on the customer page.
- Length (with a TinyURL link and the "Bookings:" line, standard text):
  confirmation 379 characters, cancellation 382, refund 346 — 3 parts
  each. Payment 451 for a small cash payment (3 parts), but 460+ (4
  parts) for a bank transfer, more seats or larger amounts; 4+ with the
  earlier-payments block. 3 parts hold up to 459 characters. If a message would exceed the provider limit
  (621 standard / 268 Unicode characters), the optional block goes first,
  then the rules and closing line, then the route is shortened and finally
  left out. Amounts, references and the link are never cut. A Tamil or
  Sinhala route name makes the whole message Unicode, so it is left out of
  the SMS (it is on the customer page).
- Not yet verified: how Notify.lk handles line breaks (checked in the
  controlled test, docs/TESTING.md §12).
- Worker (Firestore trigger after commit, plus a 5-minute schedule and the
  owner's "Process due messages now"): claim with a 60 s lease in a
  transaction → provider call outside any transaction → result in another
  transaction. Per-booking order; a confirmation is skipped once the
  booking is cancelled or the trip departed; messages older than 6 hours
  are not sent automatically.
- Statuses: queued, processing, accepted (by provider), delivered (never
  set for Notify.lk), failed, unknown, skipped (not sent, with reason).
  Timeouts, lost answers, 5xx and interrupted attempts → **unknown**, never
  retried automatically; the owner checks the Notify.lk log and records
  the result. Retries (3 attempts in total) happen only when
  non-acceptance is established: the connection was never made, or HTTP
  429. 503 and every other 5xx, resets and unrecognised answers are
  unknown. An explicit refusal (status error/failed) is failed at once;
  its wording only picks the explanation.
- Modes (server env `SMS_MODE`): `simulated` (default; no network),
  `test` (Notify.lk; only numbers in the `SMS_TEST_RECIPIENTS` secret;
  `SMS_TEST_DAILY_LIMIT`, default 5, max 20), `production` (refused in this
  version). Credentials only in secrets (`NOTIFYLK_USER_ID`,
  `NOTIFYLK_API_KEY`); sent in the POST body, never in a URL; logs hold
  only message ID, outcome code and a masked detail.
- Each message records the mode it was created in and is sent only in
  that mode (switching modes never sends older messages). In test mode
  the owner must approve each message ("Send this test message…");
  allowlist and daily limit still apply. Automated end-to-end tests
  refuse to run unless the mode is simulated.
- Resend needs the new permission "Resend customer text messages" (off by
  default), creates a linked message plus a booking history event, and
  checks the booking as it is now (no confirmation after cancellation or
  departure; nothing older than the newest message about the booking).

Remaining (needs ANR / staging):
- Controlled Notify.lk test with free credits to an approved phone
  (docs/TESTING.md §12). It also checks the things the docs leave open:
  that the POST body is accepted, what the failure answers look like
  (balance, invalid number, unapproved sender), and how Unicode is charged.
- Paid account and an approved ANR sender ID before any customer message.
- Production sending stays refused in code; enabling it is a reviewed
  change (Phase G) with explicit authorization.
- Deploy the 3 new `message_outbox` indexes; the 5-minute schedule needs
  Cloud Scheduler (Blaze plan).

## Customer confirmation links (REQUIRED FOR LAUNCH; built locally 2026-12-08)

The booking SMS carries a short HTTPS link; the passenger opens it on a
phone without signing in and sees the booking and billing details.

- **Link:** `https://<domain>/t/#<token>` (domain NOT decided; set with
  `CUSTOMER_LINK_BASE_URL`, e.g. `https://<domain>/t`). The token is 128
  random bits (22 characters), never the booking reference. It sits after
  `#`, which browsers never send to servers, so it cannot appear in
  hosting/CDN/Cloud Run request logs or Referer headers; the page posts it
  once in a request body. No third-party shortener.
- **Storage:** only the SHA-256 hash, in `customer_links/{hash}` (rules:
  no client access). The token exists only in the SMS, or is shown once
  to the owner who creates a link to share by hand.
- **Expiry and revocation:** 30 days after the trip's arrival (at least 30
  days after creation). The owner can revoke every link of a booking; a
  link made for an SMS that was refused or will be retried is withdrawn.
- **Page** (`customerPage` function; Hosting routes `/t` and `/t/**` to
  it): reads the CURRENT booking with the Admin SDK and returns an
  allow-list only: company details, reference, route, bus, times, seats
  (shown as released when cancelled), fare, payments, balance, status,
  prominent CANCELLED, refunds returned and owed; printable confirmation
  ("not a payment receipt") and payment receipts only for recorded
  payments, each stamped with its generation time. View only: no payment,
  booking change, cancellation or refund actions. Never shown: full phone
  number, notes, cancellation reasons, staff identities, bank references,
  audit records, internal IDs.
- **Protection:** one self-contained page (no external files, no
  analytics), nonce CSP, `no-store`, `noindex`, `no-referrer`; uniform
  "not valid" answer; malformed tokens rejected without a database read;
  per-client request limit (best effort per instance, at most 2 instances).
  Like every callable, it is refused outside the local demo until Phase G.
- **SMS:** confirmation, payment, cancellation and refund messages carry
  the link on its own line ("View your booking:" / "View your receipt:")
  when a usable address is configured: HTTPS on a
  public host for real messages, a local address only for simulated ones.
  The token is created when the message is SENT (outside the business
  transaction, so a link problem can never undo a booking) and is never
  stored. SMS-part estimates include the full link (a confirmation with
  the full link is about 3 parts). No address configured → no link, never a
  placeholder. Queue, approval, retry and mode-separation safeguards are
  unchanged; old bookings are not messaged.

- **Staff workflow (confirmed 2026-12-08):** staff confirm the booking
  once; the backend queues the SMS, creates the link when sending and
  puts it in the message. No "Create a link", no copying, and no
  per-message approval in normal operation: approval exists ONLY in the
  controlled SMS test mode. The same link shows later payments and
  receipts after Refresh (payments never change or revoke links).
  "Create a link to share" stays an optional fallback.
- **Simulated inspection:** in simulated mode on the local demo only,
  `simulated_inbox/{messageId}` (server-only) keeps the text the phone
  would have received; the owner's "Open test customer page" opens that
  message's own link. Real sends are never kept.

- **Short links (TinyURL, approved by ANR 2026-12-08):** setting
  `SHORT_LINKS=tinyurl`; secret `TINYURL_API_TOKEN`. Only a public HTTPS
  customer link is shortened, at send time; failure sends the full link.
  Simulated text messages use a simulated shortener. TinyURL stores the
  full link, its code format is undocumented and free-plan links cannot
  be deleted, so a link sent SHORT also needs the last 4 digits of the
  booking's mobile number (5 wrong tries revoke it). Retries reuse the
  same link and short link (server-only `message_links`).

Remaining: hosting domain decision; enable and verify on staging with a
real phone before launch (docs/PHASE_G_CHECKLIST.md §14).

## Customer demonstration and scope approval (NEXT; before staging and launch)

Order agreed with ANR (2026-12-09): **proposal demonstration → ANR scope
approval → staging activation → pilot → launch.** Details, commands and
the presentation script: docs/PROPOSAL_DEMO.md.

Completed (local, 2026-12-09):
- Separate demo dataset (`demo-data`, built by `scripts/demo-build.ps1`
  on isolated ports; two demo logins, password typed hidden, never in a
  tracked file); sessions save to `demo-session`; `emulator-backup`
  untouched. "DEMONSTRATION" label on the app and the customer page.
- ANR-branded staff interface: shared navy/blue/cyan theme, logo in the
  header and on sign-in, 48 dp touch targets, seat states with colour +
  icon + text (legend; screen-reader labels "Seat 03, available").
- Trips list: upcoming trips first, soonest at the top.
- Android demo build (debug APK, `ANR Travels`, logo icon): fixed the
  Firebase "duplicate-app" start-up failure (google-services plugin
  removed; settings come from Dart), local-emulator HTTP allowed in
  debug/profile builds only, `adb reverse` for emulator and USB phone,
  predictive back enabled, content kept above the system navigation bar,
  light status-bar icons, receipts open in the phone's browser
  (url_launcher). Checked on an Android 17 (API 37) emulator.
- Real-SMS presentation mode (`demo-start.ps1 -Sms real`): Notify.lk test
  mode, approved number only, limit 2, owner approval per message with
  exact text and part estimate; rehearsals stay simulated.
- Automated click-through rehearsal of the presentation script
  (`e2e/demo_rehearsal.mjs`) and Android checks (`e2e/android_check.mjs`).

Pending:
- Owner: regenerate the Notify.lk API key (the current one appears in
  chat history) and confirm the balance unit; rehearse; present.
- ~~Exact Android 16 (API 36) check~~ Done 2026-12-09 on the owner's
  OnePlus 13s (Android 16); see the next section.
- After the presentation: ANR's scope decision (section 4 of
  docs/PROPOSAL_DEMO.md), then staging activation (below).

## Proposal demo: physical phone, shared data, staff design, passenger gender (2026-12-09)

Staging, billing and the public TinyURL receipt are ON HOLD until the
owner has discussed the proposal with ANR (code and staging preparation
kept). Firebase architecture unchanged; no Supabase.

Completed (local):
- Owner's phone (OnePlus 13s, Android 16 / API 36) runs the demo APK
  (now a profile build, `app-profile.apk`) over USB; `demo-android.ps1`
  checks the device, `-Reconnect` after re-plugging.
- Phone and laptop share the demo data; the seat map follows bookings,
  cancellations and payments made on another device without Refresh; a
  seat being selected that is taken elsewhere is removed with a message;
  the server still decides (one booking per seat).
- Staff design (inspired by the supplied reference, adapted for staff):
  navy header and navigation, cyan primary actions with navy text,
  rounded cards; trip cards (route, departure → arrival, AC/non-AC,
  fare, free seats) with **Book seats** straight to the seat map; seat
  map with driver/front marker, aisle lanes, large seats, legend; desktop
  seat map and passenger panel side by side; light tab titles instead of
  a second navy bar; "Create trip draft" no longer covers a trip card;
  titles shrink instead of being cut off.
- Per-seat passenger gender (Male / Female / Not specified, default Not
  specified; information only): chosen per selected seat, kept with that
  seat number when seats are added/removed; validated by the server
  (allowed values, seats in the booking; part of the retry fingerprint
  only when specified, so older saved requests still match); stored on
  the booking (`seatGenders`) and seat locks (`gender`); M/F markers on
  booked seats and the booking details for staff; older bookings show
  Not specified; cancelling removes the marker. Never in SMS, the
  customer page, receipts, activity history or logs. No warnings,
  restrictions, allocation or price changes.

- Staff homepage (2026-12-09): Bookings desk (Book seats / Find
  booking), today's summary, next departures and permission-appropriate
  attention items, from existing reads only (see PROJECT_STATUS.md).

Pending:
- Owner: rehearse with the checklist in docs/PROPOSAL_DEMO.md; regenerate
  the Notify.lk key before any real SMS.
- After the presentation: ANR's decision → staging activation (Phase G).

## Phase G — pilot preparation

- **Staging (PAUSED 2026-12-09 for the proposal demonstration; resumes
  after ANR's approval):** the real SMS → TinyURL → customer receipt flow
  on `anr-travels-staging` (`<id>.web.app`), with one owner-approved test
  SMS opened on the owner's phone over mobile data. Code and scripts
  prepared; project created (Spark plan, empty database, rules and
  indexes only); steps in docs/STAGING_RUNBOOK.md; minimum setup and
  costs in docs/PROPOSAL_DEMO.md §5. Complete only when the owner receives
  the SMS and its TinyURL opens the correct receipt.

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
- Prepared locally (2026-12-08): `APP_ENV` environment switch (staging
  and production still refused), owner bootstrap script, Hosting
  settings, log review; staging commands in docs/STAGING_RUNBOOK.md.
- Customer confirmation links (required for launch): decide the
  hosting domain, set CUSTOMER_LINK_BASE_URL, enable and verify the
  customer page on staging with a real phone (checklist §14).
- Full checklist: docs/PHASE_G_CHECKLIST.md (staging authentication,
  password setup, indexes, hosting, backups/restore, secrets,
  permissions, monitoring, customer acceptance).
- **Nothing is deployed without explicit owner approval.**

## Production blockers (must be resolved before real use)

1. Callables refuse to run outside the emulator (APP_ENV switch prepared;
   staging/production still refused until a reviewed change, Phase G).
2. (Resolved in Phase C: coworker permissions.)
3. Cloud Functions in production require the **Blaze (pay-as-you-go)** plan —
   owner decision and billing alert.
4. Functions region `us-central1` vs the production Firestore location — must
   be checked; a region near Sri Lanka (e.g. `asia-south1`) would be faster.
5. Real bus seat layouts and daily workflow must be verified with ANR staff.
6. Company branding/contact details for tickets (Phase D).
7. SMS (Notify.lk): controlled test done for one booking confirmation
   (received on the approved phone); paid
   account and approved ANR sender ID needed before customer messages;
   production sending is refused in code until authorised (Phase G).
8. Forged/expired sign-in tokens must be shown to be rejected on a staging
   project: the Functions emulator skips token signature checks. (HTTP
   transport with real emulator tokens is tested by `e2e/`.)
11. Deploy `firestore.indexes.json` and wait for the indexes to finish
    building before staff use the Bookings tab; then run "Update search"
    once if any bookings existed before search.
12. (Resolved 2026-12-08: ANR confirmed that authorised staff may record
    outstanding payments after departure, including after arrival, for
    confirmed bookings; cancelled bookings still reject payments.)
13. Coworker password-setup links: check on staging that the link opens
    Firebase's password page, how long it stays valid, and that a
    disabled coworker cannot sign in. Consider a custom domain/action URL.
14. Decide who the first production owner is and create that account with
    a one-time bootstrap script (no password in source); all other staff
    are then added in the app.
9. No backup/restore procedure for production data yet.
15. Customer confirmation links: hosting domain not decided; the customer
    page must be enabled and verified on staging with a real phone
    before launch.
10. Browser tests cover desktop and phone-sized Chrome; Android devices
    and real printers still need manual checks.

## Dependencies between phases

A → B (shared model/formatters, search fields) → C (permission helper reused
by every callable and rule) → D/E (read permissions) → F → G.
Phase C's rules change touches every read rule, so it lands before reports
expose more data.

## Owner's changes (2026-12-09): partial seat cancellation, full balance, APK

Done (local demo): cancel some seats of a booking; "Full balance" payment
shortcut; named local-demo APK. Details and results: PROJECT_STATUS.md.

Refund policy **confirmed by the owner (2026-12-09)**: received money
stays against the seats kept; only the excess is refundable, less refunds
already returned; a full cancellation refunds all money received, less
refunds already returned; receipts and history are never changed. It is
one function (`seatCancellationMoney`) plus its app mirror
(`lib/common/seat_cancellation.dart`); records carry the policy name
(`retain-against-remaining-v1`).

Blockers for an independent online APK (holds stay until approved):
1. Billing: `anr-travels-staging` has no active Blaze plan (the linked
   billing account is closed). Owner: reopen/create billing, USD 5 alert.
2. Deploy approval: Cloud Functions (incl. `cancelSeats`), customer page
   hosting and secrets (Notify.lk key regenerated first; TinyURL token).
3. Authentication: Email/Password sign-in is not enabled on staging;
   then create the owner login (bootstrap_owner.cjs) and staff.
4. Android app: staging has only a WEB app; register an Android app and
   give the Android build its own staging settings (today a staging build
   would reuse the web settings).
5. App identity and signing: a real package name (not
   `com.example.anr_travels`) and a private release signing key kept
   safely; a release build (HTTPS only).
6. Data: company details, buses/layouts, routes, fares and trips entered
   on staging (staging_seed.cjs covers a test set).
The production project `anrbus-bd70a` is not used by any build.
