# Testing ANR Travels

## 1. Automated tests (run these after every change)

Open **PowerShell** and run:

```powershell
cd "C:\Users\Nusair\Desktop\web\bus booking eravur\anr_travels\functions"
npm test
```

This builds the Functions, runs the pure validation tests, then starts a
**separate, temporary** Firestore emulator (port 8185) and Auth emulator
(port 9399) and runs the transaction, permission and security-rule tests
against them. It never touches your working emulators (8085 / 9099), so it
is safe to run while the app is running. Expect about 85 unit and 151
emulator tests, all `pass`, and `Script exited successfully`.

Flutter checks:

```powershell
cd "C:\Users\Nusair\Desktop\web\bus booking eravur\anr_travels"
flutter analyze
flutter test
```

Expect `No issues found!` and `All tests passed!`.

### End-to-end tests (real sign-in, real app in Chrome)

These start their **own** emulators on different ports (Auth 9199,
Firestore 8186, Functions 5101) with a throwaway test login, so your
working emulators and data are never touched. Google Chrome must be
installed. First time only:

```powershell
cd "C:\Users\Nusair\Desktop\web\bus booking eravur\anr_travels\e2e"
npm install
```

Each time:

```powershell
cd "C:\Users\Nusair\Desktop\web\bus booking eravur\anr_travels\functions"
npm run build
cd ..\e2e
npm run http        # server actions over HTTP with real sign-in tokens
npm run build-app   # builds a test copy of the app (about 1 minute)
npm run ui          # drives the app in Chrome: expect "50 UI checks passed"
npm run acceptance  # a rehearsed working day: "ALL STEPS PASSED"
                    # (docs/ACCEPTANCE_CHECKLIST.md)
# Optional, with the logo: set $env:ACCEPTANCE_LOGO_FILE (rehearsal) or
# $env:E2E_LOGO_FILE (staff ticket PDFs in npm run ui) to the full path
# of branding\anr_logo_settings.jpg first.
# Both refuse to start if functions\.env.local sets SMS_MODE=test.
```

Screenshots of every step are saved in `e2e\screenshots\`. If a step fails,
the screenshot and a `FAILED-….txt` file show what the screen contained.

### Android phone and phone + laptop together

These start the isolated demo-check emulators (a throwaway copy of
`demo-data`, ports 9199/8186/5101/5050) and drive the app on a USB phone
(USB debugging on, unlocked, **not touched during the run**) or the
`ANR_Demo_API37` emulator. Text messages are always simulated. Install
the demo APK first (`.\scripts\demo-android.ps1`; OnePlus phones may ask
to confirm the install on screen).

```powershell
cd "C:\Users\Nusair\Desktop\web\bus booking eravur\anr_travels"
adb devices                                   # the phone's serial
.\scripts\android-check.ps1 -Device <serial>  # 19 phone checks
cd e2e; npm run build-demo-app; cd ..         # desktop build for the next two
.\scripts\android-check.ps1 -Check cross-device -Device <serial>  # 9 checks
.\scripts\android-check.ps1 -Check screens -Label after -Device <serial>
.\scripts\android-check.ps1 -Check home -Device <serial>   # homepage: 8 checks
.\scripts\android-check.ps1 -Check partial -Device <serial> # cancel seats, full balance: 9
```

Safari's engine (a first pass for the owner's iPhone; the iPhone itself
is still checked by hand):

```powershell
cd e2e; $env:REHEARSAL_BROWSER = "webkit"; npm run demo-rehearsal  # 13 steps
```

- `android`: sign-in, keyboard ("next" from name to phone), seats with
  per-seat gender (mixed; remove and re-pick a seat), booking, payment,
  receipt in the phone's browser (no gender shown), Back, print/share,
  small screen.
- `cross-device`: phone (clerk) and Chrome (owner) on the same trip; a
  seat booked on one turns booked (with its M/F marker) on the other
  without Refresh; a seat being selected is removed when taken
  elsewhere; Confirm on both at the same moment books it once;
  cancelling frees the seat and its marker; rebooking shows no old
  marker; server records consistent.
- `screens`: before/after screenshots of the main phone and desktop
  screens (`e2e\screenshots\<label>\`).

## 2. Start the app for manual testing

Window 1 (emulators, keeps your test data between runs):

```powershell
cd "C:\Users\Nusair\Desktop\web\bus booking eravur\anr_travels"
cd functions; npm run build; cd ..
firebase.cmd emulators:start --project demo-anr-travels --only "auth,firestore,functions,hosting" --import .\emulator-backup --export-on-exit .\emulator-backup
```

Your saved data lives in `.\emulator-backup` (there is no
`emulator-data` folder). `hosting` serves the local customer page at
`http://127.0.0.1:5000/t/`.

