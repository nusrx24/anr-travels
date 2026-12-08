# Local acceptance checklist

Two parts: an automated rehearsal of a working day (repeatable, on
throwaway emulators) and a short manual pass in your own app.

## A. Automated rehearsal (`cd e2e; npm run acceptance`)

Runs on separate emulators (ports 9199 / 8186 / 5101); your working data
is never touched. Stops unless text messages are SIMULATED. Saves
`e2e/screenshots/acceptance-report.txt`, preview images
`preview-*.png` and an A5 `preview-print-confirmation.pdf`.

Last run: 2026-12-08, **all steps passed** (17 with the logo).

With the supplied logo (PowerShell, from `e2e`):
`$env:ACCEPTANCE_LOGO_FILE = (Resolve-Path ..\branding\anr_logo_settings.jpg).Path`
then `npm run acceptance`. The confirmation and receipts are also saved
as A5 PDFs and rendered back to images in colour and grayscale
(`preview-print-*-pdf.png` / `-pdf-bw.png`).

| # | Step | Result |
|---|---|---|
| 1 | Text messages are simulated | Pass |
| 2 | Owner opens two trips | Pass |
| 3 | Owner adds a coworker; coworker sets own password; only booking and payment permissions | Pass |
| 4 | Coworker books (incl. Tamil and Sinhala names) | Pass |
| 5 | Partial and full payments; overpayment refused | Pass |
| 6 | Coworker refused: cancel, refund, maintenance, reports | Pass |
| 7 | Owner cancels; seat released at once; rebooked by another passenger | Pass |
| 8 | Partial then full refund; the new booking untouched | Pass |
| 9 | Payments after departure and after arrival; cancelled booking refuses payment; booking after departure refused | Pass |
| 10 | One automatic simulated SMS per event, each with the private link; no approval | Pass |
| 11 | Customer links show current details after later changes | Pass |
| 12 | Cash report (Rs. 6,100 received: cash 3,100 / bank 3,000; Rs. 500 returned; net Rs. 5,600) and trip report reconcile with receipts | Pass |
| 13 | Maintenance pauses new bookings; existing booking kept; allowed again after return to service | Pass |
| 14 | Disabled coworker refused at once | Pass |
| 15 | SMS wording and length recorded | Pass |
| 16 | Preview screenshots and PDF saved | Pass |

Found and fixed during the rehearsal: a Tamil or Sinhala passenger name
alone made the confirmation SMS Unicode (4 parts); it is now left out of
the SMS when it is the only reason (it is on the customer page): 2 parts.

## B. Manual pass in your own app (about 15 minutes)

Start the emulators with Hosting and the app (PROJECT_STATUS.md, latest
section, or docs/TESTING.md §2 and §13).

- [ ] Owner: More → Settings: the ANR logo is shown under Logo; phone and
      address are empty (not supplied yet).
- [ ] Owner opens a trip; a coworker with "Create bookings" and "Record
      customer payments" books two seats.
- [ ] Booking details → Text messages → **Open test customer page**: the
      page shows ANR TRAVELS, the reference, CONFIRMED, date, departure,
      seats and Balance due.
- [ ] Record a partial payment, **Refresh** the page: "Partly paid",
      a payment line and **Print receipt …-P1** (PAYMENT RECEIPT).
- [ ] **Print or save confirmation**: says "This is not a payment receipt".
- [ ] Owner cancels the booking: the page shows CANCELLED, struck-through
      seats and the refund owed; the seats are bookable again at once.
- [ ] Record the refund: the page shows "Refunded in full".
- [ ] Reports → Cash movement for today matches the payments and refunds.
- [ ] Buses & Seats → Maintenance on a bus with a trip: new bookings on
      that trip are refused; return to service allows them again.
- [ ] Turn the coworker's access off: their next action is refused.
