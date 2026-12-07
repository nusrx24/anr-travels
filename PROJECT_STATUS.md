# ANR Travels — Project Status

Last updated: 2026-12-07. This file is the honest status of the app.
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
- `supabase_flutter` (pubspec) and `@supabase/*` (root `package.json`) are
  installed but not used by any app code. Left in place; removal needs owner OK.
- `functions` lint failed (6 line-length errors). Lint runs before every
  `firebase deploy`, so deploys would fail. Fixed in Phase A.
- `test/widget_test.dart` was the unmodified Flutter template and did not compile.

## 2. Feature status

| Area | Status | Notes |
|---|---|---|
| Owner login (email/password) | Integrated | `login_screen.dart`, `main.dart` |
| Staff profile gate (`staff/{authUid}`) | Integrated | Live listener; blocks inactive/unknown roles |
| Bus profiles (create, list) | Integrated | No edit/delete (rules deny). No serviceability field |
| Seat-layout drafts | Integrated | 6-column grid, custom seat labels (e.g. 55 for 08) |
| Routes with ordered stops | Integrated | No edit/deactivate |
| Trip drafts | Integrated | Sri Lankan time entry, overnight allowed |
| Open trip (`openTrip`) | Integrated, tested (validation + handler) | Layout snapshot, idempotent, bus lock, 30-min buffer |
| Seat booking (`bookSeats`) | Integrated, tested | Atomic multi-seat, server fare, retry-safe |
| Unpaid / paid cancellation (`cancelBooking`) | Integrated, tested | Entire booking only; before departure only |
| Payment recording (`recordPayment`) | Integrated, tested | Cash/bank, advance/full, overpayment rejected |
| Refund recording (`recordRefund`) | Integrated, tested | One full refund per cancelled booking |
| Bookings tab (search, filters) | **Missing** | Tab shows a placeholder (Phase B) |
| Coworker permissions | **Missing** | All callables and rules require `role == owner` (Phase C) |
| Ticket / confirmation | **Missing** | Phase D |
| Reports / daily totals | **Missing** | Phase E |
| Bus serviceability control | **Missing** | Manual checkbox only (Phase E) |
| SMS | **Missing** | Needs provider + credentials (Phase F) |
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
real Firestore transactions. They do **not** test HTTP transport or Auth-token
verification. Flutter UI flows have not been tested automatically.

## 4. Phase log

### Phase A — finish and verify the booking flow

See the bottom of this file. Updated as each phase completes.