Window 2 (app in Chrome):

```powershell
cd "C:\Users\Nusair\Desktop\web\bus booking eravur\anr_travels"
flutter run -d chrome --web-port=7357 --dart-define=USE_FIREBASE_EMULATORS=true
```

If the app is already running, press `R` (capital) in window 2 to restart
it with the new code. After a dependency change (e.g. the Supabase removal),
stop it with `q` and run the `flutter run` command again instead. Stop the emulators with `Ctrl+C` in window 1 so your
data is exported.

## 3. Manual checklist: Phase A booking flow

Use an **opened trip with a future departure** (Trips → choose a trip →
"View opened trip" → "Passenger bookings"). Tick each line when it behaves
as described.

**Booking**
- [ ] The header shows route, departure in Sri Lankan time, bus, and
      "X of Y seats available".
- [ ] Book 2 seats with name + phone `0771234567`. A bold confirmation message
      shows a 6-character reference. Seats turn grey with a lock.
- [ ] Open the same trip in a **second Chrome tab** (same login). Select a seat
      that tab 1 just booked (refresh tab 2 first if it is still white) —
      after refresh it is grey. Without refreshing tab 2, try booking a seat
      tab 1 already took: it is refused with "already booked", nothing saved.
- [ ] Refresh-during-booking: stop the emulators (`Ctrl+C` in window 1),
      press Confirm booking → "Result unknown". Refresh the browser page.
      Reopen the trip: the form shows the same passenger with "Retry same
      booking". Start the emulators again, press Retry → confirmed once.
      Only ONE booking for that passenger exists.

**Payment**
- [ ] On a booking card press "Payments & refund". Record an advance of
      `500` cash. Balance drops by Rs. 500.00; status "Advance paid".
- [ ] Try `1,000` (with comma) and `10.555` → refused with a clear message.
- [ ] Try more than the balance → refused.
- [ ] Record the remaining balance → "Fully paid", and the form shows
      "Not available: This booking is fully paid."

**Cancellation and refund**
- [ ] Cancel the fully paid booking with a reason. The dialog says "No
      cancellation fee. Full refund due: Rs. …". After cancelling, its seats
      are white (available) immediately and the card shows "Refund pending".
- [ ] Book those same seats for a NEW passenger. It succeeds.
- [ ] Open the cancelled booking → "Return full balance" → tick "already
      returned" → record it. The card shows "Refunded in full". The new
      passenger's seats are still grey/locked and their booking is unchanged.
- [ ] The cancelled booking still shows the original amount received and its
      payment history.
- [ ] Cancel an **advance-paid** booking: the refund due equals only the
      advance, not the full fare.
- [ ] Cancel an **unpaid** booking: "No refund required (nothing was
      received)" and no refund buttons.

**Restrictions**
- [ ] On a trip whose departure has passed: no booking form; the reason is
      shown; "Cancel booking" is disabled with "Cancellation closed: …".
- [ ] A cancelled booking cannot receive payments (the reason is shown).

## 4. Manual checklist: Bookings tab (Phase B)

- [ ] Open the **Bookings** tab. If the "Older bookings are not searchable
      yet" card appears, press **Update search** once. It reports how many
      older bookings it updated and that no money, seats or history changed.
      Press it again: it updates 0.
- [ ] Active view lists confirmed bookings across all trips, latest
      departure first, with route, time, seats, phone and reference.
