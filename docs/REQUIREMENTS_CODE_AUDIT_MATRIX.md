# Sabiha Hub — requirements-to-code audit matrix

**Working baseline: 2026-12-01.** This is a traceability register built from
the accepted requirements recorded in `PROJECT_HANDOFF.md`,
`docs/IMPLEMENTATION_STATUS.md`, `docs/STAGING.md`, the integrated acceptance
plan, and the decisions preserved in this project thread. The repository does
not contain one signed, versioned master specification; therefore this matrix
does not claim a complete line-by-line match to an unavailable source document.

Status definitions:

- **مكتمل برمجيًا ومختبر محليًا** — the stated bounded behavior has local code
  and test evidence. This does not imply full-module completion or live QA
  acceptance.
- **ناقص برمجيًا** — a specific source-code requirement is known to lack its
  required implementation.
- **لم يُدقق بعد** — no fresh, requirement-by-requirement source audit supports
  either completion or a coding-gap conclusion.
- **ينتظر اختبار القبول** — code evidence exists; the remaining check requires
  an authenticated owner/staff/customer session, hardware, or external setup.

| # | Accepted requirement | Status | Local evidence / next action |
|---:|---|---|---|
| 1 | Customer sign-in, profile, vehicles, and account self-service | مكتمل برمجيًا ومختبر محليًا | Server actor boundary rejects all staff profiles (including inactive/prepared) from customer identity; self-profile and vehicle mutations bind to the authenticated UUID; phone-change requests require a reauthenticated confirmed-email account and remain pending owner review, never treating email as proof of the new phone. Combined signup/session/profile/recovery Flutter suite **17/17** plus prior customer server-boundary PGlite suite **152/152**. Real mailbox/iPhone reset and ordinary-customer QA remain acceptance. |
| 2 | Customer service booking, appointment changes, availability, and duplicate/overlap prevention | مكتمل برمجيًا ومختبر محليًا | Source review confirms account/branch/service/date-bound slot responses and server-issued booking-attempt placement; the customer actor check now executes before existing booking retries and booking changes. Tests: `customer_booking_ui_test.dart`, `customer_booking_changes_test.dart`, plus PGlite actor-role regressions; integrated customer/owner QA remains. |
| 3 | Product catalogue, persistent cart, store checkout recovery, and order history | مكتمل برمجيًا ومختبر محليًا | Source review confirms per-account recovery UUID, server-side frozen payload, auth-scoped replay and local cart isolation. The server now rejects active/inactive staff from store checkout, delivery fulfillment, and retry reads before replay; local checkout tests and PGlite role-boundary cases pass. Full hosted order flow remains unaccepted. |
| 4 | Product-only delivery zones, branch fees, address selection, and fulfillment lifecycle | مكتمل برمجيًا ومختبر محليًا | PGlite checks branch-local zone fees, cross-branch-zone rejection, service-item rejection and delivery transitions; the customer identity boundary now also protects fulfillment placement/recovery, notifications, and saved-address rows. Focused delivery support tests **8/8**. Authenticated owner/customer acceptance remains. |
| 5 | Original booking reused by POS without creating a duplicate booking or invoice | مكتمل برمجيًا ومختبر محليًا | PGlite queue/settlement/idempotency scenarios and cashier booking UI coverage. |
| 6 | Existing-booking cash collection requires explicit branch booking capability and correct shift capability | مكتمل برمجيًا ومختبر محليًا | PGlite permission scenarios; no hosted QA change in this session. |
| 7 | Six-digit PIN-only entry, server-resolved worker, lockout, device pairing, and permission isolation | ينتظر اختبار القبول | Local keypad/PIN contract tests exist; owner re-pairing and real QA PIN acceptance remain in the unified plan. |
| 8 | POS sale, split/partial tender, cash drawer reconciliation, shift close, refund/cancel, and receipt integration | ينتظر اختبار القبول | Source trace covers cashier branch-filtered queues, server-sourced invoice options, partial/split collection and refund routes, post-commit receipt claim, server totals before close, variance reason validation and owner-only approval. Focused shift/POS Flutter suites **34/34** plus prior PGlite settlement/refund, branch/permission, idempotent close and single-approval evidence. Remaining checks need authorized cashier+owner QA and actual receipt/till readback; no payment was made. |
| 9 | Booking invoice add-ons, discount approval, loyalty redemption, tax/price snapshot, stock, commissions, and reversal consistency | مكتمل برمجيًا ومختبر محليًا | Local database and UI contracts cover original invoice lines and return/idempotency paths; full acceptance remains. |
| 10 | Card-terminal collection/refund | ينتظر اختبار القبول | Code is deliberately non-live and requires an approved terminal/provider configuration; no real payment is authorized. |
| 11 | Loyalty earning for app and reception customers, one-use approved redemption, reversals, and account claim | مكتمل برمجيًا ومختبر محليًا | Local earning/redemption/consent/return tests; owner/customer in-person identity and claim acceptance remain. |
| 12 | Employee dashboard self-scope, bilingual layout, task, attendance, pay, commission, and review panels | مكتمل برمجيًا ومختبر محليًا | `get_my_staff_dashboard()` accepts no target worker id and returns self-only booking/work/payroll/reviews; `StaffStartupGuard` rechecks Auth identity, active profile, role and capability fingerprint on identity changes and every 45 seconds. Dashboard hides owner areas and gates cashier/discount controls on explicit per-person grants. Focused UI/session tests **10/10**. Employee/owner hosted acceptance remains. |
| 13 | Employee administration, explicit per-person permissions, attendance, shifts, payroll, commission, payouts, and branch allocation | مكتمل برمجيًا ومختبر محليًا | Source audit covers invitation without client-chosen password, per-person capability controls (manager role grants nothing by default), branch access, employment/salary, PIN/MFA gates, attendance, planned shifts, frozen commission evidence, owner-reviewed payroll, payout ledger and branch allocation overrides. Local Flutter employee-admin/HR/commission/export tests **37/37**; PGlite integration covers actual-minute branch allocation, audited owner override, singular totals, approved payout caps/idempotency, and finance inclusion. Hosted employee/owner acceptance remains separately pending. |
| 14 | PIN booking-management grant follows linked staff permission and matching branch membership | مكتمل برمجيًا ومختبر محليًا | Server validation plus employee-admin UI regression; focused Flutter suite **17/17**. |
| 15 | Inventory receiving, partial receipt, branch-specific cost, FIFO/COGS, supplier settlement, and credit-note return | مكتمل برمجيًا ومختبر محليًا | PGlite and inventory/report test evidence is recorded; whole stock purchasing module remains unscored. |
| 16 | Service material usage, unknown-cost handling, profit coverage, expense/payroll inclusion | مكتمل برمجيًا ومختبر محليًا | Source trace covers branch-owner recipe management, snapshot at work start, exactly-once material issue on completed service (including original bookings/add-ons), branch FIFO valuation, visible unknown/unconfigured cost, and finance blockers. UI recipe/service-work/finance tests **48/48**; PGlite validates configured and unconfigured costs, exact stock deduction, unknown cost, return behavior and profit arithmetic. Physical stock and populated QA acceptance remain external. |
| 17 | Owner finance reports, expense schedules, liabilities, cash-flow forecasts, and fraud review | مكتمل برمجيًا ومختبر محليًا | Source trace covers owner-gated finance RPCs, branch/date windows, finance report/PDF/XLSX, scheduled expenses and stop controls, append-only financial review cases/decisions, cash-flow 7/30/90-day horizons, owner-attested balances, sparse-history fail-closed forecast, liability timing labels, and local What-if. Finance/cash-flow/review/export Flutter suites **26/26**; PGlite synthetic finance, forecast, fraud, liabilities and branch-isolation scenarios pass. Read-only owner QA Business Insights displayed the existing EGP 180 invoice and cash event, one booking, zero completed bookings and zero expenses; full finance workflows, forecasts and decisions still need grouped owner QA acceptance. |
| 18 | Free owner assistant: evidence-grounded analysis, daily summary, what-if, inventory/staffing, and suspicious-event review | مكتمل برمجيًا ومختبر محليًا | Full route trace confirms fresh Auth plus current owner-gated, selected-branch RPC evidence, strict evidence/source validation, sparse-history fail-closed forecasts, bounded free templates, and no paid provider or privileged action. Flutter **32/32**, Deno **49/49** historical plus **41/41** latest advisor/template tests. In live QA, employee evidence rendered after the volatility fix; after the CORS-origin correction, invoice totals returned EGP 180 from one invoice, while the activity summary rendered `missing_data` with explicit limits and no invented profit. Deeper cash-flow/what-if topics and owner decisions remain acceptance. No paid model/provider or record mutation was used. |
| 19 | Campaign drafts/scheduling/audience/coupons, deduplicated queue, retries, delivery outcomes, consent | مكتمل برمجيًا ومختبر محليًا | Source trace covers owner-only authoring, branch-local schedule clock, preview, coupon/offer eligibility, unique campaign/run/recipient/device-attempt keys, consent-filtered dispatcher and audited retry requiring fully confirmed failed attempts with no prior delivery. Owner/coupon/inbox/media Flutter suites **46/46**; latest full local PGlite suite passed **153/153**. Live provider delivery and scheduler remain acceptance only; no real campaign was sent. |
| 20 | Customer and staff notifications, opt-out, expiry reminders, realtime/read receipts | مكتمل برمجيًا ومختبر محليًا | Source and route trace confirms distinct customer/staff audiences, active-session gates, customer opt-out at dispatcher, bounded inbox/read state and notification settings; server prevents staff identities using customer preference/token routes. Customer/staff notification UI and policy tests are included in the **46/46** focused campaign/notification pass; expiry/scheduler/device delivery remains external acceptance. |
| 21 | A4/receipt printing, Arabic PDF fonts, invoice and inspection QR | ينتظر اختبار القبول | Paper acceptance is complete for Star TSP100III using 80 mm stock/72 mm printable width: Arabic and English existing-invoice copies were scanned by the owner’s iPhone and opened the correct secured QA invoice. No more paper tasks are allowed until opening. Local PDF/QR tests pass; remaining 58 mm, A4 and other-device checks use PDF/raster/bridge simulation or wait for other devices. |
| 22 | Vehicle intake, before/after evidence, customer acknowledgement, VIP and Walk-in quality steps | ينتظر اختبار القبول | Local schema/UI/service-gate tests exist; approved inspection-gallery reads now distinguish customers from staff while preserving assigned staff visibility, including Walk-in rows with no linked booking/customer. Actual photo/signature, safety blocking and device capture remain. |
| 23 | Branch-scoped reads/writes, owner branch switching, cross-branch isolation across every module | مكتمل برمجيًا ومختبر محليًا | Unified PGlite role matrix now verifies manager/employee branch membership, explicit cashier/inventory/finance/price grants, foreign-branch booking and owner-report denial, inventory RLS, no foreign staff-membership reads, catalog write isolation, and owner report totals switching between two synthetic branches; broader focused branch UI tests **15/15** pass. Real Auth sessions and full multi-device QA remain acceptance. |
| 24 | Complaints, warranty case lifecycle, assignment, owner review, and customer status | مكتمل برمجيًا ومختبر محليًا | Source audit covers customer-owned booking/order validation, retry IDs and limits, completed-service/active-invoice warranty eligibility, append-only status events, internal-note RLS, branch-scoped manager and assigned-worker permissions, private attachment policy, and assignment directory. Fixed the UI edit affordance so only owner/manager or the assigned employee on a complaint sees it; employee warranty edits remain hidden and server-denied. Customer-care suite **5/5**; existing customer-auth PGlite boundary scenarios previously passed. Authenticated owner/manager/customer QA remains. |
| 25 | Recruitment from application to employee, optional CV, quarantine, malware scan and download restrictions | ينتظر اختبار القبول | Code/contract tests exist; ClamAV endpoint/TLS and synthetic clean/infected QA run are external prerequisites. |
| 26 | Offline emergency reception and safe idempotent sync after reconnect/restart | مكتمل برمجيًا ومختبر محليًا | Source trace covers actor-bound encrypted local journal, AES-GCM + PBKDF2 unlock, durable pre-dispatch uncertainty fence, exact UUID/payload replay, ordered sync stopping at conflicts, receipt verification, no discard after dispatch, and auth-change lock/clear. Emergency, vault, Walk-in, registration-close, and recovery replay suites **71/71**. Fresh restart/network/device acceptance remains. |
| 27 | Encrypted backup, retention, metadata-preserving restore, and health validation | ينتظر اختبار القبول | Synthetic local tests exist; two-stack Docker restore and scheduler/recovery drill remain. |
| 28 | Company/fleet accounts, vehicles, configurable contracts/prices, consolidated billing, receivables and collections | مكتمل برمجيًا ومختبر محليًا | Current source covers owner terms, branch/service contract-price snapshots, cashier contract/vehicle binding, contract-priced quote adoption, canonical invoice revalidation and immutable invoice/booking snapshots, credit receivables, immediate and partial/full settlement, periodic statements, reviewed transfer evidence, overdue/limit alert preparation, exports and owner AI/report context. Fixed a client/server capability mismatch: the binding RPC returns `invoice_issue_ready=true` with `cashier_fleet_reviewed_quote_v1`, while the client previously rejected it because it expected `false` and only accepted the ordinary quote kind. The client now validates the quote and applies it to the current cart; final issuance still rechecks contract terms server-side, credit limits remain owner-only, and credit settlement stays on its dedicated ledger. Local evidence: fleet/cashier + receipt PDF/bridge suites **80/80**; isolated migration/integration **161/161**, including canonical 225 EGP contract invoice, no up-front credit payment, partial 100 EGP and final 125 EGP settlement exactly once, account statement, retries and branch/security checks. A live owner-created QA contract, owner/cashier role workflow, and actual account export acceptance remain pending; no live invoice or settlement was created in this session. |

