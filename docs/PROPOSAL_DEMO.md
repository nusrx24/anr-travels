# ANR Travels — proposal demonstration

A 10-minute demonstration of the staff app for ANR Travels, run on this
computer with a separate demo dataset. It is labelled
"DEMONSTRATION · sample data" on every screen. Your working data
(`emulator-backup`) is never used or changed.

## 1. Before the day

1. Build the demo data (asks for ONE demo password, hidden; trips run for
   7 days from today, so rebuild the day before or the morning of):
   ```powershell
   cd "C:\Users\Nusair\Desktop\web\bus booking eravur\anr_travels"
   .\scripts\demo-build.ps1
   ```
   Logins: `owner@anr-demo.test` (owner) and `clerk@anr-demo.test`
   (booking clerk: bookings and payments only), both with the password you
   typed. It is not written to any tracked file. (The local Auth emulator
   keeps it inside `demo-data\`, so use a demo-only password.)
2. **Replace the Notify.lk API key** (the current one appears in chat
   history): Notify.lk → Settings → API keys → regenerate, then
   ```powershell
   .\scripts\set-local-secret.ps1 -Name NOTIFYLK_API_KEY
   ```
   Check the balance unit in the Notify.lk dashboard (credits or rupees).
3. Rehearse with simulated SMS (no credits): sections 2 and 3.

## 2. Launch commands

Stop your working emulators first (Ctrl+C in their window; this saves
`emulator-backup`).

**Window 1 — demo backend**
```powershell
cd "C:\Users\Nusair\Desktop\web\bus booking eravur\anr_travels"
.\scripts\demo-start.ps1              # rehearsal: simulated SMS
.\scripts\demo-start.ps1 -Sms real    # presentation: real test SMS
```
`-Sms real` = Notify.lk test mode, only the approved number(s) in
`functions\.secret.local`, at most 2 messages today, and each message
waits until you press "Send this test message…" (exact text and SMS-part
estimate shown first). Ctrl+C stops it and restores `functions\.env.local`.

**Window 2 — staff app on the laptop (Chrome)**
```powershell
cd "C:\Users\Nusair\Desktop\web\bus booking eravur\anr_travels"
flutter run -d chrome --web-port=7357 --dart-define=USE_FIREBASE_EMULATORS=true --dart-define=DEMO_MODE=true
```

**Optional — the same app on an Android phone** (USB debugging on, cable
connected) or the `ANR_Demo_API37` emulator:
```powershell
.\scripts\demo-android.ps1            # add -Rebuild after code changes
```
The phone reaches this computer over the USB cable only (`adb reverse`).
To re-run the automated Android checks (fresh demo data, separate ports;
your working emulators may keep running):
```powershell
& "$env:LOCALAPPDATA\Android\Sdk\emulator\emulator.exe" -avd ANR_Demo_API37   # if no phone is connected
.\scripts\android-check.ps1
```

## 3. Presentation script (about 10 minutes)

| Min | Say / do |
|---|---|
| 0:00 | Sign in as `owner@anr-demo.test`. Point out the ANR logo, the "DEMONSTRATION" banner, Home / Trips / Bookings / More. |
| 0:45 | "A customer calls about tonight's bus." **Trips** → the first Eravur → Colombo trip (soonest first) → **View opened trip** → **Passenger bookings**. Show the seat legend: available, selected (tick), booked (lock). |
| 1:45 | Tap two free seats, type the customer's name and **your approved phone number** → **Confirm booking**. The seats turn booked; the booking card shows total and balance. |
| 2:45 | **Payments & refund** → Text messages → **Booking confirmation**: the exact SMS text and SMS-part estimate. Real mode: **Send this test message…** → tick → **Send one SMS**. Your phone receives it. (Simulated: "Open test customer page".) |
| 4:00 | Customer page: **Create a link to share…** → open it on the laptop: logo, booking numbers, trip, seats, balance. (Local links open on this computer only.) |
| 4:45 | Record a **part payment** (e.g. Rs. 1,000) → receipt and balance on the card. Text messages → **Payment received** → check the text and estimate → send it (real mode). |
| 6:00 | Record the **rest** → "Fully paid". Refresh the customer page: both receipts, balance Rs. 0.00; **Print receipt**. |
| 7:00 | Back to the seat map → **Cancel booking** → reason → seats are free again immediately; "Refund pending". |
| 8:00 | **Bookings → Refund pending** → the customer → **Details & record refund** → Return full balance → tick → record. "Refunded in full". |
| 9:00 | **More → Activity History**: who did what and when. **More → Reports**: today's received, returned and net totals. |
| 9:45 | Close: what is live now, what needs ANR's approval (section 4). |

Real SMS during the presentation: the confirmation and the payment
message each estimate **3 SMS parts** (about 330 and 400 characters,
without a link). Your balance on 2026-12-09 was **7** (unit to confirm in
the Notify.lk dashboard). Only these two are allowed (limit 2); messages
for the sample bookings are never sent.

## 4. What works, what is simulated, what needs approval

**Working now (local demo)**
- Staff sign-in with owner / coworker permissions; disabled staff locked out.
- Trips, bus layouts, seat selection, booking, immediate seat release on
  cancellation; one booking never double-sells a seat.
- Part and full payments, receipts, balances; cancellations; refund
  instalments; payments after departure (policy confirmed).
- Booking confirmations (print/PDF), branded customer page with receipts,
  booking activity history, daily cash and trip reports, bus maintenance.
- Staff app in Chrome (desktop and phone width) and as an Android app
  (checked on an Android 17 / API 37 emulator).

**Simulated in the demo**
- Text messages in rehearsal mode (`-Sms simulated`): shown in the app,
  never sent.
- Customer links: local addresses that open only on this computer.
- Sample buses, trips and passengers (all labelled demo).

**Real in the presentation (with your approval per message)**
- Up to 2 Notify.lk test SMS to your approved number (no link inside).

**Needs ANR approval and paid services**
- Online hosting + backend (Firebase Blaze) so links work on any phone:
  required for the SMS → TinyURL → receipt demonstration (section 5).
- Notify.lk paid credits and an approved ANR sender ID (instead of
  "NotifyDEMO") before messaging customers.
- Real seat layouts, fares and staff accounts; production project setup,
  backups and monitoring; Play Store release (signing, package name).

## 5. The SMS → TinyURL → receipt demonstration: minimum setup and costs

A TinyURL only helps if the page behind it is on the public internet,
and that page reads the booking from the online database. So the booking
and payment for that part of the demo must be made in the **online
staging project**, not on this computer. Shortening a local link would
give a link that cannot open on another phone, so the app never does it.

Minimum setup (project `anr-travels-staging` already exists: empty
database, rules and indexes deployed; nothing else):
1. You: upgrade to **Blaze** and set a **USD 5 budget alert**; enable
   Email/Password sign-in.
2. You: store a **new** Notify.lk API key in the staging secrets (hidden
   prompt). I copy the TinyURL token, Notify.lk user ID and approved phone
   (values never shown).
3. With your approval: deploy server functions and the website
   (staff app + customer page at `https://anr-travels-staging.web.app`),
   test mode, approved number only, limit 1–2.
4. You: create your staging owner login (setup link prints in your own
   terminal). I add fresh staging records (company details, logo, one
   test bus/route/trip).
Then: book and pay on the staging site, approve the payment SMS, open its
TinyURL on your phone over mobile data → the branded receipt.

Costs, separately:
- **Firebase (hosting + backend):** pay-as-you-go. At demo volume the
  free allowances cover functions, database, hosting, secrets (4) and the
  scheduler (1 job). Function images in Artifact Registry may cost a few
  US cents per month. Expected well under USD 1/month; the USD 5 alert
  warns by email (it does not stop spending).
- **Notify.lk:** each demo message about 3 SMS parts (a payment SMS with
  a TinyURL link about 3–4). Paid credits before customer use.
- **TinyURL:** free plan; free links cannot be deleted (the app can
  still revoke the page behind them).

Current charges: nothing chargeable is deployed. If the Blaze upgrade was
not completed, the staging project cannot incur charges at all; if it
was, only an empty database with rules exists (free allowance).