- [ ] Name: type the start of a first name or surname (2+ letters) → Search.
- [ ] Phone: type the number in any form (`077 123 4567`, `+94771234567`).
- [ ] Reference: type the 6-character code shown on a booking.
- [ ] **Refund pending** shows only cancelled bookings with money still to
      return; after recording the refund, the booking leaves this list.
- [ ] **All (active first)** shows "Active" bookings, then "Cancelled
      history".
- [ ] Pick a departure date; pick a trip (shows "X of Y seats available"
      and "Seat map & new booking").
- [ ] "Details & payments" and "Trip seats & cancel" open the right booking
      and trip. Coming back to the tab shows the latest data.
- [ ] Make the window narrow (phone size): the filters wrap and nothing is
      cut off.

**Sri Lankan time**
- [ ] Change Windows' time zone (Settings → Time & language → Date & time →
      Time zone) to e.g. London, restart the app. Departure times and
      payment times are unchanged. Change it back afterwards.

## 5. Manual checklist: refund instalments (Phase C)

Use a fully paid booking (e.g. Rs. 3,200), then cancel it.

- [ ] Details show: Originally received Rs. 3,200.00, Full refund
      entitlement Rs. 3,200.00, Returned so far Rs. 0.00, Remaining
      Rs. 3,200.00, "Refund pending". The seats are already free.
- [ ] **Return part** → the dialog shows the remaining balance. Try `0`,
      `3200.01`, `1,000` and `10.555`: each is refused with a reason.
- [ ] Enter `1000`, choose Cash, tick "I have already returned this money"
      → the summary reads "Will record Rs. 1,000.00 returned by cash. Still
      to return after this: Rs. 2,200.00" → **Record**. Status: "Partially
      refunded"; history shows one entry with your name and Sri Lankan time.
- [ ] Bookings tab → **Refund pending** still lists this booking.
- [ ] **Return full balance** → the amount is prefilled with `2200.00`.
      Nothing is recorded until you tick the box and press Record. Choose
      Bank without a reference: Record stays disabled until you type one.
- [ ] After recording: "Refunded", remaining Rs. 0.00, two history entries,
      both buttons disabled with "The full refund has been returned and
      recorded". The booking leaves the Refund pending list.
- [ ] Open the same booking in two tabs. Record Rs. 500 in tab 1, then press
      "Return full balance" in tab 2 without refreshing: it is refused ("The
      remaining balance changed …") and nothing extra is recorded.
- [ ] A booking refunded with the old single "full refund" still shows
      "Refunded" and its one receipt.

## 6. Manual checklist: coworkers and permissions (Phase C)

- [ ] More → **Staff & Permissions** → **Add coworker** (name + an email
      that is not used yet). A "Setup link" dialog appears; no email is sent.
      Copy the link.
- [ ] Open the link in a **private** browser window. The ANR "Set your
      password" page shows the coworker's email. The address bar no longer
      shows the code. Type a password twice that does not match → "The two
      passwords do not match." Then a valid one (8+ characters, a letter and
      a number) → "Password set" → **Go to sign in**.
- [ ] Open the same link again → "This setup link is not valid or has
      already been used."
- [ ] As owner, open the coworker → **New password setup link** → a new
      link works; the coworker's permissions are unchanged. With access
      turned off, the button is disabled ("Turn access on before …").
- [ ] Sign in as the coworker in that private window: the Home page says
      "You can: nothing yet". Trips and Bookings tabs say "No access".
- [ ] As owner, open the coworker, tick **Create bookings** (View is ticked
      automatically) → Save. Without reloading, the coworker's window now
      shows Trips and Bookings.
- [ ] Coworker: can book seats; "Cancel booking" is disabled with "You do
      not have permission to cancel bookings"; booking details say payments
      are not available; refund buttons are not available; More has no
      Staff & Permissions.
- [ ] Give **Cancel bookings** but not **Record refunds**: the coworker can
      cancel a paid booking (refund becomes pending) but cannot record the
      refund. The owner can.
- [ ] Owner turns **Access enabled** off → Save. The coworker's open screen
      closes and shows "Account inactive" without a reload.
- [ ] Your own staff entry says "This is you" and cannot be changed.
- [ ] The staff change history lists each change with who made it and
      Sri Lankan time.