### Out-of-matrix scope reconciliation — historical checkpoint 2026-11-29

The then-current **27** rows did not cover the accepted company/fleet
commercial lifecycle recorded in `PROJECT_HANDOFF.md`. Row **28** was added
after checking the contract migrations, so the register then had **28 groups:
20 locally evidenced, 7 waiting for acceptance/external setup, and 1 confirmed
programming gap**. The current 2026-12-01 reconciliation is **28 groups: 21
locally evidenced, 7 waiting for acceptance/external setup, and no confirmed
programming gap in this bounded register**. No unaudited row remains in this bounded
register. This is not certification against a signed master specification;
none is present in the repository. The owner has now explicitly specified
that company/branch/service pricing, discount, dates, payment terms, billing
cycle, credit limit and due days are owner-configurable; VAT remains the
branch's approved policy and ETA stays independent. The row-28 programming gap
was closed and tested locally in the 2026-12-01 checkpoint; live QA acceptance
remains. This bounded register is not a substitute for device/owner acceptance
or a signed master specification.

## This-session audit delta

- Continued the route-to-data audit through customer sign-in, profile, vehicle
  management, booking selection, and store checkout recovery. Login now checks
  that the authenticated account still matches the user whose staff/customer
  profile was queried before routing or signing out. Profile gateway calls are
  bound to the account that opened the page; profile state is cleared and
  reloaded on account changes, and stale async results cannot update it.
  Vehicle-list results and edits are tied to the verified customer and discard
  responses after account changes. The existing vehicle RLS remains the final
  ownership boundary. Booking slot responses are bound to the current account,
  branch, service, and date. Store recovery now rechecks the customer and
  recovery instance after the awaited local-cart merge write, preventing an old
  account's basket from reappearing after a switch.
