# ANR Travels — plan to go live (production trial)

Status 2026-12-10: ANR's owner accepted the demonstration and asked for a
production version, to be tried for a while with **at most 10 text
messages a day** from Notify.lk. The owner uses an **iPhone** (web app);
other staff want an **Android app (APK)**. Payments stay manual (cash /
bank, recorded by staff); no online payment gateway.

Nothing below is deployed or paid for until you approve that step.

**Decided (2026-12-10):** trial on `anrbus-bd70a`; Android app ID
`lk.anrtravels.staff`; booking confirmation, payment received,
cancellation, seats cancelled and refund messages all count toward the 10;
at the limit a message is not sent (staff see why); **no link** in text
messages. Exact go-live steps: docs/PRODUCTION_RUNBOOK.md.

**Phase 1 status (2026-12-10):** items 1, 2, 4 and 5 done and tested on
this laptop; item 3 web build done (iPhone check needs the owner's
iPhone); item 6 is a go-live command (runbook step 5). The production APK
is built at go-live (it needs the registered app and ANR's key).

## The shape of the live system

| Part | What it is | Who uses it |
|---|---|---|
| Web app | The staff app at an `https://…web.app` address, added to the iPhone home screen from Safari (no App Store needed) | Owner (iPhone); any staff on a computer |
| Android app | The same app as a signed APK, connected to the live system over the internet (no cable, no laptop) | Staff with Android phones |
| Server | Firebase project `anrbus-bd70a` (ANR's real project): sign-in, database, server actions, customer receipt page | Everyone |
| Text messages | Notify.lk, live, **hard limit 10 a day** (all staff together), owner's API key stored as a server secret | Customers receive them |

The local demo (`demo-start.ps1`, the cable APK) stays as it is, for
rehearsals and for testing changes before each update.

Recommendation: use `anrbus-bd70a` directly for the trial (nothing is in
it yet, and a separate staging copy would need its own billing and setup).
`anr-travels-staging` stays parked at no cost.

## Phase 1 — preparation on this laptop (my work, no cost, no approval needed beyond this plan)

1. **Live text messages with a daily limit.** Today the code refuses to
   send in production on purpose. Add a production mode with a hard server
   limit of 10 messages per day (Sri Lanka time, all staff together). When
   the limit is reached, the message is not sent and is marked "Daily limit
   reached — not sent" so staff can tell the customer another way. Every
   send stays logged (no gender, no message text in logs).
2. **Usage for the owner.** On Home (owner only): "Text messages today:
   3 of 10", this month's total, and the Notify.lk balance check that
   already exists. Firebase costs are watched with a budget alert (Phase 2).
3. **Web app for the iPhone.** Production web build (no DEMO banner, no
   local emulators), correct iPhone home-screen icon and name, checked in
   Safari for sign-in, keyboard, seat map, receipts and printing/sharing.
   A first pass with a Safari-engine browser here; the real check is on
   the owner's iPhone (Phase 3).
4. **Android app for staff.** A real app ID (proposal:
   `lk.anrtravels.staff`; it cannot change after staff install it), a
   private signing key kept in two safe places (losing it means every
   staff member must reinstall), a release build connected to
   `anrbus-bd70a`. Distribution: Firebase App Distribution (free; staff
   get an email link and updates) or a download link.
5. **Safety switches.** Live builds only with an explicit "production"
   setting; demo builds can never reach the live project, and live builds
   can never use the local demo. Re-run all automated checks.
6. **Daily backup** of the database (Firestore export; cents per month)
   and a written restore procedure.

## Phase 2 — things only you / ANR's owner can do (some cost)

1. **Billing:** add a payment card to a Google Cloud billing account, link
   it to `anrbus-bd70a`, switch to the Blaze plan, set a **USD 5 budget
   alert**. Expected cost at this size: well under USD 1 a month (free
   allowances cover it); the alert emails you, it does not stop spending.
2. **Notify.lk:** generate a **new API key** (the old one appeared in
   chat), top up credits for the trial, and ask Notify.lk to approve the
   sender name "ANR Travels" (approval can take some days).
3. **Sign-in:** enable Email/Password sign-in in the Firebase console (or
   approve me doing it).
4. **Decisions:** the Android app ID; which messages count toward the 10
   (proposal: booking confirmation, payment received, cancellation,
   seats cancelled, refund); whether SMS carry a TinyURL receipt link
   (free TinyURL plan; links cannot be deleted later; each link makes a
   message about one SMS part longer).
5. **Real data:** company details and logo, buses and seat layouts,
   routes, fares, trips (entered in the app by the owner, or I load them
   from a sheet you give me), and the list of staff with their access.

## Phase 3 — going live (each step only with your "go")

1. Deploy database rules and indexes, server actions and the web app to
   `anrbus-bd70a`; store the Notify.lk key and TinyURL token as server
   secrets (typed hidden, never shown).
2. Create the owner's login (setup link in your own terminal), then the
   staff logins.
3. Smoke test with no customers: the owner signs in on the iPhone, a
   staff member on Android; one test booking, payment, cancellation;
   **one** real SMS to the owner's own phone.
4. Turn on live messages with the 10-a-day limit.

## Phase 4 — trial (suggested 2–4 weeks)

- The owner uses it daily and watches: messages used (Home), Notify.lk
  balance, Firebase bill (budget alert), anything confusing.
- Weekly review: fixes, then decide the real daily message limit, a
  Play Store release (Google Play developer account, USD 25 one-time) if
  wanted, and a custom web address if wanted.

## Rough timing

Phase 1: about 2–3 working days. Phase 2 runs in parallel (the Notify.lk
sender name may take longest). Phase 3: about one day once Phases 1–2 are
done. Then the trial.
