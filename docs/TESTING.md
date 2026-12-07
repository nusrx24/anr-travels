# Testing ANR Travels

## 1. Automated tests (run these after every change)

Open **PowerShell** and run:

```powershell
cd "C:\Users\Nusair\Desktop\web\bus booking eravur\anr_travels\functions"
npm test
```

This builds the Functions, runs the pure validation tests, then starts a
**separate, temporary** Firestore emulator on port 8185 and runs the
transaction and security-rule tests against it. It never touches your
working emulator data on port 8085, so it is safe to run while the app is
running. Expect: `pass` for every test and `Script exited successfully`.

Flutter checks:

```powershell
cd "C:\Users\Nusair\Desktop\web\bus booking eravur\anr_travels"
flutter analyze
flutter test
```

Expect `No issues found!` and `All tests passed!`.

## 2. Start the app for manual testing

Window 1 (emulators, keeps your test data between runs):

```powershell
cd "C:\Users\Nusair\Desktop\web\bus booking eravur\anr_travels"
cd functions; npm run build; cd ..
firebase.cmd emulators:start --project demo-anr-travels --only "auth,firestore,functions" --import .\emulator-backup --export-on-exit .\emulator-backup
```

Window 2 (app in Chrome):

```powershell
cd "C:\Users\Nusair\Desktop\web\bus booking eravur\anr_travels"
flutter run -d chrome --web-port=7357 --dart-define=USE_FIREBASE_EMULATORS=true
```

If the app is already running, press `R` (capital) in window 2 to restart
it with the new code. Stop the emulators with `Ctrl+C` in window 1 so your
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
- [ ] Open the cancelled booking → "Record refund returned" → record it.
      The card shows "Refunded … on …". The new passenger's seats are still
      grey/locked and their booking is unchanged.
- [ ] The cancelled booking still shows the original amount received and its
      payment history.
- [ ] Cancel an **advance-paid** booking: the refund due equals only the
      advance, not the full fare.
- [ ] Cancel an **unpaid** booking: "No refund needed (nothing was paid)" and
      no refund button.

**Restrictions**
- [ ] On a trip whose departure has passed: no booking form; the reason is
      shown; "Cancel booking" is disabled with "Cancellation closed: …".
- [ ] A cancelled booking cannot receive payments (the reason is shown).

**Sri Lankan time**
- [ ] Change Windows' time zone (Settings → Time & language → Date & time →
      Time zone) to e.g. London, restart the app. Departure times and
      payment times are unchanged. Change it back afterwards.