- Verification: customer profile/session, booking, cart, and checkout-scope
  Flutter tests **52/52**; focused analyzer clean; `git diff --check` clean.
  No hosted QA, production, customer account, order, or financial data was
  touched. The manual two-customer session-switch check remains in final QA.
- Rechecked PIN booking-management issuance in `lib/employee_admin.dart` against
  the database contract. The server already required linked-profile branch
  membership, but the owner UI only checked active state and permission flags.
  The UI now disables the action unless the linked profile includes the
  operational worker's branch; no server authorization was weakened or
  replaced.
- Verification: employee-admin Flutter tests **17/17**, focused analyzer clean,
  and tracked-file `git diff --check` clean. No hosted QA or production data
  was read or changed.
- At that audit checkpoint: **27 grouped requirements**
  registered; **19** have bounded local implementation/test evidence, **7**
  are explicitly waiting on acceptance or external setup, and **1** remains
  unaudited as whole requirements. One signup identity-continuity gap was
  fixed; no newly confirmed coding omission from the reviewed slices remains
  open. This count is not a declaration that all project requirements are
  complete; it records the current evidence boundary.
- At that checkpoint, whole-project programming hours remained **unestimated**. The audited evidence
  is insufficient for a defensible sum. Customer account recovery/self-service
  remains unaudited as a whole, and rows 8–10 still require complete source and
  acceptance review. Next source review proceeds to assistant, marketing and
  notifications, then customer care, branch isolation and emergency reception.

