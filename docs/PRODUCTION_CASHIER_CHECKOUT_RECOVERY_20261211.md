# Production cashier checkout recovery — 11 December 2026

## Findings

- Production logs show `cashier_checkout_draft_with_cash` returning HTTP 504 after about 125 seconds.
- PostgreSQL logs for that request show the stale reviewed-quote guard in `private.issue_cashier_mixed_invoice` raising SQLSTATE `40001` with “Prices, stock or classification changed; save and confirm again”. That code means serialization failure, so PostgREST repeatedly replayed the unchanged stale request (207 logged rejections over about four minutes) until the gateway timeout.
- The operation was rejected before invoice posting or collection. At inspection, the invoice-posting, cashier payment-part, sale-payment-event, and invoice ledgers contained no records for this attempt; the server logs show no committed checkout result. No production payment was replayed or created during this investigation.
- The following checkout-state reads returned HTTP 200. The saved reviewed cashier draft remains in the database; the uncertain client request was not represented as an issued invoice.

## Repair

- Added `20261211133500_cashier_stale_quote_conflict_is_not_retryable.sql`. It changes only this reviewed quote conflict from `40001` to `55000`, a definitive non-retryable business conflict. It verifies the expected function source before applying the replacement and fails closed if the function has drifted.
- Applied the migration to Production and verified that the expected `55000` guard is present and the old `40001` guard is absent.
- Added an explicit reconciliation action to the compact cashier payment dialog. It uses the original issue/payment request IDs, queries the server’s idempotent checkout-status RPC first, and only replays the immutable request if the server proves it was not committed.

## Verification

- Applied the migration to the local Supabase Docker database and verified the function body there.
- `npm test` in `test/database`: 165 isolated database scenarios passed, including an actual stale service quote rejection with SQLSTATE `55000`, no invoice posting, and no payment part.
- `flutter test test/cashier_checkout_test.dart`: 44 UI tests passed, including compact-dialog recovery after a lost acknowledgement and a stale quote; it verifies the exact same request is retried and no payment is recorded.
- No production payment or synthetic transaction was used. The production interface has not yet received the updated reconciliation button. Wrangler currently reports no active Cloudflare authentication, so Pages deployment requires the limited cashier-project authorization requested in the current review.

## Release note

Production database behavior is repaired. The front-end reconciliation control is implemented and tested locally, but the official cashier bundle still needs a Pages deployment and an authenticated browser refresh before the full recovery flow is available there. ETA configuration was not changed.
