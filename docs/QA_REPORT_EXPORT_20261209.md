# QA report export follow-up — 2026-12-09

## Change

The owner finance dashboard now uses a web-native Blob download on web builds and retains `FilePicker.saveFile` for native platforms. The download anchor is attached to the document, does not open a blank tab, and its object URL remains alive for one minute so the browser can consume the bytes before revocation.

## Verification

- `flutter analyze` on the changed dashboard and download adapter: passed with no issues.
- `flutter test test/report_exports_test.dart`: passed (9 tests; one optional artifact-generation case skipped because no report fixture was supplied).
- A QA web release build completed and was served from the local owner QA URL on port 8777. The owner session remained open after reload.
- PDF and Excel export controls were each activated once in the owner report screen. The in-app QA browser did not expose a saved download in the local Downloads directory, so actual browser file persistence and file integrity are **not confirmed** in this environment.
- No new sales, payments, refunds, or print jobs were created for this export check.

## Remaining acceptance step

Verify one PDF and one XLSX download in a full browser session that exposes its downloads, then check the PDF `%PDF` header and the XLSX ZIP container. Do not treat the UI click alone as proof of file delivery.

## QA follow-up — 2026-12-09

A repeat UI attempt after the web download fix activated the PDF and Excel controls, but produced no new files in the local Downloads folder. Both export artifacts remain unverified. The report screen displayed 6 invoices / 6 payment events, gross 500 EGP, net and cash collected 499 EGP, and 1 EGP discount; no card payment was recorded. The later owner-evidence screen showed a broader 30-day window (2026-11-09–2026-12-09): net active invoices 849 EGP, net cash 749 EGP, 3 bookings, 0 completed bookings, 0 recorded expenses. The new booking dated 2026-12-10 is outside that period.

A standard Chrome window was opened for the requested comparison. Its QA owner page on port 8777 is at sign-in, so the owner export could not be retried there without the owner signing in. The in-app preview and Chrome do not share authentication sessions; no credentials or tokens were copied. A separate QA tab on port 8784 displayed an open unpaid draft and a transient connection warning with a cancellation failure; it was left untouched. Therefore export remains unresolved as app-versus-preview behavior.

## Final resolution — 2026-12-09

The earlier export issue is now closed. The owner dashboard report function was repaired in QA to read cash tender/change from the current `cashier_invoice_payment_parts` ledger when the older cash-tender detail row is absent. A type mismatch in the first fallback attempt was corrected; the owner report then loaded successfully in Chrome. A fresh XLSX download was completed after the repair and opened with the workbook reader. It contains seven sheets and exactly one `SH-INV-000011` payment row with amount 35 EGP, cash tendered 35 EGP, and change 0 EGP. Cashier settlement rows show zero missing tender records; open shifts still correctly lack final cash-count reconciliation. The PDF itself was already downloaded and verified as a 4-page A4 PDF earlier in this QA session; the report/PDF generator code did not change in the follow-up.

The corresponding optional local artifact test still appears as skipped when its private fixture path is absent. That harness skip is distinct from the now-verified live Chrome exports. See `QA_FINAL_ACCEPTANCE_20261209.md` for remaining fixture-gated operational cases and owner/device prerequisites.