### Employee dashboard session boundary — 2026-11-28

- Audited the direct `/staff-home` route, self-scoped dashboard RPC caller,
  dashboard refresh behavior, explicit capability display, and logout path.
  Found that the direct-route guard validated only on initial entry, while
  employee data refresh ran periodically. If Auth changed between refreshes,
  the existing role/dashboard widget could remain visible until the next
  polling cycle.
- The direct-route guard now revalidates immediately on every Supabase Auth
  state change, verifies that both the current Auth user and session still
  match the identity whose profile was queried, and re-reads active status and
  role/capabilities every 45 seconds so owner-side role revocation updates the
  route without an app update. A changed account or capability fingerprint
  also discards nested pages and rebuilds from the guarded route. Async results
  for a replaced session fail closed to staff login.
- Verification: staff-session guard plus employee dashboard widget tests
  **9/9**, focused analyzer clean, format check clean, and `git diff --check`
  clean. No QA/production session was opened. Final acceptance must switch
  employee A to employee B during profile verification, sign out while on the
  dashboard, and revoke a role/capability from the owner session to confirm
  stale panels disappear.
- This closes one identified session-boundary defect, not the full employee
  dashboard/HR module requirement; do not infer a project-wide completion
  percentage or aggregate programming estimate from this slice.

### Inactive employee versus customer route isolation — 2026-11-28

