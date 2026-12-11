# Production cashier price and device diagnosis — 11 December 2026

## Findings from the published cashier

- The active device check was succeeding: `cashier_terminal_context` returned HTTP 200 repeatedly from the current cashier session between 18:00 and 18:07 UTC. No new pairing or device revocation was needed.
- The failed checkout was one HTTP 500 with PostgreSQL SQLSTATE `55000` and message `Prices, stock or classification changed; save and confirm again`. It was a stale reviewed-quote conflict, not a missing approved vehicle-class price and not a 403. The non-retryable SQLSTATE prevented PostgREST from replaying the same rejected request.
- Production currently has an active service with approved branch prices: Sedan 80 EGP and SUV 100 EGP. Direct cashier service sales are enabled for the main branch. The item is active and customer-published; the tax status is owner-attested `not_registered`, and ETA remains disabled.
- The exact JSON field that differed in the old reviewed quote cannot be recovered after the normal draft-save flow replaced that snapshot. Audit records retain the draft version and action, but not the full previous quote.

## Safe live recovery and verification

- Using the existing cashier session and normal cashier controls, the saved unpaid draft was re-saved. The server returned draft version 3, an approved quote for 100 EGP, `can_issue=true`, and `vehicle_pricing_ready=true`.
- The payment dialog then opened successfully and offered cash collection for 100 EGP. It was closed without confirming payment. No payment, invoice, or stock movement was created for this draft.
- A read-only check after the refresh found zero invoice postings, payment parts, sale events, and POS stock movements for that draft. Its approved price mapping and branch policy were not changed. No credentials, device pairing, permissions, tax settings, or ETA settings were changed.

## Isolated verification

- `flutter test test/cashier_checkout_test.dart test/cashier_invoice_draft_test.dart test/cashier_live_catalog_test.dart`: **103 tests passed**.
- `npm test` in `test/database` (PGlite synthetic fixtures): **165 database scenarios passed**. The suite verifies stale quote rejection without collection, direct service and product sales, cash received/change calculations, stock movement once, duplicate-request idempotency, and the sales/commission accounting paths. It makes no request to hosted Production.
- Both official Pages URLs returned HTTP 200, and the published cashier UI was opened in the authenticated browser session. This verifies published-device access and quote review, not a completed Production sale.

## Limits

- No Production payment was made. The remaining live step is an authorized cashier's confirmation on a real sale. This was deliberately not performed in Production.
- The isolated full-sale evidence is database integration plus cashier UI tests, not a single hosted QA UI-to-database transaction.
- The current fresh quote is ready for a cashier to review; it must still be reviewed and explicitly confirmed by an authorized operator before any financial operation.
