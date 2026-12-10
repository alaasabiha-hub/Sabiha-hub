# QA SECURITY DEFINER review — updated 2026-12-10

Scope: the 31 public `SECURITY DEFINER` RPCs currently executable by the
`authenticated` role in the isolated hosted QA project. This is a point-in-time
manual review of catalog grants, definitions, caller checks, and the private
helpers they delegate to. It is not a production approval.

## Shared controls verified

- All 31 were checked individually in `pg_proc`; none is executable by
  `anon`. The exposed wrappers grant execution to `authenticated` only where
  the client workflow needs them.
- All 31 have a fixed search path (currently `pg_catalog` for exposed wrappers).
  Functions that must run with an empty
  path are configured with `search_path=""`; service-only and trigger
  functions were not included in the 30-user-callable warning set.
- The customer wrapper family calls
  `private.require_current_customer_actor()`, which resolves the signed-in
  identity to an active customer and rejects staff accounts. Object reads and
  writes additionally bind rows to `auth.uid()`.
- The cashier helper family calls `private.cashier_cart_actor(branch)`, which
  requires a live invoice session, branch access, an active branch, and a valid
  branch PIN session bound to the same Auth user. PIN tokens are hashed before
  lookup; cashier and manager PIN values are compared against stored hashes.
- No broad revoke was applied: several wrappers are required for the approved
  app workflows. Removing `authenticated` execution from all of them would
  break the application without improving checks inside their callers.

## Individual review

| RPC | Authorization and data boundary | Assessment |
|---|---|---|
| `accept_customer_booking_service_addon(uuid,text)` | Requires current customer; exact, unexpired quote hash; binds request, original invoice, order, booking, branch, and customer; prevents acceptance after payment or adjustment. | Scoped; one-time acceptance. |
| `apply_cashier_booking_invoice_discount(uuid,text,text,numeric,text,text)` | Requires Auth user, canonical original invoice, active cashier PIN session, and cashier limits or a single-use manager approval bound to actor, branch, invoice, cashier, amount, terms, and reason. Writes audit and immutable revision. | Scoped; no privilege bypass found. |
| `cashier_checkout_draft_with_cash(...)` | Public wrapper delegates to private checkout, which calls `cashier_cart_actor`, validates unique request IDs/tender/amount, and issues/collects atomically through private routines. | Scoped; idempotent request boundary. |
| `cashier_pin_discount_approval_roster(uuid)` | Requires Auth and `can_cashier_branch`; returns only active, unlocked, authorized approvers for that branch. | Scoped. |
| `cashier_pin_resume_context(uuid)` | Requires `auth.uid()`, a live invoice session, cashier permission for the requested branch, and a valid existing device-bound PIN session. It requires the opaque PIN token in the request header, hashes it for lookup, binds it to the same Auth user/worker/branch, and checks the session is unrevoked and not expired plus active worker/PIN records. It only extends an already-live session by the existing eight-hour window; it cannot mint or revive an expired/revoked PIN session. | Scoped sliding renewal; no anonymous or expired-session resume. |
| `cashier_terminal_context()` | Resolves terminal by `auth.uid()`, requires active non-revoked terminal and active cashier staff permission; returns terminal/branch settings, not credentials. | Scoped. |
| `change_customer_booking(uuid,uuid,text,date,time)` | Requires current customer; private routine locks and selects the booking by both ID and `customer_id=auth.uid()`, checks pending/unpaid/unassigned state and idempotent request payload. | Scoped. |
| `claim_customer_product_ad()` | Requires current customer and enabled in-app preference; selects active public/targeted ads and writes only that customer’s claim state. | Scoped. |
| `confirm_cashier_cash_payment_with_tender(...)` | Resolves invoice branch, requires `cashier_cart_actor`, delegates to private idempotent collection, and audits exact retries. | Scoped; duplicate replay is not a second collection. |
| `confirm_cashier_refund(...)` | Resolves invoice branch, requires `cashier_cart_actor`, delegates refund authorization/quote validation to private routine, and audits replay. | Scoped; refund remains permission-checked. |
| `confirm_cashier_terminal_payment(...)` | Resolves invoice branch, requires `cashier_cart_actor`, delegates terminal/reference/amount verification and idempotency to private routine. | Scoped. |
| `create_customer_complaint(uuid,uuid,uuid,text)` | Requires current customer; exactly one booking or order; private routine selects that record by `customer_id=auth.uid()`, caps details and daily requests. | Scoped. |
| `create_customer_warranty_request(uuid,uuid,text)` | Requires current customer profile; only caller-owned completed booking with active service receipt; bounded text and idempotent request. | Scoped. |
| `get_booking_branch_clock(uuid)` | Requires authenticated user and returns only the timezone/current local time for an active branch; no customer, financial, or staff data. | Low-sensitivity branch clock. Keep branch clock data non-confidential. |
| `get_cashier_checkout_request_status(uuid,uuid,uuid)` | Delegates to private status routine, which requires the current cashier actor and matches actor/branch/request IDs against both posting and payment rows. | Scoped to originating cashier. |
| `get_customer_booking_points_options(text)` | Requires current customer and verifies invoice’s order belongs to `auth.uid()`; returns only that customer’s eligible wallet buckets under current branch policy. | Scoped. |
| `get_customer_booking_service_addon_quote(uuid)` | Requires current customer; quote is bound to caller’s eligible booking/invoice and expires. | Scoped. |
| `get_owner_campaign_schedule_clock(uuid,timestamptz)` | Requires active owner profile; accepts only an active branch and returns branch timezone/time values. | Owner-only. |
| `get_public_customer_coupons()` | Requires `auth.uid()`; returns active, public, in-date coupon fields and applies target-customer filtering. No anonymous execution. | Scoped to signed-in users/public coupons. |
| `issue_cashier_booking_discount_approval(...)` | Requires active cashier PIN session; rejects unnecessary manager approval; requires a different active manager with branch approval permission; compares PIN hash, rate-limits failures/locks, binds approval to exact invoice/amount/reason, and issues one-time expiring approval. | Scoped; PIN is not stored in plaintext. |
| `list_customer_booking_service_addon_quotes(text)` | Requires current customer and proves invoice/order/booking canonical and caller-owned before returning quote metadata. | Scoped. |
| `place_customer_ad_product_order(uuid,uuid,text)` | Requires current customer; checks ad eligibility and request replay; locks product, validates active/public product and stock, then decrements stock transactionally. | Scoped; stock check is intended for customer-store ad orders. |
| `place_customer_product_order(jsonb,uuid,text)` | Requires current customer; validates cart size/quantities, one active branch, unique request/cart, active public products, and stock under row locks. | Scoped; customer-store stock policy is separate from cashier policy. |
| `place_customer_product_order(jsonb,uuid,text,text)` | Same customer/cart/branch/stock checks plus validates coupon and writes redemption for the caller’s order. Request replay must match cart and coupon. | Scoped. |
| `place_customer_service_booking(...)` | Wrapper requires current customer; private booking routine verifies caller’s customer profile and vehicle ownership, public branch service, authoritative server price, slot/capacity triggers, and idempotency. | Scoped. |
| `preview_customer_coupon(text,jsonb)` | Requires current customer and passes only `auth.uid()` to the coupon calculation helper; quote-only. | Scoped; no mutation. |
| `quote_customer_booking_invoice_discount(text,text,numeric)` | Requires active PIN session for the canonical original booking invoice; uses reviewed frozen terms and returns a quote/cashier-limit indicator only. | Scoped; quote-only. |
| `record_cashier_installment(...)` | Requires `cashier_cart_actor` for the invoice branch; private routine enforces tender/payment policy; duplicate request is audited and idempotent. | Scoped. |
| `record_customer_product_ad_event(uuid,text)` | Requires current customer; accepts only click/dismiss and updates only caller’s ad-state row. | Scoped. |
| `record_marketing_open(uuid)` | Requires current customer and locks the recipient row selected by `recipient_id` plus `customer_id=auth.uid()`. | Scoped. |
| `save_customer_profile(text,text,date)` | Wrapper requires current customer; private routine updates only `auth.uid()` profile and requires verified Auth phone ownership before changing phone. | Scoped. |