- Source trace of customer registration and the Auth profile trigger confirmed
  that each new Auth identity receives a `customers` row, including an
  employee prepared by recruitment but intentionally left inactive. Both
  customer login and `CustomerSessionGuard` previously rejected only an active
  staff profile, so an inactive/prepared employee could be routed into the
  customer UI despite not being eligible for employee access.
- Customer routing now treats the existence of any `staff_profiles` record as
  staff identity, regardless of active status, and signs out the local session
  before denying customer entry. The inactive account receives a support
  message. Customer push registration and first-run prompting now use the same
  fail-closed staff-profile check, so no staff device is attached to the
  customer audience. No password, profile, permission, or server policy was
  changed.
- Verification: customer session/profile/booking/cart/delivery focused tests
  **53/53**, employee route/dashboard tests **9/9**, focused analyzer clean,
  formatter clean, and `git diff --check` clean. No QA or production account
  was used. Final acceptance should confirm an inactive prepared employee
  cannot enter either app surface and that an unrelated customer still signs
  in normally. This finding leaves the customer and employee requirements
  unaudited as full modules pending the remaining route/API trace.

### Customer authorization at the database/server boundary — 2026-11-28

- A source trace found that Auth provisioning creates a `customers` row before
  staff lifecycle assignment, while several customer RPCs treated that row as
  sufficient authorization. Some self-service RLS branches also tested only
  the *active* staff role, which let an inactive employee identity fall back
  into a customer branch. Added `private.is_current_customer_actor()` and an
  assertion helper; both require a customer row and reject any linked staff
  profile, active or inactive. Restrictive policies compose with existing
  staff/branch policies, and guards now run before retry replay for customer
  booking, product checkout/fulfillment recovery, profile/phone changes,
  complaints, warranty requests, invoice/QR access, loyalty reads, order
  notices, saved addresses, and approved inspection galleries. Direct access
  to the guarded private booking/profile/complaint/warranty implementations
  was removed. A regression found during integration ensured null-customer
  Walk-in inspections remain visible to their assigned staff.
- Verification: the full isolated PGlite migration/integration suite passed
  **152/152** scenarios. It proves active and inactive staff are rejected by
  protected customer RPCs and customer-owned rows, ordinary customer access
  still succeeds, and pre-existing Walk-in/staff, cashier, and branch-payroll
  workflows remain intact. No Supabase project, QA credentials, production
  data, or external service was used.
- Remaining for this group: signup/email-verification and full customer
  account lifecycle have not yet been audited, so requirement 1 remains
  marked not fully audited. The final acceptance plan adds authenticated
  active/inactive staff versus ordinary-customer checks on QA; do not treat
  this local database suite as hosted acceptance.

### Customer audience, points and marketing authorization extension — 2026-11-28

- The continued role audit found additional SECURITY DEFINER routes whose
  checks treated a provisioned customer row as sufficient: service reward
  quotes and wallet reads, vehicle/service quote reads, review submission,
  product fulfillment quotes, coupon previews, product-ad claims/events/orders,
  linked offline points display consent, and marketing inbox actions. It also
  found direct RLS gaps in customer marketing preferences, customer-audience
  push tokens, and coupon redemption self-reads. Added pure-customer guards to
  those routes, restrictive policies that preserve the separate active-staff
  token audience and owner coupon-report access, and a shared inbox check that
  permits its owner pool while rejecting employee/manager fallback to customer
  identity.