## 7. Manual checklist: activity history

- [ ] Book, take a payment, cancel and record two refund instalments
      (ideally as different staff). Booking details → **Activity history**
      lists each step newest first, in plain words, with Sri Lankan time,
      the staff name and "Staff ID: …".
- [ ] Rename or turn off a staff member: their earlier entries keep the
      name they had at the time.
- [ ] An older booking (made before this update) shows its steps with
      "Name not recorded" instead of a name, and nothing is listed twice.
- [ ] More → **Activity history** (owner): last 7 days by default. Change
      the dates, pick a staff member, pick "Refund recorded": the list
      changes accordingly; "Load 25 more" appears when there are more.
      **Open booking** opens the booking details.
- [ ] Type a booking reference → that booking's full history opens.
- [ ] Sign in as a coworker with "View trips and bookings": booking
      **Activity history** works; More has no Activity history.

## 8. Manual checklist: booking confirmation (Phase D)

- [ ] More → **Settings**: enter ANR's real phone and address → Save.
- [ ] Open an unpaid booking → **Booking confirmation**: shows ANR
      details, reference, passenger, partly hidden phone, route, Sri Lankan
      departure, bus, seats, amounts and "This is a booking confirmation,
      not a payment receipt."
- [ ] Record the full payment and reopen: "FULLY PAID".
- [ ] A cancelled booking: "CANCELLED … not valid for travel" and the
      refund state; the cancellation reason is **not** shown.
- [ ] **Download PDF** saves `ANR-booking-XXXXXX.pdf`; open it and check it
      is readable when printed on A5/A4. **Print** opens the print dialog.
- [ ] A Tamil or Sinhala passenger name prints correctly.
- [ ] On a phone-sized window the ticket scales down and stays readable.

## 9. Manual checklist: reports (Phase E)

- [ ] More → **Reports** (owner, or a coworker with "View reports"). A
      coworker without it does not see Reports.
- [ ] **Cash movement**: the blue box says "PAYMENT AND REFUND DATES".
      Record a payment and a refund today: today's line shows both, and
      Net collected = received − returned. It says it is not profit.
- [ ] Cancel a paid booking without recording a refund: "Returned" does
      not change.
- [ ] **Trips**: the box says "TRIP DEPARTURE DATES". Pick a trip: confirmed
      and cancelled counts, seats, what customers still owe (cancelled
      bookings not included) and refunds still owed.
- [ ] Choose more than 62 days on Cash movement: a clear message asks for a
      shorter range.

## 10. Manual checklist: bus maintenance (Phase E)

- [ ] More → **Buses & Seats** → **Maintenance & availability** on a bus
      that has an opened trip with bookings.
- [ ] **Mark unavailable** covering that trip: the affected trips appear
      with booking counts; nothing is recorded until you tick "I
      understand" and press **Record and flag trips**.
- [ ] Trips tab: the trip shows **NEEDS ATTENTION**. Its seat map explains
      that new bookings are paused; **Cancel booking** still works and
      refunds can still be recorded. No booking was cancelled.
- [ ] Try to open a new trip for that bus inside the period: refused with
      the maintenance reason.
- [ ] **Change end** to a later time that covers another trip: you are
      asked to acknowledge the new trip.
- [ ] **Return to service now** with a note: the pause is lifted; History
      shows who recorded, changed and resolved it, with times.

## 11. Manual checklist: text messages (Phase F, simulated)

Default settings: nothing is sent to anyone.

- [ ] Book a seat. The confirmation says "A confirmation text message was
      queued". Open **Payments & refund** (booking details), scroll to
      **Text messages (1)**: "Booking confirmation · Simulated (not sent)".
- [ ] Tap it: the exact text ("Booking confirmed!", all seats, Booking
      Total, "Amount Paid: Rs. 0.00", Balance Due), the SMS-part estimate
      and "Attempt 1 … accepted".
