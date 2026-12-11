# Production cashier checkout recovery — 11 December 2026

## Findings

- Production logs show `cashier_checkout_draft_with_cash` returning HTTP 504 after about 125 seconds.
- PostgreSQL logs show the stale reviewed-quote guard in `private.issue_cashier_mixed_invoice` raising SQLSTATE `40001` with “Prices, stock or classification changed; save and confirm again”. That code means serialization failure, so PostgREST repeatedly replayed the unchanged stale request: 1,147 logged rejections and two gateway 504 responses before the final review.
- The operation was rejected before invoice posting or collection. At inspection, the invoice-posting, cashier payment-part, sale-payment-event, and invoice ledgers contained no records for this attempt; the server logs show no committed checkout result. No production payment was replayed or created during this investigation.
- The following checkout-state reads returned HTTP 200. The saved reviewed cashier draft remains in the database; the uncertain client request was not represented as an issued invoice.

## Repair

- Added `20261211133500_cashier_stale_quote_conflict_is_not_retryable.sql`. It changes only this reviewed quote conflict from `40001` to `55000`, a definitive non-retryable business conflict. It verifies the expected function source before applying the replacement and fails closed if the function has drifted.
- Applied the migration to Production and verified that the expected `55000` guard is present and the old `40001` guard is absent.
- Added an explicit reconciliation action to the compact cashier payment dialog. It uses the original issue/payment request IDs, queries the server’s idempotent checkout-status RPC first, and only replays the immutable request if the server proves it was not committed.
- Deployed the updated cashier bundle to the existing Pages production project. Cloudflare reports deployment `6ccae129-1aad-4a0f-ad2d-8d0107a7c423` as successful on the production `main` environment.

## Verification

- Applied the migration to the local Supabase Docker database and verified the function body there.
- `npm test` in `test/database`: 165 isolated database scenarios passed, including an actual stale service quote rejection with SQLSTATE `55000`, no invoice posting, and no payment part.
- `flutter test test/cashier_checkout_test.dart`: 44 UI tests passed, including compact-dialog recovery after a lost acknowledgement and a stale quote; it verifies the exact same request is retried and no payment is recorded.
- Built the production cashier from the release candidate with `APP_ENV=production`, the Production Supabase URL, and `CASHIER_KIOSK_MODE=true`. The deployed `main.dart.js` and Flutter service worker SHA-256 values match the built files; the published JavaScript contains the reconciliation action.
- The Production draft-linked financial ledgers were checked read-only after the failure: 0 invoice postings, 0 cashier payment parts, 0 invoice rows, and 0 sale payment events. No payment was created or replayed for this incident.
- No production sale, payment, or synthetic transaction was used. The deployed interface contains the recovery control; an already-open page must refresh to load it.

## Release note

Production database behavior and the official cashier bundle are repaired. An already-open cashier tab may need a page refresh to fetch the deployed bundle; the retained order is saved server-side, and the failed attempt has no invoice or payment record. No sale was submitted during this repair. ETA configuration was not changed.