- Verification: full isolated PGlite migration/integration suite **152/152**.
  Active and inactive staff are denied these customer surfaces, active staff
  retain staff-audience token access, ordinary customers retain preference and
  customer-token access, and existing owner inbox/finance flows pass. No hosted
  project or live delivery provider was used.
- Requirement 1 remains not fully audited because signup, email verification
  and the rest of the account lifecycle have not been traced end-to-end. The
  marketing/notification groups also remain unaudited as full modules; this
  change closes a cross-cutting authorization slice only.

### Customer signup identity continuity and cashier shift source audit — 2026-11-28

- The remaining signup/confirmation source slice found that successful signup
  and email OTP confirmation routed to the customer app without checking that
  the resulting Auth identity still matched the email and user UUID that began
  the flow. Added a fail-closed identity matcher, bind the expected UUID into
  the OTP route arguments, and verify the Auth response, active session and
  intended email before opening the customer app. This prevents an account
  switch during verification from opening another customer's session.
- Verification: new signup identity tests **4/4**, customer session guard
  tests **5/5**, focused analysis and format checks clean. Manual mailbox/OTP
  and account-switch acceptance remains external.
- The cashier shift screen source trace covered branch-filtered shift lists,
  server-calculated invoice options and shift totals, non-live tender/refund
  calls, payment-commit printing, difference validation, sealed close submit,
  and owner-only approval presentation. Verification: cashier shift UI,
  branch isolation, checkout UI suites **34/34**; the full isolated database
  suite remains **152/152**. The POS group remains open as a full acceptance
  group because owner/cashier account execution, physical receipt output, and
  the complete report/close readback have not been exercised on authorized QA.
- Matrix boundary: rows **1** and **8** are still not counted as fully closed
  groups. Row 1 still needs recovery/self-service lifecycle trace; row 8 still
  needs authorized end-to-end acceptance. No hosted Auth user, payment,
  printer, QA database, or production system was used.

### Employee administration and payroll requirements — 2026-11-28

- Traced the owner employee workspace, explicit capability controls, staff
  invitation/preparation, employment terms, PIN issue/reset and MFA gate,
  branch membership, attendance, planned shifts, owner payroll approval and
  payout export/reconciliation. The database integration evidence already
  covered actual attendance minutes and service-branch commissions, unpaid
  earnings remain unknown where evidence is missing, owner branch-allocation
  edits record a reason, and payout requests are immutable, capped and
  idempotent. Source inspection did not find a new gap in this group's
  declared scope.
- Verification this session: Flutter employee-admin/HR/service-commission/
  payroll-export tests **37/37**; prior full isolated PGlite suite **152/152**
  includes the payroll allocation, payout and permission scenarios. Focused
  analysis and diff checks are included with the final source pass.
- Row 13 is now counted as locally complete for its bounded programming
  contract. Owner/cashier/employee authenticated readback remains QA acceptance
  and does not reduce the remaining unaudited-group count until performed.

### Service materials, cost coverage and finance linkage — 2026-11-28

- Traced owner branch recipe setup through immutable work-start snapshot,
  service completion/material movement, FIFO cost coverage, booking add-ons,
  service return handling, and owner profit blockers. Material recipes are
  branch-local and use whole tracked base units; unknown purchase cost and
  legacy/unconfigured service use remain unknown and prevent a confirmed net
  profit rather than being treated as zero. Completed service materials are
  retained as consumed after refund/cancel and are not falsely restocked.
- Verification this session: service-work, recipe/inventory and finance UI
  suites **48/48**; prior isolated PGlite suite **152/152** covers one-time
  issue, branch isolation, unknown-cost truth, refund treatment and payroll /
  expense profit arithmetic. No hosted stock was changed.
- Row 16 is now counted locally complete for its bounded programming contract.
  Remaining physical inventory reconciliation and authenticated owner report
  acceptance are classified separately.

### Owner finance reports, cash flow and transaction review — 2026-11-28

- Traced the owner finance dashboard data path and exports to branch/date
  guarded server functions, confirmed the cash-flow panel consumes only the
  selected branch forecast and keeps unknown-timing obligations separate,
  and verified What-if is an in-memory review aid. The forecast includes
  7/30/90-day horizons but refuses the run-rate estimate when history or an
  owner-attested balance is insufficient. Transaction signals remain owner-
  reviewed, append-only, branch-scoped and explicitly described as indicators,
  not proof of misconduct. Expense recurrence, dated liabilities, supplier
  settlements and payroll timing are not silently turned into paid cash.