- [ ] Record a part payment: **Payment received** ("Thank you for your
      payment!") with Amount Received (this payment only), Date, Method,
      Total Received and Balance Due. Record the rest: a second **Payment
      received** with "Balance Due: Rs. 0.00". The first message still
      shows its own amounts. Record the same payment twice (e.g. double
      tap): still one message.
- [ ] Cancel the booking: a **Cancellation notice** ("Seats released",
      "Refund Owed: … (not yet returned)"). Record a refund: **Refund
      recorded** with Refund Returned (this time), Total Returned and
      "Refund Still Owed" or "Refund complete: nothing more owed".
- [ ] Book with a number ending **0001**: the simulated provider refuses it
      ("Failed: the provider refused the phone number"). Ending **0004**:
      "Outcome unknown"; as owner, tap it → **Record what the log shows**.
- [ ] **Send again…** asks you to tick "I understand the passenger may get
      another copy", then shows "(resent copy)". A coworker without
      "Resend customer text messages" sees why they cannot.
- [ ] More → **Text Messages** (owner): "Mode: Simulated", filters, and
      **Process due messages now**.

## 12. Controlled Notify.lk test (only with the owner's explicit approval)

At most **one** real SMS from your Notify.lk free credits to your own
approved phone. The server enforces all of this, whatever the app sends:
- only messages created **after** test mode is switched on are eligible
  (older, historical and simulated messages are never sent);
- only numbers in `SMS_TEST_RECIPIENTS`;
- nothing is sent until the owner presses **Send this test message…** on
  that message and ticks the authorisation box;
- the daily limit `SMS_TEST_DAILY_LIMIT` (use `1` for this test);
- an unclear result ("Outcome unknown") is never sent again automatically.

### Private configuration (names only; fill in the values yourself)

`functions\.secret.local` (secrets; git-ignored):
```
NOTIFYLK_USER_ID=<your Notify.lk user ID>
NOTIFYLK_API_KEY=<your Notify.lk API key>
SMS_TEST_RECIPIENTS=<your approved mobile number, e.g. 07XXXXXXXX>
```
`functions\.env.local` (settings, not secret; git-ignored):
```
SMS_MODE=test
SMS_SENDER_ID=NotifyDEMO
SMS_TEST_DAILY_LIMIT=1
```
- Check both are ignored (shows only file names, never contents):
  `git check-ignore -v functions/.secret.local functions/.env.local`
  → two lines ending in `*.local`.
- Save as plain UTF-8 (the VS Code default). Never paste the values into
  chat, code, screenshots or Git.
- `NotifyDEMO` is Notify.lk's test sender name (case sensitive); never use
  it for OTPs or customer messages.
- The automated end-to-end tests refuse to run while `.env.local` says
  `SMS_MODE=test`.

### Steps

1. Stop the emulators properly: `Ctrl+C` in their window, wait for the
   export. (If a new start says ports are "taken", an old emulator is still
   running in another window: stop that one the same way.)
2. Fill in the two files above.
3. Start the emulators and the app (section 2).
4. **Confirm the settings:** More → **Text Messages** shows "Mode: Test:
   Notify.lk, approved test numbers only", account details "set", approved
   test numbers = only your number, masked (`+94 7X *** XXXX`), and "Test
   sends today: 0 of 1".
5. **Check the account (no SMS):** press **Check Notify.lk account** →
   "account active, balance …". Note the balance.
6. **Create the message (nothing is sent yet):** on a test trip, book ONE
   seat with a short name (e.g. "Test") and your approved number. Booking
   details → Text messages: "Booking confirmation · Held for owner approval
   (test)".
7. **Preview:** tap it. Read the exact text and "1 SMS part (estimate…)".
8. **Send, only when you authorise it:** **Send this test message…** → read
   the text → tick "I authorise sending this one test SMS" → **Send one
   SMS**. Expected: "Notify.lk accepted it".
9. **Compare and record** (table below): the app's status; the Notify.lk
   dashboard log (status "Sent", time); your phone (received, time, sender
   name, text identical); the balance after (press **Check Notify.lk
   account** again) and the credits used.
10. If it shows **Outcome unknown** or **Failed**: do NOT send again. Check
    the Notify.lk log; for "unknown", press **Record what the log shows**.
    Copy the emulator line that starts with "SMS not accepted" (it holds
    only a code and a masked detail).
11. **Return to simulated mode:** delete `functions\.env.local`; set the
    three lines in `functions\.secret.local` back to `not-set`; restart the
    emulators. Text Messages must show "Mode: Simulated" and account
    details "not set". Messages created during the test now read "Not sent:
    … different text message settings"; nothing more is sent. If the API
    key was ever shared, create a new one in Notify.lk.

### Result record (sanitised: no credentials, number masked)

| Check | Result |
|---|---|
| Date and time (Sri Lankan time) | |
| Mode, test number (masked) and daily limit shown | |
| Account check: active, balance before | |
| Preview: characters and estimated SMS parts | |
| App status after sending | |
| Notify.lk log status and time | |
| Phone received? Time, sender name | |
| Text identical to the preview? | |
| Balance after; credits used | |
| Back in simulated mode (verified) | |

## 13. Manual checklist: customer confirmation links (local)

Setup (once): `functions\.env.local` contains
```
SMS_MODE=simulated
CUSTOMER_LINK_BASE_URL=http://127.0.0.1:5000/t
```
and `build\web` is a LOCAL build (`flutter build web
--dart-define=USE_FIREBASE_EMULATORS=true`). Start the emulators WITH
Hosting: `--only "auth,firestore,functions,hosting"`. Customer links then
look like `http://127.0.0.1:5000/t/#<token>`. While this address is set,
the automated `npm run http` / `npm run ui` refuse to run: put `#` in
front of the CUSTOMER_LINK_BASE_URL line first. Before any real
deployment, rebuild `build\web` as a release build (STAGING_RUNBOOK).

- [ ] As owner, open a booking's details → **Create a link to share…**.
      The dialog warns that anyone with the link can see the booking.
      Press **Copy link** and open it in a new browser tab (no sign-in).
- [ ] The page shows the booking: status, route, bus, times, seats, fare,
      received, balance; the phone number is masked.
- [ ] Record a payment in the app, then press **Refresh** on the page: the
      payment appears and the balance drops. A **Print receipt** button
      appears for it.
- [ ] **Print or save confirmation**: says "not a payment receipt" and
      shows when it was generated. The receipt says "PAYMENT RECEIPT".
- [ ] Cancel the booking: the page shows a large **CANCELLED**, the seats
      as released and the refund owed; no cancellation reason.
- [ ] **Revoke all links…** in the app: the page now says "Link not
      valid". A changed or made-up link also says "Link not valid".
- [ ] New simulated messages show the link on its own line under "View
      your booking:" (payments: "View your receipt:"), e.g.
      http://127.0.0.1:5000/t/#[private link], and 2–3 SMS parts. This
      local address works only on this computer, never on a customer's
      phone.
- [ ] **Open test customer page** on a **Payment received** message: the
      page opens with "Your payment" (that payment's amount and receipt
      number, **Print this receipt**) above the booking and every
      receipt.
- [ ] Main workflow (no extra staff work): make a booking, open its
      **Booking confirmation · Simulated (not sent)** message, press
      **Open test customer page** (owner, simulated only): the page from
      that SMS's own link opens. Record payments; **Refresh** on the same
      page shows each payment and its receipt.

## 14. TinyURL token (local, private)

Never paste the token into chat, code or screenshots. From the project
folder, in PowerShell:

```powershell
.\scripts\set-local-secret.ps1 -Name TINYURL_API_TOKEN
```

Typing is hidden; only that line of `functions\.secret.local` changes.
Restart the emulators afterwards. To remove it again:
`.\scripts\set-local-secret.ps1 -Name TINYURL_API_TOKEN -Clear`.
TinyURL is still NOT called locally: local links are never shortened
and simulated messages use a simulated shortener. A real TinyURL test
needs a public HTTPS customer page (staging) and test mode.

## Troubleshooting: "Could not create the PDF"

The message ends with "Details for support: …". If it says "printing plugin
not loaded", stop the app and start it again; after a dependency update a
stale build cache can cause this (delete `.dart_tool\flutter_build`, then
run again). For any other detail, note it, try once more, and report it
together with the steps that caused it.
