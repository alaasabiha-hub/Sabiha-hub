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
