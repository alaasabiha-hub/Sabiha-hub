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