## Findings and disposition

- No anonymous execution or unpinned exposed search path was found in this
  31-function set. The current read-only catalog check found 31 authenticated
  callable `SECURITY DEFINER` functions, zero executable by `anon`, and fixed
  search paths on all. Nineteen contain a direct `auth.uid()` check and 28 call
  private helpers; remaining functions were reviewed individually above and
  use the documented caller/session contract. No permission regression was
  made.
- The Supabase linter warning remains because authenticated users may call
  these RPCs. It is a review signal, not proof of unauthenticated access. Keep
  each grant only while its client call site is required; re-review individually
  if a call site is retired or a function changes.
- A separate read-only check of the hosted Data API Settings UI on 2026-12-10
  showed `public` and `graphql_public` selected, with `private` unselected
  (2 of 3 schemas exposed). The private schema currently has 1,015 functions;
  PostgreSQL privilege checks show 14 `SECURITY DEFINER` functions executable
  by `anon` and 450 executable by `authenticated`, plus zero direct table
  grants in that schema to either role. Because `private` is not an exposed
  Data API schema, these private routines are not addressable through the
  current PostgREST API. Preserve that exclusion; do not add `private` to the
  exposed-schema list without a function-by-function grant and caller review.
  No grants or schema settings were changed.
- Leaked-password protection remains a separate Auth plan limitation; enabling
  it requires a paid plan in this project and was not attempted.
- A non-financial observation: `get_booking_branch_clock` exposes the active
  branch’s timezone/current local time to signed-in users. That is low
  sensitivity and supports public booking availability; it should not be
  extended to return private branch data.

## Evidence boundaries

Read-only catalog and function-definition queries were run against the isolated
QA project. The initial function/grant summary was rechecked on 2026-12-08 and
rechecked against the live QA catalog on 2026-12-10 after the cashier PIN
renewal migrations. The current read-only query returned 31 public
`SECURITY DEFINER` functions executable by `authenticated`, zero executable by
`anon`, zero authenticated-callable functions without a configured
`search_path`, and zero authenticated-callable functions with a non-fixed path.
The live definition of `cashier_pin_resume_context(uuid)` matches the sliding
renewal migration described above. No grants were changed during this review.
The Dashboard Data API schema selector was also visually checked: `public` and
`graphql_public` are exposed, while `private` is not. This matters because
PostgreSQL `EXECUTE` privilege counts for private helper functions alone do not
make them callable through PostgREST when their schema is not exposed.
This review did not execute test payments, refunds, PIN attempts, or booking
changes. The function list and grants should be rechecked after any integration
migration that changes these routines.