- Verification this session: finance/cash-flow/review/What-if/PDF/XLSX UI
  tests **26/26**; the existing local PGlite suite **152/152** includes
  branch-scoped review decisions, suspicious-signal thresholds, sparse-data
  forecast, commitments, payroll, supplier balances and expense reconciliation.
  No hosted financial data or real payment was used.
- Row 17 is now counted locally complete for the bounded programming contract.
  Populated owner-session reconciliation on QA remains acceptance.

### Owner assistant, employee dashboard, campaigns and notification source audit — 2026-11-28

- Audited the assistant from dashboard through Edge handler, evidence RPCs and
  statistical/template engine. The handler validates current Auth, owner role,
  active branch scope, provenance, numeric bounds and data sufficiency. It
  exposes review-only suggestions and What-if calculations; paid providers,
  campaign dispatch, payroll/price/permission changes and other high-impact
  execution paths remain unavailable. Weekly forecasts use complete historical
  samples and withhold projections when volume is sparse.
- Audited the employee portal UI, direct-route guard and `get_my_staff_dashboard()`.
  The database function takes no user-supplied employee id, checks active
  employee/manager profile, and returns `self_only` data; the route guard checks
  live Auth identity and active role/grants and clears the route on account or
  capability changes. Explicit permissions gate cashier/discount actions; the
  dashboard test confirms manager role alone grants neither.
- Audited campaign authoring, scheduling, audience preview, dispatcher gates,
  consent filtering, uniqueness, outcomes and safe retry. A retry requires all
  device attempts to be confirmed transient failures and rejects any accepted,
  opened or in-app delivery. Notification review covered distinct staff and
  customer audiences, opt-out, inbox/read state and token registration. No
  external provider was called and no campaign was sent.
- Verification this session: assistant Flutter **32/32**, assistant Edge and
  statistics Deno **49/49**, employee dashboard/session Flutter **10/10**, and
  campaign/notification Flutter **46/46**. One initial test invocation named
  three nonexistent employee test files; the corrected existing suite passed
  10/10. No source change was required in these four bounded groups.
- Rows 12, 18, 19 and 20 now have bounded local evidence. The running matrix
  count is **27 total; 17 locally evidenced, 6 waiting for acceptance/external
  setup, 4 not audited as whole groups**. Hosted account acceptance, real
  delivery configuration and device checks remain in the single final plan.

### Offline emergency reception and recovery replay source audit — 2026-11-28

- Traced the local emergency journal, app/auth lifecycle, sync and matching
  server receipt boundaries. Draft contents stay in an actor-keyed encrypted
  local store; unlock derives an AES key with PBKDF2, and auth changes lock the
  key and clear rendered rows. Once dispatch begins, a durable state fence
  retains uncertainty and exact request identifiers/payloads; retries probe
  current server authority, verify the receipt, sync in creation order, stop on
  conflict and never erase an uncertain request. Restart/reopen and request
  recovery code exists, while device/offline acceptance remains separate.
- Verification this session: emergency screen, encrypted vault, Walk-in
  handoff, offline registration/close, visit-recovery and owner replay Flutter
  suites **71/71**. No server was contacted or real reception recorded.
- Row 26 now has bounded local evidence. Authenticated branch isolation,
  customer-care server lifecycle, customer recovery mailbox, POS end-to-end,
  and cross-module branch isolation remain in their respective open groups.
- Updated total: **27 groups; 17 locally evidenced, 6 awaiting acceptance or
  external setup, 4 still not audited end-to-end**. Full-project programming
  hours remain unestimated until those four group audits identify concrete gaps.

### Customer complaint and warranty lifecycle permission pass — 2026-11-28

- Traced customer case creation and idempotency, booking/order ownership,
  completed-service receipt requirement for warranty, status transitions,
  append-only case events, internal-note visibility, branch manager scope,
  assigned-worker scope, customer-private attachment reads/uploads, and
  directory field minimization. Found a UI mismatch: every non-customer staff
  account saw the edit action, although the server only accepts owner/manager
  for warranty and only the assigned worker for a complaint. The UI now hides
  actions unless the current role and assignment match the server contract.
