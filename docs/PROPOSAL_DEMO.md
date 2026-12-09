# ANR Travels — proposal demonstration

A 10-minute demonstration of the staff app for ANR Travels, run on this
computer (and optionally an Android phone on a USB cable) with a separate
demo dataset. It is labelled "DEMONSTRATION · sample data" on every
screen. Your working data (`emulator-backup`) is never used or changed.
Staging, billing and the public TinyURL receipt are **on hold** until
ANR's owner decides (section 5).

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
   To refresh only the trips and sample bookings later, keeping the same
   logins and password (nothing to type):
   `.\scripts\demo-build.ps1 -KeepLogins`. Then restart Window 1.
2. **Replace the Notify.lk API key** (the current one appears in chat
   history): Notify.lk → Settings → API keys → regenerate, then
   ```powershell
   .\scripts\set-local-secret.ps1 -Name NOTIFYLK_API_KEY
   ```
3. Phone (once): Settings → About device → Version → tap "Build number"
   7 times; Settings → Additional settings → Developer options → **USB
   debugging** on. Connect the cable, tap **Allow** ("Always allow from
   this computer"). Optional during the demo: Developer options → "Stay
   awake" so the screen does not lock while charging.
4. Rehearse with simulated SMS (no credits): sections 2 and 3.

## 2. Startup (laptop, then phone)

Stop your working emulators first (Ctrl+C in their window; this saves
`emulator-backup`).

**Window 1 — demo backend (keep it open)**
```powershell
cd "C:\Users\Nusair\Desktop\web\bus booking eravur\anr_travels"
.\scripts\demo-start.ps1              # rehearsal: simulated SMS
.\scripts\demo-start.ps1 -Sms real    # presentation: real test SMS
```
Wait for "All emulators ready". `-Sms real` = Notify.lk test mode, only
the approved number(s), at most 2 messages today, each waiting until you
press "Send this test message…" (exact text and SMS-part estimate shown
first). Ctrl+C stops it and restores `functions\.env.local`.

**Window 2 — staff app on the laptop (Chrome)**
```powershell
cd "C:\Users\Nusair\Desktop\web\bus booking eravur\anr_travels"
flutter run -d chrome --web-port=7357 --dart-define=USE_FIREBASE_EMULATORS=true --dart-define=DEMO_MODE=true
```
Sign in as `owner@anr-demo.test`.

**Window 3 — the same app on the phone** (cable connected, phone
unlocked):
```powershell
cd "C:\Users\Nusair\Desktop\web\bus booking eravur\anr_travels"
.\scripts\demo-android.ps1              # installs and opens the app
.\scripts\demo-android.ps1 -Reconnect   # after re-plugging the cable
.\scripts\demo-android.ps1 -Rebuild     # only after code changes
```
Sign in on the phone as `clerk@anr-demo.test` (or the owner).

**The demo APK** is
`dist\ANR-Travels-LOCAL-DEMO-needs-laptop.apk` (a copy of
`build\app\outputs\flutter-apk\app-profile.apk`; `dist\` is never committed)
(profile build: smooth like a final app, package `com.example.anr_travels`,
"ANR Travels" with the ANR icon). It connects only to the demo running on
this laptop, through the USB cable (`adb reverse` of ports 9099, 8085,
5001, 5000; nothing is opened on Wi-Fi). So:
- Window 1 must be running, and the cable connected with USB debugging on.
- If the cable is unplugged, the app shows "Could not load…": plug it in,
  run `demo-android.ps1 -Reconnect`, then press Refresh in the app.
- Copying the APK to another phone does not work on its own (that phone
  has no cable to this laptop). A shareable app needs the online
  (staging/production) setup, which is on hold.

Phone and laptop use the same demo data: a seat booked on one turns
"booked" on the other within a second, without Refresh, and the server
refuses the second booking if both press Confirm for the same seat.

## 3. 10-minute presentation checklist

Before ANR arrives: Window 1 running ("All emulators ready"); laptop
signed in as owner on **Trips**; phone signed in as clerk on **Trips**;
phone charging and unlocked; Notify.lk balance noted (real mode only).

| Min | Say / do |
|---|---|
| 0:00 | Laptop **Home**: today's bookings and money, next departures, "Needs attention" (e.g. balances to collect). Then **Trips**: route, departure → arrival, bus, AC, fare and free seats. |
| 0:45 | "A customer calls about tonight's bus." First **Eravur → Colombo** card → **Book seats**. Point out the driver/front marker, aisle, legend, and M/F markers on booked seats. |
| 1:45 | Tap two free seats. In **New booking**, set the passengers: one **Female**, one **Male** (optional; "Not specified" by default; staff information only, never sent to the customer). Name + **your approved phone number** → **Confirm booking**. |
| 2:45 | **Phone:** the same trip → the two seats turned booked with F and M, without Refresh. Tap one of them: it cannot be selected. |
| 3:30 | **Phone:** book another seat as the clerk → it appears booked on the laptop at once. (Optional: both press Confirm for the same seat — one is refused.) |
| 4:30 | Laptop booking card → **Payments & refund**: "Passenger gender: Seat …", balance. Text messages → **Booking confirmation**: exact text and SMS-part estimate. Real mode: **Send this test message…** → tick → **Send one SMS**. (Simulated: "Open test customer page".) |
| 5:30 | Record a **part payment** (e.g. Rs. 1,000): receipt, balance, "Payment received" message. Open the customer page (laptop or phone browser): logo, booking numbers, the payment receipt — no gender shown. |
| 6:45 | Record the **rest** → "Fully paid"; **Print receipt** / booking confirmation PDF. |
| 7:30 | Back to the seat map → **Cancel booking** → reason → seats (and their M/F markers) are free again on both devices; "Refund pending". |
| 8:15 | **Bookings → Refund pending** → **Details & record refund** → Return full balance → tick → record. "Refunded in full". |
| 9:00 | **More → Activity History** (who did what, when) and **Reports** (today's received, returned, net). |
| 9:45 | Close: what works now, what needs ANR's approval (section 4). |

Real SMS during the presentation: each message is about 3 SMS parts
(1 Notify.lk credit per part; no link inside, because a local address
cannot open on a phone). Only two are allowed (limit 2).

## 4. What works now, what needs approval

**Working now (local demo; laptop and Android phone)**
- Staff sign-in; owner and clerk permissions (a clerk cannot cancel, for
  example); disabled staff locked out.
- Trip cards (route, departure/arrival, AC/non-AC, fare, free seats) →
  **Book seats** directly; the real bus layouts and seat numbers, driver
  marker, aisles, legend; large seat buttons.
- Per-seat passenger gender (Male / Female / Not specified, default Not
  specified), M/F markers on booked seats for staff, shown in booking
  details; never in SMS, the customer page, receipts or logs; no
  restrictions or price changes.
- Phone + laptop on the same data, live seat updates, no double booking.
- Part and full payments ("Full balance" fills the exact balance; staff
  still confirm), receipts, balances; cancellation with immediate seat
  release; cancelling only some seats of a booking (confirmed refund rule:
  money received covers the seats kept, only the excess is refunded, less
  refunds already returned); refund instalments; booking confirmations
  (print/PDF); branded customer page; activity history; daily reports;
  bus maintenance.
- Desktop: seat map and passenger panel side by side; phone: single
  column, keyboard "next" from name to phone number, small screens.
- Checked on the owner's **OnePlus 13s, Android 16** and in Chrome.

**Simulated in the demo**
- Text messages in rehearsal mode (`-Sms simulated`): shown, never sent.
- Customer links: local addresses (laptop, or the phone on the cable).
- Sample buses, trips and passengers (all labelled demo).

**Real in the presentation (your approval per message)**
- Up to 2 Notify.lk test SMS to your approved number (no link inside).

**Needs ANR approval and paid services (on hold)**
- Online hosting + backend (Firebase Blaze) so the app and receipt links
  work on any phone without a cable, and SMS can carry a TinyURL receipt
  link (section 5).
- Notify.lk paid credits and an approved ANR sender ID before messaging
  customers.
- Real seat layouts, fares and staff accounts; production setup, backups
  and monitoring; Play Store release (signing, package name).

## 5. On hold: the SMS → TinyURL → receipt demonstration (setup and costs)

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