- Verification: focused customer-care suite **5/5** (including the new role /
  assignment visibility regression); server authorization remains enforced and
  no request was issued by the visibility helper. QA owner/manager/assigned
  employee/customer lifecycle acceptance remains on the unified plan.
- Row 24 now has bounded local implementation/test evidence. Matrix count is
  **27 total; 18 locally evidenced, 7 awaiting acceptance or external setup,
  2 not audited end-to-end**.

### POS requirements promoted from source review to acceptance queue — 2026-11-28

- The original-booking invoice/line pathways and cashier shifts were traced
  through existing-visit reuse, partial/mixed collection, payment confirmation,
  refunds/cancellations, committed-payment print claims, server reconciliation,
  counted-cash variance notes and owner approval. Existing code and tests
  exercise these without a live card processor or real cash collection.
- Verification: the earlier focused cashier shift/checkout/widget group passed
  **34/34**, while the isolated database scenarios already cover exact-once
  settlement/refunds and sealed shift close. As there is no authorized owner /
  cashier QA session or receipt device readback in this session, row 8 is now
  explicitly `waiting acceptance` rather than “not audited.”
- Row 23 received a fresh bounded source review and **15/15** branch-selection,
  selected-branch response, branch clock and cashier shift UI tests. The common
  membership guard and sample RPCs were checked; a cross-module signed-in
  database test matrix has not been run. The group remains not fully audited.
- Updated total: **27 groups; 18 locally evidenced, 7 waiting acceptance or
  external setup, 2 not audited end-to-end**.

### Customer account self-service and recovery trace — 2026-11-28

- Finished the remaining row 1 code trace through customer signup/OTP identity
  binding, current-session route protection, profile load/save and auth-name
  update, vehicle list/create/update/delete, phone-change request/status,
  reauthentication, and the QA-only password recovery redirect. Profile and
  vehicle writes use the verified customer identity; the server-side customer
  actor check blocks staff fall-through before reads or writes. A new phone is
  never applied directly: the former phone and loyalty identity remain while
  the owner reviews the request.
- Verification this session: combined signup identity, session guard, profile,
  QA recovery configuration and secure recovery link suite **17/17**; the
  profile gateway/recovery config subset independently passed **7/7**;
  earlier full isolated customer actor-boundary PGlite suite **152/152**.
  Manual inbox, actual password reset on iPhone, vehicle CRUD under an
  authenticated ordinary QA customer, and owner-reviewed phone change remain
  acceptance items; no account or phone was modified on hosted QA.
- Row 1 is locally complete for its stated bounded programming contract. At
  that earlier checkpoint the count was **27 total; 19 locally evidenced, 7 waiting acceptance or
  external setup, 1 not audited end-to-end**. The remaining unaudited group is
  the comprehensive cross-module branch-isolation matrix.

### Final grouped branch-isolation audit — 2026-11-28

- Added and ran one authenticated-role PGlite matrix with two synthetic
  branches, one branch-limited manager, and one branch-limited employee. It
  checked scoped cashier booking access; separate cashier, inventory, finance,
  and price-edit branch grants; denied access to the foreign branch; inventory
  row-level filtering; confirmed every public table with a `branch_id` has RLS;
  staff-membership privacy; blocked foreign catalog edits;
  owner-only financial access; and owner report totals after switching the
  selected branch. No source authorization gap was found in these traces.
- Verification: all migrations replayed in an isolated in-memory database and
  **153/153** integration scenarios passed. The existing branch-selection UI
  test group remains **15/15**. PGlite uses synthetic Auth claims and does not
  replace hosted Supabase Auth, Realtime, or device acceptance.
- Reviewed the seven remaining acceptance groups: **#7 cashier PIN/device
  pairing, #8 POS/shift closure, #10 card terminal, #21 printing/QR, #22
  vehicle inspection/VIP, #25 recruitment malware scanning, and #27 backup/
  restore**. The current matrix/plan records code evidence for each and no
  remaining code task that can be completed without the listed owner session,
  provider setup, Docker/service environment, or physical hardware. Acceptance
  findings may reopen a specific defect; this is not a claim that the live
  project has passed acceptance.
- Latest matrix count: **27 grouped requirements; 20 locally evidenced, 7
  waiting for acceptance/external setup, 0 currently unaudited**. The matrix
  remains bounded to the accepted requirements captured in this repository;
  there is no signed master specification to certify beyond it.
