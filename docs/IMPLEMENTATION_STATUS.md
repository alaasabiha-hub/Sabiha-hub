# Current implementation checkpoint — verified QA receipt printing and continued acceptance — 2026-12-01

## Most recent operational QA check — 2026-12-01

- Fixed the cashier PIN error classification in isolated QA Edge Function
  `cashier-pin` version 13. Only a real terminal permission denial (`42501`)
  is reported as not approved; Auth expiry maps to 401 and PostgREST/database
  outages map to retryable 503 without changing device approval. The function
  remains JWT-protected (`verify_jwt=true`). Post-deploy metadata and source
  were checked. Local focused tests passed 2/2 and Deno Edge tests passed
  98/98. The owner still needs to verify PIN login and retained device pairing
  after browser close and OS restart; no PIN or re-pair operation was performed.
- Staged official Docker Desktop 4.101 for Intel in `~/Applications` after DMG
  checksum and Gatekeeper notarized Developer ID checks. No administrator
  access was used. The legally binding first-run service agreement is open,
  not accepted; the owner must confirm free-use eligibility and accept it
  personally before containers or the official ClamAV image are run.
- Isolated QA ref `aspijgoujajgyfgvdcav` was verified as `ACTIVE_HEALTHY` and
  distinct from production. The QA Data API is responding now: five consecutive
  read-only REST checks returned HTTP 200. Supabase logs confirm a genuine
  prior `PGRST003` pool-acquisition outage: 1,426 timeouts clustered on
  2026-11-30 from 10:00–14:59 UTC, followed by no such errors in the current
  log window. The logs do not establish the platform trigger, and restart
  persistence remains unverified.
- Current local cashier Web build on port 8768 displays the six-digit PIN
  screen. No PIN entry, device re-pair/revocation, sale, collection, refund, or
  printer job was performed. The log window has 25 cashier-PIN 200s, 3 403s,
  and 4 terminal-pairing 200s; that is route evidence, not device-restart
  acceptance.
- Fresh local checks: Flutter **1,233 passed / 13 gated skips / 0 failed**;
  PGlite **161/161**; local backup tests **21/21**; ClamAV bridge contract
  tests **4/4**. Deno 2.9.8 is available in the user-local directory. The 13
  skips still need real QA fixtures, authenticated role sessions, or a saved
  assistant diagnostic response.
- Docker/Colima/Lima, PostgreSQL tools, and ClamAV are not installed. The
  workstation is macOS 15.8.3 on Intel; `/usr/local` is system-owned and
  Homebrew installation there requires administrator authentication. No
  ownership or system permissions were changed. Docker-based integrated
  database/files restore, actual EICAR scanning, and scanner service startup
  remain unverified. No source-code defect was reproduced in this check.
- Physical printing remains accepted from the earlier iPhone QR test; no
  additional print jobs are allowed until opening.

## Physical QA receipt acceptance — SH-INV-000002 — 2026-12-01

- The existing paid QA invoice `SH-INV-000002` (35 EGP) was reprinted once in
  Arabic and once in English on the Star TSP100III, using its 80 mm roll and
  72 mm printable receipt template. No sale, payment, invoice edit, ETA request,
  or production change occurred. The customer-facing receipt and QR stayed on
  the same content-sized PDF/print path.
- Both direct print jobs were accepted by the local bridge/CUPS as jobs
  `Star_TSP100III-40` and `Star_TSP100III-41`; the queue was empty afterward.
  The owner then scanned both paper QR codes with an iPhone and confirmed each
  opened the correct invoice. QR links use the existing HTTPS QA invoice page
  `https://sabiha-hub-qa-invoices.pages.dev/`; the portal still enforces
  authenticated invoice authorization before revealing invoice details.
- Persisted per-device/branch settings remain Star queue `Star_TSP100III`,
  paper profile `80`, direct local printing enabled, and automatic printing
  enabled. The saved printer profile/configuration is local to this Mac; the
  bridge config is under `~/.config/sabiha-print-qa/` and the settings/job
  store under `~/.local/share/sabiha-print-qa/`. Pairing tokens are
  intentionally excluded from project documentation. The source keeps the
  shared invoice PDF/QR builder and the dynamic roll-size bridge behavior;
  there was no template change in this acceptance session.
- Physical printer access is now unavailable until project opening. Do not
  queue further paper jobs. Remaining print checks must use the PDF builder,
  preview, raster assertions, and mocked/local bridge tests only. Automatic
  print operation at opening still requires confirming the same locally
  installed bridge/driver and saved device settings on each deployed cashier.

## Fleet contract quote handoff — cashier UI correction — 2026-12-01

- Source audit found a contract-price handoff mismatch: the server returns
  `price_quote_ready=true` and `invoice_issue_ready=true` after binding the
  company and fleet vehicle, with a frozen
  `cashier_fleet_reviewed_quote_v1`. The client previously required the
  opposite invoice-ready flag and recognized only the ordinary cart quote, so
  it could reject a committed binding or keep payment blocked after the server
  calculated contract prices.
- The client now validates branch, company, vehicle, activation, quote type,
  tax policy, no-ETA boundary, frozen service lines, rate coverage and the
  withheld credit-limit field. It adopts the validated contract quote in the
  current ticket. Incomplete worker assignment can still show the reviewed
  contract price but cannot enable payment. The canonical issuer independently
  re-resolves contract terms; this does not issue an invoice, create a payment,
  grant credit, or bypass server authorization.
- Verification: fleet/cashier/PDF/print-bridge local tests **80/80**; isolated
  PGlite migration/integration **161/161**, including a synthetic 225 EGP
  contract invoice, zero-payment credit issue, 100 EGP partial and 125 EGP final
  settlement, statement/retry and authorization checks. Focused analyzer and
  formatter are clean. The full post-fix Flutter run is logged in
  `work/runtime/qa-full-flutter-regression-20261201-post-fleet-fix.log`.
- No hosted contract, sale, invoice, receivable, settlement or live cashier
  session was created in this change. Live owner/cashier contract acceptance
  remains in the unified plan.

## Continued QA acceptance — current session

- The owner/cashier work remains inside the isolated QA project; there were no
  writes to production. Remaining broad acceptance work is not claimed complete
  by this receipt sign-off. Continue automated/local verification across the
  cashier, customer, HR/payroll, inventory, fleet, finance, AI, marketing,
  permissions, branch isolation, backup, and emergency workflows. Any tests
  that require an authenticated customer/staff action, external delivery,
  Docker, or a missing physical device stay separately marked as blocked.

## Local regression and QA status — 2026-12-01

- Full Flutter regression after the fleet quote correction: **1,233 passed,
  13 skipped, 0 failed**
  (`work/runtime/qa-full-flutter-regression-20261201-post-fleet-fix.log`). The
  13 skipped fixture-gated tests require actual QA invoice/refund/reward PDFs,
  an isolated loopback owner/customer session, or a captured assistant
  diagnostic response; no test failed. The fleet/cashier/PDF/print-bridge
  focused pass was **80/80**. Flutter analysis across the modified source and
  tests found no issues; Dart format and `git diff --check` are clean.
- Local backup/archive/restore unit suites were rerun: **21/21 passed**. The
  isolated PGlite migration/integration suite most recently passed **161/161**,
  including synthetic fleet alert/idempotency checks. The Deno function suite
  most recently passed **96/96** with fake local settings and network disabled.
  These are local tests, not hosted payment, Docker restore, or provider
  acceptance.
- QA identity was checked by project reference and database host;
  `aspijgoujajgyfgvdcav` returned `ACTIVE_HEALTHY`, and a direct read-only
  database check succeeded. No PGRST003 appeared in the sampled last hour. The
  broader prior-day log sample still contained **38 gateway 504s** associated
  with PGRST003 paths, mainly cashier terminal-context and staff-profile reads.
  Separate 42501 denials were also observed on cashier context paths. These
  observations do not prove the intermittent connection or PIN issue is
  permanently fixed; a fresh authorized cashier session/restart check remains
  acceptance work. No grants or RLS policies were loosened.
- Physical print acceptance is complete only for the tested Star TSP100III,
  80 mm stock/72 mm content, Arabic and English, existing invoice
  `SH-INV-000002`; the owner scanned both paper QR codes and confirmed the
  correct secured QA invoice opened. This supersedes earlier printer-deferral
  text. No more physical printer jobs are permitted until opening; remaining
  printer checks use PDFs and bridge simulation.
- Requirement register reconciled to **28 groups: 21 locally evidenced and 7
  awaiting acceptance/external setup; no confirmed coding gap in this bounded
  register** after the fleet quote handoff fix. This is a count of requirement
  groups, not a whole-project or per-module completion percentage. No current
  programming-hours total is asserted for a gap that is not presently
  evidenced; this does not promise no issue will appear in authenticated QA.
  Fleet owner/cashier hosted acceptance remains estimated at **4–8 hours**;
  other owner, device, provider and recovery checks depend on account access or
  external setup. The repository has no signed, versioned master specification,
  so a fresh complete project-hours total cannot be computed reliably.
- No new sale, payment, refund, campaign, ETA request, production change, or
  print job was performed in this continuation. Acceptance still includes a
  fresh cashier PIN/device persistence and full shift-close walkthrough,
  customer/staff-role walkthroughs, card-terminal setup (without a real
  charge), remaining printer deployment checks at opening, physical inspection
  capture, ClamAV endpoint/clean-infected fixtures, and Docker/hosted backup
  restore. The 13 skipped Flutter cases require explicitly gated QA/session/PDF
  artifacts and are not counted as passes.

# Current implementation checkpoint — supplier returns and integrated local recovery — 2026-11-28

## Historical: cashier company/fleet draft binding — QA + local UI — 2026-11-30

- QA target verified again as project `aspijgoujajgyfgvdcav`,
  `sabiha-hub-qa`, `ACTIVE_HEALTHY`. The branch-scoped contract options RPC
  and cashier draft binding/get RPCs are present on QA. Readback confirms the
  public wrappers are invoker functions, deny anon, require authenticated
  callers, and the private binding/command/event tables have RLS with no
  authenticated or anon direct SELECT. QA has two pre-existing company records
  and two pre-existing vehicle records, but zero contracts, activations,
  service-rate rows, cashier bindings, or binding events. This work did not
  seed or modify those master records and created no fleet invoice,
  receivable, or settlement.
- Added `20261130103000_cashier_branch_scoped_fleet_options.sql`,
  `20261130113000_cashier_fleet_draft_binding.sql`, and
  `20261130133000_cashier_fleet_stale_binding_refresh.sql`. The cashier now has a
  bilingual company/contract/vehicle selector backed by the live PIN session
  and branch-scoped RPCs. Binding requires an owned saved draft, exact draft
  and binding versions, an active branch contract, a vehicle belonging to that
  company, and an effective contract rate for every service on the draft.
  The server stores immutable binding history, uses exact request replay,
  rejects cross-branch/stale selections, and records the action in the audit
  log. Retry after uncertain response retains the same request ID.
- If the draft changes after binding, the cashier can refresh the stale
  company/vehicle snapshot using the next binding version. This prevents a
  stale-binding dead end without opening invoice or credit issuance.
- Contract prices are displayed as a checked reference only. They do not yet
  replace the canonical reviewed quote or alter a tax snapshot; invoice issue
  and credit posting remain false. No invoice, sale, payment, stock move, or
  receivable is created by this binding flow.
- Verification: full PGlite migration/integration **157/157**, including stale
  draft refresh; focused Flutter company/vehicle binding suite **5/5**; direct
  QA function readback confirms the refresh guard and zero hosted bindings.
  The complete local Flutter regression passed **1207 tests**, skipped **13**, and had **0 failures**. The skipped tests still require separately supplied live QA/session/PDF fixtures. No printer job, live payment, ETA call, or
  production change was made.
- Remaining contract programming: apply frozen contract rate and branch tax
  snapshot to the canonical quote/invoice; atomic company service/product
  invoice creation and immediate/credit choice; billing-cycle aggregation;
  receivable balances, partial/full settlements and immutable matching;
  limit/overdue alerts, statements/export, and owner reporting. Current
  remaining estimate for this accepted unit: **28–46 programming hours** and
  **4–8 acceptance hours**. The estimate decreased by 2 hours for completed
  cashier discovery/binding only; it does not imply invoicing or AR is complete.

## Company fleet contract management — first tranche complete on QA — 2026-11-29

- Added `20261130080000_fleet_active_contracts_and_price_terms.sql` and applied
  it only to QA project `aspijgoujajgyfgvdcav` (`sabiha-hub-qa`,
  `ACTIVE_HEALTHY`, `eu-central-1`). QA records the mapped migration as
  `20261129191746 fleet_active_contracts_and_price_terms`; no production
  project was targeted.
- Owner-only contract activation now saves immutable effective-date snapshots
  for each branch/service price and discount, billing cycle (`per visit`,
  weekly, monthly, or owner-entered custom days), payment intent, due days and
  credit limit. Tax follows the already-approved branch policy at invoice
  issuance; this does not configure VAT, submit to ETA, issue invoices, or
  create debt by itself. Activation cannot be backdated; versions cannot be
  silently overwritten. Suspension/resumption/end are reasoned audit events,
  service-price overlap checks include future resume boundaries, and expiry
  follows the branch-local business date.
- Owner UI now selects an active branch explicitly and loads only that branch's
  services. Existing active terms show the service price, agreed discount,
  payable amount, period, billing cycle, credit limit and payment intent.
  Cashier access to negotiated pricing remains blocked until corporate
  company/vehicle binding and atomic invoice/receivable handling exist.
- Evidence: bilingual/390px/desktop contract UI suite **10/10**; focused Flutter
  analyzer clean; local database integration **157/157**. QA migration catalog
  confirms the migration. QA metadata checks confirm all four internal tables
  are RLS-enabled and direct SELECT is denied to `anon` and `authenticated`;
  the callable public functions are invoker wrappers, deny `anon`, and require
  authenticated owner checks inside.
- Full local Flutter regression run: **1202 passed, 13 skipped, 0 failed**.
  Skips are explicitly gated on isolated QA SQL/PDF/session fixtures and were
  not counted as passes. This does not replace hosted POS/AR acceptance.
- Remaining programming in this bounded unit: cashier company/vehicle choice
  and frozen contract-price/tax quote; immediate and credit invoice posting;
  consolidated per-visit/weekly/monthly/custom-period invoicing; AR balances
  and idempotent partial/full settlement; credit-limit and overdue alerts;
  statement, invoice and report PDF/XLSX export; owner views and end-to-end
  branch/POS/stock/commission/finance integration. Preliminary estimate **30–48
  hours programming** plus **4–8 hours acceptance**; this supersedes the old
  8–16-hour estimate because the old row omitted cashier, AR, exports and
  alerts. No company sale or collection was created in this turn.

## Company fleet cashier discovery — read-only QA slice — 2026-11-30

- Added `list_cashier_fleet_contract_options(branch)` and applied it only to
  isolated QA. It requires the existing live cashier-session and branch
  capability checks, returns active agreements, their branch-scoped vehicles
  and effective service rates, and omits company tax identifiers. It is an
  invoker-only public wrapper; anon cannot execute it.
- The response explicitly sets `invoice_issue_ready=false` and
  `credit_posting_ready=false`. No cashier draft binding, invoice pricing
  override, AR posting, payment or hosted fleet data is enabled by this slice.
- PGlite database suite: **157/157**. Added a synthetic cashier-session
  assertion for branch/company/vehicle/service visibility and anon denial. A
  pre-existing forecast integration fixture was also isolated from unrelated
  branch payment events and now includes its own synthetic supplier settlement.
- Remaining scope and estimate are not reduced: cashier draft binding and
  contract-priced invoice issuance are still unimplemented; the fleet unit
  remains at **30–48 hours programming** plus **4–8 hours acceptance**.

## Employee dashboard Auth revalidation — 2026-11-28

- The direct staff-dashboard guard now reacts immediately to Supabase Auth
  changes and confirms the same actor is still active after profile lookup.
  It refreshes the active role/capability record every 45 seconds so owner-side
  revocation takes effect without an app update. A changed account or access
  fingerprint discards nested pages and rebuilds from the guarded route. A
  delayed result for an old account resolves to staff login rather than
  retaining the prior dashboard.
- Local evidence: staff-session guard and employee dashboard tests **10/10**;
  focused analyzer, formatting, and `git diff --check` clean. No QA or
  production account was used. Acceptance still needs a two-employee account
  switch, logout while on dashboard, and owner-driven role/capability revoke.
- This is a bounded route-isolation fix. Employee administration/payroll and
  whole-project completion remain unaudited; no aggregate hour estimate is
  inferred.

## Customer / staff role boundary — inactive employee accounts — 2026-11-28

- Found that Auth profile provisioning creates a `customers` row for every
  identity. The customer login and direct customer route previously denied
  only active staff profiles, allowing a prepared inactive employee to fall
  through to the customer UI. Both paths now deny any identity with a staff
  profile; the customer guard still preserves retry behavior for network
  failures and local-only logout on role denial.
- First-run customer notification education and push-token registration now
  also fail closed when any staff profile exists, including a prepared
  inactive employee; customer push consent cannot be inherited by staff.
- Local evidence: customer session/profile/booking/cart/delivery tests **53/53**
  and staff route/dashboard tests **10/10**; focused analyzer, formatter, and
  `git diff --check` clean. Manual QA remains in the unified acceptance plan.
- This fixes UI role routing. It does not claim a full server-side audit of all
  customer RPCs or completion of the customer/employee modules.

The current grouped source-audit register is in
[`REQUIREMENTS_CODE_AUDIT_MATRIX.md`](REQUIREMENTS_CODE_AUDIT_MATRIX.md). It
separates local code evidence, known coding gaps, unaudited requirements and
acceptance-only items; historical percentages remain historical unless the
matrix records a fresh scoped audit.

## Customer identity and store-session source audit — 2026-11-28

- Audited customer login's staff/customer profile checks, profile and vehicle
  ownership paths, booking slot response scoping, and the store's per-account
  cart/recovery flow. Fixed stale-account behavior in profile loading/saving,
  vehicle-list response handling, and guest-cart merge completion. The vehicle
  table's existing owner RLS remains authoritative; no policy was loosened.
- Local verification: customer profile/session, booking, cart, and checkout
  isolation suites **52/52**; focused Flutter analysis and `git diff --check`
  passed. No QA/production account or transaction was used. Manual two-customer
  switching is still in the acceptance plan.
- Sign-up/verification and the customer account unit as a whole remain
  unaudited. This bounded review does not change whole-project completion
  percentages or the unsupported aggregate programming-hours estimate; the
  next source-audit targets are cashier/shift/reconciliation and employee
  compensation paths as listed in the unified matrix.

## PIN booking grant UI — linked branch membership — 2026-11-28

- Continued the source audit from the direct booking-settlement permission
  fix. The PIN issue screen checked the linked employee's active state and
  `cashier` / `booking_management` grants, but did not check that the linked
  profile belonged to the operational worker's branch. The server already
  rejected this combination, so this was a misleading owner control rather
  than a database authorization bypass.
- Updated the PIN permission control to require the linked staff profile's
  branch-access row for the operational worker's branch before enabling the
  `booking_management` grant. The server remains authoritative and unchanged.
- Verification: employee-admin Flutter tests **17/17** and `git diff --check`
  passed. Existing branch-match behavior still enables the option; a linked
  profile without matching branch access cannot save that PIN capability.
  No hosted QA, production, payment, or campaign was touched. This bounded UI
  correction does not change whole-module completion estimates.

## Direct booking cash settlement — explicit booking permission — 2026-11-28

- A direct original-booking cash-confirmation RPC lacked the booking-management
  gate enforced by the visible queue. It also allowed a manager to choose a
  different cashier's shift by role alone. Queue reads, direct settlement, and
  shift selection now share explicit branch-scoped booking/shift capabilities.
- Added `booking_management` as a PIN action. PIN issuance stays owner/MFA
  controlled, and the database only allows this PIN grant when its linked
  active staff profile already has owner-granted cashier and booking
  management and branch membership. The PIN settings UI disables the toggle
  until those profile grants exist. PIN-required branches use signed
  worker-session claims, not the shared Auth account role, and recheck the
  linked employee grant at use time so revocation takes effect before PIN
  expiry.
- Verification: PGlite migration replay/integration **151/151** and focused
  employee/PIN Flutter tests **17/17**. The tests cover direct-RPC denial
  without booking management, cross-shift denial without `shift_close`, the
  authorized same-shift manager path, linked-profile validation, and signed
  PIN claims with/without booking management. No hosted project was changed.
- This closes only the identified permission slice. Full cashier/app unit
  audit and project-wide completion percentages/hour estimates remain
  unchanged; signed-in QA acceptance is grouped in the final plan.

## Source-audit register — refund permissions across fulfillment and checkout — 2026-11-28

- Audited the product fulfillment refund RPC, the directly callable low-level
  payment recorder, cross-shift cash movements and shift closure, and the
  cashier state fields that decide whether refund, cancel and cross-shift
  controls appear.
- Found a separate role-only gap beyond original-booking installments: a
  manager could pass the delivered-product refund guard without `refunds`,
  could nominate another cashier's shift without `shift_close`, and the raw
  refund recorder did not independently require `refunds`. Managers with
  financial-report access could also submit cash movements or close another
  cashier's shift. The checkout state could advertise refund/cancel and
  foreign-shift controls from manager role alone even though command RPCs
  rejected those actions.
- Migration `20261128032704_cashier_installment_explicit_action_permissions.sql`
  now applies the same branch-aware action-capability gate to product refunds,
  low-level refund events, checkout refund/cancel flags and shift visibility.
  Financial-report access still permits authorized read-only shift totals;
  cross-cashier payment, movement and close writes require `shift_close`.
  PIN-required branches continue to depend on the active signed PIN action
  claims. Refund permission is checked before idempotent replay, and revoked
  permission cannot reuse the prior product-refund result.
- Synthetic proof covers manager-only denial, `refunds` without cross-shift
  access, `shift_close` without bypassing the full-collection precondition,
  direct-RPC denial without `refunds`, financial-report-only denial for cash
  movement/close, independent `shift_close` authorization for those writes,
  authorized one-time refund/restock, and denial of an idempotent retry after
  permission revocation. Full local PGlite
  migration replay and integration pass: **151/151**. No hosted QA, production,
  real payment, campaign or customer data was used.
- The code slice is complete locally. Owner, manager, cashier-PIN and shift
  acceptance remains in the grouped QA plan; no project-wide percentage change
  is inferred from this limited security correction.

## Source-audit register — cashier installment permission isolation — 2026-11-28

- Audited: original booking installment collection, open-shift discovery,
  installment refund preview/confirmation, idempotent retries, branch scope,
  PIN action claims and manager capability grants.
- Found a role-only bypass in the newer installment paths: a manager without
  `refunds` could preview/confirm a collection return; a manager without
  `shift_close` could discover or use another cashier's open shift. Added
  `private.cashier_has_action_permission` and applied it consistently. PIN
  branches still require the current session's signed PIN capability; other
  branches require the active profile's explicit permission and branch access.
  Cross-shift permission is checked before returning an idempotent result and
  checked again against the locked open shift before writing.
- Verification: isolated PGlite database integration **151/151**. The new
  synthetic manager scenario proves role-only denial, independent refunds and
  shift-close grants, branch-scoped shift visibility, authorized collection,
  and denial of a previously authorized idempotent replay after revocation.
  Migration replay, `git diff --check`, and all existing database scenarios
  pass. No hosted QA, production, payment, campaign or customer data was used.
- The audited source requirement is code-complete locally; authenticated QA
  acceptance remains pending for no-permission manager, refunds-only manager,
  shift-close manager, owner, and PIN-required branch behavior. This narrow
  correction does not justify changing project-wide completion percentages.

## Source-audit register — fulfillment assignment capability boundary — 2026-11-28

- Audited: courier directory access, order queue row visibility, courier
  assignment mutation, courier progress transitions, branch scope, employee
  dashboard navigation, and direct `staff_profiles` access.
- Found and fixed a role/capability mismatch: the fulfillment RPC and manager
  directory previously inferred full management from `role='manager'`, while
  the existing staff-assignment trigger already required the explicit
  `booking_management` grant. The new migration
  `20261128030229_explicit_booking_management_fulfillment_scope.sql` applies
  that capability consistently to branch queue reads, courier lists and
  assignment changes. Managers without the grant can see only a product order
  assigned to their account and can use courier progress transitions only;
  employees retain the same assigned-order scope. No raw staff-directory RLS
  was broadened.
- The employee dashboard now links to assigned product orders. Its text and
  controls distinguish the branch manager capability from the self-assigned
  courier path; the server remains authoritative if UI capability data is
  stale.
- Verification: isolated PGlite integration **150/150**, fulfillment and
  employee dashboard Flutter tests **16/16**, targeted Dart analysis clean,
  and `git diff --check` clean. Test fixtures only; no network, hosted QA,
  production, payments, or campaigns were used.
- This audited requirement is **code complete locally**. Group owner access,
  manager with/without `booking_management`, assigned courier progress,
  cross-branch denial, and employee/customer/anonymous denial into final QA
  acceptance. No project-wide completion percentage is inferred from this
  narrow audit slice.

## Additional source-audit fix — branch-limited fulfillment assignment — 2026-11-28

- The owner/manager product-fulfillment queue directly read all active
  `staff_profiles` for courier choices. RLS intentionally makes that raw
  directory owner-only, so managers could see their branch orders but could
  not assign a courier. Added
  `fulfillment_assignment_staff(p_branch)`, a fixed-search-path private lookup
  behind an authenticated invoker wrapper. It requires owner/manager role,
  manager branch access, and an existing fulfillment in the requested branch;
  it returns only active branch-member employee/manager IDs and names. The
  existing update RPC remains the final assignment validator.
- The fulfillment screen loads a separate minimal directory for each visible
  order branch and continues to show/update orders when that optional lookup
  fails. Added adapter coverage and synthetic database checks for owner and
  branch-manager access, cross-branch denial, employee/customer/anon denial,
  minimal returned fields, and manager inability to query the raw directory.
- Evidence for this fix: PGlite integration **150/150**, fulfillment Flutter
  tests **8/8**, targeted Dart analyzer clean, and `git diff --check` clean.
  Synthetic/local only: its migration is not installed on QA and no hosted
  operation was performed. Known coding gap for this slice: **0 h**; allow
  **0.5–1 h** for grouped QA role acceptance after review and migration setup.

## Additional source-audit fix — branch-limited customer-care assignment — 2026-11-28

- The complaint/warranty manager screen queried `staff_profiles` directly for
  the assignment dropdown, while the current RLS policy correctly exposes that
  raw directory only to the owner. Managers therefore saw cases but had no
  branch staff to assign. Added
  `customer_care_assignment_staff(p_branch)`: the invoker wrapper delegates to
  a fixed-search-path definer that requires an authenticated owner or manager,
  verifies branch access and an existing manageable case, and returns only
  active `employee`/`manager` IDs and names with membership in that branch.
  The UI requests the minimum assignment list per case branch and keeps the
  case queue usable if this optional list cannot load. It no longer queries
  `staff_profiles` directly; assignment remains server-validated by the
  existing complaint/warranty commands.
- Added local database coverage for owner/manager allow, out-of-branch deny,
  employee/customer/anon deny, exact minimal fields and no direct manager
  directory read. The request adapter has a focused HTTP-contract test.
  Evidence: PGlite integration **149/149**, customer-care Flutter **4/4**,
  targeted analyzer and diff checks clean. This is synthetic/local evidence;
  the migration has not been installed on QA.
- Bounded coding gap: **0 h known** for this assignment-directory path;
  allow about **0.5–1 h** for authenticated QA manager/owner acceptance after
  review and installation. This does not rescore the full complaints,
  warranty or employee-directory modules.

## New bounded code — supplier return / credit note and exact local restore

- Supplier return is now implemented as an append-only, owner/finance branch-
  gated path. The RPC requires a real existing credit-note reference, reason,
  the exact original receipt lot, and physical returned quantity. It can return
  only unconsumed FIFO stock still present at that branch; it reverses the lot
  balance and stock once, writes one movement per product/request and one audit
  event, and rejects duplicate references, request reuse with altered data,
  wrong-branch receipts and over-returns. No supplier payment/refund or tax is
  inferred. Later external settlement entries are netted against pre-tax
  credit-note inventory cost; a supplier credit balance is disclosed rather
  than treated as cash.
- The owner purchase report now shows received asset value, credit notes by
  recording date, and a clearly labeled pre-tax net inventory movement. The
  supplier settlement and owner cash-flow contexts show credit-note base
  separately; the cash-flow forecast never treats the note as cash or a dated
  outflow. The bilingual inventory screen exposes the action only when the
  existing finance-write capability is true and shows receipt-lot history,
  credit-note value and supplier credit balance.
- The local backup tool now has an explicit `--integrated-restore-target-status`
  mode for a second local Supabase stack. It requires a mode-0600 status file
  containing only that target's loopback API URL, service key and DB container;
  checks source/target container IDs differ; requires every non-migration,
  non-extension-owned row in the selected app schemas to be empty; and refuses
  hosted endpoints or nonempty application data. It restores the captured
  `public`, `private`, `auth` and `storage` schemas with their schema ACLs and
  policies, verifies the complete Storage database metadata digest, uploads
  bytes without upsert, reapplies exact object IDs/owners/timestamps/MIME and
  custom metadata from the encrypted snapshot, and checks byte readback plus
  final API/DB parity. It never targets QA/production and never overwrites
  nonempty business data. This is a local recovery code path, not a claim that
  full Supabase platform state or Docker acceptance is done.
- Verification: local PGlite integration **148/148**, inventory purchasing
  Flutter tests **15/15** (also included in the combined 34/34 owner finance,
  report and purchasing run), backup synthetic tests **21/21**, targeted
  analyzer clean, Python compilation clean and `git diff --check` clean. No
  networked QA/production database or real payment was used. Docker is not
  installed in this workstation, so the integrated stack restore was not
  executed. The new supplier-return migration is local and has not been
  applied to QA.
- This supplier-return slice has **0 h known code remaining** and about **1–2 h
  isolated acceptance** after the migration is applied to a disposable QA
  branch. Integrated backup/restore now has **0–2 h code contingency** after a
  real stack drill and **1–2 h acceptance**; the exact storage/owner/ACL logic
  has local synthetic coverage. Do not derive whole-project completion or
  hours from these bounded slices; the broad status remains non-exhaustive.

## Local supplier return migration

`20261127194908_supplier_return_credit_note_fifo_reversal.sql` is not applied
to QA. It adds the private return ledgers, immutable exact-lot stock/FIFO
reversal RPC, the owner-readable finance contexts, and the purchase-report
credit-note disclosure. Apply only to a disposable isolated QA copy after
review; never production. It intentionally records no cash transfer, tax,
receiving-again movement, or refund.

---

# Historical checkpoint — supplier settlements and cash-flow reconciliation — 2026-11-27

## Backup metadata cross-check added — local code only — 2026-11-27

- Before a local encrypted backup is published, it now compares the Storage API
  bucket/object listing against the matching `storage.buckets` and
  `storage.objects` database snapshot. It fails closed on missing/extra paths,
  bucket-setting disagreement, object ID disagreement, and size/MIME or
  user-metadata disagreement when those fields are exposed by the API. The
  existing whole-table fingerprint still checks that database metadata did not
  change while bytes were captured and that the isolated database restore
  reproduces the same rows.
- Local tests: backup/restore suite **17/17**, Python compile clean, and
  `git diff --check` clean. This verifies comparison logic with synthetic
  fixtures only. Docker is unavailable; no end-to-end restore was run.
- This closes the source API-vs-database cross-check gap only. Exact object
  identity/owner metadata reproduction in a separate Storage service and a
  single runnable restored Supabase stack remain unproven and require the
  isolated Docker restore path below. No QA or production resource changed.

## New scoped implementation — received-stock supplier settlement reconciliation — 2026-11-27

- Closed a concrete purchasing gap: inventory receipts could be valued but the
  system had no immutable way to reconcile supplier payments already confirmed
  outside Sabiha Hub. Added a private append-only settlement ledger, owner/finance
  branch gate, payload-bound idempotency, duplicate external-reference guard,
  audit record and cap against the value of physical receipt lines. A cancelled
  or partially received order can only settle its received inventory value;
  draft or undelivered units are not treated as payable. Non-cash settlements
  require a unique external reference. No tax is inferred.
- Added a bilingual inventory/purchasing UI action available only when the
  finance context grants write permission. It requires a reason and explicit
  confirmation that the settlement has already occurred externally. It only
  records evidence and never transfers money. Inventory-only users do not see
  supplier settlement balances or actions.
- Added the settlement totals to the owner cash-flow evidence as a historical
  84-day recorded outflow and a separate received-but-unpaid balance. The latter
  is disclosed without a due date and excluded from projected known liquidity;
  it is not categorized as operating expense or COGS.
- Verification: local PGlite **147/147** synthetic database scenarios, focused
  inventory/purchasing and cash-flow widget tests **17/17**, targeted Dart
  analysis clean, and `git diff --check` clean. Tests include no-finance role
  denial, external-reference duplication, changed idempotency retry, overpayment
  rejection, exact settlement cap, immutable history, owner cash-flow readback,
  mandatory external confirmation, and no transfer action. No QA operation or
  settlement was recorded; no real payment occurred.
- Classification: this bounded supplier settlement reconciliation is complete
  in local code. Supplier returns/credit notes and full purchase-to-pay
  reconciliation are still **not implemented**. Other whole-module percentages
  remain unscored; this increment does not close the full inventory unit.
- The prior whole-project hour total remains unknown. Local acceptance of this
  slice is not a substitute for a real supplier transaction review; no real
  supplier payment should be made for acceptance.

## New scoped implementation — reviewed customer account/history access — 2026-11-27

- Closed the missing owner-control path for linking a customer's confirmed app
  account to a reception profile. The owner-only setting now has a versioned,
  reason-required, explicit-acknowledgement command and immutable request
  ledger; every successful change is also recorded in the owner audit log.
  Exact retry is idempotent, changed-payload retry is rejected, and stale
  setting versions require a refresh.
- The setting is read-only and remains **disabled by default**. Enabling it
  does not link an account or expose history by itself: a current owner-reviewed
  identity link and a separate in-app visit-history consent are still required.
  Points history requires its own consent and never permits redemption. Email
  confirmation supports account identity only; it does not prove ownership of
  a phone number or reception profile.
- Added a truthful v2 identity-review notice; old v1 request receipts remain
  accepted for exact retries. The customer and owner screens now explain the
  separate access gates. The owner switch is available on the identity-review
  screen and cannot be changed without a reason and explicit confirmation.
  It is omitted from the rendered UI until the owner-checked context loads, so
  a denied or unauthenticated session never sees an unavailable control.
- QA only: migration 20261127181158_owner_offline_history_runtime_controls
  is installed on sabiha-hub-qa (aspijgoujajgyfgvdcav). Readback:
  setting enabled=false, version 1, **0** setting events, **0** claims and
  **0** trusted links. Anonymous RPC execution and direct event-ledger reads
  are denied; authenticated access reaches owner-checked invoker wrappers.
  No QA setting was enabled and no owner/customer session or business data was
  used.
- Verification: local PGlite **146/146** synthetic scenarios, focused Flutter
  customer-link/history/points tests **45/45**, targeted analyzer clean, and
  git diff --check clean. These tests do not replace the later authenticated
  owner/customer acceptance.
- Security Advisor after QA installation: **323** private RLS/no-policy
  informational findings (one additional intentionally closed audit table),
  **23** authenticated public SECURITY DEFINER warnings and **1** leaked
  password-protection warning. No new public-definer warning appeared. The
  private ledger intentionally has no direct-read policy or grants; no broad
  policy was added to silence the informational finding.
- Bounded customer-history control and consent-code gap: **0 h coding left**.
  QA owner/customer acceptance is estimated at **1–2 h** once normal QA
  identities are available. This is not a full customer-app completion score;
  keep the previous 76% invoice/return-display subscore labeled as partial.
- Backup/restore audit: added a separately gated restore path that accepts
  only a private-status, second loopback HTTP stack; requires empty target
  buckets; validates paths, size and checksums before writes; refuses
  overwrites; uploads and reads every archived object back; and compares bucket
  settings plus object names/size/MIME. Before publishing, the source API bucket
  and object listing is now cross-checked against the full database snapshot,
  including object IDs and exposed user metadata. The archive stores a digest of all
  `storage.buckets` and `storage.objects` rows; source rows must remain stable
  while bytes are collected, and the restored database must match that digest.
  Synthetic tests cover these guards. Docker is unavailable, so no real local
  service restore was run. The Storage API creates new target object rows:
  exact object IDs, owner/user metadata, timestamps and one-stack integration
  are not claimed. Those parity and orchestration requirements are now coded
  and synthetically tested; retain **0–2 h contingency** for fixes discovered
  by the first actual local stack drill, followed by **1–2 h** acceptance.
  Production and hosted backups were not touched.

## Historical checkpoint — typed Walk-in/VIP vehicle inspection — 2026-11-27

## New scoped implementation — vehicle inspection for Walk-in and VIP reception — 2026-11-27

- Closed the typed vehicle-inspection gap for direct-arrival/Walk-in orders.
  Reception details and the active service-work screen now open the inspection
  flow using the original `business_orders.order_id`; no second booking or
  invoice is created. The existing before/after photo, vehicle-condition,
  customer-signature-or-documented-unavailability, owner approval, amendment,
  private-storage and PDF paths are reused.
- Added a QA migration which associates each inspection revision with exactly
  one booking or typed Walk-in subject, applies branch/role/assignment checks,
  and exposes a minimal authenticated staff context without returning customer
  phone or account identifiers. Starting work now requires an approved
  pre-service inspection when branch policy requires inspection. Completing a
  Walk-in then requires approved before and after inspections. The server
  continues to block required service-quality safety failures; UI visibility is
  not treated as authorization.
- `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) migration is hosted as
  `20261127165114`; the local migration filename is aligned to that recorded
  version. Readback confirms the three typed subject columns, no remaining
  Walk-in adapter/start/completion bypass markers, and zero QA business orders
  or Walk-in inspection rows. RLS is enabled, anon table access and context
  RPC execution are denied, authenticated access remains policy-gated, and the
  public context wrapper is `SECURITY INVOKER`. No synthetic operating data
  was inserted and no owner/cashier account was used.
- Verification: focused inspection/service-work Flutter tests **20/20**;
  local PGlite/database integration **144/144** synthetic scenarios; targeted
  analyzer clean; `git diff --check` clean. These tests cover branch/role
  denial, pre-service gate, idempotent begin, start and completion gates,
  signature requirements, post-service approval, safety blocking and no
  customer-contact disclosure. They do not prove an authenticated transaction
  on the hosted QA UI or physical image/signature capture.
- Supabase Security Advisor after applying the migration: **322** private
  RLS/no-policy informational findings, **23** authenticated public
  `SECURITY DEFINER` warnings and **1** leaked-password-protection warning;
  no new public definer finding was introduced by this migration. Do not add
  blanket RLS policies to silence the private-ledger information findings.
- This bounded Walk-in/VIP inspection slice is **100% implemented in code**;
  **0 h additional coding** is estimated for this slice. Acceptance remains
  about **1–2 h** with an authorized QA employee/owner and photo/signature
  capable device, plus separate printer checks. Whole-module scores and
  project-wide hours are not recalculated by this slice.
- Remaining project work is limited to the explicitly scoped code gaps and
  acceptance items in the current canonical tables below. The current record
  still does **not** support a closed, fully audited residual list or reliable
  project-wide hours: several large modules are marked “not re-audited.” Keep
  their percentages labeled partial/historical and do not sum them.

## Current baseline carried forward

## New scoped implementation — recurring service delays, complaints, and assistant safety — 2026-11-27

- Implemented an owner-only, selected-active-branch comparison of recorded
  booking start delays and complaint rates by service. It compares equal
  contiguous periods, suppresses a service unless both periods have at least
  five qualifying samples, uses only an actual recorded physical booking
  start for delay, and compares complaints against completed services. It
  returns no complaint narrative, customer/employee identity, individual
  score, causal finding, or inferred Walk-in punctuality.
- Added the bilingual comparison and bounded team/scheduling/feedback review
  suggestions to the free owner assistant. These are read-only evidence and
  recommendations. The assistant has no business action executor: it cannot
  change finance, prices, payroll, discounts, permissions, or send campaigns.
  Those operations still require the normal owner-approved application path.
  High-impact prompts are covered by a no-execution regression test.
- The existing quality override and Walk-in contract was rechecked, not
  rebuilt: only an active owner or explicitly permitted branch manager can
  override a failed non-safety step; failure remains recorded as failed,
  safety steps cannot be bypassed, and typed booking/Walk-in snapshots share
  the branch/service checklist. The existing integration test continues to
  cover role denial, audit, replay, safety blocking, and Walk-in binding.
- QA only: applied `owner_service_delay_complaint_patterns` to
  `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) as hosted migration
  `20261127160450`; deployed `owner-evidence-advisor` version 28 with JWT
  verification still enabled. Permission readback: anon=false, authenticated
  route=true, service_role=false, direct authenticated access to the private
  calculator=false; the public wrapper is SECURITY INVOKER and the guarded
  private wrapper fixes `search_path=pg_catalog`. No business rows, owner
  session, campaign, payment, or production resource was changed.
- Security Advisor after QA deployment remains 322 private RLS/no-policy
  informational findings, 23 authenticated public SECURITY DEFINER warnings,
  and one leaked-password-protection warning; it reports no finding for the
  new RPC. No blanket grants or policies were added.
- Verification: database integration **143/143** synthetic scenarios; full
  Deno suite **96/96**; focused assistant and service-pattern Flutter tests
  **26/26**; focused Dart analysis clean. These prove local behavior and QA
  schema/ACL installation, not an authenticated owner view over populated QA
  operations. QA currently has no accepted two-period trend sample; do not
  manufacture business history just to populate the chart.
- Estimate for this bounded code slice: **0 h programming remaining**;
  approximately **1–3 h acceptance** if QA contains or receives an approved
  fixture with sufficient records. Full-module percentages and project-wide
  hours are not recalculated: several modules remain unaudited against their
  complete requirement lists. See the unified acceptance plan.

## Current scoped update — service quality trends and owner review deferral — 2026-11-27

- Added immutable, branch-and-service checklist versions. A service start
  freezes the applicable template for that visit; later owner edits affect new
  starts only. Each required step records its assigned active worker, the
  authenticated recorder and server time. The completion gate requires every
  frozen step to pass for the current crew. Existing branch-wide policy and
  history remain intact.
- Added an owner-only, selected-active-branch service/step quality summary.
  Groups below five checks are suppressed. It returns aggregate results only;
  employee/customer identities are neither queried into the response nor
  displayed. It is not an employee score, causal finding, or automatic action.
- Added an equal-length prior/current comparison for service and step pass
  rates. Each matched group is shown only when both windows contain at least
  five checks. Small groups remain omitted, with no employee/customer
  identities, causal claims, or performance scores in the response or UI.
- Added a documented override available only to the active owner or an active,
  branch-scoped manager with the separate `service_quality_override`
  permission. The immutable request is bound to one order, branch, service,
  template, current-crew failed check, exact non-safety step IDs and reason;
  it records the approver's name/role and server time in the private override
  ledger and business audit log. Exact retries return that same record. A
  failed inspection and its step remain failed; override does not mark the
  checklist passed. Safety-critical steps and legacy branch-wide checklist
  items cannot be overridden, and service completion remains blocked while a
  safety step fails. Booking and Walk-in orders use the same service snapshot
  and quality screen.
- Extended the free What-if panel to model manual volume, price and additional
  discount assumptions, plus owner-entered hiring, materials, fixed cost and
  hypothetical branch revenue/cost. Only confirmed ex-tax revenue and
  confirmed operating profit form the baseline. Volume change is independent
  of price/discount, so the tool does not invent price elasticity. Tax, fees
  and service mix are not recalculated without approved authoritative inputs.
- Completed the missing deferral action in the persisted owner evidence-review
  queue. Deferral requires a reason, expected version and idempotent request
  and appends the transition to immutable audit history. The evidence snapshot
  stays immutable; deferral is terminal and continuing review requires a new
  proposal using fresh server evidence. No business action executor was added.
- QA-only migrations were applied to isolated `sabiha-hub-qa`
  (`aspijgoujajgyfgvdcav`): `quality_service_step_templates` as hosted version
  `20261127130746` and `owner_service_quality_patterns` as
  `20261127132226`; the override migration is installed as hosted version
  `20261127135825`; period comparison is hosted as `20261127143409`; evidence
  deferral has duplicate hosted history entries `20261127143912` and
  `20261127143941`. Keep both entries; do not delete or rewrite history ad hoc.
  Readback confirms the deferral constraint and fixed-path owner-checked
  function, with 0 existing evidence tasks and no invalid state. Public
  entrypoints deny anon. No QA template, order, inspection, shift, payment or
  evidence-task row was created. Production was not changed.
- Evidence: PGlite migration replay and database integration **142/142** with
  synthetic owner/employee/anonymous cases, minimum-sample suppression,
  branch scope, identity-redaction, role-only manager rejection, immutable audit
  retry, deferral snapshot preservation, safety-step blocking, and booked and
  Walk-in snapshots. Focused owner-evidence, quality-pattern, service-quality
  and employee-admin Flutter tests **38/38** cover the deferral, trend display,
  override, failed-state preservation and permission editor. Targeted analyzer,
  `node --check` and `git diff --check` are clean.
  These are synthetic fixtures, not a hosted owner/manager/worker transaction.
- Supabase Security Advisor after DDL: **322** private RLS/no-policy
  informational notices (one additional private ledger intentionally has no
  direct grants), **23** authenticated public SECURITY DEFINER warnings and
  **1** leaked-password-protection warning. No new quality RPC definer finding
  appeared. No blanket grants or policies were added to silence advisories.
- Scoped remaining estimate: these per-service steps, overrides, comparisons
  and evidence-deferral slices are **0 h code remaining**. Grouped
  owner/manager/worker/evidence-review QA acceptance is approximately **3–4 h**. Physical
  vehicle/photo/signature and printer acceptance are tracked separately.
  What-if baseline/assumption code added
  here is complete; approved tax/service-mix recalculation is intentionally
  unavailable and has no credible estimate until those inputs are approved.
- Whole-project percentages/hours remain unscored where the status table below
  says “not re-audited.” Existing POS **87%**, booking **92%**, customer
  invoice/return display **76%**, loyalty **77%**, and booking commission
  **82%** remain historical/scoped values, not whole-module scores. The current
  evidence does not support summing a project-wide remaining-hours total.

## Grouped quality acceptance — isolated QA only

1. Authenticate normally as owner. Open the free assistant’s **Service quality
   checks** topic; select one active branch and a date range containing at
   least five synthetic or authorized checks for a service. Confirm service
   and step totals appear without employee/customer names, IDs or contacts.
2. Verify a service and a step with fewer than five checks are omitted, and the
   UI says small groups were suppressed. Switch branches while a request is
   delayed; no previous-branch result may remain visible.
3. Start a new QA service only after a checklist has been explicitly saved for
   that branch/service. Confirm its frozen step list; edit a new template and
   confirm the in-progress visit remains on its original version.
4. Assign only currently active, branch-authorized service workers to steps.
   Confirm an unrelated or inactive worker is rejected; record pass/fail and
   verify the server time and recorder appear in the protected owner history.
   A failed required step must block completion; an exact retry must not append
   another inspection.
5. Exercise the typed Walk-in route and legacy branch-wide fallback separately.
   Do not claim Walk-in acceptance until the current QA order/status actually
   reaches the new per-service snapshot. No QA manager account received the
   override permission during migration; the owner must grant it through the
   normal employee-permissions screen to the intended test manager before that
   case.
6. In What-if, enter independently chosen volume, price and extra-discount
   assumptions and explicit period costs. Confirm the output is labeled a
   scenario rather than forecast, remains non-persistent, and does not claim
   tax/service-mix recalculation.

No authenticated QA owner account was used in this implementation. Do not
insert fabricated business history into Staging merely to make the chart
populate; use the existing approved synthetic fixture lane or defer display
acceptance until sufficient legitimate QA checks exist.

## Offline-profile loyalty consent and redemption — implemented locally and migrated to isolated QA; business acceptance pending

- Offline-profile point earning already reconciles only after the branch policy
  authorizes earning, service work is completed, and the invoice has a confirmed
  full collection. The ledger is keyed by completed service order, so replay
  does not earn twice. No branch earning or redemption setting was changed.
- Added signed, invoice-specific in-center consent for customers without the
  app or SMS. The cashier must record an independent source invoice from that
  same offline wallet, vehicle/identity review and a non-sensitive audit note;
  the customer reviews the exact points, discount and invoice total, explicitly
  accepts, and signs. The UI states that neither phone nor signature proves
  wallet ownership. The private signature PNG is hashed and not directly
  readable by client roles.
- A separate manager PIN action requires an active paired cashier session, a
  different active worker, current explicit `loyalty_redemption_approval`
  permission in both the owner-managed profile and PIN, and current branch
  access. The cashier cannot approve their own operation. PIN attempts are
  throttled/audited. The manager capability is rechecked at invoice issue.
  Approval is append-only except a one-time consume against the exact original
  invoice; retries cannot consume another invoice. Former cashier-attested
  verbal consent is rejected for offline profiles. App-customer consent stays
  on its existing authenticated path.
- Code is in migration
  `20261127101117_offline_loyalty_signed_redemption_approval.sql`; applied only
  to isolated `sabiha-hub-qa` as hosted version `20261127110626`. Hosted readback
  confirms both private evidence tables have RLS, no direct `anon`,
  `authenticated`, or `service_role` table grants, the authenticated consent
  wrapper is callable, and the redemption-approval wrapper is callable only by
  `service_role`. Both tables contain zero consent/approval rows. No account,
  wallet, branch policy, or payment was changed. When an offline customer later creates an app account,
  the existing owner-reviewed continuity claim and separate points-read consent
  remain required; email or a phone match alone does not link the balance.
- Verification: PGlite migration replay and DB integration **140/140** using
  synthetic fixtures (including permission/trigger/function-boundary checks);
  full Flutter suite **1121 passed, 13 skipped**; focused cashier-consent,
  owner-policy and staff-permission Flutter tests pass (**31/31**); targeted
  analyzer clean. Two stale UI tests were updated to assert the signed-manager
  route and isolate the public shop route from Supabase initialization. Deno
  type-check passes for the
  cashier PIN Edge action. The four ClamAV bridge tests pass with mocked
  scanner/network behavior. This is not proof of a hosted QA transaction or an
  installed ClamAV server.
- Security Advisor moved from 318 to 320 private-schema RLS/no-policy
  informational findings because these two private tables intentionally have
  no direct policies; authenticated public definer warnings remain 23 and the
  leaked-password warning remains 1. No broad table grants were added.
- Current Advisor review confirmed the two new findings are expected private
  tables; both deny direct role reads. For all 23 authenticated public definer
  findings, hosted metadata shows fixed `search_path=pg_catalog` and `anon`
  execute denied. Eighteen function bodies reference the authenticated actor;
  the five payment/quote wrappers without a direct `auth.uid()` call delegate
  to the current branch-bound cashier/PIN context. These are still privilege-
  elevated entrypoints, so the advisory remains and each business authorization
  path stays on the final security acceptance list. No blanket revocation was
  made. The separate leaked-password-protection Auth setting requires the
  project owner's dashboard action; no connected tool can change it.
- Bounded remaining estimate: no-app redemption coding **0 h** for this slice;
  owner/cashier/manager business acceptance **2–4 h** after test identities are
  available. Full loyalty-module percentage and overall
  project hours are not recalculated from this subflow alone.

## Recruitment CV malware scan — code complete, owner-controlled scanner setup pending

- The applicant upload remains private and unscanned by default. Added an
  explicit owner-triggered ClamAV flow: the Edge handler re-reads the private
  object, validates its digest/size/PDF framing and sends it only to a pinned
  HTTPS endpoint after the owner confirms. Clean/infected verdicts are
  append-only, request-idempotent, tied to the active owner, and infected files
  cannot be downloaded. Scanner errors never mark a file clean.
- Added a free self-hosted bridge using ClamAV and `freshclam`, bound to
  loopback, streaming bytes to `clamscan` over stdin, with freshness checks and
  no applicant-file logging or temporary files. No paid malware service was
  added. This machine has no `clamscan`, `clamd`, or Docker; no scanner URL/token
  was configured by this work, so live malware scanning was not exercised and
  uploads remain quarantined. The owner must verify QA scanner settings before
  any acceptance run.
- QA-only migration `20261127092732_recruitment_cv_malware_scan` is installed
  on `sabiha-hub-qa` as hosted version `20261127094516`. The
  `recruitment-cv` Edge Function is QA version 4 with JWT verification left
  disabled as before; its public-upload capability, explicit owner JWT check,
  and owner-only scan result gates remain in the handler. QA has **0 CV rows**
  and **0 scan events**. No applicant file or PII was created or transmitted.
- Verification: recruitment widget tests **10/10**, local PGlite/database
  integration **139/139**, Edge/bridge contract tests **13/13**, full Deno suite
  **97/97**, targeted analyzer clean. Tests use synthetic PDFs, mocked
  scan/network calls and local
  database fixtures; they do not prove an actual ClamAV install or authenticated
  owner operation on QA.
- CV-scan coding remaining: **0 h** for this path. To turn it on, the owner
  must approve/provide an organization-controlled HTTPS endpoint and token,
  install ClamAV/signature updates and a TLS reverse proxy (**about 2–6
  infrastructure hours**), then perform a synthetic clean/infected QA run
  (**about 1–2 acceptance hours**). Until then the scanner must stay unset.

### Current classification boundary

| Unit | Programming evidence/status | Remaining work class |
| --- | --- | --- |
| Recruitment CV scan | Implemented locally; migration and Edge v4 installed on QA; 0 QA files | External ClamAV/TLS setup, then owner-authenticated synthetic acceptance |
| POS/payments/returns | 87% remains the last scoped score; no score change from this work | Whole module still needs source audit; cashier/owner shift, receipt and branch acceptance pending |
| Booking/service integration | 92% last scoped score; same-invoice returns/add-ons and safety paths have local DB/UI coverage | Remaining code is not fully re-audited; authenticated customer/cashier/owner cycle pending |
| Customer app | 76% is only the invoice/return-display subscore; account-link/history-control slice is 100% coded and installed on QA; full module unscored | Owner/customer claim-to-separate-consent history acceptance pending; customer sign-in/purchase/booking acceptance still pending |
| Loyalty / commissions | Loyalty **77%** / booking commissions **82%** are historical scoped scores. No-app earning code, signed-consent/independent-manager redemption and separate offline points-history consent are coded; whole loyalty module is not freshly rescored | Owner/cashier/manager acceptance; account-link and distinct history/points consent acceptance pending |
| Marketing / notifications | Local campaign, consent, queue and dispatcher contracts are covered | Remaining code is not fully re-audited; provider credentials, scheduler and device delivery are external acceptance |
| Owner AI / analytics | Statistical, fraud, inventory, staffing, persisted manual evidence-review, and recurring service delay/complaint review paths have scoped coverage; no whole-module score is supported | Authenticated owner review against populated QA evidence pending; no tax/service-mix recalculation without approved source inputs |
| Service quality / vehicle inspection / VIP reception | Per-service immutable steps, visit snapshot, per-step worker/time evidence, owner aggregates, equal-period >=5 comparisons, explicit manager override, typed Walk-in vehicle-photo/signature inspection and server start/completion gates are implemented locally; relevant schemas are installed on QA; **100% of these bounded code slices** | Authenticated owner/manager/worker Walk-in acceptance pending: branch inspection policy, before/start/after/completion, photo/signature audit and safety block; physical capture/printer acceptance remains device-dependent |
| Employees / payroll | Payroll, commission, employee admin and recruitment have local coverage | Remaining code is not fully re-audited; authorized owner/employee and payroll acceptance pending |
| Inventory / purchasing | Partial receipts, FIFO/COGS, supplier settlement reconciliation and exact-lot supplier returns/credit notes have local coverage; whole unit not rescored | Owner/finance UI acceptance and branch-isolation review pending; no QA return or settlement recorded |
| Printing / branches | PDF/QR, inspection and branch guards have scoped coverage; whole units not re-audited | Physical print/QR and broad cross-branch acceptance pending |
| Backups / offline emergency | Encrypted DB+Storage restore code now preserves exact object IDs, owner/timestamps/custom metadata and schema ACL/policies in the isolated second-stack path; synthetic tests cover guards and metadata verification | Docker-backed two-stack restore, recovery/scheduler observation and offline reception restart/replay acceptance pending |

The previous project-wide **9–89 h programming / 43–99 h acceptance** band is
retired as a current estimate: the available evidence does not support a fresh
whole-project total, and repeating that broad range would misstate precision.
The newly itemized bounded remainders are the CV scanner setup/acceptance and
the backup stack-drill contingency above. Other module estimates require
a feature-by-feature audit against their original requirements; the scoped
scores below must not be read as whole-module completion.

## Canonical current status baseline

This is the sole current estimate block. Older dated percentages/hour ranges in
this file, `PROJECT_HANDOFF.md`, and `STAGING.md` remain historical evidence and
must not be compared as current without a new source/test audit. The available
current scoped programming scores are POS **87%**, booking integration **92%**,
customer invoice/return display **76%**, loyalty **77%**, and booking
commissions **82%**. The owner-coupon branch-selector subflow is locally
complete, but the marketing module percentage is not recalculated from that
single UI improvement.

| Unit | Current programming status | Operational acceptance status |
| --- | --- | --- |
| Recruitment CV scanning | CV scan path code complete; ClamAV integration remains inert until owner configures endpoint; full recruitment module not re-scored | Synthetic QA scanner run pending; QA currently has no CV rows |
| POS / payments / returns | 87% scoped score; current service-return integration locally tested | Authenticated owner/cashier shift close and receipt review pending |
| Booking/service integration | 92% scoped score | Authenticated customer/owner/cashier cycle pending |
| Customer application | 76% is the last comparable scoped invoice/return-display score; durable store-payment display and the owner-gated account-history consent path are coded; whole app is not re-estimated | Customer-authenticated purchase/booking/refund and owner-approved account link plus separate history consent pending |
| Loyalty | 77% historical whole-module score; no-app earning and signed-consent redemption are scoped code-complete; points-history read remains separate from redemption | One-use manager acceptance and later account-claim plus distinct points-history consent acceptance pending |
| Booking commissions | 82% scoped score | Owner/payroll readback against QA work pending |
| Marketing/coupons | Coupon selector remains local-only; service/offer owner administration now has explicit branch scope and QA schema support | Authenticated owner branch-isolation acceptance pending |
| Marketing/campaigns | Branch-targeted offers remain branch-constrained; local Flutter campaign and 97 Deno contract tests passed; module not re-estimated | Campaign UI/owner acceptance pending; no campaign was sent |
| Notifications | Local dispatcher/consent/expiry contracts are covered in the 97 Deno tests; module not re-estimated | Firebase/APNs credentials, scheduler observation and device delivery pending |
| Owner AI/analytics | Fraud review, synthetic 7/30/90-day cash-flow, What-if, daily report, inventory, staffing, owner evidence deferral, and per-service recurring delay/complaint comparison have scoped local coverage; assistant only presents read-only evidence and review recommendations; whole module not re-estimated | Authenticated owner review against populated QA records pending; no action executor or new provider |
| Employees/HR/payroll | Local payroll, commission presentation/export and recruitment tests passed; module not re-estimated | Authorized owner/employee acceptance and payroll reconciliation against hosted QA records pending |
| Inventory/purchasing | Supplier settlement and exact-lot return/credit-note recording are locally coded/tested; supplier credits remain pre-tax and noncash; whole unit not re-estimated | Owner/finance UI and branch-isolation acceptance pending; no QA return/settlement recorded |
| Printing/inspection/VIP | PDF font warnings corrected; Walk-in inspection is now linked to the original reception/service record; local PDF/QR/inspection tests pass; **full module not re-estimated** | Physical photo/signature review, A4/58/80mm output, QR scan and printer behavior pending |
| Multi-branch | Service/offer owner administration is branch-scoped in code and its guarded RPC is installed on QA; broader paths not re-estimated | Owner-authenticated cross-branch isolation run pending |
| Backups/offline emergency | Integrated local DB+Storage restore path now captures/restores exact object owner/identity/timestamps/custom metadata and tests empty-target guards synthetically; whole platform configuration is not included | Docker-backed two-stack restore, recovery/scheduler observation, plus authorized offline reception restart/replay acceptance pending |

No credible project-wide remaining-hours total is asserted in this checkpoint.
The scoped scores and the CV-specific 0 h code / 2–6 h infrastructure / 1–2 h
acceptance estimates above are the current evidence; historical aggregate
ranges elsewhere in dated notes are not current estimates.

### Newly itemized remaining programming and acceptance

| Remaining item | Programming estimate | Acceptance/setup estimate |
| --- | ---: | ---: |
| Per-service checklist templates, worker/time events and owner aggregate report | **0 h** for this implemented slice | **1–2 h** owner + assigned-worker QA review; current QA has no saved service template or quality rows |
| Service-quality manager override | **0 h** for the bounded code slice; explicit role permission, immutable audit and fail-closed rules are implemented and installed on QA | Included in owner/cashier/manager acceptance; no manager account was granted the permission in this implementation |
| Typed Walk-in quality snapshot coverage | **0 h** for local schema/integration code; typed Walk-in binding is covered by synthetic local scenarios | Included in grouped QA acceptance; hosted authenticated Walk-in behavior still needs direct proof |
| Matched-period quality comparison | **0 h** for this bounded code slice; equal periods and a minimum of five samples on each side are enforced | Owner acceptance after authorized QA quality data exists; current QA has 0 checks/templates |
| Owner evidence-review deferral | **0 h** for this bounded code slice; reasoned, version-checked, idempotent and terminal over an immutable snapshot | Included in grouped owner review; confirm audit reason, stale-snapshot behavior and fresh-proposal continuation |
| Owner-controlled customer history availability | **0 h** for the bounded code slice; owner-only, version-checked, reasoned, acknowledged, idempotent and audited; disabled on QA | **1–2 h** grouped authenticated owner/customer acceptance; confirm owner enable/disable, reviewed link, separate visit/points consents, revocation and no redemption |
| Supplier settlement reconciliation | **0 h** for the bounded append-only external-confirmation ledger and owner cash-flow disclosure | **1–2 h** for authorized QA UI/branch review only if suitable synthetic purchase fixtures are approved; no real supplier payment is required or requested |
| Supplier returns / credit notes | **0 h known code remaining** for exact-lot FIFO reversal, append-only credit note, idempotency, scoped UI and owner finance disclosures | **1–2 h** isolated QA acceptance after migration review/application with approved synthetic fixtures; no real supplier return |
| Integrated database + Storage restore | **0 h known code remaining; 0–2 h contingency** after the first stack drill. Exact metadata and owner identity are restored in the disposable stack path and synthetically tested | **1–2 h** on two separate local Docker stacks; Docker is unavailable here |
| Tax/service-mix What-if recalculation | **Not estimated / not actionable** until the owner-approved tax mapping and complete service-mix inputs are available; the current scenario intentionally does not guess | Owner must approve the tax/data model before implementation or acceptance |
| Remaining whole-project programming | **Not credibly summable yet** from this feature-level audit; full-module percentages are absent/stale for multiple areas | Grouped device/provider/owner acceptance remains separately estimated per `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md` |

Do not sum the rows above as a full-project total: conditional gaps and modules
still require a feature-by-feature source audit. Bounded code slices with zero
coding hours remaining include What-if, quality comparison/override,
evidence-deferral and owner-controlled customer-history access; the full-
project total remains unknown, not zero.

The earlier **12–24 h coding / 4–8 h acceptance** estimate for the no-app
loyalty consent path is superseded by this checkpoint. Its code is implemented
locally and its migration is applied to isolated QA; the remaining **2–4 h** is
only the owner-led acceptance described above. No production action is included.

## Owner AI/finance review branch-state guard — 2026-11-27

- Closed a server-side authorization inconsistency in the transaction-level
  financial review: listing and counting cases already required an active
  branch, but recording a review decision could rely on owner access to a
  branch after it had been disabled. The live decision wrapper now checks the
  current authenticated owner role, selected case branch access, and active
  branch state before delegating to the append-only/idempotent decision writer.
- Applied only to isolated QA `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) as
  hosted migration `20261127084330_owner_financial_review_active_branch_decision`.
  Readback confirmed `SECURITY DEFINER`, fixed `search_path=pg_catalog`, execute
  granted to `authenticated`, and denied to `anon` and `service_role`. No case,
  decision, financial row, or branch state was written in hosted QA.
- Local migration replay and synthetic PGlite scenario pass **138/138**. The
  new case asserts that an inactive-branch decision is rejected without an
  audit write, then permits one decision after reactivation. Owner finance,
  cash-flow, What-if, payroll, and recruitment Flutter selection passed
  **41/41**. These are local tests; no authenticated QA owner decision or live
  forecast was performed.
- Security Advisor remains at 317 private-RLS/no-policy informational notices,
  23 authenticated public SECURITY DEFINER warnings, and leaked-password
  protection disabled. These are pre-existing project findings; this migration
  added no exposed SECURITY DEFINER endpoint and did not broaden grants or add
  generic RLS policies.
- Add the active/inactive branch decision scenario to the consolidated owner
  acceptance run. The marketing schedule/audience/draft-retry/provider checks
  remain in that same plan; no campaign or notification was sent.
- This targeted gate does not change whole-module percentages or the broad
  estimate. Financial review and cash-flow programming remain scoped code
  coverage, while authenticated owner review, populated-data adequacy, and
  operational acceptance remain separate.

## New implementation — customer-store payment status recovery and receipt detail — 2026-11-27

- Closed a customer-facing gap in the durable product-order retry: after a
  successful card-terminal preference checkout, recovery now returns the
  customer's saved preference and an explicit unpaid/awaiting-cashier status.
  The reader scopes the private preference by request, authenticated customer,
  and order. It never creates or confirms a payment. Legacy orders without a
  saved preference remain unpaid and are labeled as unrecorded.
- In customer order history, the store-order detail now has a payment-status
  action that resolves the linked receipt using the existing authenticated
  invoice RPC, then verifies the token, invoice, order, current customer and
  session generation before presenting payment state. Collected/balance values
  are validated; cash/card subtotals are hidden if the server breakdown does
  not reconcile. No card credentials or terminal reference are shown.
- QA migration `20261127110000_customer_store_checkout_payment_summary.sql`
  is installed only on `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) as hosted
  version `20261127071324`. Readback confirms the existing private preference
  table retains RLS; the private recovery function has fixed `pg_catalog`
  search path, denies anon execution, and remains authenticated-only through
  the existing public invoker wrapper. Production was not modified.
- Verification: Flutter customer payment/invoice-history tests **10/10**, focused analyzer clean,
  local PGlite migration/integration **138/138**, `git diff --check` clean.
  PGlite exercises the actual idempotent product-order payment-preference RPC,
  restart recovery, privacy of the preference table, and denial of another
  customer's retry. This is synthetic/local evidence; live customer sign-in,
  order-history rendering and receipt payment readback remain in the unified
  QA acceptance plan. No money was collected and no card provider was enabled.
- The customer application whole-module score remains unestimated; 76% is kept
  only as the last comparable invoice/return-display subscore. The broad
  project estimate remains **9–89 h** programming/integration plus **43–99 h**
  operational acceptance because this bounded slice does not close a whole
  module or replace remaining cross-module work.

## Internal mobile QA build checkpoint — 2026-11-27

- Built an Android debug APK and an iOS arm64 device debug bundle with the
  isolated QA defines. Also built and installed/launched the iOS Simulator
  app on the available iPhone 16 / iOS 18.6 simulator. Artifacts and checksums
  are under `outputs/internal-qa-2026-11-27/`.
- Customer/booking/loyalty/offers/invoice/receipt regression selection passed
  **160/160** Flutter tests. A second selection covering marketing/inbox,
  assistant, HR/payroll, inspection, printing and branch localization passed
  **101/101** Flutter tests. This is local automated evidence, not authenticated
  QA acceptance. No Android device was attached; the iOS physical-device bundle
  is unsigned and requires the organization's normal Apple signing identity
  and profile before installation on an iPhone.
- Deno is not installed in this workspace; the Edge Function contract suite
  could not be run here. No campaign dispatch was invoked.
- This checkpoint improves mobile build availability, not customer-app feature
  completeness: whole-module programming score remains **unestimated**; 76%
  remains only the scoped invoice/return-display subscore. Existing broad
  engineering/integration range stays **9–89 h**, and acceptance stays
  **43–99 h** pending a feature-by-feature audit and authenticated/device
  acceptance. No external submission occurred.

## New implementation — one-time cashier PIN rotation and function hardening — 2026-11-27

- Individual review found a concrete PIN confidentiality conflict: the owner
  screen exposed a current PIN after MFA, while the accepted security rule is
  show-once at issue/reset. QA migration `20261127061646` makes the legacy
  recovery RPC a reset-only invoker stub and removes its grants; rotation now
  stores only the salted verifier and clears a prior encrypted copy. Migration
  `20261127062117` cleared existing encrypted PIN copies while preserving
  active PIN hashes, records and sessions. No user PIN was read or changed.
- Removed PIN reveal from Employee Management and from the `cashier-pin` Edge
  action. Creating, resetting or disabling remains owner-only and requires
  fresh TOTP MFA; the new six-digit value is returned only once by the existing
  issuance response. The client and both Edge functions accept fresh `totp`
  only; generic `otp` is excluded because it may mean email or SMS one-time
  authentication. No SMS flow was added. QA Edge `cashier-pin` version **12**
  is active with JWT verification enabled. The separate `cashier-terminal`
  owner-action Edge function is version **5** and applies the same fresh
  TOTP-only rule; its existing pairing endpoint keeps `verify_jwt=false` but
  performs one-time-code and owner/session checks in the function body.
- QA readback: reveal RPC is SECURITY INVOKER; authenticated and anon execute
  are both false; the function body rejects recovery; encrypted copies **0**;
  active PIN rows **2**. Security Advisor authenticated public SECURITY
  DEFINER warnings fell **24 → 23**. Production was untouched.
- An additional remaining warning, `get_public_customer_coupons()`, was checked
  against its hosted definition and table grants/policies. The function returns
  only active, time-valid, explicitly public coupon fields and applies the
  caller/target-customer filter; the underlying coupon table is owner-policy
  only under RLS. Its fixed-search-path definer is therefore an intentional
  read gateway, not a candidate for a blind invoker conversion or broad table
  grant. The finding remains tracked because it is still callable by
  authenticated users.
- Two account/transaction warnings were also inspected in the hosted database:
  booking-discount approval binds the active cashier PIN session, branch,
  original invoice terms and independent manager worker, rate-limits failed
  manager PIN attempts, and returns a single-use approval; marketing-open binds
  the recipient row to `auth.uid()` and records an open once. Both use a fixed
  `pg_catalog` search path. No unsafe path was established, so neither was
  altered.
- Verification: local PGlite migration/integration **138/138**, Employee Admin
  Flutter **15/15**, targeted `flutter analyze lib/employee_admin.dart` clean,
  and `git diff --check` clean. There was no live owner/cashier login, PIN
  reset, or terminal acceptance.
- Whole-module percentages and estimates remain unchanged: this closes one
  credential-handling path but does not finish customer, marketing delivery,
  AI, HR, printing/device, or branch workflows. The other 23 exposed definer
  findings still need individually evidenced review; private RLS INFO items
  are not a reason to add generic policies.

## Previous implementation — scoped Supabase function hardening — 2026-11-27

- QA-only migrations `20261127054016_cashier_shift_totals_invoker_guard.sql`
  and `20261127054508_guarded_definer_wrappers_invoker.sql` are installed on
  `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) as hosted versions `20261127054215`
  and `20261127055147`. Production was not modified.
- The cashier shift-total public RPC now runs as `SECURITY INVOKER`; its private
  calculator keeps a fixed search path and checks the active user, cashier
  branch access, and the owner/finance scope before reading ledger totals.
- Nine public delegators/orchestrators across cashier checkout, marketing, AI,
  inventory, payroll and employee activity now run as invokers. Their private
  helpers retain fixed-search-path `SECURITY DEFINER` execution with existing
  actor/owner/branch/self checks. Authenticated execution is granted only to
  those guarded helpers; anon execution remains denied. This removes duplicate
  elevation without adding general table policies or changing feature data.
- Local PGlite migration/integration suite: **138/138**. New checks cover the
  public invoker mode, the private helper ACLs, anon denial, owner/cashier paths,
  and rejection of unauthorized direct helper calls for shift totals, cashier
  cash tender/checkout state, campaign analytics, marketing audience preview,
  inventory summary, AI analytics, payroll allocation and commission reporting.
  This is synthetic local evidence, not a live Auth-session acceptance run.
- QA readback confirms all ten affected public RPCs execute as invokers, remain
  authenticated-callable, and deny anon. Security Advisor count for
  authenticated public SECURITY DEFINER functions moved from **34** to **24**.
  The remaining 24 are still under review; they include sensitive financial,
  cashier and account-bound flows and were not bulk-revoked. Advisor also shows
  317 private-schema RLS INFO entries and one disabled leaked-password-protection
  warning. A read-only ACL check found 307 private RLS/no-policy tables with no
  direct anon/authenticated read or write grants; no blanket policies were
  added. The Auth setting remains an owner configuration/acceptance item.
- Whole-module programming percentages and broad remaining hours are unchanged:
  this hardening narrows several API privilege boundaries but does not complete
  customer, marketing-delivery, AI, HR, print/device, or branch workflows. The
  current module scores above remain scoped only to the named subflows.

## New implementation — branch-scoped service and offer administration — 2026-11-27

- Replaced the default-branch-only service/offer read and save path with an
  explicit branch selector in the owner screen. Switching branches clears the
  prior data before loading the selected branch; edits and new service/offer
  saves carry that branch through the request.
- Added migration
  `20261127050000_owner_branch_scoped_service_promotions.sql`, applied only to
  isolated `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) as hosted migration
  `20261127050653`. Readback shows authenticated invoker wrappers, no anon
  execution, and private owner-checked implementations. The migration performs
  no business-row writes. Security Advisor remains at 34 existing exposed
  definer-function findings, 317 private-schema RLS informational findings,
  and the existing leaked-password-protection warning; it reports no finding
  for either new public wrapper.
- Synthetic local integration exercises empty branch reads, selected-branch
  create/read, exact idempotent retry, refusal to move an idempotency key to a
  different branch, refusal to edit a service from another branch, employee
  denial, and anon denial: **134/134** database scenarios. Owner promotion UI
  tests: **6/6**; coupon branch UI: **4/4**. Focused analyzer and
  `git diff --check` are clean.
- The Dart source has not been deployed to the QA web preview, and this session
  did not use an owner JWT to exercise the live screen. QA migration/readback is
  verified, but authenticated visual and branch-write acceptance remains in
  the unified acceptance plan. The broader marketing and multi-branch scores
  remain unscored rather than extrapolated from this slice.

## New implementation — branch-consistent campaign offers — 2026-11-27

- Closed a marketing/multi-branch mismatch: when the audience targets one
  branch, the linked-offer picker now shows offers from that branch only,
  clears a stale offer after switching to another branch, and checks the
  branch again before saving. Global/non-branch audience behavior is retained.
- Added `20261127051000_owner_campaign_offer_branch_guard.sql`, applied only to
  isolated QA as hosted migration `20261127051813`. The trigger checks a
  branch-targeted campaign's `offer_id` against `business_offers.branch_id` on
  insert and update. It is private, fixed-search-path, and has no direct
  execute grants; the trigger performs no outbound dispatch. A pre-migration
  read-only QA count found zero branch-targeted offer mismatches; the existing
  non-branch campaign-with-offer behavior was preserved.
- PGlite integration: **135/135**; owner campaign UI: **16/16**, including
  same-branch offer selection and rejection of another branch's offer;
  targeted analyzer and `git diff --check` clean. QA readback confirms the
  trigger definition and no new Security Advisor findings. No campaign,
  recipient, run, notification or business row was created or sent in QA.
- Campaign UI source remains local and was not published to the QA preview.
  Normal owner visual review is still pending; whole marketing-module readiness
  remains unscored rather than inferred from this branch guard.

## Follow-up — branch-scoped coupon administration

Owner coupon management now loads the branch directory, selects the default
branch initially, and lets the owner switch branches before listing, creating,
or editing coupons. A switch clears the prior branch's service/coupon data,
reloads the selected branch's catalogue, and binds the saved row to that branch.
The existing database owner policy and server-side branch checks remain the
authority; this adds no new privilege and requires no schema change. Local
widget tests cover selection, branch-specific reload and saved `branch_id`,
plus Arabic/English creation flows: **4/4** coupon tests. Focused analyzer and
`git diff --check` are clean. This source change has not been deployed to QA;
no hosted branch or coupon data was read or changed. Campaign audience targeting
remains separate work. The coupon selector is still local-only, while service
and offer branch administration is now described in the newer checkpoint above.
The overall marketing module percentage is unchanged pending campaign and
authenticated QA coverage.

The service-return flow remains verified separately: PGlite **133/133** and
focused invoice/customer/cashier tests **54/54**; the intermediate partial
return now checks owner cash reporting and shift netting. No authenticated
Staging transaction or physical printer acceptance is claimed.

- Completed the service-return UI path across the cashier queue and invoice
  document view. The cashier return action appears only when the server queue
  returns `can_return_service`; the dialog reads the server's exact service
  lines and history, displays line price/tax/discount, spent/restored points,
  earned/reversed commission, consumed-material block, required permissions,
  return actor and reason, and asks for a reason before a server quote. A second
  confirmation is required before the request is posted against the original
  invoice and open same-branch shift. An in-progress cancellation additionally
  requires the operator to confirm the vehicle and equipment are physically
  clear. The server rechecks state, permission, shift, line and quote; retries
  retain a stable request ID during an uncertain response.
- Owner/manager and customer invoice views now load the dedicated booking
  return-history RPC for `BOOKING-*` invoices and display the return number,
  reason, exact refund/tax, points spent/restored, commission reversal,
  inventory disposition, and actor where policy permits. Sign-out and stale
  invoice selection clear the cached return data. The original invoice terms
  remain immutable; card refunds and official tax credit documents are not
  claimed or enabled.
- Reviewed and applied
  `20261127031000_cashier_service_return_workflow.sql` to isolated QA
  `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) only; hosted migration is
  `20261127032251`. Schema readback confirms the queue's private service
  permission gate, authenticated-only invoker wrappers for unit/history reads,
  authenticated-only access to the existing guarded preview/confirm routes,
  no `anon` execution, and no direct execution of the internal permission gate.
  The service history includes employee display name only for owner/authorized
  manager access. No hosted booking, sale, refund, PIN, shift, points, inventory
  or payroll row was created.
- Local verification: cashier invoice/booking UI **33/33**; invoice rendering
  **6/6**; customer invoice view **4/4**; offline invoice history **18/18**;
  invoice auth replay **4/4**; PGlite database integration **133/133**; targeted
  Flutter analysis clean. Synthetic tests cover hidden unauthorized controls,
  quote-before-confirm, original invoice/shift binding, service-material block,
  return history detail, reason requirement and physical-clearance confirmation.
  These do not prove an authenticated QA transaction or printed device output.
- QA Security Advisor remains at **34** legacy authenticated public definer
  warnings, **317** private RLS-without-policy informational findings, and the
  existing leaked-password-protection warning; this migration introduced no
  new public definer warning. Production was not inspected or modified.
- Updated scoped programming readiness: POS **87%**, booking integration
  **92%**, customer invoice/return display **76%**, loyalty **77%**, booking
  commissions **82%**. Working project-wide estimate: **9–89 h** programming
  and integration preparation plus **43–99 h** authenticated/device/provider
  acceptance (**52–188 h** combined). These ranges are rough and cover broader
  project scope; this return UI work does not imply overall completion.
- The following checkpoint below closes the previously listed customer
  multi-service return-history UI gap. The next unverified work remains grouped
  in the acceptance plan: authenticated owner/manager/cashier/customer actions,
  shift close/report reconciliation and physical receipt output. Other module
  coding work remains open; see the module inventory below rather than treating
  a pending acceptance item as a programming task.

# Latest implementation checkpoint — service-line cash returns and invoice closure — 2026-11-27

- Reviewed and applied the new service-return migration to isolated QA
  `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) only: hosted versions
  `20261127025158_customer_booking_service_returns` and
  `20261127025538_service_return_reader_security_boundary`. The application
  changes no QA business rows; readback confirms the return ledger exists with
  RLS enabled, the exact-payment uniqueness index and both guarded RPCs exist,
  and the service-return history is exposed through an invoker-only reader.
- A settled, multi-service, cash-only original booking can now return one exact
  service line or cancel an unfinished line against that same invoice. Frozen
  line price/tax allocations remain unchanged; returned tax is read from the
  exact quote; points restore from the original lots by policy; only the
  completed returned service's earned commission is reversed; consumed
  materials remain consumed and any recorded-material service is blocked for
  separate review. The invoice stays active while other services/value remain
  and becomes `refunded` only when every accepted service line and the full cash
  sale have exact return proofs. The same final request still replays safely.
- Cash, same-branch shift, management permission/PIN gates, immutable reason and
  request proof, unique payment link, transaction locks, audit entry and the
  invoice status guard prevent duplicate/unauthorized movements. Mixed/card
  refunds remain disabled without provider confirmation. No tax credit note is
  represented as issued; official tax-document treatment remains pending.
- Local verification: PGlite integration **133/133** synthetic scenarios pass
  after both migration files, including pre-work cancellation, completed-line
  refund, point restoration, exact commission reversal, one original sale,
  final invoice closure and replay after closure. QA schema readback confirms
  RLS, the two RPC signatures and refund index. No QA transaction, payment,
  staff PIN or shift was created.
- Security Advisor: the new public history-reader warning was removed by moving
  its checked `SECURITY DEFINER` implementation into `private` and retaining a
  `SECURITY INVOKER` public wrapper. The project count returned to **34** other
  authenticated public definer warnings. Existing Auth leaked-password
  protection warning remains; the private-schema RLS INFO count is **317**.
- Touched programming readiness: POS **85%**, booking integration **90%**,
  loyalty **77%**, booking commissions **82%**. Working project-wide remaining
  engineering/integration estimate: **10–90 h**; authenticated/device/provider
  acceptance: **43–99 h**; combined **53–189 h**. Estimates are rough and
  separate code readiness from real-session acceptance. Next code item: surface
  per-service return/return-history actions in the cashier and owner flow; the
  new server workflow is implemented, but end-to-end UI use has not been
  verified.

# Prior implementation checkpoint — original booking returns and cashier queue — 2026-11-26

- The original booking path now freezes reviewed branch price/tax terms,
  supports invoice-bound discount/PIN approval, earns the service commission
  only on authorized completion, and supports idempotent partial cash returns
  on the same unsettled invoice. Queue balances are net of returns and cashier
  has a preview-plus-confirm return flow. Programming readiness: POS **82%**,
  booking/service workflow **82%**, customer app **70%**, employee/payroll **75%**.
- Tax classification is never guessed. Commission basis is the reviewed
  pre-discount, before-tax amount; insufficient tax evidence creates an
  owner-visible hold. Refunds append a proportional commission reversal without
  erasing earnings or restocking materials already consumed by completed work.
  Payroll/owner views show gross, reversed, net and any already-paid recovery due.
- QA-only migrations `20261126200000_customer_booking_invoice_reviewed_terms`,
  `20261126210000_customer_booking_service_commissions`,
  `20261126220000_original_booking_commission_and_installment_returns`, and
  `20261126230000_cashier_booking_return_balances` were applied to
  `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`). Readback confirms RLS on the reversal
  ledger, no direct policies/grants, no anon access to the queue, authenticated
  queue access, preserved terminal gating, and zero reversal rows. No hosted
  business transaction or production change was made.
- Verification: synthetic local PGlite integration **131/131**, focused cashier
  invoice/booking widgets **29/29**, targeted Dart analysis clean, and
  `git diff --check` clean. Hosted customer/cashier/owner operation remains
  acceptance work.
- Remaining estimate: **16–98 h** engineering/integration plus **43–99 h**
  acceptance (**59–197 h** combined). Estimates separate software from
  authenticated/device/provider acceptance and do not assume it passed.
- Still open programming work: add a new service to the same original invoice
  with a distinct work/material/commission lifecycle, and redeem monetary loyalty
  points against that invoice with correct partial-return/cancellation
  restoration. The reward-covered invoice route is not being misused as partial
  redemption. Inventory recipe consumption and installment collection/return
  remain attached to the canonical order/invoice.

# Latest implementation checkpoint — QA cashier recovery and booking gap — 2026-11-26

- Current module estimates: Revel POS **80%** and booking integration **79%**.
  The latest completed financial slice supports the original booking's partial
  and final collection on its single invoice and service-material consumption.
  Add-on services, invoice-bound manager discount/PIN approval, points
  redemption/reversal and payable booking commissions remain software gaps.
- Cashier terminal startup now preserves an approved session after a transient
  connection failure and offers retry. Invalid/missing terminal authorization
  enters the owner-approved one-use re-pair flow. The kiosk build is configured
  for isolated QA only; no device was re-paired and no owner code or employee
  PIN was entered.
- Focused recovery validation: **7/7** local tests, targeted analyzer clean,
  QA web release build successful. No production deployment or live business
  transaction was made. Manual device/PIN acceptance is grouped in
  `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md` for the final review.
- The remaining planning estimate stays **20–104 h** engineering/integration
  plus **43–99 h** authenticated/provider/device acceptance (**63–203 h** total).
  The recovery fix does not reduce that range or change other module estimates.

# Prior implementation checkpoint — POS uses the original customer booking — 2026-11-26

- Added a branch-scoped cashier queue for confirmed/in-progress app bookings.
  It returns only the unambiguous original booking→service order→`BOOKING-*`
  invoice tuple, customer/car/service details, assigned staff names and open
  shifts. An employee must have both owner-granted cashier and
  `booking_management` permission; managers do not receive this access by role
  alone. Existing owner/manager checks and the walk-in route are unchanged.
- Cash settlement is limited to the original active, positive, non-reward
  invoice and an open shift in the same branch. The server locks and rechecks
  the booking/order/invoice, accepts the exact current amount, records the cash
  tender/change through the existing payment ledger, and returns the original
  IDs. An identical retry returns the same payment; a changed retry, duplicate
  invoice, ambiguous booking, mismatched amount, cross-branch access or
  insufficient tender is rejected. Starting service opens the original order;
  it does not create another booking or invoice. Reward-covered invoices are
  identified and cannot be charged as cash; paid bookings open the same order's
  existing cashier-authorized receipt view/print screen.
- Verification: local PGlite database integration **123/123** (synthetic
  booking, customer/vehicle/staff binding, same-branch shift, idempotent cash
  collection, change, branch isolation and permission revoke); focused Flutter
  suites **39/39**; targeted Dart analysis clean; `git diff --check` clean.
  Applied to isolated QA `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) as migration
  `20261126071402`. Readback confirms fixed `search_path=pg_catalog`, anon
  execution denied, authenticated public wrappers available, and branch/role
  guards present in the private functions. No QA booking, sale, shift or
  business row was added; no production change was made. Authenticated cashier
  and customer/owner operational acceptance remains pending.
- This bounded queue/settlement slice is covered locally. POS programming
  readiness moves **76%→77%**, booking/service workflow **75%→76%**. The
  previous estimate of **34–113 h engineering/integration** is reduced by an
  estimated **2–3 h** to **31–111 h**; acceptance remains **43–99 h**, so the
  combined remaining estimate is **74–210 h**. Other unit percentages are
  unchanged; local tests do not count as hosted acceptance.
- Still incomplete in this booking path: add-on services, discount/PIN and
  reward redemption against the original invoice, partial/mixed/card tender,
  inventory consumption, earned commissions and loyalty posting/reversal tied
  to this settlement. Reward-snapshot invoices are explicitly rejected by
  this cash-only adapter. Confirmed status is required before the booking
  appears. These remain software work, not merely hardware acceptance.

# Prior implementation checkpoint — finance RPC security boundary — 2026-11-26

- Removed one exposed `SECURITY DEFINER` warning from the owner profit
  assessment. The public RPC now runs as `SECURITY INVOKER` and calls a private,
  fixed-search-path `SECURITY DEFINER` live boundary that requires a current
  owner session before reaching the existing finance aggregation. The private
  aggregator remains non-executable directly by authenticated users; the live
  gate grants only the checked entry point and grants nothing to `anon`.
- Added `20261126061201_owner_finance_profit_assessment_invoker_wrapper.sql` and
  applied it to active, isolated QA `sabiha-hub-qa`
  (`aspijgoujajgyfgvdcav`) as hosted migration `20261126061325`. Readback
  confirms the wrapper is invoker, authenticated can call the public wrapper
  and private live gate, anon cannot call either, and authenticated cannot
  execute the underlying aggregation directly. The existing owner/session
  checks and result shape are retained. Production was not selected.
- Security Advisor's authenticated definer warning count decreased **28→27**;
  leaked-password protection remains one warning and private-table RLS/no-policy
  findings remain 301 informational items. No broad grant, RLS, or role changes
  were made.
- Verification: local PGlite database integration **121/121**. Synthetic cases
  confirm owner success, manager-with-finance-report permission still cannot
  read owner-only profit, employee/customer denial, anonymous denial, and no
  direct execution of the private aggregator. Hosted QA schema/ACL readback is
  verified; normal owner/staff UI acceptance remains pending.
- Owner dashboard/finance assessment estimate moves **77%→78%**. Planning
  estimate decreases by **1–2 engineering hours**: **77–212 h total**, split
  into **34–113 h engineering/integration** and **43–99 h acceptance**. No
  other unit percentage changes.
- Acceptance: sign in normally to QA as the existing owner and confirm the P&L
  screen still loads; sign in as an existing non-owner and confirm the same
  endpoint is denied even if that employee can read a separately authorized
  financial report. Do not create identities or seed financial data for this
  check.

# Prior implementation checkpoint — stopped recurring-expense coverage — 2026-11-26

- Fixed a finance-reporting defect: intentionally voided future rows left by
  stopping a recurring expense series were treated as missing occurrences by
  `owner_finance_profit_assessment()`. The assessment now counts an occurrence
  as present when its audited row exists, including `void`; genuinely absent
  occurrences remain blockers. This prevents a valid stop action from falsely
  suppressing the period's profit-coverage result.
- Added a forward-only migration that patches exactly one predicate in the
  existing function definition and aborts if the expected source is not found
  exactly once. It does not rewrite prior migration history or business rows.
  Applied to isolated QA `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) as hosted
  migration `20261126055601_owner_recurring_expense_voided_occurrence_coverage`.
  Function readback confirms the new existence check, unchanged fixed
  `search_path=pg_catalog` and `SECURITY DEFINER`, authenticated access through
  the existing owner-gated public wrapper, and denial to `anon` and direct
  authenticated execution of the private function. Production was not selected.
- Post-migration Security Advisor totals are unchanged: 28 authenticated
  `SECURITY DEFINER` warnings, one leaked-password-protection warning, and 301
  private-table RLS/no-policy informational findings. No broad permission or
  RLS changes were made; the outstanding findings need function/table-specific
  review rather than blanket policy creation.
- Verification: local synthetic PGlite integration **121/121**, including the
  stopped-series case, paid-history preservation, exact retry/idempotency,
  employee/anon denial, and the absence of a false
  `recurring_expense_occurrence_missing` blocker. Hosted QA received the schema
  patch only; no expense, payment, or shift row was created. The focused
  authenticated owner-screen check remains acceptance work.
- Owner dashboard/finance assessment code estimate at that checkpoint moved
  **76%→77%**. The prior estimate was **78–214 h** total (**35–115 h**
  engineering/integration; **43–99 h** acceptance); the current checkpoint
  above supersedes it. This was a bounded fix, not a claim that remaining units
  are complete.
- Acceptance: use an authorized QA owner with synthetic-only expense data to
  stop a recurrence, confirm stopped amounts leave commitments, and verify the
  profit assessment reports zero missing occurrences and no false coverage
  blocker. Existing receipt/audit history must remain intact. Do not use
  production financial data.

# Prior implementation checkpoint — customer phone-review status recovery — 2026-11-26

- The customer account now recovers the latest phone-change request status from
  Supabase when the account page opens and offers an explicit refresh. It shows
  pending, expired, approved, or rejected state and only the final four digits
  of the proposed number. The self-read has no caller-supplied customer ID,
  returns no full phone, review reason, email, or audit details, and requires a
  customer profile tied to the signed-in UID. It never changes a phone number or
  substitutes email verification for phone ownership.
- Added a fixed-search-path private reader and authenticated-only invoker RPC.
  The private function independently checks `auth.uid()` against the customer
  table; private tables remain inaccessible. Staging `sabiha-hub-qa`
  (`aspijgoujajgyfgvdcav`) received migrations `20261126053545` and
  `20261126053941`. ACL readback confirms anon is denied, authenticated may call
  the public wrapper, and the wrapper is `SECURITY INVOKER`. The security
  advisor remained at 28 authenticated definer warnings, 1 Auth password
  protection warning, and 301 private-table RLS informational findings. No
  phone-change request or customer/business row was created in hosted QA.
- Verification: customer phone-profile widget tests **2/2**, profile manager
  tests **5/5**, Dart analysis clean, and local PGlite integration **121/121**.
  Synthetic DB tests verify own-request read, cross-customer null, employee and
  anon denial, four-digit-only masking, and expired state. This is local test
  data; authenticated visual QA is still pending.
- Customer app software readiness moves **68%→69%**. Loyalty, campaign, POS,
  HR/payroll, printing, and other unit estimates are unchanged. Remaining
  project estimate supersedes the prior checkpoint: **79–216 h total** (**36–117
  h engineering/integration; 43–99 h acceptance**). The acceptance allowance
  did not change.
- Acceptance: use the existing authorized QA customer and an unused synthetic
  number to create one request through the normal reauthentication and owner
  review flow; reopen the account and confirm pending status, last-four display,
  unchanged phone/history/loyalty, and no duplicate request. Then have the QA
  owner reject the synthetic request and verify the status refresh. Do not
  approve a fabricated phone-ownership claim. Confirm a second customer and
  employee receive no first-customer request data.

# Prior implementation checkpoint — campaign creation retry integrity — 2026-11-26

- Owner campaign creation now retains one campaign UUID across an uncertain
  create response. Retrying an unchanged draft/schedule reuses that identity;
  changing the payload while the prior result is unknown is blocked until the
  owner refreshes and reviews the saved row. The Supabase gateway treats a
  duplicate primary-key response as success only when the owner-readable row
  matches the immutable create fields exactly; it never updates an existing
  campaign during retry. Immediate dispatch remains disabled.
- Verification: owner campaign Flutter suite **15/15**, including a synthetic
  lost acknowledgement, same-ID retry, one stored campaign, and rejection of an
  edited retry; targeted analysis and `git diff --check` are clean. No hosted
  campaign was written and no dispatcher/provider was called.
- Campaign authoring idempotency is complete for the tested create flow; the
  broader marketing module remains **65%** because authenticated QA review and
  provider delivery remain acceptance/configuration work. From the previous
  **81–220 h** checkpoint, remaining work is **80–218 h** (**37–119 h**
  engineering/integration; **43–99 h** acceptance). No acceptance hours were
  removed, and no deployment or database migration was needed.
- Acceptance: use an authorized owner session to create a QA **draft** only,
  simulate a lost response, retry identical content, and verify one row. Confirm
  an edited retry remains blocked until the existing row is selected. Do not
  schedule or send a campaign during this check.

# Prior implementation checkpoint — customer phone-change retry integrity — 2026-11-26

- Customer phone-change requests now retain their idempotency UUID across
  retries for the same requested number in the open profile flow, including an
  uncertain/lost server response or a later local profile-save failure. A
  different requested number gets a different request identity. The screen
  keeps one manager instance for the form lifetime, and clears a completed
  attempt only after the remaining profile writes succeed. Server-side recent
  reauthentication, verified-email requirement, owner review, and the rule that
  email does not prove new-phone ownership are unchanged.
- Verification: customer profile gateway tests **5/5**, targeted Flutter
  analysis clean, and `git diff --check` clean. The retry test simulates a
  server-accepted request whose response is lost and confirms the retry carries
  the same UUID; it creates no request in hosted QA.
- This completes the in-process idempotent retry portion of customer profile
  phone-change handling; overall customer-app software estimate remains **68%**
  because account/device acceptance and other app work remain. From the previous
  **82–222 h** checkpoint, remaining work is **81–220 h** (**38–121 h**
  engineering/integration; **43–99 h** acceptance). This removes only 1–2
  estimated engineering hours. No Staging migration or production change was
  made.
- Acceptance: with an authorized QA customer, lose the first response after
  server acceptance, retry the same profile request, and confirm one pending
  owner-review row/audit event while the customer's existing phone, visits, and
  points remain unchanged. Then confirm a separate phone value does not reuse
  that request identity. No phone ownership may be inferred from email.

# Prior implementation checkpoint — emergency reception foreground replay — 2026-11-26

- Encrypted emergency-reception drafts in `pending` or `uncertain` state now
  replay in order when the signed-in staff app returns to the foreground after
  its last connectivity probe failed. Replay still performs a fresh server
  probe and uses the existing permission-checked reception RPC with the same
  immutable request UUID and payload. Account-change, conflict and uncertainty
  protections remain; this adds no offline sale, invoice, payment, points or
  capacity operation.
- Verification: emergency-reception widget suite **12/12** and targeted
  Flutter analysis clean. The lifecycle test confirms a lost acknowledgement
  is retried on foreground return with the identical request and one confirmed
  local receipt. This is fake-gateway/UI evidence, not authenticated hosted QA.
- Emergency reception replay programming moves **90%→93%**. No database or
  Staging migration was needed; no hosted or production data changed. From the
  latest 84–223 h checkpoint, remaining work is **82–222 h** (**39–123 h**
  engineering/integration; **43–99 h** acceptance). This removes only 1–2
  estimated engineering hours; acceptance effort is unchanged.
- Acceptance still needs an authorized QA staff session: queue one reception
  draft while offline, background/restore after connectivity returns, and
  verify one server receipt and audit event. Native cold-start and platform
  lifecycle behavior remain device acceptance.

# Prior implementation checkpoint — branch-consistent owner evidence — 2026-11-26

- Closed a concrete cross-branch reporting gap: the Owner Evidence screen now
  selects one active branch and loads both its business report and employee
  service evidence for the same branch and date range. It rejects mismatched
  branch/scope metadata, ignores stale responses after branch or identity
  changes, and passes that same branch into the free owner assistant. Employee
  counts remain assigned completed bookings—not productivity—and review
  averages remain hidden below three; customer identities/comments are absent.
- Added authenticated-only
  `get_owner_employee_service_evidence_for_branch(p_branch,p_from,p_to)` with an
  owner check, active-branch/date validation, and `staff_branch_access` filtering.
  The private core is not directly executable by app roles; the private live
  gate rechecks owner access. Added a follow-up that changes the legacy default
  branch employee-evidence public RPC from `SECURITY DEFINER` to
  `SECURITY INVOKER`, preserving its prior default-branch response shape through
  the same guarded private boundary.
- Applied only on isolated QA project `sabiha-hub-qa`
  (`aspijgoujajgyfgvdcav`):
  `owner_employee_evidence_branch_scope` hosted version `20261126035112` and
  `owner_employee_evidence_invoker_wrapper` hosted version `20261126035339`.
  Readback confirms both public endpoints are authenticated-only, anon is
  denied, authenticated cannot call the private aggregate core, and only the
  owner-checking private gate is callable. No QA business rows were added;
  production was not selected.
- Verification: PGlite migration/integration **121/121**; Owner evidence UI
  **5/5**; free owner assistant **24/24**; targeted Dart analysis clean. The
  synthetic DB case switches branches and confirms staff from the other branch
  are excluded, while employee and anon calls fail. A widget test confirms the
  owner report, employee evidence and assistant receive the same selected
  branch. This is code/schema evidence, not an authenticated owner-session QA
  acceptance pass.
- Security Advisor readback after the change: the authenticated public
  `SECURITY DEFINER` advisory count fell **29→28**; this employee-evidence
  public RPC is no longer among the findings. **28** other exposed RPC warnings
  still need individual authorization-path review before release. The separate
  leaked-password-protection warning remains and requires QA Auth configuration
  review. The advisor also reports 301 RLS-enabled `private` tables without
  policies (INFO); do not silence this wholesale—verify private-schema API
  exposure and table grants during the planned security review. New private
  evidence tables retain RLS and no app-role direct grants.
- Software estimates for this bounded slice: Owner dashboard/reporting
  **76%→77%**, multi-branch isolation **76%→78%**; AI, customer app, loyalty,
  marketing and other unit estimates unchanged. From the most recent consolidated
  checkpoint **88–225 h**, remove an estimated **2–4 engineering hours** only:
  **84–223 h total**, split into **41–124 h engineering/integration** and
  **43–99 h acceptance**. No live-acceptance hours were removed.
- Acceptance still needed: a normally authenticated QA owner switches between
  two active branches and checks the corresponding report/employee section; a
  staff account is denied; Arabic/English layout is reviewed. Do not seed QA
  employee, booking or review rows merely for this test. No payment, campaign,
  hardware, or production action occurred.

# Prior implementation checkpoint — owner customer lifecycle analysis — 2026-11-26

- Added owner-only, selected-branch customer lifecycle evidence to the free
  bilingual owner assistant. It counts distinct customers by their latest
  completed visit as of the selected end date: 0–90 days, 91–180 days, and
  over 180 days. It is a visit-recency proxy, not a value/loyalty judgment.
- Connected the four lifecycle metrics to the Flutter assistant's closed fact
  catalog and both customer-segment/marketing topic allowlists, so validated
  evidence can render with Arabic/English labels rather than being rejected.
- Privacy threshold is all-or-none for buckets: the total sample must be at
  least 20 and every nonzero bucket must have at least 20. If one bucket is
  smaller, every bucket count is withheld together to prevent deriving it by
  subtraction. The SQL returns aggregate counts only; there are no IDs, export
  lists, inferred marketing consent, audience creation, or campaign dispatch.
- Applied migration `20261126032355_owner_customer_lifecycle_segments` to
  isolated QA `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`). QA readback confirms the
  public RPC remains authenticated-only, the private helper has no execution
  grant for anon/authenticated/service_role, and the helper and wrapper remain
  owner-gated security-definer routines. No business records were inserted or
  edited. The owner advisor was deployed to QA as v27 with JWT verification
  enabled; production was not accessed.
- Verification: PGlite database/migration integration **120/120**; Deno
  owner-assistant tests **28/28** and type check passed; Flutter owner-assistant
  tests **24/24** and targeted analyzer passed. The database tests
  cover both eligible 20/20/20 buckets and a 25/25/5 case where all bucket
  values must be suppressed, plus staff/anon denial and absence of identities.
  Hosted authenticated owner rendering is still acceptance work, not claimed
  as passed.
- The focused delivery removes about **2 engineering hours**: current planning
  range is **86–223 h total** (**43–124 h** remaining software/data integration,
  **43–99 h** acceptance). Owner AI completion moves **66%→68%** and marketing
  analytics support **64%→65%**; the app and other units are unchanged.
- Remaining acceptance: use the normal authenticated QA owner session on
  branches with sufficient and suppressed sample sizes; verify bilingual
  rendering and staff denial. Confirm the metrics do not create campaign
  audiences or send messages. No production, payment, hardware, or provider
  operation was performed.

## Previous continuation snapshot — customer cart persistence — 2026-11-26

- New code delivered this turn: customer product carts now persist on-device
  per authenticated account across app restarts. Only product UUIDs and integer
  quantities are stored; prices are always re-read from the current catalog,
  while customer details, addresses, coupons, and checkout payloads remain out
  of local cart storage. On first sign-in, a guest cart merges only into that
  account's saved cart. A server-recovered open or completed order takes
  precedence and clears the local cart copy. Unavailable products are removed
  after catalog refresh with a bilingual notice. Customer app programming
  estimate moves **67%→68%**.
- Evidence: the customer-focused Flutter suite passed **113/113**, including
  cart-store tests **4/4** and checkout-recovery tests **14/14**; targeted
  analyzer and diff check are clean. No schema change, hosted QA write, sale,
  or payment was needed; authenticated restart and account-isolation
  acceptance remains pending.
- Remaining estimate, superseding the preceding checkpoint: **88–225 h total**
  (**45–126 h engineering/integration**, **43–99 h acceptance**). This bounded
  slice removes about 2 engineering hours; acceptance time is unchanged.

## Cashier shift branch snapshot isolation — 2026-11-25

- Branch changes now immediately clear the prior till rows and show loading
  before requesting the next branch. Shift/owner-staff responses are staged
  locally and applied only if the request generation and signed-in actor still
  match. A defensive branch filter prevents rendering or acting on a shift row
  whose `branch_id` differs from the selected branch.
- Verification: cashier branch-isolation and shift-close suites **7/7**;
  targeted analyzer and `git diff --check` clean. The isolation unit test
  exercises mismatched rows and the no-selected-branch state; this was local
  code evidence, not a hosted multi-branch session.
- POS remains **76% (17–31 h remaining)**, bookings **75% (4–11 h)**, and
  multi-branch isolation **76% (8–19 h)**. Consolidated plan stays **110–252 h**
  (**67–153 h engineering/integration preparation; 43–99 h acceptance**).
  No estimate is reduced from a rendering guard; authenticated branch-to-branch
  shift close and owner-report acceptance are still pending.

## Employee payroll snapshot isolation and unavailable-value handling — 2026-11-25

- Added request-generation and identity/branch checks around staff payroll,
  completed-service activity, and branch-shift reads. A late response can no
  longer replace a newer snapshot. Changing the selected employee or branch
  clears the prior employee/branch-specific values while the new read runs.
- The employee dashboard now shows an unavailable marker instead of treating
  malformed, non-finite, or missing compensation, attendance, or rating data as
  a verified zero. Valid payroll and role-gated controls remain unchanged.
- Verification: HR/payroll widget tests **11/11**; employee-dashboard tests
  **8/8**; targeted Dart analysis and `git diff --check` clean. These are local
  tests only; no Staging data, employee records, payroll, or production was
  changed in this slice.
- Software estimates remain HR/payroll **69% (11–24 h remaining)** and the
  consolidated plan **110–252 h** (**67–153 h engineering/integration
  preparation; 43–99 h acceptance**). No percentage is increased for this
  bounded safety fix. Populated-data payroll/commission reconciliation and
  authenticated cross-branch acceptance remain open.

## Loyalty, campaign delivery, and owner-assistant follow-on — 2026-11-25

- Loyalty review found that the customer point reader could expose an offline
  reception-profile balance under the broader visit-history link without a
  distinct acknowledgement for that wallet display. Added the separate
  read-only consent boundary in
  `20261125101145_loyalty_offline_mixed_points_read_consent.sql`, including
  customer/session/link-bound acceptance and revocation records. A linked
  customer can view the reception-profile points only after consent; phone or
  email alone never links a profile or proves ownership. This consent does not
  authorize redemption. Existing cashier invoice earning, owner-reviewed
  account linking, payment gating, redemption consent, and refund offsets were
  retained without changing policy or activation settings.
- Applied the additive migration to isolated QA `aspijgoujajgyfgvdcav` as hosted
  version `20261125102415`. QA readback confirms both private tables have RLS,
  direct reads are denied to anon/authenticated, and exposed routines require
  an authenticated customer session. Consent/revocation rows remain zero; no
  customer, points, invoice, payment, or other business data was written.
- Marketing dispatcher review found a delivery-accounting edge case: FCM HTTP
  2xx without a response message name was treated as failure. The worker now
  records the provider's successful response as accepted even without that
  optional identifier, preventing a duplicate-send retry classification.
  A synthetic no-network unit case covers this outcome. The dispatcher is not
  deployed to QA and no campaign or notification was sent.
- The free owner assistant now recognizes additional common Arabic/English
  wording for sales, collections, profit, and forecast questions, while keeping
  answers mapped to existing owner-only, branch-scoped evidence and rejecting
  unsupported prompt text. Deployed owner-evidence-advisor QA v25 with JWT
  verification still enabled; an unauthenticated probe returned 401. No owner
  data query, paid model, campaign, or production change occurred.
- Verification: database migration/integration replay **113/113**; mixed
  points consent UI **14/14**; Edge statistics/free-assistant/dispatcher
  contracts **43/43**; owner-chat UI **14/14**; targeted Dart analysis and
  `git diff --check` clean. These are local and negative-auth/schema checks,
  not authenticated customer/owner workflow acceptance.
- Percentages and consolidated planning estimate remain unchanged at this small
  checkpoint: loyalty **66%**, marketing **64%**, AI **66%**; **110–252 hours**
  remaining. The offline points view still needs customer acceptance, while
  full loyalty redemption and hosted end-to-end earnings are not closed. QA
  campaign provider dispatch and authenticated live assistant rendering also
  remain unproven.

## Customer product checkout durable restart recovery — QA schema + local code — 2026-11-25

- The legacy customer product shop now uses the same durable recovery protocol
  as delivery checkout. It stores only the request UUID locally; the exact
  customer-owned payload and outcome stay in the private server retry record.
  After app restart/sign-in, an open order draft is restored and editing stays
  locked. A committed order is shown as a saved-order summary until the customer
  acknowledges it; the UI does not claim that payment was collected or a receipt
  was issued. Definitive rejection is reconciled before a new attempt is enabled.
- Account binding remains enforced: an account switch clears visible personal
  cart/coupon/note state and cannot replay or reveal the previous account's
  order. The guest cart survives first sign-in. A pending delivery checkout is
  kept separate from this legacy product-store path.
- The customer delivery/order tracker now asks for explicit confirmation
  before cancelling an eligible product order and states that fulfillment
  cancellation does not issue a refund. The server's existing customer/status
  checks remain authoritative; no refund logic was added to cancellation.
- Applied additive migration `20261125093554_customer_store_durable_checkout_recovery`
  to isolated QA (`aspijgoujajgyfgvdcav`) only. It extends the existing private
  recovery reader/preparer to the store-order RPC while preserving the live
  invoice-session/customer checks and private table boundary. QA readback found
  no test order, retry, payment, or loyalty rows; no production project was
  accessed.
- Verification: isolated database migration/integration replay **112/112**;
  checkout uncertainty suite **14/14**; customer order/receipt/loyalty/offer
  regression suites **14/14**; order delivery/cancellation UI suite **7/7**;
  targeted Dart analysis and `git diff --check` clean. No authenticated
  customer checkout or payment was performed, so
  hosted business-flow acceptance remains open.
- Customer-app code estimate moves from **63% to 64%** for this durable
  recovery slice; its remaining engineering estimate moves from **21–47 h** to
  **20–46 h**. The consolidated estimate is now **110–252 h** (**67–153 h**
  software/data-path work; **43–99 h** acceptance), with the 4–9 h integration
  reserve unchanged. This does not close customer purchase/loyalty, normal-
  session QA acceptance, or device acceptance.

## Owner loyalty and staffing review — local code checkpoint — 2026-11-25

- Fixed a misleading owner loyalty control state: if the server rejects a
  branch runtime activation because a prerequisite changed after screen load,
  the switches now return to the persisted server values. The branch and
  prerequisite blocker remain visible; no settings are inferred or bypassed.
- Connected the existing owner-only staffing-demand RPC to the free owner
  assistant. It compares configured concurrent service demand with scheduled
  future shifts or recorded current/past attendance for the selected branch and
  period, and shows shortage/surplus windows. The UI explicitly distinguishes
  scheduled from clocked coverage, displays timestamps in the branch timezone,
  labels positive/negative gaps as shortage/surplus, states that sampling is at
  booking starts only, drops stale branch/identity/period reads, rejects
  malformed values, and does not create shifts or alter staffing.
- Campaign audience preview now rejects fractional, non-finite, unsafe-sized or
  internally inconsistent aggregate counts before rendering, and drops an
  in-flight count if the owner edits the audience while waiting. Preview still
  never sends. No percentage changed because dispatch/provider acceptance and
  end-to-end attribution remain unproven.
- Local verification: owner points policy **14/14**, owner assistant **22/22**
  (including staffing rendering, branch-local time display, bounded-period
  validation and blocked activation behavior), and campaigns **14/14** (including
  malformed counts and stale-response isolation); targeted Dart analysis clean and
  `git diff --check` clean. No database writes, QA records, campaign sends, or
  production operations occurred.
- This closes a small assistant presentation gap; unit percentages and the prior
  project estimate (**111–253 h overall: 68–154 h software/integration
  preparation and 43–99 h acceptance**) remain unchanged pending a larger
  implementation slice. Authenticated owner Staging rendering with populated
  bookings/shifts and the linked loyalty runtime acceptance still need normal
  authorized sessions. This UI wiring is not Staging acceptance.

## Customer store delivery-to-inventory and COGS bridge — 2026-11-25

- Delivered customer product orders now create one branch-scoped inventory sale
  movement against the already-reserved quantity. The delivery step does not
  decrement on-hand stock a second time. The movement consumes FIFO cost lots,
  preserves unknown-cost units, and the owner inventory-cost report includes
  this customer-store sale type. Replenishment recommendations already count
  this event after delivery.
- The FIFO refund allocator now recognizes the customer-store movement, so a
  permitted restocking refund restores the original cost layer and writes one
  return allocation. A retried fulfillment does not create another invoice or
  movement. The inventory ledger labels the event in Arabic and English.
- Customer offers now continue loading if the legacy point-balance query is
  unavailable. Invalid, fractional, negative or unsafe balances render as
  unavailable rather than zero; the separate canonical loyalty ledger remains
  the source for earning/redemption detail.
- Verification: isolated PGlite database integration **111/111**, including
  reserved stock unchanged on delivery, single movement/allocation, owner COGS
  reconciliation, retry idempotency, and exact FIFO reversal on refund;
  inventory purchasing UI **11/11**; customer balance parsing **3/3**; targeted
  analysis, format check, and `git diff --check` passed. The additive migration
  was applied only to QA as hosted version `20261125083721`; readback confirms
  the trigger, FIFO/report definitions, unique idempotency index and denied
  direct movement/COGS-table privileges. QA movement/invoice counts remain 0;
  production was not accessed.
- Code estimates: Customer app **63%** (was 62%) and Inventory/Purchasing
  **85%** (was 84%). These remain code estimates, not operational acceptance.
  Authenticated customer/cashier/owner Staging order execution is still pending;
  hosted schema readback is not evidence of a live sale or report acceptance.

## Customer order arithmetic and safety follow-on — 2026-11-25

- Customer product-order summaries now fail closed for non-finite or
  overflow-sized line/fee/discount values, quantity fractions, and totals that
  cannot be represented to exact minor-unit precision. This keeps malformed
  legacy/read payloads from showing `Infinity` or an unverified amount; the
  server remains the authority for coupon eligibility and checkout pricing.
- Regression coverage includes finite-value overflow, non-finite line values,
  unit-price multiplication overflow and fractional product quantities.
- Verification: customer order, shift close, LAN print and payroll export
  focused suites **23/23**; targeted analyzer clean; `git diff --check` clean.
  No database changes, QA business writes, or production changes.
- Customer-app completion remains **62%** and other unit estimates are
  unchanged: this is a display-integrity safeguard, not an authenticated order
  acceptance result. Purchase/loyalty, signed package and device acceptance
  remain in the consolidated acceptance list.

## POS and print safety follow-on — 2026-11-25

- Shift-close variance now compares counted and expected values at the currency
  cent, avoiding false discrepancy prompts from binary floating-point sums;
  amounts outside exact minor-unit arithmetic fail closed.
- The LAN print bridge rejects all ASCII control characters in document/printer
  identifiers and truncates long document names by Unicode code point so a
  surrogate pair cannot be split in the JSON request. It still submits once;
  timeout remains uncertain and is never retried automatically.
- Verification: focused cashier-shift, LAN bridge, and payroll export suites
  **16/16**; targeted Flutter analysis clean; `git diff --check` clean. No
  database migration or QA business row was needed. No physical printer was
  available, and queue acceptance is not evidence of paper output.
- Module percentages remain unchanged because this safety work does not replace
  hosted workflow reconciliation or hardware acceptance. Staging and production
  data are unchanged.

## Latest continuation — QA inventory migrations and safe reconciliation displays — 2026-11-25

- QA only: applied the additive partial-purchase-receipts migration to
  `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`), recorded by Supabase as hosted
  version `20261125073521`, followed by index migration
  `20261125073723`. Both application calls succeeded. Readback confirms the
  receipt-line table and RLS are present, anonymous direct access is denied,
  the guarded authenticated receipt RPC remains available, and the three new
  covering indexes exist. QA receipt/receipt-line rows remain 0; no purchase,
  stock movement, sale, payment, or supplier record was written.
- Security advisor returned no target finding for the receipt tables. The
  performance advisor no longer reports their foreign keys as unindexed; it
  reports only that the new indexes have not been used yet, expected while QA
  has no receipt rows. Other project-wide historical advisor findings remain
  outside this change.
- Cashier shift close now validates the counted cash before submission, limits
  input to two decimal places, and requires a short reason for any difference;
  the server remains the final authority. Payroll owner summaries and PDF
  exports now show missing/invalid payout-ledger values as unavailable instead
  of inferring zero paid or the entire snapshot as unpaid. Payroll can now be
  exported as a bilingual-direction XLSX with summary, branch allocation and
  commission sheets; owner audit reasons are omitted from employee exports. LAN
  print preflight rejects blank/control-filled document names before networking;
  a genuine timeout remains uncertain and is never retried automatically.
- Local verification: PGlite database integration **111/111**; focused POS
  checkout, shift, payroll PDF/XLSX and printer suites **48/48**; Flutter
  analysis and `git diff --check` passed. Staging has not received a test shift
  or payroll record. Production is untouched.
- Unit completion percentages remain unchanged: these safeguards and export
  additions do not replace populated Staging or device acceptance. The earlier
  receipt entries below are historical; current QA state is recorded here and in
  `docs/STAGING.md`.

## Inventory implementation — partial purchase receipts and branch stock valuation — 2026-11-25

- Purchase receipt now supports multiple immutable, idempotent receipt records
  per supplier order. Operators enter quantities physically received; stock and
  FIFO layers increase only for those quantities. Orders remain partially
  received until complete, and cancellation closes only the unreceived balance
  while retaining stock already received.
- Inventory context shows ordered, received and remaining quantities. Owner
  purchase summaries value only immutable receipt quantities at purchase-line
  cost and group by branch-local receipt date. Replenishment subtracts only
  confirmed, still-unreceived units, avoiding double counting.
- Local evidence: inventory purchasing UI **10/10**; PGlite database
  integration **111/111**, including partial receipt, same-request idempotency,
  changed-payload and over-receipt rejection, FIFO cost layer creation, partial
  purchase report valuation, remaining-order recommendation, final receipt,
  and cancellation that preserves received stock. Targeted analysis and
  `git diff --check` passed.
- At this historical checkpoint, the migration was prepared locally and had not
  yet been applied to Staging; the later QA application is documented above.
  No hosted inventory or order rows changed. Inventory software estimate is **82%**;
  hosted authenticated receipt→sale→refund acceptance remains pending. Overall
  planning estimate is approximately **114–256 hours**: 71–157 h
  software/integration preparation and 43–99 h authenticated, provider, device
  and other acceptance.

## Latest code stage — visible, branch-bound replenishment review — 2026-11-25

- The owner assistant now presents SKU-level replenishment quantities from the
  guarded branch RPC. It shows on-hand stock, confirmed unreceived inbound,
  recorded 28-day use, supplier lead time, MOQ and review quantity. It is a
  read-only review and cannot create a purchase order. Changed-branch/identity
  stale responses are dropped, and malformed quantities fail closed.
- Added widget coverage for selected-branch rendering and delayed-response
  isolation; inventory UI coverage now includes cancelling a partially
  received order's remainder with a reason while preserving the received-stock
  notice. No database or hosted data changed in this follow-on.
- Evidence: owner assistant UI **20/20**; inventory purchasing UI **11/11**;
  focused Flutter analysis clean. The existing local PGlite migration suite
  remains **111/111** from the preceding schema stage; it was not repeated
  because this follow-on only changed presentation and widget coverage.
- Software estimates: inventory **83%**, owner AI/insights **66%**. These
  bounded improvements reduce the broad remaining estimate to about
  **114–256 hours** (**71–157 h** software/integration preparation and
  **43–99 h** authenticated/provider/device acceptance). Hosted acceptance is
  still distinct: no authenticated purchase receipt or sale has been tested on QA.

## Follow-on code stage — per-receipt audit history in inventory — 2026-11-25

- Purchase context now includes each immutable receipt separately, with its
  short reference, receipt time, authorized receiver name, item quantities and
  captured unit costs. The inventory screen shows those records inside their
  purchase order, preserving traceability after remainder receipt or cancel.
- Local integration verifies partial and final receipts stay separate and
  chronological; the purchasing widget test verifies receipt detail and
  receiver remain visible alongside the partial-cancellation notice.
- Evidence: PGlite integration **111/111**; inventory purchasing UI **11/11**;
  owner-assistant UI **20/20** from the prior follow-on; focused analyzer and
  `git diff --check` clean. No hosted row was read or written.
- Inventory software estimate moves to **84%** (remaining **2–11 h**). Broad
  estimate: **113–255 h** remaining, split into **70–156 h** software and
  integration preparation and **43–99 h** authenticated/device/provider
  acceptance. The receipt migration was subsequently applied to QA; authenticated
  receipt lifecycle acceptance is still pending.

## Recruitment CV capability endpoint on QA — 2026-11-25

- The existing optional-CV workflow now has its `recruitment-cv` Edge Function
  deployed and active on isolated Staging `aspijgoujajgyfgvdcav` as version 1;
  `verify_jwt=false` is intentional because upload is gated by the application's
  one-time 256-bit capability, while download validates the owner JWT in the
  handler. Added a config comment to preserve that security rationale.
- QA readback confirms the quarantine bucket is private, limited to 2 MiB PDF,
  has no object policies matching this bucket, and currently contains no files.
  The endpoint returned 403 for an upload without a capability and 401 for a
  download without an owner session. It accepted no applicant record or file.
- Local contract tests: `recruitment_cv_test.ts` **5/5** passed, including
  synthetic PDF validation, one-time capability hashing, private immutable
  storage contract, replay behavior, owner authorization and non-owner denial.
  No real CV was used. A successful authenticated applicant upload followed by
  owner retrieval remains a QA acceptance item; the upload's malware status is
  still explicitly unscanned.
- This closes deployment wiring for an already implemented path, not the wider
  recruitment/HR unit. No coverage percentage or remaining-hour estimate is
  reduced on this evidence alone.

## Owner assistant: approved payroll commitments without guessed dates — 2026-11-25

- Extended the read-only cash-commitment evidence for a selected branch with
  approved payroll snapshots whose end date has passed: only the snapshot's
  recorded branch allocation is included, less owner-recorded payouts for that
  branch. Due dates are not inferred; unallocated payroll is excluded, and the
  response says owner-entered payouts are not bank/cash verification.
- This is a completed bounded software slice, not full cash-flow visibility.
  AI remains **65%** at module level because forecasting, provider/device
  acceptance and several other analytics remain. Hosted runtime acceptance is
  distinct: QA migration `20261125061018` and Edge Function v24 with JWT are
  present, but QA contains **0 payroll snapshots and 0 payroll payout rows**;
  an authenticated owner response with populated payroll remains unproven.
- Evidence: local database integration **111/111**, owner-assistant Flutter
  **18/18**, owner-assistant Edge tests **26/26**, targeted Flutter analysis,
  Deno formatting and `git diff --check` pass. Read-only QA checks confirm the
  wrapper/helper/index exist, anon cannot invoke the public RPC, and the Edge
  endpoint rejects an unauthenticated request with **401**. No QA or production
  business records were written.
- Estimate reconciliation: the **116–258 h** figures repeated in this older
  checkpoint were a 5-hour-per-boundary copy error in the software/integration
  subtotal; the acceptance subtotal and project scope did not change. The
  consolidated current estimate is **111–253 h**: **68–154 h** software/data
  integration preparation plus **43–99 h** authenticated/provider/device
  acceptance. The unit rows sum to **107–244 h**; a separate **4–9 h**
  cross-unit integration allowance reconciles them to the project range. This is
  not a scope-driven increase. AI's remaining unit estimate is **6–17 h**.
  QA owner rendering and populated-data reconciliation remain pending.

## AI arithmetic and payroll gateway contract — 2026-11-25

- What-if now returns no scenario when finite inputs overflow the arithmetic;
  it no longer risks rendering `Infinity` as a calculated result. Added a
  regression test for overflow.
- The HR gateway now requires a concrete branch-allocation implementation
  instead of inheriting a runtime `UnimplementedError` stub. The Supabase and
  test gateways implement the operation explicitly; no schema or payroll data
  changed.
- Proof: What-if tests **2/2** and HR/payroll plus PDF tests **12/12** pass;
  targeted analysis and `git diff --check` pass. This does not change AI or
  HR/payroll coverage percentages because hosted owner acceptance and populated
  data reconciliation remain outstanding.

## Safe campaign retry and queue guard — 2026-11-25

- Added a one-time, owner-initiated retry for campaigns whose latest run has a
  complete record of transient provider rejection for every recipient/device.
  The RPC rejects partial success, any in-app display, uncertain/network
  outcomes, non-transient errors and duplicate retry. It appends a private audit
  record linked to the failed run and enforces the same five-minute future
  schedule boundary. The UI exposes retry only for failed campaigns; immediate
  send remains unavailable.
- Owner run history now also includes aggregate counts for transient,
  uncertain/network, unregistered-device and other failures—without exposing
  raw provider text, device tokens, recipients or provider IDs. The pre-existing
  campaign-metrics wrapper was changed to invoker-scoped for the same boundary.
- The free owner assistant now receives these branch-scoped aggregate counts
  and explains that they are device attempts, not recipient or delivery proof;
  it explicitly says uncertain outcomes are not auto-retried. The new metric
  remains on the existing owner-checked RPC path. QA hosted migration
  `20261125045333_owner_ai_campaign_failure_metrics` is applied, and
  `owner-evidence-advisor` was updated to QA version 23 with JWT verification
  still enabled. Forecast calculations now fail closed on malformed weekly row
  counts, unsafe aggregate counts, or an invalid minimum-volume threshold. No
  campaign dispatch function or provider was invoked. What-if simulation now
  returns unavailable if finite inputs overflow during calculation.
- QA-only hosted migrations: `20261125042641`, `20261125042842`,
  `20261125043727` and `20261125043832` on `aspijgoujajgyfgvdcav`. Readback
  confirms invoker-scoped public wrappers, owner checks in private helpers,
  anon denial and private retry-audit RLS with no direct app-role grants. QA has
  one existing campaign but zero runs/attempts; no campaign or notification was
  created or sent. The dispatcher is not deployed to QA, so provider execution
  was not attempted.
- Proof: local PGlite integration **110/110**, campaign UI **12/12**, focused
  analysis, the owner-assistant suite **18/18**, What-if tests **2/2**,
  statistics tests **5/5**, and
  the Edge contract suite **26/26** pass. The QA advisor no longer flags the
  campaign-detail metrics or retry wrappers; it still reports the pre-existing
  authenticated `get_owner_campaign_performance_for_branch` SECURITY DEFINER
  RPC, whose private body checks active owner and branch scope. The private
  audit table's no-policy INFO is expected because it grants no direct access.
  Marketing stays
  **64% / 10–23 hours** until normal
  owner acceptance, sender setup and approved delivery tests exist.

## Marketing dispatch safety — 2026-11-25

- Removed the active `Send now` action from owner campaign authoring and removed
  the immediate scheduling branch in its save path. The existing future schedule
  workflow remains available with its branch-local clock and five-minute
  minimum.
- Added a database-level guard after branch-time normalization. Scheduled
  campaigns less than five minutes ahead are rejected on insert or update,
  including direct API writes. QA only: migration
  `20261125040449_marketing_minimum_schedule_guard` is applied to
  `aspijgoujajgyfgvdcav`; readback confirms the trigger and direct-execution
  denial for anon/authenticated. No campaign or recipient rows were created,
  and no notification provider was called.
- Verification: PGlite integration **109/109**, campaign UI tests **11/11**,
  focused Dart analysis and `git diff --check` passed. The overall marketing
  unit estimate remains **64% / 10–23 hours** because authenticated owner
  acceptance, sender setup and approved delivery are still open.

## Customer offers and loyalty account-switch isolation — 2026-11-25

- Customer offers, coupons, legacy points and service-visit balances are now
  bound to the customer identity and latest request that initiated the read.
  Account changes clear the previous customer's view immediately; stale
  responses cannot repopulate it. Public offers remain readable while signed
  out.
- Loyalty balance refresh uses the established customer-private Realtime
  protocol: legacy ledger inserts send only a generic hint, never ledger row
  details; the client re-reads its authorized balance. The raw ledger is still
  unpublished and authenticated whole-table SELECT remains denied.
- Local proof: customer-account response-scope test **1/1**, points hint tests
  **3/3**, order presentation tests **6/6**, database integration **108/108**,
  and focused Flutter analysis clean. QA-only migration
  `20261125034856_customer_legacy_points_private_hint` was applied and read
  back successfully. No points transaction, order or payment was created; no
  production data changed.
- Customer-app coverage remains **62%**; authenticated two-customer acceptance,
  purchase/loyalty lifecycle, signed packages and device tests remain.

## Branch-isolated owner payroll reports — 2026-11-25

- Corrected the owner finance report's payroll summary. Branch reports now
  contain only recorded salary allocation, commissions on that branch's
  service lines, and the branch's recorded signed adjustment allocation. The
  report separates all unallocated costs and does not claim bonus/advance/
  deduction subtypes that were not allocated to branches. A payroll period
  crossing the selected report window blocks only branches associated with
  that payroll, not every branch.
- The owner dashboard and A4/PDF and Excel exports show branch allocated and
  unallocated values explicitly. Recorded payouts remain a separate ledger and
  are not interpreted as branch labor cost or as a transfer initiated by the
  app. Branch-paid cash is labeled separately from the employee-wide remaining
  liability; a global liability is not called this branch's remaining cost.
- QA only: migration `owner_finance_dashboard_branch_payroll` is applied to
  project `aspijgoujajgyfgvdcav` as hosted version `20261125022300`. Schema and
  ACL readback confirms the scoped summary is used by the dashboard, the helper
  cannot be called directly by anon/authenticated, and the owner-gated public
  report remains available to authenticated sessions. No business rows were
  written.
- A second branch-report audit found that `admin_console_data` treated the
  `manager` role itself as a financial-report grant. The QA-only migration
  `admin_console_manager_finance_report_permission` (hosted version
  `20261125023646`) now requires the independent `financial_reports` permission
  for manager invoice/payment/shift/summary fields. The manager's existing
  operational console remains branch-scoped; the old private implementation
  and anonymous access are denied. QA readback verified the wrapper and ACLs;
  a signed-in manager response has not yet been observed.
- Proof: local PGlite **107/107**. The multi-branch regression verifies salary,
  commission and net adjustments reconcile to one payroll snapshot and rejects
  a manager's cross-branch report read. Owner finance dashboard/PDF/Excel
  tests **13/13**; focused Dart analysis passed. The admin-console regression
  verifies managers without the independent grant get no financial payload.
- Owner reporting coverage: **76%**; multi-branch isolation: **76%**;
  HR/payroll: **69%**. Whole-project engineering and integrated QA remaining:
  **about 117–259 hours** after the customer storefront route was connected. The larger gaps remain authenticated populated-data
  acceptance and the legacy/report paths not changed by this stage.
- Customer app follow-through: linked the existing branch-aware
  `FulfillmentShopScreen` from the primary customer product store. It exposes
  branch selection, saved delivery addresses, zone pricing, pickup and
  delivery, without introducing service delivery or a payment provider. The
  checkout itself already existed; only its unreachable customer entry was
  missing. Delivery scope/auth/idempotency tests and `delivery_support.dart`
  analysis passed. Customer-app coverage moves **60% → 61%** for this routing
  gap only; authenticated order/loyalty/device checks remain.
- Updated remaining engineering/integrated-QA estimate after both bounded
  fixes: **about 117–259 hours**. This excludes legal/tax approval, real owner or
  customer QA sessions, hardware, signing and release approval.
- Live QA owner and manager review is still pending. Add the branch payroll
  comparison to the consolidated acceptance session; do not write test payroll
  into QA without a normal authenticated workflow.

## Customer delivery order refresh — 2026-11-25

- Customer order history listens for that customer's
  `business_order_fulfillments` row. The dedicated delivery tracking screen
  also refreshes from the same RLS-scoped table events instead of waiting for
  its 20-second fallback; account switches clear visible delivery rows and
  stale reads are discarded. Both screens ignore event payloads. Delivery
  status, method, amounts, actions and errors are localized for Arabic and
  English on the tracking screen.
- Added an idempotent publication migration and applied it to QA project
  `aspijgoujajgyfgvdcav` as hosted version `20261125030222`. Readback confirms
  publication membership, authenticated SELECT grant, RLS enabled, and the
  existing customer ownership policy. It did not alter business rows.
- Local integration checks publication membership, table RLS and ownership.
  Delivery checkout/scope tests **18/18**, tracking/label tests **5/5**, order
  presentation **6/6**, database integration **107/107** and focused analyzer
  pass. Authenticated Realtime delivery is still not proven because no signed-in
  QA customer session was used. Production was not touched. Customer-app
  coverage remains 62%; this bounded improvement does not change remaining
  effort.

## Customer delivery order totals — 2026-11-25

- Fixed the customer order-history detail: it now reads the customer's own
  fulfillment record and shows fulfillment method, delivery zone and delivery
  fee separately from the coupon discount. The displayed final total adds the
  delivery fee once and is shown only when it reconciles to the server-saved
  fulfillment total to the cent; malformed or inconsistent records stay
  unavailable instead of appearing as a lower product-only total.
- Extended coverage for customer-owned fulfillment reads and confirmed another
  customer still sees no row. No database schema change was needed.
- Verification: customer order presentation **6/6**, local database/integration
  scenarios **107/107**, focused Dart analysis and `git diff --check` passed.
  This remains local proof; no authenticated QA order was created or read.
- Customer-app coverage is now estimated **62%** (61% before this narrow fix);
  the broader remaining estimate stays **22–48 hours** because signed-in order,
  loyalty, mobile-package and device acceptance remain open. Whole-project
  engineering/integrated-QA estimate stays **117–259 hours**; this bounded fix
  does not materially reduce the major remaining work.

## Latest implementation checkpoint — branch-based payroll cost — 2026-11-24

- The owner's selected basis is implemented: allocate approved salary by actual
  closed attendance minutes tagged to a branch. Service commissions stay on the
  branch service line; they are not added again as a salary allocation. Legacy
  untagged attendance and any gap remain explicit and prevent a confirmed branch
  profit. A negative unallocated adjustment cannot conceal an unallocated base.
- Owner can append an audited salary-base and net-adjustment override with a
  reason; server checks
  owner role, finance-write access to every active target branch, request
  idempotency, total not above approved base pay, and adjustment sign/magnitude
  against the approved snapshot. Audit rows are immutable
  and not directly readable by authenticated clients. Employee views do not
  disclose owner override reasons.
- Hosted QA only: migrations `20261124192407`, `20261124192834`,
  `20261124193306`, `20261124194903`, and `20261124200548`; readback
  verified HR allocation support, corrected report basis label, sign guard,
  and ACL boundaries. Health advisor clean. No populated QA attendance, payroll
  or override was written.
- The payroll PDF now displays base and adjustment allocations per branch and
  separates both unallocated balances. Employee PDF omits owner audit reason.
- Local proof: PGlite **107/107**; focused HR, export, owner finance PDF and
  dashboard tests **23/23**, including owner allocation save, branch-select
  clock-in widgets and employee PDF audit-detail privacy; targeted analysis and
  whitespace check passed.
  Live owner and employee acceptance remains pending normal QA sign-ins.
- HR/payroll is estimated **69%**; multi-branch isolation **73%**. Whole-project
  remaining engineering/integrated-QA estimate: **123–265 hours**. The decrease
  reflects this implemented code path only; external legal/tax, signing,
  hardware and credential dependencies are excluded.

## HR payroll payout reconciliation — 2026-11-24

- Completed a missing link between the owner payroll screen/export and the
  append-only payout ledger: payroll reads now include recorded paid and
  remaining amounts; the screen displays both, and PDF export includes both with
  wording that clarifies these are recorded entries, not a money transfer.
- The forward-only migration `hr_payroll_screen_payout_reconciliation` is
  applied to QA only as hosted version `20261124184555`. It changes the HR read
  function definition only; no payroll or payout rows were written.
- Local evidence: **106** PGlite integration scenarios passed. The payroll
  payout scenario confirmed 0/150 before payout, 70/80 after a partial entry,
  and 150/0 after full settlement; the existing PDF export test passed and
  targeted Dart analysis plus `git diff --check` were clean. Hosted readback
  confirms both values in the function and the ACL boundary (`anon` denied,
  authenticated public wrapper allowed, private helper denied).
- The HR screen test runner hung while mounting the full page, so no widget test
  is claimed. This does not prove a populated hosted payroll read or owner
  visual acceptance; QA's payout ledgers contain no test rows. No transfers,
  sales, or production changes occurred.
- HR/payroll stays **65%** and multi-branch isolation **70%**; broad scope still
  includes authenticated attendance-to-payroll and commission/payout/report
  reconciliation, plus systematic legacy branch-path auditing. Overall
  remaining engineering/integrated-QA estimate remains **131–273 hours**.

# Sabiha Hub — approved scope and verified status

## Employee HR branch-history access guard — 2026-11-24

- Tightened the completed-service/commission history reader to re-check current
  access to each source branch. An employee whose branch grant is revoked no
  longer receives service details from that branch; the employee/owner identity
  checks remain in place.
- Local integration suite: **106 passed**, including grant and revocation
  behavior. The isolated QA migration is hosted as `20261124181908`; readback
  confirms the guard and authenticated-only public wrapper ACL. No employee
  session read, payroll transaction, sale, payment, or production change occurred.
- This narrow access fix does not close payroll reconciliation or the broader
  multi-branch audit. HR/payroll remains **65%** and multi-branch isolation **70%**;
  remaining effort estimate stays **131–273 hours** overall.

## Owner AI forecast variability — 2026-11-24

- The free owner assistant now reports a per-series median absolute weekly
  deviation from the historical Theil–Sen trend for projected revenue, recorded
  collections and partial shift-till flow. The values are explicitly labeled as
  historical variability, **not** confidence intervals or guaranteed ranges.
- The same 12-complete-week, 8-active-week and 40-record minimum gates apply;
  insufficient history leaves the projection and deviation unavailable. The
  endpoint still reads authenticated aggregates for only the selected branch,
  and returns numeric evidence through the closed Arabic/English templates. No
  paid AI provider, database migration, business write or external service was
  added.
- Verification: **17** focused Flutter assistant tests, **30** assistant and
  statistics tests (run under the installed Node TypeScript runtime because
  Deno is not installed), a direct estimator/template check, Dart analysis and
  `git diff --check` passed; QA Web build succeeded. Deployed the Edge function
  to QA as version **21** with `verify_jwt=true`; an unauthenticated POST returned
  **401**. No authenticated forecast request or business-row write was made.
- AI/operational insights coverage moves from **64% to 65%** for this forecast
  variability display only; other unit percentages remain unchanged. Broad
  remaining engineering and integrated QA estimate: **about 131–273 hours**.

## Admin and marketing notification refresh — 2026-11-24

- Added per-recipient private Realtime hints for persisted owner/employee/cashier
  notifications. A hint contains only `admin_notification_changed`; the screen
  reloads durable content through the existing role/branch-authorized RPC. User
  identity changes remove the old channel, socket failures retain the 30-second
  refresh fallback, and a slow read can be retried. Campaign sending remains
  separate and is not enabled by this work.
- Applied additive migration `admin_notification_realtime_hints`
  (`20261124174630`) to isolated QA project `aspijgoujajgyfgvdcav` only.
  Readback confirmed private Realtime RLS and trigger/receiver definitions and
  ACLs. Owner/employee event and hint tables remain empty; no notification was
  generated to test this transport.
- Verification: **105** local PGlite integration scenarios, **36** focused
  notification/admin-console Flutter tests, targeted Dart analysis and
  `git diff --check` passed. A QA-configured web build succeeded. No signed-in
  owner/manager session was available for observing the live alert refresh.
- The integration fixture also removes an employee's branch grant before a
  second notification event and confirms that employee receives no hint; the
  branch grant is restored before the remaining own-topic and customer-denial
  assertions.
- Marketing/notifications moves from **63% to 64%** for the implemented refresh
  path only; other unit estimates are unchanged. Overall remaining engineering
  and integrated QA estimate is **about 132–274 hours**. This does not claim
  external campaign delivery, mobile push delivery, or production readiness.

## Customer order-history realtime — 2026-11-24

- Added account-bound Realtime subscriptions for customer bookings, product/service orders, order items, and invoices. Events are treated only as refresh hints; the app ignores row payloads and reloads through the existing customer-scoped RPC/queries. Auth identity changes clear the prior customer's view and load a new account after a switch, stale requests are discarded, quick event bursts are debounced, and a 30-second fallback runs only while the history screen is open.
- Applied additive Staging migrations `customer_activity_realtime_publication` (`20261124165550`) and `customer_order_details_realtime` (`20261124170019`) to `aspijgoujajgyfgvdcav` only. Readback confirms all four tables are in `supabase_realtime`, RLS remains enabled, and existing own-customer and branch-boundary policies remain present. No business rows were inserted and production was untouched.
- Local verification: **104** PGlite integration scenarios (including publication/RLS assertion), **21** focused customer order/booking/realtime-policy tests, QA-configured Web build, `dart analyze` and `git diff --check` passed.
- Not yet proven: websocket delivery and refreshed invoice/order appearance in a signed-in customer QA session. Keep customer-app coverage at **60%** pending that authenticated acceptance; there is no claim of live customer delivery from schema readback alone.

## Employee workspace separation — 2026-11-24

- Final dashboard header is **لوحة الموظف / Employee Dashboard**. The employee page has no implicit back arrow; language toggle uses persisted app preference and updates full AR/EN copy and RTL/LTR layout. Notifications, profile and approved logo remain. Logout clears the local device session and history, returns to staff sign-in, and the direct staff-home route was visually confirmed to gate back to sign-in after logout.
- QA build evidence: Web, Android debug APK and unsigned iOS debug app built with QA settings; none installed/published. Authenticated QA visual check confirmed both locale choices survive reload and direct dashboard route is gated after logout. **23/23** targeted dashboard/language/employee-admin tests passed; focused analyzer and diff checks clean.

- Dashboard polish complete: official logo, compact responsive performance cards, max-width desktop composition with two columns on wide layouts, explicit attendance/current-shift state, and readable salary/payout summary. QA Discount Approver visual acceptance completed from its normal authenticated session. Cashier control opened only to PIN entry; no PIN, sale or payment was entered.
- Combined dashboard, employee-admin and service-work tests: **23/23** including phone/desktop widths; database harness **97/97**; analyzer and diff check clean. Live owner/manager permission-editor acceptance remains dependent on separate QA identities (no active manager profile currently exists).

- Implemented a distinct bilingual staff dashboard; non-owner accounts no longer render the owner console. Dashboard data comes from an authenticated self-only Supabase reader. Cashier, discount approval and branch booking management are independent grants; Manager role alone does not grant branch-wide or owner access.
- Local evidence: **97** PGlite migration/integration scenarios; **22** employee-admin, employee-dashboard and service-work Flutter cases in Arabic/English and permission combinations; targeted Dart analyzer and `git diff --check` clean.
- QA Staging: two dashboard/auth migrations applied and ACL/function readback passed. QA has one active owner, six active employees and no active Manager profile. QA Discount Approver is an employee with cashier and discount-approval grants. No production change or sale/payment/employee write was made.
- Full live role acceptance is not complete: the current browser kept showing the old cached UI after the bundle changed; a QA SQL reader test also correctly required a live invoice session and rolled back its fixtures. The owner and Manager roles need their own authenticated sessions for hosted acceptance.
- This does not close employee payroll/attendance administration, commissions reconciliation or owner reports. The broad HR/payroll module remains estimated at **65%**; detailed remaining scope is unchanged.

## Customer app order-to-receipt checkpoint — 2026-11-24

- Customer shop-order details now show localized status, item rows, coupon terms used, subtotal, discount and final total. The amount is intentionally shown as unavailable when the source rows do not support a consistent calculation.
- An issued invoice is now reachable directly from its customer order. The route is constrained to that order; the authenticated invoice-list RPC retains live-session and invoice-ownership predicates. QA Staging migration `customer_order_invoice_link` is applied (hosted migration `20261124081711`).
- Evidence: **96** local PGlite database/integration scenarios, **32** focused Flutter customer tests, targeted analyzer and diff checks passed. Hosted SQL definition/ACL readback confirms `order_id` is present, `can_read_invoice` and live-session checks remain, anon execution denied. No authenticated customer flow was available, so that portion remains unproven.
- This closes a narrow customer-history gap, not the whole customer-app scope. Next work remains app profile/vehicle/order journeys, campaigns, employee/payroll integration, and physical print acceptance.

### Customer order/booking progress — 2026-11-24

- Added a localized lifecycle timeline to customer product/service order details
  and booking details. Product flow uses confirmed → preparing → delivery →
  delivered; service and booking flows use their recorded lifecycle stages.
  Cancellation is terminal and unknown statuses are not guessed.
- Evidence: customer order presentation **5**, invoice-link route **3**, and
  responsive booking-history UI **9** tests passed; targeted Flutter analysis
  and `git diff --check` clean. No database or Staging writes were needed.
- This is a customer-facing progress display only. Real-account acceptance and
  server-side customer order/booking lifecycle completeness remain unverified.

## Owner operations assistant and staffing checkpoint — 2026-11-24

| Area | Newly implemented | Evidence | Remaining |
| --- | --- | --- | --- |
| Service staffing | Per-branch worker requirement/duration; audited owner roster scheduling/cancellation; cross-branch overlap guard; demand versus future scheduled coverage or recorded attendance | 93 PGlite scenarios; 8 HR Flutter tests (English and Arabic narrow screens); Staging migration/ACL/table-state readback | Live owner create/cancel and populated authenticated report still untested |
| Inventory recommendations | SKU-level review units account for 28-day usage, supplier lead time, confirmed incoming orders and MOQ | Local formula/idempotency tests; Staging migration and RPC ACL checked | Authenticated owner data/query and user acceptance needed; no auto-order |
| Expense commitments | Owner assistant breaks unpaid registered expenses into overdue, due in 30 days, later and unknown-date totals | Local date/status/role tests; Staging schema/ACL checked; Edge v19 deployed with JWT | Not a full cash/liquidity forecast; no live owner session; payroll/commissions without due dates remain excluded |
| Assistant UI | Free bilingual owner evidence separates assigned booking workers from scheduled future shifts and recorded current/past attendance | Deno assistant/statistics tests 30 passed; Staging Edge v19 retains JWT | Live authenticated Staging rendering not verified |

Checkpoint tests: `node test/database/integration.mjs` **93 passed**; Deno owner-assistant/statistics tests **30 passed**; HR/payroll Flutter tests **8 passed**; targeted `dart analyze` and Deno format clean. Staging project `aspijgoujajgyfgvdcav` has migrations `20261124065248`, `20261124065636`, and `20261124070653`; `owner-evidence-advisor` is version 19 with JWT verification; unauthenticated Edge request returned **401**. `private.hr_staff_shifts` has RLS, no direct anon/authenticated reads, and zero rows. No sale, payment, production change, or release publication occurred.

## Historical coverage review — 25 November 2026 (owner operational analytics)

This dated table is retained as historical evidence. The current software
percentages and planning range are the checkpoint at the top of this file;
this older per-unit table has not been globally re-estimated in this bounded
work session.

This source-and-test estimate is not a launch-readiness score. “Complete” means
local code and focused tests cover the path; it does not imply authenticated user
acceptance or production approval. Latest hosted QA migrations added payroll
payout and product FIFO COGS schemas; no payout, sale, purchase, or refund row was
recorded. One opening-cost layer preserves the QA product stock as unknown-cost.

| Unit | Software completion estimate | Live operational acceptance evidence | Remaining engineering/QA |
| --- | ---: | --- | ---: |
| Revel POS, payments, discounts, refunds, shifts | 76% | No authenticated Staging end-to-end sale→receipt→shift→owner-report acceptance yet; QA negative-auth checks and isolated local simulations only. Tax-reviewed QA catalog setup remains. | 17–31 h |
| Booking and service capacity | 75% | No customer-authenticated hosted booking/reschedule or concurrent-capacity contention acceptance. Local behavior and schema checks only. | 4–11 h |
| Inventory and purchasing | 85% | Per-receipt history, customer delivery FIFO/COGS and owner cost reconciliation are locally covered; no authenticated hosted partial receipt→sale→refund reconciliation yet. | 1–10 h |
| Employees, HR, payroll, commissions | 69% | QA employee login is established, but no populated hosted payroll/attendance/commission reconciliation or complete cashier approval acceptance. | 11–24 h |
| Loyalty | 66% | Redemption remains deliberately off; authenticated customer consent, balance, earn/redeem and refund acceptance has not been completed on Staging. | 11–23 h |
| Customer iOS/Android app | 69% | Account-scoped product-cart restart persistence, durable server-order recovery, and self-scoped phone-review status are implemented; no complete authenticated purchase/loyalty journey or signed-package/device acceptance. Shared app flows and local tests only. | 17–42 h |
| Owner dashboard and reporting | 78% | No authenticated owner export/reconciliation against populated QA sales, payroll and purchase records; the stopped-recurring-expense profit-coverage and invoker-boundary cases still need owner-session verification. | 6–15 h |
| Marketing and notifications | 64% | No provider dispatch acceptance; QA currently has no dispatcher run evidence, and no Firebase/APNs delivery credentials were exercised. | 10–23 h |
| AI and operational insights | 66% | Branch-scoped SKU replenishment review is locally covered; populated owner output against QA business records is not yet verified. | 6–17 h |
| Receipts, QR, printing, VIP/inspection, complaints | 65% | Code/local tests cover PDF/QR and simulated LAN; no physical printer or mobile print acceptance. Recruitment CV endpoint is active on QA, but no applicant/CV was uploaded; no malware scan is claimed. | 10–22 h |
| Multi-branch isolation | 76% | Selected QA ACL/schema readbacks exist, but authenticated cross-branch report-denial and workflow acceptance has not been completed end-to-end. | 8–19 h |

Software percentages above estimate code completion from repository review and
focused local tests; the adjacent column is actual hosted/device acceptance
evidence and is deliberately reported separately. A live acceptance pass rate
will be calculated only after the consolidated runbook cases have an executed
and recorded denominator, rather than inferred from local tests or partial QA
negative checks.

This older aggregate table is superseded by the latest checkpoint at the top of
this file: **77–212 h total**, with **34–113 h engineering/integration** and
**43–99 h acceptance**. It excludes tax-accountant/legal decisions,
SMTP/Firebase/APNs/vendor credentials, hardware, store signing and launch
approval. The unit-row ranges below are coarse historical slices and are not a
replacement for that consolidated estimate.

### Customer delivery address book — local implementation checkpoint (2026-11-24)

- Delivery checkout now lets a signed-in customer add, select, edit and delete saved
  delivery addresses. Selecting one fills the existing checkout fields; delivery
  zone and fee remain server-quoted and revalidated at final review. Address fields
  are cleared when the authenticated account changes.
- Added `customer_delivery_addresses` with customer ownership, RLS, authenticated
  CRUD, international-phone and size constraints, and an updated-at trigger. Staff
  sessions and accounts without a matching customer profile cannot access rows.
- Applied to isolated Staging project `aspijgoujajgyfgvdcav` as hosted migration
  `20261124150137_customer_saved_delivery_addresses`. The actual hosted list ended
  at `20261124133745`; local version `20261124144020` was forward-ordered. After
  application, the source migration was aligned to hosted version `20261124150137`;
  the original file is preserved under `work/migration-source-archive/`. Existing
  migration history was preserved. Readback confirmed RLS enabled, four owner
  policies, anon SELECT denied, authenticated CRUD grants present, trigger function
  not API-executable, and zero saved-address rows. Security advisor returned no
  finding for this table/function; project-wide pre-existing advisor warnings were
  outside this change.
- Owner delivery settings were corrected to read/write `business_branches` for the
  selected branch, and zone listing/create/edit/toggle now use that branch ID. The
  public order quote already validates the same branch and accepts product items
  only. This checkout remains cash-on-delivery or pickup collection; no card
  payment provider was added or represented as active.
- Evidence: **101** local PGlite integration scenarios passed, including separate
  branch-zone fees and rejection of a service wash in product delivery; **18** focused
  Flutter delivery/auth-scope tests passed; analyzer and `git diff --check` clean.
  The new owner-settings widget harness did not finish, so its visual interaction is
  not claimed as verified. No authenticated customer CRUD was performed on Staging.

### Increment after the coverage snapshot — staffing, purchasing and commitments

Owner catalogue settings now include branch-local workers per service and product
supplier lead time/MOQ. Owner HR now schedules/cancels future employee shifts per
branch with branch-local time, same- and cross-branch overlap and approved-leave validation,
idempotency, and audit events. Staffing analysis compares required workers at overlapping
booking starts with future scheduled shifts or actual recorded attendance for
current/past windows; booking-assigned staff remain a separate measure.
Replenishment uses recorded 28-day movement demand,
lead time, confirmed ordered-but-unreceived inventory, and MOQ. It proposes review
quantities only and places no order. A separate assistant view aggregates explicitly
recorded unpaid expenses by overdue/30-day/later/unknown due date; it is not total
cash or a comprehensive future-liquidity forecast.

Staging migrations are recorded as `20261124061245`, `20261124062358`, `20261124065248`,
`20261124065636`, and `20261124070653`; Edge `owner-evidence-advisor` is version 19 with JWT verification
enabled. Roster table RLS/ACL, zero rows, authenticated-only wrapper grants, and
unauthenticated Edge rejection were verified. Authenticated owner writes and live
assistant rendering remain unverified. Local verification: **93 PGlite scenarios**,
**30 Deno assistant/statistics tests**, and **8 HR/payroll Flutter tests** passed.
Targeted Dart analysis and Deno format are clean. No full Flutter suite was rerun.
The previous
full Flutter result (944 passed, 13 skipped) predates these finance/inventory changes
and was not rerun. QA migrations `20261123170000`, `20261123190000`, and
`20261123200000` add commission payouts, payroll payouts, and FIFO product COGS;
`20261123210000` and `20261123220000` add service material costs and FIFO cost-aware
branch transfers; `20261123230000` adds branch-resource maintenance windows;
`20261123240000`–`20261123260000` add the owner profit assessment;
`20261123270000` adds owner inventory purchase reporting; `20261123280000` adds
the branch-local maintenance clock; `20261123290000`, `20261123291000`, and
`20261123292000` add branch-local campaign scheduling and dispatch-safety handling.
Hosted versions are `20261123155446`, `20261123160203`, `20261123160554`,
`20261123164027`, `20261123165030`, `20261123172033`, `20261123172602`, and
`20261123172928`. The latest schemas are applied in QA and their ACLs were read-checked;
QA holds one unknown-cost opening layer but no allocations or returns. Payout/audit
ledgers are empty. No production change, payment or release occurred.

## Campaign audience preview — 2026-11-24

- Added a bilingual audience-size preview to owner campaign authoring. It calls an owner-checked database RPC and shows only the aggregate count with marketing consent and the count matching the selected segment; customer IDs, contact details, and recipient lists never leave the database.
- Segment matching covers all, selected IDs, new, inactive, loyalty-threshold, and branch-associated customers. The preview is cleared when audience inputs change and explicitly says it does not confirm a send or channel availability. Preview never sends a notification.
- Added migrations `20261124160000_owner_marketing_audience_preview.sql` and `20261124161000_owner_marketing_preview_private_acl.sql`. Staging QA `aspijgoujajgyfgvdcav` records hosted versions `20261124072218` and `20261124072332`. ACL readback: anon cannot call; authenticated may call the owner-checked public wrapper; direct authenticated invocation of the private implementation is denied. Both functions use fixed `search_path=pg_catalog`.
- Verification: campaign Flutter suite **9 passed**; database integration suite **94 passed**; `dart analyze lib/owner_notifications.dart` clean. The UI test confirms an aggregate preview appears and no campaign is inserted or dispatched. Staging schema/ACL were read-verified; no owner JWT was used to view live audience counts. Production and business data were untouched.
- Still pending: owner-authenticated Staging review against real opt-in populations and confirmation that global channel delivery settings are active. This improves authoring safety but does not enable dispatch or prove push/email delivery.

## Campaign outcomes and owner-assistant link — 2026-11-24

- Added a private, owner-gated aggregate history RPC for campaign runs. The owner campaign screen now shows recipient count, Push provider acceptance, in-app placement/open counts and in-app open rate per run. Push acceptance is not device delivery, and the screen explicitly states that campaign-to-sale/coupon attribution is not available.
- Added a branch-scoped campaign performance fact to the free owner assistant. It counts explicit branch-targeted runs and recipients, accepted Push attempts and in-app opens, with no customer identities or sale-causation claims.
- Applied source migrations `20261124170000_owner_campaign_run_metrics.sql` and `20261124172000_owner_campaign_branch_ai_metrics.sql` to isolated Staging `aspijgoujajgyfgvdcav`; hosted versions `20261124073821` and `20261124075333`. Readback confirmed anon cannot execute either public RPC, authenticated callers can reach only the owner-checked public wrappers, and authenticated callers cannot execute private helpers or directly select campaign run/recipient/delivery/event tables. Staging run and recipient tables remain empty.
- Deployed `owner-evidence-advisor` to Staging version 20 with JWT verification enabled. No owner token was used; live owner rendering and populated metric values remain unverified. No campaign was scheduled/dispatched and no production data or settings were touched.
- Local proof: PGlite integration **96 scenarios passed**; campaign/assistant Flutter tests **25 passed**; Deno assistant tests **26 passed**; targeted analysis and formatting checks clean.

## Customer coupon wallet terms — 2026-11-24

- Replaced the inline coupon card in the customer offers screen with a bilingual reusable wallet card. It displays the server-provided description, start/end window, minimum subtotal, discount cap and first-purchase restriction, plus a clear note that the server recalculates eligibility at order submission. Copy-code remains available.
- The widget consumes only fields already returned by `get_public_customer_coupons`; no schema, account, or Supabase data was changed. Local AR/EN widget coverage verifies the key terms and validity dates; the existing responsive offers/booking suite remains green.
- Verification: customer coupon/offers tests **13 passed**; campaign/assistant Flutter tests **25 passed**; relevant Dart analysis clean. This is local UI proof only, not authenticated customer Staging acceptance.

Historical baseline: 13 November 2026. All changes remain on the existing development
branch; production schema/data and official releases remain untouched. Android, iOS
and Streamlit form **one release**; no component is release-ready alone.

## Verified paths (not a declaration that an entire subsystem is complete)

### Booking maintenance windows — 23 November 2026

- Added `20261123230000_branch_resource_maintenance_windows.sql` and `lib/owner_resource_maintenance.dart`, embedded in the owner schedule screen. An owner can schedule and reason-code a branch-local wash/polish maintenance window, view upcoming/history entries, and cancel once with a separate reason. Branch timezone is snapshotted; schedule operations lock the same branch/resource/day mutex as bookings.
- Existing slots hide overlapping times; the database rejects overlapping new/edited bookings and refuses physical service start during the block. Creating a block itself fails if it overlaps an existing booking or active service. The operations are audited and idempotent. Employees/managers cannot invoke owner scheduling controls.
- Local PGlite integration: **83 scenarios passed**, including slot exclusion, booking rejection, work-admission rejection, reasoned cancellation, restoration of availability, retries and role denial. Focused Flutter inventory/finance/maintenance tests: **18 passed**, including Arabic rendering and a functional mocked owner save. Analyzer clean.
- QA Staging migration version `20261123141015` is applied. The private maintenance table has RLS and no direct anon/authenticated/service_role reads; create/cancel/context wrappers deny anon and retain guarded authenticated execution. Read-only counts show zero maintenance blocks/transfers/invoices. No hosted booking or maintenance action was created; production untouched.
- The owner form now supports separate start/end dates up to 30 days, matching the server bound. Still required: authenticated owner UI create/cancel on Staging and customer-authenticated booking availability/read-after-write.

### Inventory cost continuation — 23 November 2026

- Added `20261123220000_fifo_cost_aware_branch_stock_transfers.sql`. Owner stock transfers now create branch movement evidence and move the exact source FIFO cost layers to the destination; unknown layers remain unknown and do not become invented profit. Cost provenance and request are stored in a private append-only ledger, with no direct API table grants. Product refunds only reverse product-sale COGS allocations, not material-use allocations.
- Added bilingual movement labels for incoming/outgoing transfers. The existing service-material recipe flow remains branch-scoped and deducts materials when the canonical work ledger records completion; owner reports show known material costs and unresolved service/material counts.
- Local proof: PGlite replay **82 scenarios passed**; transfer fixture moves 2 units at EGP 23.50 FIFO cost, preserves idempotent retry and private-table denial. Focused Flutter inventory/finance tests **17 passed**; analyzer clean.
- QA Staging `aspijgoujajgyfgvdcav`: applied transfer migration as hosted version `20261123135206`; read-only checks show transfer cost table RLS enabled with no anon/authenticated/service_role SELECT grants, transfer wrapper callable to authenticated but not anon, and zero transfer lines/transfers/invoices. No QA transaction was created; production untouched.
- Net profit is still intentionally unconfirmed while any inventory/service cost, tax basis, payroll coverage, or operating-expense period is incomplete. The current report must not treat unknown cost as zero or treat cash collection as profit. Authenticated Staging execution remains unproven; an authorized owner/cashier session and tax-reviewed sale setup are needed.

### Owner profit assessment and report exports — 23 November 2026

- Added migrations `20261123240000_owner_finance_profit_assessment.sql`, `20261123250000_owner_finance_operational_commission_profit.sql`, and `20261123260000_owner_finance_profit_commission_safety.sql`. The owner-only assessment combines invoice-date ex-tax revenue, FIFO product/service-material costs, approved exact-period HR payroll, expenses incurred in the period, and operational worker commissions from their separate ledger.
- Net profit remains null if tax/cost/payroll/expense evidence is incomplete, an operational worker overlaps the HR payroll identity, or the commission ledger is invalid. Payout cash is not deducted a second time, and cash collection is not treated as revenue/profit. Synthetic local arithmetic: EGP 150 revenue minus 15 material, 125 payroll, 50 expense, and 15 operational commission = EGP -55.
- Dashboard and PDF/XLSX now show profit status/blockers, payroll base/commission, and operational worker commission as a separate cost. Local integration **84 passed**; finance dashboard/PDF/Excel **10 passed**; maintenance widget **1 passed**; targeted analysis clean.
- Staging versions `20261123155446`, `20261123160203`, and `20261123160554` are applied. Read-only grant checks deny anon and private helper execution; the authenticated public wrapper verifies owner role/branch scope. No business rows were added. A normal authenticated owner invocation is still required before calling hosted reporting verified.

| Domain | Verified locally | Remaining for the full approved scope |
| --- | --- | --- |
| Auth/customer/vehicles | Real Auth, email OTP/recovery, own profile/vehicles, session/logout; new phone changes use fresh email/password reauthentication plus owner review and do not infer phone ownership from email | Live QA customer request plus owner in-person review; full website account management; passwordless-only phone-change path |
| Bookings/operations | Server price snapshot, workflow permissions, branch hours/exceptions/closure, resource capacity and real concurrency, available slots | Rescheduling UI/RPC, maintenance resources, occupancy/delay alerts, VIP reception |
| Products/delivery | Independent product cart, pickup/delivery quote, fees/minimum/zone validation, exact-once stock reservation/cancellation, fulfillment stages/courier, invoice on completion, delivered full-cash refund with optional audited stock restoration | Authenticated QA acceptance of refund/restock and receipt/report reconciliation; provider-confirmed electronic returns, final devices/provider delivery, and geographic address verification beyond declared supported zone |
| Branches/prices | Renameable first Egyptian branch, owner management, per-day hours, exceptions, addresses/maps, per-branch catalog/stock, safe price copy, stock transfers, manager branch isolation | Finish migration of every legacy POS/commission/expense path and campaign/offer UI to explicit branch scope; Egyptian tax configuration |
| WhatsApp | Configurable global and optional branch number, official encoded links, editable message, order/booking references, no automatic personal details | Actual native WhatsApp handoff on Android/iOS and desktop browser acceptance |
| Owner reports | Shared Cairo date/time/branch RPC, hourly invoices and separate cash events, missing tax/cost handling, PDF/XLSX/CSV in both clients | Canonical historical reconciliation, complete tax/fees/COGS/payroll snapshots, actual profit, full staff/product/service report coverage |
| Reviews/photos | Completed own service and assigned staff only, unique editable rating for seven days, real averages, moderation without changing stars, private candidate photo and approved public photo | Final mobile/web acceptance, richer filters/reporting and abuse-report workflow |
| Complaints | Own visit/order reference, private attachments, lifecycle/assignment, immutable events and internal-note isolation | Service warranties, inspection links, overdue/push escalation and richer filters |
| Cashier shifts | Per-branch authorized cashier, payment/refund ledger, exact-once payment, cash movements/expense integration, expected/actual/difference, sealed close and owner approval, PDF | Finish connecting every legacy POS/payment path; audited financial corrections and configurable difference alert thresholds |
| Catalog/offers/loyalty | Shared catalog, coupon server validation, owner coupon branch selector (local UI test), and loyalty SQL coverage | Branch-aware campaign/offer audience selection and full Egypt tax treatment; coupon branch selector still needs owner-authenticated QA acceptance |
| Documents/AI | Private upload/review/renewal, fingerprints; approved metadata assistant with consent and validated citations | Provider credentials/output quality, full file-text/vector retrieval, legacy fingerprints |
| Notifications | Private order inbox, independent order push preference, tested dispatcher guards/consent/provider mocks | Firebase/APNs project credentials, scheduler and physical-device delivery |
| Audit | Owner-only append log for branches, prices/inventory, memberships, moderation and shifts/payment actions | Cover every remaining payroll, inspection, warranty and legacy financial operation; alerts/search refinements |
| Recruitment | Implemented workflow with owner review, optional quarantined CVs, verified-account employee preparation/activation, and local interview scheduling | Real hosted owner review/interview read-after-write, malware scanning for CVs, and verified email delivery remain unproven or externally blocked |
| Inspection/before-after | Phase 4 private photos/signatures/diagram, approval audit, customer gallery/history/PDF and access isolation tested locally | Physical-device acceptance, richer comparison UI, complete VIP integration |
| HR/payroll/attendance | Legacy commission/advance calculations exist in website | Canonical staff employment/payroll/attendance/schedules/bonus system shared with app and hiring |
| Backups | Preserved source checkpoints, atomic JSON backups; authenticated AES-GCM DB/Storage backup, successful isolated restore + object checksums + tamper rejection | Full isolated Storage-service restore, external periodic schedule/replica, retention and failure notifications |
| Localization/design | Original supplied silver/navy image retained identically in both sources; core mobile AR/EN + RTL/LTR; bilingual branch names/addresses and PDF | Full new-screen and website English localization, responsive acceptance across devices |
| Release | Local web/APK builds in previous phase; current source under integration verification | Current builds, physical phones; Xcode 26.2+/Swift 6.2, final app IDs, signing/store accounts, Firebase/APNs/OpenAI, public hosting/production review and final approval |

## New migrations in this continuation

- `20261112202245_delivery_and_whatsapp.sql`
- `20261113045438_branches_schedules_and_capacity.sql`
- `20261113050718_customer_reviews_and_complaints.sql`
- `20261113052039_cashier_shifts_and_payments.sql`

These were developed against an isolated local Supabase stack. They are not applied
to the hosted project. Keep the earlier reports and migration/data review gate.

## Next dependency order

1. Complete verification and fix regressions in this phase; preserve checkpoint.
2. Close branch scoping gaps in legacy POS/catalog publishing/invoices/expenses,
   snapshots and reports before treating it as a single production ledger.
3. Inspection and customer before/after access; complaints/warranty integration.
4. Recruitment with rate limits/private optional CV and safe staff activation;
   canonical HR/attendance/payroll links.
5. Complete Storage-service disaster recovery/external retention, full bilingual UI, provider/device testing,
   store/hosting preparation and final integrated release acceptance.

Do not count file quantity or a successful build as completion. A final percentage
must be a conservative estimate of tested user workflows, with gaps listed above.

Conservative functional estimate for the expanded approved scope: about 40%. This
weights partially implemented workflows partially and excludes unverified provider,
physical-device and release acceptance. It is not a launch-readiness percentage.

## Newly approved printing scope (13 November)

Retain all prior scope. Add per-branch printer configuration/default printer and
opt-in automatic transaction receipts after a successfully committed cash/electronic
payment, manual print/reprint with duplicate-copy marking, A4/58mm/80mm, AR/EN,
the latest approved transparent PNG, invoice/date/services/discount/tax/total/method.
Printing must use a separate durable job/attempt record so failures never repeat
payment or lose the transaction. Printer connection/USB/Bluetooth/Wi-Fi/LAN support
must be verified against actual printer/device capabilities. A secure local bridge
or OS print dialog is required where direct browser printing is unavailable. Hardware
printing is not implemented or verified yet; existing A4 PDF exports are not printer
integration. Do not publish or enable real automatic printing without approved setup.

## Final website design reference
Use the attached homepage reference (13 November) as the layout/size/color target,
not merely inspiration. Keep the approved transparent PNG unchanged. Build real
horizontal navigation, hero actions, seven feature cards, promotions/loyalty and
branch information strip; read hours/address/offers from Supabase. Validate desktop
and mobile screenshots and actual navigation. Preserve all staff/owner/cashier
functions and apply the same visual identity. No live publication is authorized.

### Approved scope additions — 2026-11-13
- Preserve public homepage reference; internal owner/cashier/staff layout follows the newly supplied Revel-style reference with original SH identity: navy #071A36, royal blue #174B83, silver #C5CBD5, white background.
- Add bilingual responsive role-specific navigation, real Supabase charts, date/branch/employee filtering and PDF/XLSX export without widening DB permissions.
- Smart invoices: stable opaque revocable QR locator, authenticated owner/branch/customer resolution, website and Flutter detail/PDF, post-login route retention, App/Universal Links (verified domain external), service/assigned-employee reviews after completion.
- Durable branch/device print settings and print job/attempt history, payment-success auto enqueue, A4/58/80 mm with immutable same QR and explicit reprint mark. Printer failures never replay payment. Secure local bridge and platform adapters require device compatibility validation. Physical printers and real iOS/Android link association remain external acceptance gates until tested.
- These are additive requirements, not completed-feature claims; no production changes or deployment authorized.

### Phase 4 verified locally — 2026-11-13
- See `docs/PHASE4_PROGRESS.md` for the complete stage result, limitations, and remaining scope.
- Public reference homepage and Revel-style internal shell/report implemented; real local browser screenshots captured. Design and all legacy localization are not claimed fully complete.
- Added private vehicle inspection workflow/gallery/PDF, stable authenticated invoice QR documents, A4/58/80 PDF, per-branch print settings/outbox/attempts, local allowlisted OS print worker, Flutter OS print/scanner integration, and completed-invoice overall/assigned-staff review controls with owner moderation.
- Final checks: 60 SQL integration scenarios, 27 Python tests, 15 Flutter functional tests; optional artifact test run separately. `flutter analyze` clean. Normal Android debug APK and Flutter web builds passed. Supabase local security advisors clean.
- Real Flutter web at 390 px saved a service review, owner website read the identical new comment and the DB retained one review. Browser proof and JSON verification saved outside the repos in the task outputs.
- Six invoice QR codes (both clients × three paper sizes) decoded to one identical synthetic invoice locator. No physical printer, iPhone Universal Link or Android verified App Link acceptance is claimed.
- Encrypted backup/restoration into a newly created isolated local DB succeeded, including 27 Storage objects and new inspection/invoice/print/review tables. Original data and all prior backups retained.
- Still blocked/pending: stale legacy POS/JSON reconciliation, fiscal tax/coupon/loyalty snapshots, trusted payment webhook, full recruitment/HR/VIP/warranty/escalation, full AR/EN legacy UI, real phone push/AI quality, external backup scheduling and launch accounts/domain/signing/toolchain.
- No production mutation, deployment, GitHub upload, main merge, or real payment was performed.

### Mobile welcome reference implementation — 2026-11-13
Original transparent logo retained unchanged. Added responsive white brand/language/login header, navy welcome hero, real book/services/staff routes, persisted AR/EN and customer dashboard restyling. Published services use the existing shared public contract and preserve selected branch/service through customer login. 15 focused tests passed across five sizes and 130% text scale; final analysis clean, web and Android debug builds passed. Real Flutter web screenshots and service-selection/dashboard language checks completed. No schema, production, deployment, main merge or data deletion. Physical iPhone/Android acceptance remains external. See MOBILE_HOME_DESIGN_PROGRESS.md.

### Phase 5 — local continuation
See PHASE5_PROGRESS.md. Added owner-only Cairo time-window accounting across clients, explicit missing tax/cost handling, hourly charts and report exports; customer booking cards/search/current-past filters. The new image references are accepted as additive scope, not marked complete. Full project remains incomplete.

### Customer visual correction — 13 November 2026
The latest black/royal-blue/gold customer interior reference is implemented through native Flutter components across the main customer journeys. 78 actual Flutter Web captures cover 13 screens/states, AR/EN, 320/390/430. The website administration uses the actual Revel cyan/dark horizontal navigation layout. See CUSTOMER_DESIGN_REVIEW.md for exact coverage, preserved data contracts and native-device/auxiliary-screen acceptance limits. No completion percentage is increased solely for UI work.

### Recruitment scheduling increment — 23 November 2026
Owner interview scheduling now uses local date/time pickers and converts the selected instant to UTC for the existing server-validated timestamp field. The focused recruitment suite passed 7 tests and targeted analysis was clean. This improves appointment entry only; it does not prove a live owner session, candidate communication, CV malware scanning, or onboarding email delivery.

### Verified customer phone change — 24 November 2026
The previous SMS-based change is superseded. Added `lib/owner_phone_change_requests.dart` and migrations `20261124011459_customer_phone_change_owner_review.sql` plus `20261124012506_customer_phone_change_null_decision_guard.sql`, applied to isolated Staging only. Same-account email/password reauthentication and a currently confirmed email create a pending request; the number is unchanged until an owner independently checks the customer's in-person control of the proposed number and records a reason. Email does not prove phone ownership. Customer ID, offline receipt links, visit history and loyalty remain attached to the same account. Staging readback: customers 14, pending requests 0, audit 0, direct private request access false, anon RPC access false, invoker wrappers and approval evidence/null-decision guards present. Local: 4 profile tests, 1 review UI test, 7 recruitment tests, 88 PGlite scenarios; analysis and whitespace checks clean. No live customer/owner operation or SMS has been performed; production untouched.


## 2026-11-24 increment — branch-aware owner evidence and customer phone safety

- The customer phone change flow uses reauthentication through the existing verified email/password and owner review; it never treats email verification as phone ownership, and does not move the number, visits or loyalty until independent new-number control is established. No SMS or paid verification service is used.
- The owner’s free evidence assistant has an active-branch selector. Its selected branch is checked by an additive Staging RPC that requires an active owner and an active branch, with an explicit bounded period. Branch choice alone cannot grant access.
- Staging migration `20261124014500_branch_scoped_owner_evidence` and Edge Function version 5 are installed only on `aspijgoujajgyfgvdcav`. ACL inspection confirmed the public wrapper is invoker, authenticated-only, and anon-denied. No owner-authenticated data call was made; one active branch exists in Staging, so multi-branch separation still needs testing with a second QA branch and owner session. Production remains untouched.
- Verification for this increment: 22 Flutter assistant/chat cases passed (one fixture-only skipped), 17 Deno function cases passed, focused analyzer clean, diff check clean.

## 2026-11-24 — free owner assistant daily report

- Added the bilingual `daily_report` topic to the free owner evidence assistant. It uses only the authenticated, selected-branch insights RPC and the separate guarded profit assessment. The report is pinned to one calendar day (the selected period's end date), displays the available invoice, collections, expenses, profit coverage, bookings, current zero-stock count, reviews, complaints and company-wide expiring-document count, and marks missing values instead of estimating them. It is descriptive only: no forecasts, employee ranking, purchase advice, campaign dispatch, or business mutation.
- Updated `supabase/functions/owner-evidence-advisor/free_assistant.ts` and `handler.ts`, `lib/free_owner_assistant.dart`, and focused tests. The endpoint rejects a multi-day daily-report request; auth, owner and active-branch gates remain in place. No paid provider is read or called.
- Staging `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) Edge Function `owner-evidence-advisor` is now version 8 with JWT verification enabled. Production was not changed.
- Verification: Deno assistant suite **21 passed**; Flutter assistant widget suite **10 passed**; focused `flutter analyze lib/free_owner_assistant.dart` clean; `git diff --check` clean. This is local automated evidence plus deployed Staging version metadata, not a live owner-data read: no normal authenticated owner session was available.
- AI functionality remains bounded: the refund signal is a branch-period aggregate threshold and not transaction-level fraud detection; customer cohorts are a completed-booking proxy; stock figures are 14-day review targets; staffing is booking pressure/assignment coverage only; cash-flow forecast covers recorded shift-till activity only. No identities are returned. Full cashflow, per-employee scoring, shift coverage/headcount recommendations and unrestricted data chat remain unavailable.

## 2026-11-24 continuation — campaign review suggestions from recorded evidence

- Extended the free assistant's loyalty/campaign activity response with three bounded review prompts based only on the selected branch's recorded active-offer count and period coupon redemptions: consider reviewing an offer if none are active; verify eligibility/channel/date setup when offers exist but no redemptions are recorded; compare redemptions with invoices/prior periods before expanding when redemptions exist. Missing source values suppress recommendations. This never creates, edits, or sends a campaign, never identifies customers, and explicitly avoids claiming campaign causation.
- Staging Edge `owner-evidence-advisor` is version **9**, active with JWT verification. Project ref is `aspijgoujajgyfgvdcav`; production was untouched.
- Verification after this change: Deno assistant tests **21 passed** (includes daily-report single-day gate, guarded profit evidence, and missing/available campaign-evidence cases); Flutter assistant/chat/live-response tests **23 passed, 1 skipped**; focused analysis clean; `git diff --check` clean.
- No normal authenticated owner session was used, so the live evidence read and rendered response against real Staging business rows remain unverified. The deployed code stays owner-gated and branch-scoped. Forecasts, cash-flow projections, lifecycle customer segmentation, suspected-transaction detection, employee-level performance, staffing forecasts, and What-if calculations remain unimplemented or intentionally unavailable; no figures are fabricated.

## 2026-11-24 — free statistical forecast and owner What-if

- Added a free deterministic forecast to `owner-evidence-advisor`: twelve complete ISO weeks are read through the authenticated branch-scoped owner insights RPC. A Theil–Sen median-slope regression estimates four-week invoice revenue and recorded cash collections; estimates are withheld unless there are 12 weeks, activity in at least 8 weeks, and 40 underlying invoice/payment records. Revenue is floored at zero; net cash collection can remain negative when refunds exceed collections.
- The same response includes a four-week **profit run rate** only when the existing 12-week owner finance assessment confirms complete coverage. It is the confirmed 12-week net-profit average scaled to four weeks—not a profit trend forecast. The panel states the horizon and limits; no paid model or new provider is called.
- Added the bilingual owner What-if panel. It requires confirmed net profit and ex-tax revenue from the protected finance assessment, then calculates a scenario from owner-selected sales-change and variable-cost percentages. It assumes the rest of the cost base and service mix remain unchanged, does not recalculate tax/fees, and never writes to business records.
- Files for this increment: `lib/owner_what_if.dart`, `lib/free_owner_assistant.dart`, `test/owner_what_if_test.dart`, `test/free_owner_assistant_test.dart`, `supabase/functions/owner-evidence-advisor/{handler.ts,free_assistant.ts,statistics.ts}`, and Deno statistics/assistant tests.
- Verification: Deno assistant and statistical suites **28 passed**; Flutter assistant/chat/What-if/live-response suites **26 passed, 1 skipped**; targeted Dart analysis and `git diff --check` clean.
- Deployed to isolated Staging `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) as Edge Function version **10**, JWT verification enabled; the function list confirmed this version. No owner-authenticated live query was run, so actual Staging forecast values and rendering remain unverified. No migration or business row was added; production was untouched.
- Remaining AI work: full cash-flow forecast is withheld because recorded expenses do not prove cash disbursement coverage; suspicious-transaction detection, customer segmentation, inventory purchase recommendations, staffing forecasts, and individual staff analytics remain incomplete. Do not infer those results from the current aggregate evidence.
- Revised rough AI/insights coverage: **about 40%** (from 35%); remaining engineering/QA estimate **18–38 hours**. This estimate excludes the authenticated Staging review and external data/provider setup. Whole-project scope remains unfinished.

## 2026-11-24 — owner operational analytics continuation

- Added owner-gated, branch-scoped aggregate metrics for refund-pattern review, privacy-suppressed customer visit cohorts, inventory coverage review from 28-day recorded consumption, booking peak/assignment coverage, and partial till cash flow. The free Theil–Sen forecast now also estimates four-week recorded till flow from twelve weekly aggregates when the existing activity threshold is met. Answers disclose limits and expose no employee/customer identities or operational actions.
- Applied `20261124032016_owner_operational_assistant_analytics` to isolated Staging `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`). Readback confirmed authenticated execution only, no anon execution, `SECURITY DEFINER` wrapper with `search_path=pg_catalog`. Staging Edge `owner-evidence-advisor` is version **12**, JWT verification enabled. No authenticated owner data query or business write was performed; production was not touched.
- Local verification: Deno assistant/statistics suites **30 passed**; Flutter assistant/What-if tests **15 passed**; focused `flutter analyze` clean; PGlite replay **89 scenarios passed**, including owner/branch/anon ACL coverage for the aggregate RPC. This does not prove live owner rendering or metrics from populated Staging rows.
- Recruitment review found the private PDF quarantine/upload and owner-only expiring download already implemented; it is deliberately labeled unscanned and must not be treated as safe-to-open until malware scanning exists. No duplicate implementation was added.
- Remaining before stronger analytics claims: authenticated owner read-only acceptance on Staging; adequate transaction history for forecast gates; transaction-level owner-authorized fraud review (not an AI verdict); complete bank/non-shift cash-disbursement feeds; supplier lead-time/open-order inputs; verified roster/capacity data; and sample populations sufficient for privacy thresholds.

## 2026-11-24 — till variance review signal

- Added owner-only aggregate counts and absolute amounts for sealed/awaiting-approval shifts with cash differences greater than EGP 1. Differences at or below EGP 1 and open shifts are omitted. The bilingual assistant pairs this with the refund-pattern signal and labels both as manual accounting review, never as fraud or staff misconduct.
- Applied migrations `20261124033830_owner_till_variance_review_analytics` and `20261124034104_owner_till_variance_invoker_wrapper` to Staging only. The public RPC now uses `SECURITY INVOKER`; its private implementation checks the authenticated owner and active branch. ACL readback: public authenticated allowed/anon denied, private implementation not directly callable, fixed `search_path=pg_catalog`. Edge version **13** is active with JWT verification. Security advisor count for authenticated `SECURITY DEFINER` functions is 23; the new public RPC does not add a finding.
- Verification: local PGlite replay **90 scenarios passed**, including aggregate values, small-difference exclusion, employee/anon denial and ACL checks; Deno assistant/statistics **30 passed**; Flutter assistant/What-if **15 passed** and focused analysis clean. No normal owner JWT was available for a live data response.

### Increment after the coverage snapshot — marketing cohort evidence

The free owner assistant's existing loyalty/coupon topic now includes privacy-
suppressed aggregate sizes of repeat and frequent completed-visit cohorts. They are
review hints only, not customer targeting, marketing eligibility, consent, or proof
of campaign impact. The Staging Edge Function is version 14 with JWT verification;
unauthenticated access was verified as 401. Focused verification after this change:
Deno 30 passed, Flutter assistant/What-if 16 passed, targeted analysis clean.
The AI coverage estimate remains about **50%** because this increment is bounded
and does not complete the remaining AI/customer/marketing workflows. Authenticated
owner display with populated Staging business data remains unverified; the broad
remaining-time estimate above is unchanged.

### QA Discount Approver recovery — 2026-11-24

The QA password reset page and Auth templates now use a scanner-safe, deliberate-tap verification flow. Auth accepted a new reset request (HTTP 200) for the existing QA account; the user still must open the newest message and tap **Continue securely** before setting a password. Local page simulation and syntax checks passed. Actual Gmail-on-iPhone/device completion remains pending; production and account permissions were not changed.

The owner then reported Auth error `Verify requires a token or a token hash`. Logs showed the GET `/verify` request lacked its expected query field. The QA page now maps the email template's `TokenHash` to query parameter `token`. The deployed synthetic-token path reached Auth and returned the expected invalid-token redirect instead of `validation_failed`; local checks passed. A fresh reset request was accepted at 2026-11-24 09:36:28 UTC. A real valid-token completion remains to be confirmed by the owner.

## Sales report and loyalty-discount integration — 2026-11-24

- Added an additive extension to the existing owner report. It calls the prior
  branch/role-filtered report first and enriches only its authorized invoice IDs
  from immutable cashier posting snapshots. Manual discount, points used, gross
  loyalty discount, and payable loyalty reduction are distinct; total discounts
  add manual + payable loyalty once, without changing billed-before-discount or
  invoice totals.
- Owner summary/details and sales/finance PDF/XLSX exports include the breakdown.
  Employee dashboard appearance and behavior were not changed.
- QA migrations `20261124125600_owner_loyalty_discount_reporting` and
  `20261124130648_owner_loyalty_discount_report_rpc_binding` are applied only to
  `aspijgoujajgyfgvdcav`. Readback: public RPC is SECURITY INVOKER with fixed
  `search_path=pg_catalog`, authenticated execute true and anon false; the private
  wrapper uses fixed `search_path`, authenticated execute true and anon false;
  the preserved reader has API execute revoked. QA has 0 invoices, 0 business
  payment events, 0 cashier postings and 0 loyalty transactions. Four older QA
  simulation payment records remain untouched. No new QA sale or customer data
  was added.
- Local evidence: 98 PGlite scenarios passed, including synthetic math (manual
  EGP 10 + payable loyalty EGP 13 = total discount EGP 23 once; gross loyalty
  EGP 14; before-discount EGP 110 unchanged; invoice EGP 87). New bilingual
  summary tests passed 2/2; export/PDF/XLSX suites passed 10 with 1 skipped;
  targeted analysis and `git diff --check` passed.
- `admin_console_test.dart` now passes 30/30 after refreshing the two owner
  sales-summary golden captures for the added discount breakdown and correcting
  a stale subtab assertion. The approved employee dashboard was not redesigned.
- Authenticated owner QA report rendering/export with populated business rows is
  unverified because no normal owner session is active. Redemption remains off
  until normal owner/customer authorization and tax review are available.
- Coverage estimate after this bounded increment: POS 75% (unchanged), loyalty
  66%, owner reporting 75%. Approximate remaining engineering/integrated QA:
  142–286 hours; hardware, provider credentials, tax/legal review and release
  approval are excluded.

## Customer care and product delivery/refund checkpoint — 2026-11-24

- Added a warranty-review case, separate from complaints. A customer can submit only against their own completed service with an active linked service receipt. The owner/branch manager reviews it through version-checked states, private internal notes and an audit record; the UI states that intake does not guarantee coverage because no warranty terms were supplied. Duplicate submissions are idempotent and direct writes are denied.
- Product delivery invoices created after delivery can now be collected through the existing cashier shift and refunded through a dedicated permission-checked cash path. It requires a recorded full cash collection, reason, manager/authorized refund access and an explicit stock-return choice; repeated requests do not duplicate cash or inventory. Electronic/provider refunds remain blocked here until a provider-confirmed return adapter is used.
- Existing complaint status workflow and post-completion employee/service review routes were inspected and retained; their local tests verify ownership, assigned staff and unique review-per-visit behavior. Product checkout test now verifies one invoice, one cashier collection, owner report cash delta, one full refund, stock movement and cash shift reconciliation.
- Local evidence: **103** PGlite integration scenarios passed; focused customer-care and cashier-refund selector Flutter tests **5/5** passed; targeted analyzer and `git diff --check` clean.
- Isolated Staging `aspijgoujajgyfgvdcav` applied `customer_warranty_review_requests` (`20261124155838`) and `product_fulfillment_cashier_refunds` (`20261124161123`). Readback confirms warranty tables have RLS, authenticated users have no direct write grants, anon cannot submit, the private refund proof table is not readable by authenticated users, and all three new workflow tables have zero rows. No sale, payment, refund or customer case was created in Staging. No product-fulfillment-specific security advisor finding was returned.
- Not yet proven: an authenticated customer submitting a case, manager/owner reviewing it, and cashier refunding a delivered order in a real QA session. The product refund path is cash-only; electronic returns require provider confirmation. No production change or app release occurred.
- Follow-up review confirmed the assigned-staff review constraints and before/after inspection signature gate are already implemented; no duplicate workflow was added. A further **48 focused Flutter tests** across inspections, LAN print simulation, receipts, delivery, employee dashboard, payroll and exports passed. Physical output and authenticated QA journeys remain unverified; coverage percentages and the overall 133–275 hour estimate were not increased based on test reruns alone.
- Fixed a verified thermal receipt layout defect: the QR was 76 mm on both roll sizes, which cannot fit 58 mm paper. QR is now 46 mm for 58 mm rolls and 70 mm for 80 mm rolls (82 mm on A4). Receipt/PDF and printer-adapter tests **20 passed**, invoice analysis clean, and `git diff --check` clean. No printer was attached; physical output remains unverified. This focused correction does not change module coverage or the 133–275 hour broad estimate.
## Inventory receipt and stock refresh consistency — 2026-11-25

- Fixed a stale-state gap in the purchasing screen: successful physical stock
  counts and purchase receipts now reload the selected branch's inventory
  context before returning control. The parent stock-change callback still
  refreshes the wider catalogue. A retry after a failed receipt retains the
  existing request identity.
- Inventory purchasing UI suite passed **10/10**, including count/receipt
  mutation, idempotent request preservation, and confirming the context is
  re-read after successful count/receipt. Focused analyzer and `git diff --check`
  pass. This is local integration evidence only; no QA inventory was changed.
- Software coverage estimate remains **78%**; the missing authenticated
  purchase-receipt→sale→refund lifecycle is still in the consolidated QA
  acceptance queue.

## Cashier shift-close reconciliation preview — 2026-11-25

- The cashier close dialog now fetches the authorized shift totals from the
  server before asking for counted cash. It shows opening cash, net cash,
  tendered amount, change, tender-detailed net cash, card net, till movements,
  and server-expected till cash. Legacy cash receipts missing tender/change
  detail get an explicit warning; malformed or non-finite totals are shown as
  unavailable and do not become zero. If the server read fails or expected cash
  is invalid, the close dialog is not opened. The final close still goes through
  the existing server-authoritative RPC and owner approval process.
- Added localized English/Arabic formatting tests. Cashier shift/localization,
  checkout and checkout-sealing suites passed **28/28**; focused analyzer clean;
  PGlite/database integration passed **111/111**, including tender/change,
  partial collections/refunds, duplicate handling, cash reconciliation,
  variance-reason enforcement, sealing and owner approval. `git diff --check`
  passed. No database schema or hosted business records changed.
- This is a reconciliation usability/control improvement, not proof of a hosted
  authenticated shift closure. Keep POS at **76%** until the consolidated QA
  sale-to-report acceptance is performed.

## Recruitment CV capability endpoint on QA — 2026-11-25

## Loyalty refund-review isolation and booking-change recovery — 2026-11-25

- The owner refund-review panel now binds every read and acknowledgement to
  the selected branch and signed-in owner. Switching branches or accounts clears
  prior rows and request identities; a late response cannot replace the newer
  branch view, and an open review dialog cannot acknowledge a prior branch's
  review. The backend remains the source of role and branch authorization.
- Customer self-service cancel/reschedule now persists one exact per-account, per-booking
  request envelope before sending. After an app restart it can retry the same
  UUID and payload against the existing idempotent server receipt. It refuses
  changed retries, validates the returned booking/date/time, clears the local
  envelope only after a matching receipt, and blocks new changes if recovery
  cannot establish the previous outcome. It stores only the request payload
  locally; booking ownership, eligibility, capacity, reward release and audit
  remain server-enforced.
- Local evidence: focused owner refund-review and customer booking-change tests
  passed **11/11**; focused Dart analysis clean. Hosted customer restart/retry
  and cross-branch owner acceptance are still pending. Reward redemption,
  reception-profile issuance and all related runtime gates remain disabled until
  explicit authorization and independent financial-consent/security conditions
  are met. No estimate or unit-completion percentage is changed by this safety
  and recovery increment.

## Cashier concurrent installment receipt reconciliation — 2026-11-25

- Fixed a client-side false rejection of valid installment receipts when a
  different cashier/device had collected part of the same invoice after the
  screen read its balance. The response is now checked against its own exact
  request/payment identity and arithmetic (`previously_collected + amount +
  remaining = payable`), with method, status, sale marker and cash change checked
  independently. A valid server receipt is accepted and the canonical invoice
  is reloaded; concurrent prior collections no longer leave a committed payment
  stuck as an uncertain UI request.
- Local evidence: cashier checkout suite **25/25**, including a simulated
  concurrent collection; reward quote/issuer/policy suites **28/28**;
  booking-recovery and owner-review branch-isolation suites **11/11**;
  database migration/integration replay **113/113**; targeted analyzer clean;
  `git diff --check` clean. Database tests use local synthetic fixtures only.
- No real payment, hosted sale, Staging transaction, production query or release
  was performed. Hosted concurrent cashier receipt and customer booking restart
  remain in the consolidated acceptance list. No module percentage is increased
  solely from this local implementation evidence.

## Current checkpoint — code versus operational acceptance — 2026-11-25

- Reward quoting, branch-rule binding, booking reservation/consumption/release,
  refund effects and owner review were present in the canonical server flows;
  this pass added stale-review isolation and customer recovery safeguards, not a
  new permission or runtime activation. The constrained reception redemption
  path remains off until its independent consent, policy and tax prerequisites
  pass.
- Additional implementation in this pass: exact retry recovery for booking
  cancel/reschedule and authoritative reconciliation of concurrent cashier
  installment receipts. Targeted Flutter verification passed booking/review
  **11/11** and cashier checkout **25/25**; local synthetic database integration
  replay passed **113/113**. No hosted transactional QA path was exercised.
- Code estimates remain POS **76%**, bookings **75%**, loyalty **66%**, HR/payroll
  **69%**, and multi-branch **76%**. Operational readiness is not declared: the
  authenticated acceptance denominator is still incomplete, so no pass-rate
  percentage is assigned. Planning remains **110–252 hours** total, split into
  **67–153 hours** engineering/integration preparation and **43–99 hours**
  authenticated/provider/device acceptance. No estimate is reduced from local
  tests alone.
- Consolidated pending acceptance: normal owner session for branch-bound reward
  review; normal customer session for quote/reserve/cancel/retry/consume/refund;
  two authorized QA cashiers for the concurrent installment case; populated,
  authenticated payroll and cross-branch report checks; and physical printer and
  signed mobile-device checks. No test payment or production operation occurred.

## Backup restore evidence scope and system health honesty — 2026-11-25

- The local backup drill now reports its proven scope explicitly: database
  restore, encrypted-archive object checksums, and Storage metadata matching are
  separate fields. `complete_storage_restore_verified` remains false unless an
  independent Storage service readback is explicitly supplied; the existing
  successful database/archive check no longer implies a full Storage-service
  restore.
- Added pure local tests for successful DB/archive evidence, each missing
  evidence component, and the independent-service readback requirement: **3/3**
  passed; Python compilation and `git diff --check` passed. No backup was
  generated or restored in this pass. Docker is unavailable in this workspace,
  so a service-level restore could not be exercised.
- Owner system health continues to show backup/restore as “not checked” unless
  actual supported evidence exists. No status is inferred from missing errors,
  a database round trip, or archived checksums alone.
- Code estimates and readiness are unchanged: backup/restore remains partial;
  POS **76%**, bookings **75%**, loyalty **66%**, HR/payroll **69%**, and
  multi-branch **76%**. Overall planning remains **110–252 hours** (engineering
  and integration preparation **67–153**; acceptance **43–99**). The remaining
  service-level backup/restore, schedule, retention and notification work needs
  an isolated Storage-capable environment and an owner-approved backup policy;
  production backup settings were not changed.

## Transaction-level financial review and synthetic cash-flow forecast — 2026-11-25

- Added an owner-only, branch-scoped transaction review ledger for unusual/repeated discounts, recorded refunds and invoice voids, shift cash variance, explicitly audited duplicate/permission-denied attempts, catalog price changes, large/manual loyalty movements, and commission-ledger mismatches. Thresholds are review rules, not misconduct findings. Findings retain their latest review state while owner decisions are stored append-only with idempotent request IDs and audit notes.
- Added bilingual financial review cards in the owner finance screen with transaction/event number, employee, branch, timestamp, amount, reason and severity; owners can record “monitor”, “no issue found”, or “action needed”. The assistant receives aggregate case counts only and directs the owner to the finance screen for details.
- QA evidence is local and synthetic: database integration **114/114**, focused Flutter owner-finance/assistant suites **35/35**, and Deno owner-assistant tests **26/26**. The Deno suite includes a synthetic 12-week cash/till forecast and verifies forecasts are withheld when evidence is insufficient. No hosted migration, Staging business record, production query or payment was made.
- Exact idempotent replays of full cash, terminal-attestation and installment collection requests, plus refunds, now create audit events without creating another collection/refund. Other denied financial attempts appear only when their originating workflow writes an audit event; the current RPC transaction cannot retain a denial log after it raises and rolls back. Cancellations and price changes likewise depend on existing audit coverage. These signals must be interpreted alongside source records; none proves manipulation. Card refunds remain pending until provider confirmation.
- The existing statistical forecast has been exercised with synthetic 12-week data. Production forecasts require enough complete, reliable operating history; till flow is partial and excludes bank balances and many expense/payroll disbursements, so it is not total liquidity or a complete cash-flow statement.
- Next acceptance: review the migration and apply it to the isolated hosted Staging project, then exercise owner-only branch/date filters and decision logging with an authenticated QA owner. Production remains untouched.

## 2026-11-25 — current code and launch-acceptance checkpoint

The prior paragraphs are historical implementation records. The latest status
for the scoped work is:

| Scope | Programming readiness | Operational acceptance |
|---|---:|---|
| Transaction-level financial review | 85% | Pending normal QA owner review/list decision and source-coverage review |
| Comprehensive 7/30/90-day cash-flow forecast | 85% | Pending owner-entered isolated-QA balances and authenticated readback |
| Document/license expiry notices | 90% | Pending QA device/provider acceptance; no alert was sent |
| Local backup scheduler | 70% | Disabled; Docker-backed backup/restore drill not possible in this workspace |

These percentages describe the touched code paths only, not the whole product
or production readiness. The fraud detector is a review aid, not a finding of
misconduct. Forecast amounts and deficit warnings are withheld when evidence is
insufficient; card settlement, payroll/commission timing, supplier terms, and
some legacy expense classifications remain explicitly unknown.

Planning estimate for the remaining project is **106–248 hours**, split into
**63–149 hours** of engineering/integration preparation and **43–99 hours** of
authenticated owner/provider/device acceptance. These are scope estimates, not
elapsed-time measurements. No estimate is reduced based only on local tests.

Staging migrations are applied as `20261125145647` and `20261125153335` in
`sabiha-hub-qa`; ACL readback confirmed private-table isolation. This is not
authenticated runtime acceptance: no owner review decision, opening-balance
snapshot, QA sale, payment, expense or payroll row was created. Production is
unchanged.

The current QA security-advisor output still includes project-wide legacy
notices (RLS-enabled tables without policies, authenticated execution of
`SECURITY DEFINER` functions, and Auth leaked-password protection disabled).
Those notices need a separate scoped review before launch; the latest check
confirmed no direct grants on the three new private ledgers and no `anon` or
`service_role` execution of the new public RPC wrappers.

## Current continuation — security triage, offline reception replay and hiring safety — 2026-11-25

| Scope | Programming readiness | Operational acceptance / remaining boundary |
| --- | ---: | --- |
| Offline emergency reception draft sync | 90% for draft capture/recovery/sync | QA cashier/reception session and reconnect test still pending; no offline sale, invoice, payment, loyalty redemption or capacity override |
| Recruitment/CV handling | Existing owner-review and employee-preparation flow retained; CV path is quarantined, not malware-scanned | Authenticated candidate upload/owner retrieval and verified-account onboarding acceptance pending; scanner unavailable |
| System health and denied-access monitoring | Existing checks remain evidence-based; they do not claim unobserved uptime or denied-login telemetry | Auth/edge log access and authenticated owner review needed to validate denied-access evidence; do not infer failures from client messages |
| Supabase warning remediation | Scoped triage completed for current QA advisories | Enable leaked-password protection in QA Auth settings; retain intentional ACL/role checks and review changes after project upgrades |

Emergency reception can now sync queued drafts sequentially after connectivity
returns. Each replay retains the original request ID and frozen payload, writes
the dispatch fence before sending, validates the server receipt and stops at the
first uncertain or conflicting result. This narrows duplicate risk for that
reception flow; it is not a general offline POS mode and creates no offline
financial record.

The QA security check recorded 300 RLS-without-policy notices (290 private and
10 public tables); none of those tables grants effective SELECT/INSERT/UPDATE/
DELETE privileges to `anon` or `authenticated`, and private tables grant none
to `service_role`. The 48 public `SECURITY DEFINER` routines all have fixed
`search_path`; 28 are callable by authenticated users and zero by `anon`.
Those authenticated wrappers were reviewed by authorization path and retained
where they enforce owner, branch, cashier, staff or customer scope. No blanket
policy/grant change was made. The one actual project setting still outstanding
is leaked-password protection, which the authorized QA owner must enable in
Supabase Auth settings. This is QA evidence only.

Recruitment's optional CV path validates file type, size, PDF framing and digest,
then stores the file privately as `quarantined_unscanned`. It never previews or
auto-processes a candidate file. Candidate approval prepares an inactive
employee with no permissions; owner activation remains separate. There is no
configured malware scanner, and no scan success is claimed.

Verification for this continuation: focused emergency-reception and recruitment
Flutter suites **18/18**, CV Edge contract tests **5/5**, targeted Flutter
analysis clean, and `git diff --check` clean. No staging business rows or
production changes were made. The overall remaining planning range remains
**106–248 hours** (**63–149** engineering/integration preparation and **43–99**
owner/provider/device acceptance); this bounded offline improvement is within
the existing rounded range and does not close authenticated or hardware
acceptance. Offline reception's scoped programming estimate is now **90%**;
project-wide readiness is not inferred from that submodule.

## Current continuation — owner queue health and recruitment audit — 2026-11-25

| Scope | Programming readiness | Operational acceptance / remaining boundary |
| --- | ---: | --- |
| Owner System Health and recorded sync queues | 75% | QA owner readback with synthetic queue states pending; Auth sign-in failures remain “not checked” until managed Auth logs are connected |
| Recruitment transitions and owner audit | 85% | Local end-to-end synthetic path passes; normal authenticated QA candidate/owner/employee acceptance pending |
| Emergency reception offline draft replay | 90% | Requires authorized QA reception/cashier offline-restart/reconnect test; still no offline financial POS |

The owner health screen now joins actual database evidence for customer push,
receipt printing, document expiry and marketing campaign queues. It reports
counts and unresolved timestamps, not provider error messages or customer
identities. Queue results are not service uptime: a clear queue does not prove
provider, device or end-user delivery. Auth sign-in failures remain visibly
“not checked” because app-side errors cannot safely stand in for managed Auth
audit logs.

Recruitment owner transitions now also append to the shared owner audit log.
Review, employee preparation and activation are tied to the vacancy branch;
preparation records only the linked employee ID in the audit event. The
transaction writes EGP salary and commission to the private HR employment
ledger, creates an inactive employee with no permissions, and requires
separate owner activation. Candidate contact, message, CV and compensation
details are excluded from the shared audit payload.

Both additive migrations are applied only to isolated QA:
`20261125162302_recruitment_owner_audit_bridge` and
`20261125162921_owner_sync_queue_health`. ACL readback confirmed fixed search
paths, authenticated execution only for the owner queue RPC, and no
`anon`/`service_role` execution. No trigger or queue event was generated on
hosted QA; there are no synthetic business rows there. Local evidence:
database integration **117/117**, System Health UI **7/7**, CV contract **5/5**,
and offline/recruitment focused suites **18/18**; six-file analysis and diff
check passed.

The revised planning estimate is **101–244 hours** remaining: **58–145 hours**
engineering/integration work and **43–99 hours** authenticated/provider/device
acceptance. This reduces roughly five hours from the previous software range
for the completed queue monitor and audit bridge; it does not reduce acceptance
effort. QA leaked-password protection, managed Auth-log visibility, owner
session acceptance with test queue records and recruitment identities, and
offline/reconnect acceptance remain outstanding.

### Follow-up — print retry count correction — 2026-11-25

The queue-health query now counts distinct print jobs, not attempt rows. A job
with multiple failed printer attempts contributes one failure. The fix is
applied on QA as `20261125163553`; hosted function definition and execute ACL
were read back. The local database suite now exercises the two-attempt/one-job
case and passes **117/117**. Scoped readiness remains health/queue monitoring
**75%**, recruitment transitions/audit **85%**, and emergency reception sync
**90%**; these percentages are not deployment readiness. Remaining estimate
remains **101–244 hours** (**58–145** engineering/integration and **43–99**
acceptance). Authentication failure logs remain unconnected and visibly
“not checked.”

## Current continuation — recurring expenses and hiring/onboarding — 2026-11-25

| Scope | Programming readiness | Remaining operational acceptance |
| --- | ---: | --- |
| Recurring expense series and commitments | 90% | Authorized QA owner must exercise a synthetic series, stop/replay it, and confirm the selected-branch commitment report |
| Recruitment review → inactive employee → activation | 85% | Use normal QA owner/candidate identities and verify branch/payroll/commission in the employee workspace |
| Booking capacity and customer application integration | 75% | Authenticated QA concurrency/branch-boundary acceptance remains; local database coverage passes |
| System health and print queue monitoring | 75% | Prior QA owner-session and managed Auth-log boundaries remain unchanged |

Recurring expense series now preserve due-date offsets, audit each generated
occurrence, and support a reasoned, idempotent stop of future unpaid entries.
Paid entries and closed business days remain protected; voided amounts fall out
of the owner commitment rollup. This is an operational expense ledger, not an
accounting or tax approval.

Latest evidence: database integration **118/118**, owner finance dashboard
**14/14**, targeted analysis clean, and `git diff --check` clean. The new
migration is hosted only in isolated QA as `20261125165649`; the function
definition and grants were read back. No QA occurrence or real payment was
created, and no production change occurred.

The remaining project estimate is now **99–242 hours**: **56–143** for
engineering/integration work and **43–99** for authenticated, provider and
device acceptance. The adjustment is limited to the recurring-series controls;
it does not reduce owner/device acceptance. External acceptance still includes
QA owner sign-in, Auth breached-password setting, Auth audit-log visibility,
actual booking contention, CV scanner availability, and the existing printer,
Firebase and device checks.

### 2026-11-25 — Owner sales report itemization

Implemented a separate, branch/role-scoped itemized sales-mix reader and
connected it to the owner report, PDF and workbook exports. Cashier snapshot
lines report actual quantities and recorded per-line/invoice discounts, partial
refunds and unpaid service credits. Legacy order lines remain visible at their
recorded gross subtotal; historical invoice-level discounts are not spread
across lines without evidence. Their net line value is explicitly unallocated.

Follow-up correctness fix: full invoice refunds now remain visible in the
itemized mix. Returned quantities are shown from the full-invoice state, while
refund money and net amount stay explicitly unallocated at item level because
the full-refund ledger contains only an invoice total. The corrective migration
is installed on QA as `20261125173207`; readback confirms the private
fixed-search-path implementation and authenticated invoker wrapper, with anon
denied. Local synthetic integration remains **119/119** and the report/export
Flutter suite **40 passed, 1 skipped**. This correction is within the same
bounded reporting estimate; overall estimates remain **97–238 hours**.

The additive migration is applied only to QA (`aspijgoujajgyfgvdcav`) as
`20261125172005`. Readback confirms a fixed `search_path=pg_catalog`, an
authenticated-only public invoker wrapper, and no `anon` execution. No QA
business rows were inserted or changed, and production was not selected.
Synthetic DB integration: **119/119** passed; targeted owner-report/export
Flutter tests: **40 passed, 1 skipped**; targeted analysis and diff check are
clean. The skipped case needs an optional external PDF artifact destination.

Programming status for the itemized-sales feature: **complete in code and
installed on QA**. Owner-authenticated read-after-write and visual acceptance
remain pending; the full reporting unit is not declared complete.

| Scope | Programming readiness | Operational acceptance |
| --- | ---: | --- |
| Itemized sales mix and PDF/Excel path | 100% | QA owner visual/read-after-write review pending |
| Owner dashboard and reporting overall | ~78% (from ~76%) | Populated QA sales/payroll/purchase reconciliation still pending |

Updated rough remaining work: **97–238 hours total**, split into **54–139 hours**
engineering/integration and **43–99 hours** acceptance. The engineering range
falls by an estimated 2–4 hours for this bounded reporting feature only; no
acceptance hours were removed. QA owner sign-in is needed to exercise the
branch-scoped report with approved synthetic records.

### 2026-11-25 — Customer entry to reception-profile review

The secure customer claim flow already existed but had no entry from the
customer account page. Added a bilingual account action that opens the existing
receipt-and-private-code claim flow. It requires explicit consent and owner
review, states that phone matching alone is insufficient, and does not claim a
successful link, expose visit history, or enable reward spending. The separate
wallet-read consent and owner-approved access remain enforced by their existing
server paths.

Local verification: offline claim/customer-link Flutter suite **12/12**;
database integration **119/119**; targeted analyzer and diff check clean. No
database migration or QA business data was needed. Customer-app programming
readiness moves from **64% to 65%** for this previously undiscoverable flow.
Planning reduces by about **1–2 engineering hours** only: **96–236 hours total**
(**53–137** engineering/integration and **43–99** acceptance). Authenticated
customer submission and owner review remain acceptance tasks; no account was
linked and no rewards were unlocked during local tests.

### 2026-11-25 — Customer loyalty live refresh and account-switch isolation

- Loyalty change hints now refresh both the customer offers/legacy balance view
  and the canonical reward wallet used by cashier-linked visit programs.
  Delayed hints from an old account are discarded.
- The reward wallet now clears its previous customer's data immediately on
  sign-out or account change, reloads for the new customer, and rejects late
  success/error responses from older requests. A stale wallet can no longer
  remain visible while the new account's read is pending.
- Verification: customer order Realtime/loyalty hint tests, loyalty balance
  scope tests, offers identity-scope tests, and service-reward wallet tests
  **16/16**; targeted Flutter analysis and `git diff --check` clean. Tests use
  local synthetic RPC responses. No Staging rows, customer rewards, payments,
  or production data were changed.
- Customer app readiness **66%** and loyalty integration **67%** for the code
  paths covered by this slice. Remaining estimate is **95–234 hours total**
  (**52–135** engineering/integration, **43–99** acceptance). Authenticated
  QA cashier-to-customer read-after-write and account-switch acceptance remain
  pending; this local realtime contract is not hosted acceptance.

### 2026-11-25 — Booking slot response selection fence

- Customer booking slot results are now bound to the exact signed-in customer,
  branch, service and branch-local date that requested them. The response is
  checked before opening the time picker and again after the picker closes, so
  an older response cannot replace the time after the customer changes a
  selection while the request is pending.
- Verification: customer booking UI, booking changes, branch clock, and durable
  booking-attempt Flutter suites **27/27**; targeted analysis, formatter and
  `git diff --check` clean. This used local tests only; no booking was created
  in QA or production.
- Customer app readiness **67%**, booking flow **76%** for this bounded
  selection-safety change. Remaining plan: **94–232 hours total** (**51–133**
  engineering/integration, **43–99** acceptance). Authenticated QA contention,
  cashier visibility and owner read-after-write remain unproven.

### 2026-11-25 — Owner-configurable cash variance review thresholds

- Added immutable, versioned cash-count review thresholds by branch. Unconfigured
  branches preserve the existing defaults: EGP 50 to flag a review case and
  EGP 200 for high severity. The owner can set EGP 0.01–50,000, with the high
  threshold at or above the review threshold, and must record a reason. These
  are review indicators only; they never block a payment, close or freeze a
  till, or assert misconduct.
- Added bilingual owner finance controls with current branch values, validation,
  save/readback, and a refresh of the review list. Saves are owner-checked on the
  server, branch-scoped, append-only, audited, and idempotent for the same
  request. Direct private-table reads are denied. The settings control appears
  only after the server confirms owner access to the selected branch.
- Verification: database integration **119/119**; owner finance Flutter suite
  **16/16**; targeted analyzer clean. Synthetic cases verified default values,
  branch isolation, threshold-driven future scans, severity, reason/version
  evidence, repeat-request handling, employee denial and no direct table
  access. No production data or money was touched.
- Applied only to isolated QA `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) as hosted
  migration `20261125181758`. Readback confirmed private-table RLS enabled,
  no direct anon/authenticated table reads, authenticated public RPC access,
  anon RPC denial, detector use of branch thresholds, and zero configured
  threshold rows (so defaults remain active). No QA business rows were added.
- The threshold-control slice is **100% implemented**. The broader financial
  review unit remains **85%** because event-source coverage still depends on
  existing audit producers and needs authenticated source reconciliation.
  Remaining estimate is **92–229 hours total** (**49–130 engineering/integration;
  43–99 acceptance**), based on the latest 94–232 hour checkpoint; only 2–3
  engineering hours are removed for this bounded feature. Owner-authenticated
  read/write and visual QA review remain in the consolidated acceptance plan.

## 2026-11-25 — Owner employee service evidence

- Added a bilingual, owner-only staff evidence section to the existing business
  insights screen. It shows completed bookings assigned to each active employee
  in the default active branch and the count of voluntary employee reviews.
  Review averages are suppressed below three reviews. Comments and customer
  identities are never included. The screen explicitly says that assignment
  counts are not productivity or proof of sole responsibility.
- Added `get_owner_employee_service_evidence(p_from,p_to)`. The server checks
  the current verified owner session, restricts the report to the active default
  branch, validates the date window, and returns only active branch employees,
  assigned completed-service counts, review counts, and thresholded averages.
  The public wrapper is authenticated-only with fixed `search_path`; direct
  execution of the private function and all anon access are denied.
- Verification: owner insights Flutter tests **4/4** (Arabic/English rendering,
  small-sample suppression, and owner denial); targeted Dart analysis clean;
  PGlite migration/integration replay **120/120**; `git diff --check` clean.
- Applied to isolated QA `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) as migration
  `20261125183710`. Catalog readback confirms `SECURITY DEFINER`,
  `search_path=pg_catalog`, authenticated execute on the public wrapper only,
  no anon execute, and no authenticated execute on the private implementation.
  No QA business rows were added. An owner-authenticated populated-data read
  remains an acceptance check; production was untouched.
- AI/owner insights programming estimate: **66%→67%**. HR/payroll, customer,
  loyalty, marketing, printing, POS, and other unit percentages are unchanged.
  Against the previous **49–130 h** engineering/integration estimate, this
  bounded slice removes about **2 h**: **47–128 h** engineering/integration
  plus **43–99 h** acceptance, **90–227 h** total. No acceptance time was
  removed.

## 2026-11-26 — Original booking collection installments and service materials

- Extended the existing-booking cashier queue to expose collected and remaining
  balances, then added an idempotent installment path against the booking's
  original `BOOKING-*` invoice. It preserves the invoice face value and booking,
  records separate cash tenders/change, posts one sale event only when the net
  amount is fully settled, updates shift totals and the owner report, and rejects
  changed retries, over-collection, another sale path, and access outside the
  cashier/booking permissions and branch. The UI shows partial balance and the
  original invoice document entry. Card terminal, discount/PIN, add-ons and
  reward-covered bookings remain gated/outside this adapter.
- Existing service-work completion now consumes the owner-configured branch
  material recipe exactly once. Missing historical FIFO basis remains marked
  unknown rather than being reported as confirmed profit.
- Verification: PGlite migration replay and integration **127/127**; cashier
  booking widgets **24/24**. Coverage includes cash installment retries,
  unchanged invoice identity, one sale event, owner-report net sales versus
  installment tender reconciliation, branch permissions, material deduction
  exactly once, and preservation of unknown material cost. No hosted business
  rows or payments were created.
- QA schema only: migrations `20261126082409_customer_booking_installment_collection`
  and `20261126082737_customer_booking_installment_return_balance` are applied
  to isolated `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`). Readback confirms the
  public RPC is hardened/authenticated-only, private functions are not directly
  callable, payment-parts RLS remains enabled, and payment/sale row counts are
  zero. Production was not accessed.
- Touched-unit programming estimate: POS **77%→79%**, bookings **76%→78%**.
  Other unit percentages are unchanged. Of the prior **31–111 h** engineering/
  integration estimate, about **5–9 h** is removed for this bounded work:
  **22–106 h** engineering/integration plus **43–99 h** acceptance (**65–205 h**
  total). No acceptance time was removed. This is not full-cycle or launch
  readiness: add-ons, discount/PIN on the original invoice, loyalty redemption/
  reversal, original-booking refunds, booking commissions and terminal UI still
  require implementation or owner-approved configuration.

## 2026-11-26 — Booking settlement closeout and card readiness UI

- The local original-booking cash integration now covers partial collection,
  final collection on the same `BOOKING-*` invoice, exact retry, one sale event,
  tender/change reconciliation, shift close/owner approval, and rejection of a
  new collection after the shift is sealed. Flutter coverage also checks that
  the same invoice document action appears after a partial or final collection.
- Added a bilingual booking-card receipt form that accepts only terminal ID,
  receipt reference and staff attestation; it never asks for card data and
  calls no payment gateway. The action remains disabled unless the existing
  owner-controlled terminal flag is enabled. QA keeps that flag **off**.
- Applied source migration `20261126160000_existing_booking_card_terminal_readiness`
  to isolated QA `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`); hosted migration
  history records version `20261126084428`. It exposes the existing flag in the
  authorized cashier booking queue. Readback: flag `false`, authenticated
  collection execute `true`, anon execute `false`, and installment-part and
  sale-event counts `0`. No hosted checkout, sale, receipt, or shift close was
  created. The open browser is the Supabase QA dashboard, not a signed-in
  cashier UI session.
- Verification: cashier booking widgets **26/26**; full local PGlite replay and
  database integration **127/127**; targeted Dart analysis clean. Synthetic DB
  assertions include final shift close/approval and prove a sealed shift cannot
  accept another installment. No production changes or real payments.
- Still not safely implemented for legacy booking invoices: service add-ons,
  discount approval/PIN, loyalty redemption, and payable worker commissions.
  The original app-booking invoice has no approved tax snapshot and the current
  manager approval token is bound to reviewed cashier drafts, not this invoice.
  Do not change the face amount, redeem points, or make commission payable until
  an owner-reviewed tax quote and invoice-bound authorization/snapshot route
  exist. These are development gaps, not acceptance-only items.
- Touched estimate: POS **79%→80%**, booking integration **78%→79%**. Other unit
  percentages unchanged. Of the prior **22–106 h** engineering/integration
  range, about **1–2 h** is removed for this bounded slice: **20–104 h**
  engineering/integration plus **43–99 h** acceptance (**63–203 h** total).
  Staging cashier/owner/customer execution and device-based terminal acceptance
  remain pending.

## 2026-11-26 — Original booking partial-return and commission reversal

- Added migration `20261126220000_original_booking_commission_and_installment_returns`.
  The guarded cash-installment refund can reuse the canonical `BOOKING-*`
  invoice while it is unsettled, and remains tied to the original branch, shift,
  permission, reason, and idempotency key. Card returns remain gated on provider
  confirmation or explicitly enabled QA simulation.
- Completed-service commission returns are append-only and proportionate to
  the returned amount, capped at the earned commission. Payroll and owner payout
  contexts now show gross, reversed, net, and any already-paid recovery due. The
  original earning is retained; completed service materials are not restocked.
- Applied to isolated `sabiha-hub-qa` only. Readback confirmed RLS enabled on
  the reversal ledger, no direct policies/grants, zero rows, and no anonymous or
  authenticated execute on internal reconciliation functions. Migration history
  includes the new migration.
- Local PGlite integration: **131/131** scenarios pass. The synthetic scenario
  completes an isolated booking, consumes material once, posts a partial cash
  installment and return against the same invoice, retries the return, and
  verifies one proportional commission reversal with no duplicate restock. No
  hosted QA business transaction was created.
- This supersedes older status text: reviewed tax snapshots, original booking
  discount/PIN approval, service-completion commission, and installment return
  paths are now implemented. Remaining coding gaps in this slice are adding a
  new service line to an already-issued booking invoice with its own work,
  material, and commission lifecycle, plus monetary loyalty redemption on that
  same invoice and its refund/cancellation restoration.
- Progress: POS programming **81%**, booking integration **80%**, employee/payroll
  **75%**. Remaining engineering/integration **18–100 h**; hosted/device
  acceptance **43–99 h**; combined **61–199 h**.

## 2026-11-26 — Cashier device recovery and startup retry

| Scope | Programming readiness | Hosted/device acceptance | Remaining work |
| --- | ---: | --- | --- |
| QA terminal recovery subflow | 100% for recovery UI and session classification | Pending owner re-pair + employee PIN | Owner reviews only the affected device; full cashier booking cycle remains open |
| POS overall | 80% | Not accepted end-to-end | Legacy booking add-ons, invoice-bound discount/PIN, reward redemption/reversal, booking commission, authenticated QA cycle |
| Booking integration | 79% | Not accepted end-to-end | Same items above plus customer/owner readback and tax-reviewed invoice snapshot |

The terminal path now distinguishes a missing/invalid device authorization from
temporary startup connectivity failure. Re-pair requires the owner-issued,
single-use code after fresh MFA, retains branch scoping, and resolves the
employee only after the six-digit PIN is submitted. A temporary RPC failure
keeps the approved session and presents Retry. No employee name selector,
roster disclosure, PIN bypass, or device-wide permission change was added.

Focused local evidence: pairing/session tests **7/7**, targeted analyzer clean.
The recovery correction does not complete any invoice/payment/loyalty/stock/
commission posting and does not reduce the previous whole-project estimate:
**20–104 h** engineering/integration and **43–99 h** acceptance (**63–203 h**
total). No authenticated QA transaction or device re-pair was claimed.

### Follow-up — original booking cash-return access and queue balances (2026-11-26)

- Added migration `20261126230000_cashier_booking_return_balances`; applied to
  isolated `sabiha-hub-qa`. Queue `collected_amount` now subtracts collection
  returns, `remaining_amount` restores returned value to due, and the UI receives
  only the unreturned cash amount plus a permission flag. Card amounts are never
  offered as cash returns. Existing terminal-readiness and authorization gates
  were retained.
- The cashier booking queue now offers a reasoned cash-return flow with a
  quote-only preview and a separate confirmation step. It sends the same
  invoice/request to the existing server refund RPC and refreshes the original
  booking balance after success. The generic server path enforces staff/branch,
  open shift, refund permission/PIN policy, tender cap and idempotency.
- Local evidence: PGlite **131/131**; cashier invoice/booking widgets **29/29**;
  analyzer clean. Synthetic tests cover net queue totals, restored due, return
  retry, commission reversal, retained consumption, and cash shift totals.
- QA readback: migration present; anonymous queue execute false, authenticated
  execute true; queue source contains refund-net fields and preserves the card
  flag; no reversal rows. No hosted business transaction or PIN was used.
- Current estimates: POS **82%**, booking integration **82%**, employee/payroll
  **75%**; remaining engineering/integration **16–98 h**, hosted/device
  acceptance **43–99 h**, combined **59–197 h**. The still-unbuilt same-invoice
  add-on service lifecycle and monetary loyalty redemption/reversal remain coding
  gaps.

## 2026-11-26 — Original booking add-ons, points and guarded full cash return

This entry supersedes the earlier same-invoice add-on and points gaps above.
The local-only migration `20261127003000_booking_points_collection_and_cancellation.sql`
now completes these software paths; it has **not** been applied to hosted QA.

- Customer add-on quotes can be listed from the original invoice through an
  ownership-checked RPC that omits worker IDs and tax evidence. The customer UI
  accepts a quote against that same invoice; each accepted service keeps its
  own booking, order, assigned worker, service lifecycle, material recipe and
  commission while the invoice and receipt remain singular.
- Loyalty redemption is now available on the original customer booking invoice
  only from a current server quote and after exact customer consent. Points stay
  reserved until the final cash settlement, whose immutable invoice/snapshot
  and existing idempotency checks bind the spend. Cancellation releases a hold
  only after all collected cash installments are returned and no sale was
  recorded.
- A full settled booking refund no longer works through the generic payment
  endpoint. The new owner-only cash refund preview/confirmation requires a
  current exact quote, same-branch open shift, one fully settled cash sale,
  reason, no earlier returns, and completion of every service on the invoice.
  It accepts either a fully matched installment ledger or a legacy one-shot
  cash sale with no installment rows; mixed/card tenders stay excluded.
  An immutable RLS-closed same-transaction proof authorizes the status change.
  Refund triggers restore points from the original earning lots according to
  the frozen policy and append commission reversals for base and add-on orders;
  completed-service material is retained as consumed. Retries cannot create a
  second return. Card refund remains unavailable without processor confirmation.
- Deliberately unresolved: settled refunds for canceled or unfinished service
  units. The full-refund route refuses those invoices rather than bypassing the
  existing physical-clearance/cancellation workflow. Handling a paid service
  cancellation still needs one coordinated owner-approved return flow. No
  tax category or tax rate was inferred.
- Verification is local only: PGlite integration **133/133** synthetic
  scenarios; booking UI widgets **12/12**; focused `flutter analyze` reported
  no issues; `git diff --check` passed. Coverage includes one invoice for
  multiple service orders, addon completion, points redemption/settlement,
  rejected generic refund, owner-only completed-service refund, point-lot
  restoration, two commission reversals, shift netting and retry idempotency.
  No hosted row, payment, campaign, PIN or production setting was changed.
- Touched code readiness estimates: POS **84%**, booking integration **87%**,
  loyalty **75%**, booking commission **80%**. Working remaining estimate for
  development/integration is **13–94 h** and hosted/device acceptance remains
  **43–99 h** (**56–193 h combined**); these are rough project-wide ranges, not
  elapsed-time commitments. QA deployment and owner/cashier/customer acceptance
  are still outstanding.

### 2026-11-27 — Service-return history, customer receipt, and approval visibility

This checkpoint supersedes earlier notes that per-service return history was
not yet wired to the UI. The cashier now presents each original invoice's
service units, amount/tax/discount, points, earned/reversed commission, material
use, required permissions, owner/manager approval basis, and physical-clearance
requirement before confirmation. The owner/manager history view retains reason,
actor, inventory disposition, exact tax, and the permission/clearance evidence.
The customer app and invoice view show only service status, returned amount,
recorded tax, and points; internal reasons, staff identity, commissions and
inventory notes are redacted in SQL and again in the UI. Reprinted booking PDFs
refresh the same-invoice history and include customer-safe return numbers,
amounts, exact recorded tax and points. A missing history read is called out
instead of being silently represented as no return.

QA-only migrations `20261127033000_service_return_customer_view_redaction`,
`20261127035000_service_return_manager_audit_permission_scope`, and
`20261127040000_service_return_history_approval_context` are recorded in
`sabiha-hub-qa`. They retain the public invoker boundary, deny anon access, and
limit internal audit fields to owners or managers with the explicit branch,
booking-management, cancel and refund permissions. No QA payment, refund,
booking, PIN, shift, customer, or production setting was changed.

Evidence: local PGlite **133/133** (customer redaction, limited vs authorized
manager audit view, report/refund totals, shift cash netting, permissions,
clearance, and idempotency); focused cashier/customer/invoice widget and PDF
tests **54/54**; focused analyzer clean. QA readback confirms all three
migrations, public history RPC `SECURITY INVOKER`, anon execute `false`,
authenticated execute `true`, and internal reader as a gated definer. Security
Advisor remains at 34 unrelated authenticated public-definer warnings, 317
private-schema RLS informational findings, and the existing leaked-password
protection warning; no blanket change was made. Live authenticated operation,
shift close and physical receipt output remain acceptance tasks.

Touched-unit code estimates: POS **87%**, bookings **92%**, customer invoice and
return display **76%**, loyalty **77%**, commissions **82%**. Working project
estimate is **9–89 h** engineering/integration plus **43–99 h** operational
acceptance, with no production-readiness claim.

Follow-up regression evidence: the synthetic multi-service return case now also
checks the intermediate state after only one service is returned. The owner
report shows that cash refund immediately, the original collection does not
reappear as a sale, and shift cash net decreases once while the original invoice
remains active. PGlite remains **133/133** scenarios; this adds assertions to an
existing scenario, not a new scenario. No estimates changed because this is
additional coverage for the completed UI/return integration.

## 2026-11-27 — Arabic PDF font diagnostics and isolated Deno test setup

PDF generation now embeds the project's licensed Roboto font for Latin text
instead of PDF Type 1 Helvetica/Courier defaults. QR marks are rendered as
vector-only SVG paths, so generating a QR no longer instantiates Courier. The
cashier-shift Arabic renderer also has a Latin fallback for mixed values such
as branch names that include both Arabic and `QA` text. The Roboto OFL license
is stored with the asset. This fixes the font warnings observed in local PDF
generation; it does not assert that a physical printer has been visually
accepted.

Deno 2.9.8 was installed under `/tmp/sabiha-deno` for this session without a
global PATH/profile change or paid service. Isolated edge-function tests use
mocked HTTP and synthetic data only; rerun from the repository root with
`/tmp/sabiha-deno/bin/deno test --allow-env supabase/functions/tests/`.
The complete suite passes without granting network access.
The grouped contracts, free AI/document,
marketing/expiry dispatcher, statistics, Paymob sandbox guards, and CV-security
suites passed **89/89** after updating an older advisor fixture to the current
branch-scoped request contract. No live campaign, provider, payment, Supabase
project, or customer record was contacted by those tests.

Flutter tests for the free owner assistant, HR/payroll, notifications/campaigns,
recruitment and PDF exports passed **125** (82 non-PDF plus 43 PDF); two
optional PDF-artifact tests were skipped because their external destination was
not configured. The focused Flutter analyzer reported no issues. Captured test
output contained no Helvetica/Courier Unicode warnings or missing-glyph warnings.
The preserved Android/iOS archives in
`outputs/internal-qa-2026-11-27/` predate this PDF-only source fix; they were
intentionally not rebuilt after a small change.
Rebuild those internal QA archives once the remaining programming work is
complete. Their hashes remain in `SHA256SUMS`.

This bounded PDF/Deno work does not justify changing project-wide readiness
percentages. Latest touched-unit references remain POS **87%**, booking **92%**,
customer invoice/return display **76%**, loyalty **77%**, and booking
commissions **82%**; other module percentages have not been newly evidenced.
The working project estimate remains **9–89 h** engineering/integration plus
**43–99 h** owner/provider/device acceptance. Arabic visual review on A4 and
58/80mm printers, QR scanning, signed iOS install, Android physical install,
APNs, and authenticated owner/cashier/customer acceptance remain in the single
acceptance plan. No production setting or database was changed.

## Final review evidence checkpoint — 2026-11-28

This checkpoint records verification/build status, not a claim of operational
acceptance. All 27 requirement groups have been classified in the review
record; the remaining items below are acceptance/environment dependent unless
a new defect is found during owner-led walkthrough. Current automated results:
PGlite migration/integration 153/153, Deno 96/96, Flutter 1,150 passed / 13
skipped / 0 failed; targeted analyzer has zero errors and three non-blocking
style/info lints. Skips and external dependencies are consolidated in
`docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`.

QA build evidence: web release, separate web/Android cashier PIN kiosk,
Android debug, iOS simulator and unsigned iOS device artifacts built. The iOS
device bundle must not be represented as an installable IPA or TestFlight
release until signed by the app owner's team.
QA migration names after `20261127181158` were confirmed applied to
the isolated project; no production migration or deployment was performed.
The initial remaining action is owner sign-in and branch confirmation on QA,
followed by the ordered cross-module acceptance sequence in the unified plan.

## 2026-11-28 — receipt preview clipping fix

The final-review receipt preview exposed a real defect: the thermal page-height
estimate converted PDF points to millimeters using the inverse scale, so the
PDF declared one page while longer Arabic content and its QR were clipped. The
conversion and narrow-column wrap estimates are corrected; 58 mm and 80 mm
thermal output is one dynamically sized page. A4 remains a separate standard
layout and uses compact spacing with a 22 mm QR; the ordinary three-line QA
fixture fits on one page while a 500-line fixture remains paginated.

Current source-only evidence: visual raster review of the logo, Arabic/Latin
fields, service/product rows, discounts, loyalty totals, final amount and QR;
PDF metadata reports one page for the standard fixture on all three formats,
and for the 500-line thermal stress case. Focused printing/invoice tests passed
**38/38**; targeted analyzer and whitespace checks are clean. Direct-print,
reprint and saved-PDF paths share `buildInvoicePdf`, and the printer dialogs
accept the custom page size. This corrects the earlier note that a one-page
count alone proved no clipping; no physical printer output was tested.

This does not change module-completion percentages. Physical 58/80 mm paper-feed
behavior, final-edge clipping and QR scan acceptance remain in the final QA
walkthrough; no receipt was printed, no hosted QA transaction was created, and
production was not accessed.


## Cashier visual identity and locale — 2026-11-28

Implemented across standalone cashier pairing/retry, PIN and workspace screens:
approved full logo, Arabic/English toggle, persisted shared locale, RTL/LTR
switching and localized pairing/PIN failure text. Locale rebuild preserves the
active screen/draft, and stable PIN screen identity protects partial PIN entry.
Invoice rendering uses the same approved logo and active document language.

Evidence: cashier/POS operations **78/78**, receipt PDF tests **6/6**, local
PGlite migration/integration **153/153**, targeted analyzer clean, and whitespace
check clean. Standalone QA Web Release and Android Release builds succeeded.
The Android Release APK is unsigned because no owner signing key is configured;
the separately built Android debug APK passed signature verification. QA web
release/debug packages, APKs, bilingual receipt PDFs/previews and checksums are
in `outputs/internal-qa-2026-11-28-cashier-brand-language/`. The Web Release
screen was visually checked locally for the official logo and language toggle.
Device installation, owner pairing, full human translation review, language
persistence after restart, physical 58/80 mm printing and QR scan are still
acceptance items. The hosted cashier sale/shift-close cycle remains pending
owner-approved device pairing and valid PIN; no financial transaction,
production change or deployment occurred.


## Final cashier build and receipt QA — 2026-11-28

Resolved the apparent Web Release failure: the prior attempt had been
interrupted before Dart optimization completed. The subsequent optimized
standalone QA kiosk Web Release build completed successfully. Android Release
also built successfully but is unsigned because no owner release signing key is
configured; the QA Android debug APK passed signature verification. No signing
key was created or used. Generated Arabic and English 80 mm receipt previews;
`pdfinfo` confirms one continuous page per locale with QR following the total,
and raster review shows the complete logo and readable fields. The cashier UI
was viewed locally and the language toggle visibly switched the pairing screen
to English. Automated evidence: cashier/POS suite **78/78**, receipt PDF suite
**6/6**, PGlite **153/153**, analyzer clean. Hosted QA transaction and shift
closure remain blocked on owner-approved terminal pairing and a valid cashier
PIN; physical printing/QR, Android install and post-restart locale persistence
remain final acceptance items. Artifacts and hashes are in the cashier package
README. No production change, real payment or deployment was performed.


## QA cashier session verification and final automated regression — 2026-11-28

Read-only QA database status check confirmed project `aspijgoujajgyfgvdcav` is
healthy. Aggregate terminal metadata shows 9 active terminals in the project; 2
contacted during the last 15 minutes; 3 unexpired PIN sessions exist across
active terminals; and 7 terminals are revoked/inactive. These aggregate counts
cannot safely identify which terminal belongs to the browser preview. The local
review instance is on the device-pairing screen, so it has no verified terminal
identity or employee PIN session. Do not borrow one of the other active sessions.
No identities, PINs or device identifiers were read or exposed.

All automated local checks completed: full Flutter suite **1,155 passed, 13
skipped, 0 failed**; Deno edge suite **96/96**; isolated PGlite database and
migration integration **153/153**; backup utility unit suite **21/21**. The
full Dart analyzer reports three existing style/null-assertion warnings in
`test/catalog_refresh_test.dart` and `test/emergency_reception_vault_test.dart`;
there are no analyzer errors, touched-file analysis is clean, and
`git diff --check` is clean. The skipped Flutter cases remain external/acceptance
items; they did not fail.

A hosted sale/collection/refund, stock/loyalty/commission readback and shift
close were not posted in this run. Although the owner previously signed into
QA, this local preview has no paired terminal session, and the active PIN
sessions belong to unidentified terminals. The owner must confirm the QA
project/branch, complete normal fresh-MFA authorization and pair the intended
terminal privately; an authorized cashier must then enter their PIN directly.
Once that normal session is ready, the synthetic cash cycle can continue. No
production database, real payment, live campaign or public deployment was
touched.

## Walk-in versus scheduled cashier services — 2026-11-29

The QA-only migration `20261129060521_cashier_walk_in_sales_no_appointment.sql`
separates cashier Walk-in service issuance from advance appointments. Walk-in
services use server transaction time in `Africa/Cairo`, require an open
same-branch cashier shift and the owner's fail-closed per-branch setting.
Advance appointments keep branch hours and capacity checks; product sales and
existing-invoice collections remain independent of service appointments. The
compact payment modal remains unchanged. The QA branch policy is currently
disabled and was not changed by this work.

Found and fixed a receipt omission: new cashier-issued service invoice snapshots
now retain each bound service date/time and whether it was scheduled or a
Walk-in. Arabic/English receipt rendering displays those appointment facts
separately from the server-issued invoice timestamp. Existing immutable receipt
snapshots are not rewritten.

Verification: local synthetic DB/migration integration **155/155**, including
Walk-in denied with the owner option off, permitted with it on and a valid
cashier shift, idempotent cash retry, Cairo timestamp binding, a scheduled
service issued while Walk-in stays disabled, retained appointment time, and
scheduled insertion denied while branch hours are closed. Receipt PDF suite
**7/7** and focused analyzer clean. QA migration applied and its function
definition verified. Read-only QA confirms the saved EGP 180 draft remains at
version 7 with no posting, invoice or payment; it was preserved. No hosted sale,
collection or shift close was performed. Live UI acceptance still needs the
owner's desired Walk-in setting, a valid cashier session, and owner confirmation
of the final QA cash-collection action. Production remained untouched.

## QA cashier receipt SH-INV-000001 — 2026-11-29

Read-only QA reconciliation confirms the reported invoice is a QA ledger entry for EGP 180.00, matching saved draft `8a3155c5-88ab-40d5-b2ce-b3deca384317`. It is active, paid by cash, discount EGP 0.00, with exactly one cashier invoice posting, one payment part, and one `sale` payment event. Cash tender equals EGP 180.00 and change is EGP 0.00. One product movement reduced the test SKU from quantity 1 to 0. The invoice snapshot contains the service appointment (2026-11-29 09:00 Cairo, scheduled) and lines totaling EGP 145 service + EGP 35 product. ETA submission is disabled; this is an ordinary QA commercial receipt.

The linked service booking remains `confirmed` and work is `received`; its appointment is after the 08:50 Cairo invoice time. Therefore zero earned commission rows and zero visit-loyalty rows are pending service start/completion, not duplicate or missing sale entries. The shift remains open with opening cash EGP 0; its ledger has one EGP 180 cash sale, while closing expected/actual cash remain unset until the owner closes and reconciles the shift.

No print job or attempt exists for this invoice. This did not affect the committed sale: the client resets to a fresh local ticket before optional auto-print, and the print helper catches device failures. Focused checkout and PDF suites passed **44/44**; invoice/PDF/printer tests in this review passed **29/29**. Physical output, QR scan, and live PDF download/reprint remain unverified because the local browser is currently at the cashier PIN screen. A fresh authenticated cashier session is needed to verify the visible invoice/PDF controls and blank ticket after closing the receipt view. No new QA transaction, shift close, production change or ETA submission was performed during review.

Additional UI regression after this reconciliation: `cashier_invoice_draft_test.dart` **42/42** passed, including payment modal preserving the draft on Escape, persisted empty draft reopening, and draft recovery behavior. This is local widget evidence only; it does not replace a visual check in the authenticated hosted cashier session.

Invoice review follow-up (2026-11-29): the invalid-number route, empty QA link-origin PDF failure, and A4 QR page spill were corrected in the shared invoice source. `SH-INV-000001` was opened in the QA app and its actual A4 PDF preview now shows the logo and QR below EGP 180 on one page. Its QA ledger still has exactly one EGP 180 cash event and no print job; no duplicate payment was attempted. Authorized invoice search, direct invoice-number resolution, separate PDF/preview/print/reprint controls, and an app-link fallback are covered by **43 passing focused tests**. QA Web Release build, analysis, and Android/iOS deep-link file validation passed. Physical QR-camera scanning and paper output remain acceptance-only; no official domain, printer, production change, or ETA connection is required for PDF generation.

## Periodic page-refresh removal and live data review — 2026-11-29

The source audit found no automatic browser `location.reload()` call: the only
remaining call is the user-operated startup Retry button in `web/index.html`.
The recurring staff-page reset came from `StaffStartupGuard` replacing its
`FutureBuilder` destination every 45 seconds; the employee portal also set its
full loading state on a 45-second RPC poll. Both now revalidate quietly, keep
the current dashboard instance while the role/permissions are unchanged, and
do not interpret a temporary network failure as sign-out. Same-actor Supabase
initial-session and token-refresh events no longer restart the staff route.
Explicit 42501 scope/authorization denial still clears protected employee
data, and a changed role/permission fingerprint still discards nested pages.

Staff booking/work queues now receive RLS-protected Realtime change hints and
re-read the server-scoped RPC result; hints are debounced and never treated as
data or authority. Owner sales, admin notifications, customer order history,
catalogue, inbox, and mixed-points streams retain their existing Realtime
paths. Foreground fallback reads are single-flight, visibility-aware and
reduced to two minutes; existing manual refresh buttons remain. The cashier's
45-second terminal-authorization check is retained, but a transport timeout
now preserves the active PIN session and draft with a retry notice. Only an
explicit auth/terminal rejection clears that session. Catalogue synchronization
is paused while the payment dialog is open, so it cannot change the active
ticket during confirmation.

Focused local verification passed: **113 tests** across the refresh policy,
owner reports, admin notifications, employee dashboard/session guard, customer
order realtime, cashier draft, staff work-flow integration, and terminal-pairing
suites. Touched-file analysis and `git diff --check` are clean. The separate
QA Web Release artifact `build/staging_no_reload_qa_20261129` built successfully;
its embedded Supabase host is QA (`aspijgoujajgyfgvdcav`) and the production host
is absent. It returned HTTP 200 for both the app shell and compiled JavaScript,
loaded the authenticated owner dashboard, and retained that route/dashboard for
more than 60 seconds without a full-page restart. No new transaction was
created. Live backend event delivery and network interruption/recovery remain
listed for final acceptance rather than being claimed as exercised here. No
production data, real payment, terminal approval, or deployment was changed.

## Owner settings navigation and printer setup — 2026-11-29

Verified in the running QA Web Release through the browser (not a widget test):
owner dashboard → establishment/settings → settings → owner settings hub →
printer profiles. The printer settings page opened and its active profiles and
controls rendered. The owner settings hub also opened the tax/invoice settings
screen. The existing invoice query link resolved to `SH-INV-000001`; leaving
the invoice route and navigating through owner settings did not restore the
invoice route or force a page reload. No source navigation defect reproduced
in this QA build, so navigation callbacks and invoice routing were left
unchanged.

The QA owner saved a branch printer profile `Star TSP100III` (80 mm, system
driver) and the current device selection was saved locally. The paid QA invoice
was submitted once to the app's print flow; no payment or invoice data changed.
The request remains uncertain: the browser print call did not return, the UI
stayed busy, the macOS queue showed the printer idle with no queued job, and
the QA print job had one attempt in `processing`. No second print submission
was made. Added a 60-second client-side bound to printer submissions so a
stalled OS/browser bridge returns an `unknown` result, releases the app UI, and
warns the operator to inspect the printer before retrying. The server's print
lease and reprint marking remain authoritative; no fallback or automatic
resubmission is added. Physical paper output is still unverified.

The updated QA Web Release is `build/staging_settings_print_qa_20261129`; both
the app shell and compiled JavaScript returned HTTP 200, the QA Supabase host is
embedded, and the production host is absent. The focused printer test suite
passed **15/15**, touched-file analysis is clean, and `git diff --check` passed.

## Cashier PIN recovery and printer deferral — 2026-11-29

Read-only QA log aggregates show 54 successful, 11 forbidden, and 1
unauthorized response for `cashier-pin`; `cashier-terminal` has 14 successful,
1 forbidden, and 1 unauthorized response. PostgreSQL logs contain 13
`42501` denials raised inside `cashier_terminal_context()`. These entries prove
terminal-context authorization denials occurred, but the aggregate log view
does not identify the current browser/device or prove a PIN was wrong. The
read-only terminal summary shows 11 active terminals with valid active
cashier-profile links and 7 revoked/inactive terminals. No PIN, session token,
or terminal identifier was read. No authentication request or device re-pair
was performed in this session.

The kiosk source now treats explicit `42501`/invalid terminal context as an
owner-review condition. Expired/refreshable Auth errors get one refresh-and-
retry against the same paired identity; a transient connection error offers a
retry. Neither category clears the saved device pairing. A persistently expired
employee authorization locks only the employee PIN session; a server-explicit
terminal denial remains owner-gated. Safe bilingual messages distinguish
unknown PIN, device review, lockout, and connection/server failures without
exposing PINs, staff enumeration, or raw server exceptions. The dedicated QA
Auth storage key and the separate owner/non-kiosk session key are unchanged.

The QA kiosk Web Release was rebuilt at
`build/sabiha_cashier_pin_recovery_qa_20261129` and now serves on
`http://127.0.0.1:8768/`; the owner QA preview remains on port 8769. Both app
shells return HTTP 200, and the kiosk build embeds the QA Supabase target from
the staging-only configuration. Restarting the local static server kept the
same origin and did not clear browser storage. PIN keypad/touch, physical
keyboard and Numpad Enter, Backspace/Escape, safe error mapping, refresh/retry,
and device re-pair classification tests passed; invoice-register and offline
history regressions passed as well. Touched-file analysis and `git diff
--check` are clean.

Physical printing is deferred until the owner returns to the printer tomorrow.
No printer was contacted and no print task, test page, reprint, or sale was
submitted in this session. Existing saved Star TSP100III/80 mm settings were
left unchanged. Because an earlier print attempt had an uncertain status,
tomorrow's check must first verify the queue and existing QA print-job status;
only then may the single owner-approved paper test be considered. Do not
retry an uncertain print or create another job before that readback. No QA or
production transaction data, tax/ETA settings, migrations, or deployment was
changed.

Final local verification: the complete Flutter suite finished with **1,198
passed, 13 skipped, and 1 timeout** under four-way parallel load. The timeout
was the existing encrypted-journal concurrent-writer test; rerunning that
exact test alone with a two-minute limit passed. The PIN/pairing, offline
history, checkout sealing, and printer-dispatch targeted suites passed. The
latest QA cashier release returned HTTP 200 on ports 8768 (cashier) and 8769
(owner); a static bundle check found only the QA Supabase host and no
service-role-shaped credential. No hosted PIN attempt was made, so live
approval/login behavior still requires a normal owner-authorized QA retry.

Additional isolated checks: **155** PGlite migration/integration scenarios
passed against an in-memory database with no hosted data or network; **96/96**
Deno Edge Function tests passed with test environment values explicitly
unset and only the mock-test variable names permitted. No remote function was
deployed. A read-only QA diagnosis found the exact `cashier_terminal_context`
42501 message to be its intentional `Approved cashier terminal required`
guard (20 matching guard events in the inspected 24-hour window), not a table
privilege error. Current aggregate state is 11 active/unrevoked terminals, all
with active cashier profiles and unbanned Auth users; 7 terminals are
inactive/revoked. Therefore the failing browser identity is not identifiable
from these aggregate logs and may be a stale/revoked or unregistered terminal
identity. Port 8768 is the standalone kiosk; 8769 is the owner app. Browser
storage is origin-scoped, so the kiosk approval is restored only when the same
browser profile returns to 8768; it is not shared with 8769. A new 8768 tab in
the existing browser profile loaded directly to the PIN screen, and a page
reload returned to that screen rather than device pairing. No PIN was
entered. A full browser process close/device restart was not simulated because
that would interrupt the owner's active browser session; those remain
acceptance checks.

The **13** skipped Flutter acceptance cases were reviewed: one
`phase4_pdf_artifact_test` needs an isolated invoice fixture plus output path;
one `five_offline_invoice_pdf_test` needs five actual QA document JSON records
plus output path; two `cashier_zero_refund_pdf_test` cases need the actual
zero-refund document/output path; the unpaid-credit PDF case needs its
isolated SQL document fixtures/output path; mixed-visit and zero-visit PDF
cases need actual QA server document JSON/output paths; the cashier refund
PDF case needs the actual refund documents/output path; two typed-reward PDF
cases need actual issued/cancelled owner-backed QA documents and output path;
the report-export artifact case needs a report fixture/output directory; the
mixed-loyalty local HTTP case needs its loopback PostgREST harness and
isolated owner/customer sessions plus branch/draft IDs; and the live free
assistant response case needs an explicit QA diagnostic response file. These
remain acceptance fixtures/session prerequisites; no synthetic rows were
inserted to claim coverage.


## Operational QA review checkpoint — 2026-11-29

Owner app QA routes were opened and reviewed without financial writes: overview,
finance, Sabiha AI, reports, offers/loyalty/coupons, owner settings, business
documents, printer settings, security/permissions, branches, system health,
notifications, employee directory, HR/payroll, and inventory. Language was
switched to English and restored to Arabic; the English choice survived an app
reload. No permission, tax, payroll, inventory, campaign, or printer setting
was changed. The printer was not contacted and no print task was sent.

The public customer shop showed the synthetic QA catalog; out-of-stock items
were not purchasable. Offers and loyalty screens showed the expected empty or
login-gated state. Booking, account orders, and private loyalty cannot be
accepted from the owner identity; a separate customer QA sign-in is needed. HR
opened, but the current owner/test identity has no salary determination, so
attendance/payroll and commission posting need an authorized synthetic
employee fixture and normal employee login. Business documents showed no
QA license records; expiry-alert acceptance needs synthetic owner-approved
document metadata. System Health returned an unverified/no-current-result
state; this is not evidence of a healthy hosted service. The notification
center did not finish displaying a result during the earlier UI pass. A
historical QA `list_my_app_inbox` 500 coincided with a PostgreSQL deadlock in
that log window; it was not reproduced in the later checked interval, so no
root cause or source patch is claimed.

New local, non-hosted checks in this checkpoint: report export **10/10** using
a clearly synthetic report fixture (PDF and XLSX artifacts were produced; the
PDF is A4 and two pages for this content), branch/shift/booking scope and
commission tests **13/13**, and local backup utility **21/21**. The broader
focused owner/customer feature set previously passed **204/204**. Previously
recorded regression evidence remains Flutter **1,198 passed / 13 skipped**,
with the concurrency timeout passing when isolated; PGlite **155/155** and Deno
**96/96** also passed locally. The optional report-export artifact case was one
of the 13 fixture-gated cases and has now passed with synthetic data; **12**
fixture/session-gated cases remain.

The remaining gates are not code failures established by this checkpoint:
actual QA invoice/refund/reward/visit documents and PDF output paths; the
five-document offline export fixture; owner-backed reward documents; an
isolated loopback loyalty harness with valid owner/customer QA sessions; and a
real QA diagnostic response for the free assistant. Operational acceptance
also needs separate customer and employee QA identities, a synthetic payroll
identity, owner-approved license fixtures, and an owner-authorized cashier PIN
retry if that login remains under review. Final physical Star TSP100III print,
QR scan, paper feed/cut remain deferred until tomorrow; do not enqueue a job
tonight. No production data, ETA, real payment, campaign send, hosted migration,
or print job was changed or initiated in this checkpoint.

### Review addendum — owner sync health failure root cause — 2026-11-29

Confirmed from QA diagnostic logs that the queue-health RPC failed because its
`STABLE` declaration caused PostgREST to use a read-only transaction while the
owner session guard correctly uses `FOR SHARE` locks. Added local migration
`20261129170000_owner_sync_queue_health_auth_transaction_mode.sql` changing only
the two health functions to `VOLATILE`; row locks, active-owner checks, fixed
search path, and function ACLs remain intact, and no write behavior was added.
PGlite migration/integration now passes **155/155**, including explicit checks
that both RPC functions are volatile and the owner/staff/anon access boundary
is unchanged. Owner System Health UI tests pass **7/7**. This is ready for the
confirmed isolated QA target but has not been applied remotely because current
Supabase log metadata reports `env=prod`; no deployment is safe until QA
isolation is confirmed. Other additions in this review: report artifact tests
**10/10**, branch/shift/booking and commissions tests **13/13**, and local
backup utility tests **21/21**. No production change, ETA action, payment,
campaign dispatch, or printer task occurred.

## Supabase QA identity, permission review, and applied fixes — 2026-11-29

The hosted target was verified by independent identity fields before the new
migrations: `aspijgoujajgyfgvdcav` is ACTIVE_HEALTHY in `eu-central-1`, with API
host `aspijgoujajgyfgvdcav.supabase.co` and database host
`db.aspijgoujajgyfgvdcav.supabase.co`; its migration ledger begins with
`qa_core_schema_baseline`, and it has no Supabase development branches. The
separate `sabiha hub` project is `cujfeqsuanwxobtupxaz` at
`db.cujfeqsuanwxobtupxaz.supabase.co` in `ap-northeast-2` and is inactive. The
QA project ID, URL, migration history, and log host matched; the log `env=prod`
label is inconsistent metadata and is documented, not used as project identity.
The two DDL changes below were sent only to `aspijgoujajgyfgvdcav`.

Confirmed operational bug: the owner queue-health function and its public RPC
were `STABLE`, causing PostgREST to execute the call in a read-only transaction.
The current-owner authorization helper intentionally uses `FOR SHARE` locks on
Auth session/user and owner profile rows; PostgreSQL returned SQLSTATE `25006`
(`cannot execute SELECT FOR SHARE in a read-only transaction`). Applied
`owner_sync_queue_health_auth_transaction_mode` as hosted migration
`20261129170723`, changing only both health functions' volatility to `VOLATILE`.
Readback confirms fixed `pg_catalog` search paths, the private SECURITY DEFINER
gate, public SECURITY INVOKER wrapper, anon denial, and unchanged authenticated
grant. This is a read-only health report; the volatility change only selects a
compatible transaction mode for the locking authorization check.

Confirmed points-tampering path: the `authenticated` role had direct INSERT on
`business_loyalty_transactions`, and a role-only RLS policy “Managers award or
redeem points” allowed arbitrary point insertion by active managers. No app
client used a direct insert; approved points are written through server-owned
idempotent workflows. Applied `revoke_direct_authenticated_loyalty_writes` as
hosted migration `20261129171441`, revoking authenticated table INSERT and
dropping that stale policy. RLS remains enabled; authenticated has no direct
SELECT/INSERT/UPDATE/DELETE privilege after the change; the owner/cashier RPC
and trigger pathways remain server-owned. Local integration verifies a direct
insert attempt is denied while authorized service loyalty flows still pass.

Local evidence after both migrations: PGlite integration **156/156**; Owner
System Health widget **7/7**; report export **10/10**, branch/shift/booking and
commission tests **13/13**, and local backup unit tests **21/21**. The wider
focused owner/customer feature set remains **204/204**; prior full Flutter
regression was **1,198 passed / 13 skipped**, with its isolated timeout passing.
One of the 13 fixture-gated export tests is now complete with a synthetic report;
12 actual-document/session cases remain. The 29 Supabase authenticated
SECURITY DEFINER advisor warnings were catalog-checked: zero anon-executable
and zero mutable search path; one leaked-password Auth setting remains for
owner configuration. Fourteen multiple-permissive-policy performance warnings
remain, while booking/order restrictive branch boundaries remain installed and
the local branch matrix passes. The new changes add no broad policy.

No owner-authenticated post-migration screen call was observed; the short
post-application log interval had no queue-health RPC request. Thus the health
source/database correction is applied and catalog-verified, but live UI
success is still unproven until the existing owner session opens/refreshes
System Health. No separate customer or employee session was provisioned: no
normal test inbox/session was available, and no service-role use, Auth-user
insertion, identity impersonation, or OTP guess was performed. Customer,
employee payroll/attendance, owner reward/refund-document and 12 gated PDF
acceptance remain blocked on legitimate QA identities/fixtures. No printer
task, ETA use, campaign send, payment, or change to the separate production
project occurred.

## QA owner system-health acceptance and final regression — 2026-11-29

- Independently verified the isolated QA project/database identity before DDL;
  applied only `20261129170000_owner_sync_queue_health_auth_transaction_mode`
  (hosted version `20261129170723`) and
  `20261129180000_revoke_direct_authenticated_loyalty_writes` (hosted version
  `20261129171441`) to QA. The separate inactive project was not queried for
  mutations.
- In the already authenticated owner browser, Settings → System health loaded
  successfully after the migration. QA edge logs show HTTP 200 for the owner
  system-health and queue-health RPCs at `2026-11-29T17:21:34–35Z`, closing the
  earlier live-UI gap. Both catalog and UI evidence now support the fix.
- Read-only print queue counts: one `print_dialog_timeout` failure and one
  stale processing item with an expired lease, plus 18 submitted records. No
  retry/reclaim was invoked because it could send paper; physical printer
  acceptance remains tomorrow. No new invoice, payment, refund, reward,
  customer, employee or payroll record was created.
- Aggregate QA inventory found 1 owner profile, 19 employee profiles, and 20
  customer records. There is one QA/test-labelled employee and customer with
  confirmed Auth identities and unexpired session rows. Their credentials and
  browser sessions were not used; only the already signed-in owner context was
  available here. Normal customer/employee logins are required for the
  respective workflows; no identity/session impersonation was used.
- Latest local checks: full Flutter **1,199 passed / 13 skipped / 0 failed**;
  the isolated timeout did not recur. Local synthetic report-export suite
  **10/10**, PGlite **156/156**, and owner System Health widget **7/7**. One of
  the 13 full-run skips passes when given its synthetic report fixture, leaving
  12 authenticated/document/assistant-response acceptance cases.
- No live cashier or customer business flow was run. No print job was sent,
  no ETA call, real charge, campaign delivery, production change, or deployment
  occurred. Programming and local automated evidence remain separate from
  hosted business acceptance and device testing.

## QA owner employee-evidence read verification — 2026-11-29

- Confirmed hosted QA identity again immediately before and after the DDL:
  project ref `aspijgoujajgyfgvdcav`, status `ACTIVE_HEALTHY`, region
  `eu-central-1`, DB host `db.aspijgoujajgyfgvdcav.supabase.co`. Hosted
  migration history records the QA-only change at `20261129174146`.
- Found the live reader's transaction-mode defect: the `STABLE` wrapper
  delegated to an existing owner/session lock check using `FOR SHARE`, which
  fails inside PostgREST's read-only transaction. The new migration only marks
  the wrapper `VOLATILE`; after application, catalog readback shows
  `provolatile=v`, `SECURITY INVOKER`, fixed `search_path=pg_catalog`,
  `anon_execute=false`, and `authenticated_execute=true`. No authorization
  guard or grant was loosened.
- Reopened Business Insights in the existing authenticated owner QA browser.
  The employee-service-evidence panel rendered with branch-scoped staff rows;
  completed assigned services and ratings are zero, with the UI correctly
  labeling the sample insufficient. The existing QA invoice/cash evidence is
  EGP 180, with one booking and zero completed bookings/expenses. This was
  read-only; no business row was added or changed. Selected PostgREST logs in
  this window contained server-start records, not per-RPC HTTP status, so no
  status code is claimed; live UI rendering and catalog inspection are the
  observed evidence.
- Reran the local PGlite integration suite after the new migration:
  **156/156 passed**. The full Flutter result from this review remains
  **1,199 passed / 13 skipped / 0 failed**; the standalone synthetic report
  artifact suite passed **10/10**, reducing the remaining acceptance cases to
  12 (customer/employee role sessions, hosted invoice/refund/reward documents,
  and owner-assistant live response).
- No customer or employee account/session was created or borrowed: only the
  signed-in owner browser was available. No paper-print request, real or test
  hosted payment, ETA call, campaign dispatch, production mutation, or release
  occurred. Tomorrow's physical printer acceptance and the queue's existing
  failed/expired jobs remain separate device-owner review items.

## QA owner assistant CORS and live evidence acceptance — 2026-11-29

- The free assistant initially rendered “no reliable answer” from the owner
  page served on `127.0.0.1:8769`. Source review found the QA fallback CORS
  allowlist still targeted only ports 8790. Updated it to add exact owner
  origins `127.0.0.1:8769` and `localhost:8769`, while retaining legacy 8790
  entries and keeping cashier 8768 excluded. Regression checks require 8768
  and an unrelated external origin to receive 403.
- Compared the local Edge Function bundle with hosted QA version 28 before
  deployment: only `handler.ts` differed. Deployed that CORS correction to QA
  project `aspijgoujajgyfgvdcav` as `owner-evidence-advisor` version **29**;
  `verify_jwt` remains true. No production code, secrets, domains, payment or
  campaign settings were changed.
- Retested in the already-authenticated owner QA browser. “Invoice totals”
  produced **EGP 180** from one invoice and stated that invoice value is not
  profit. “Business summary” rendered its `missing_data` state with the
  existing one invoice/payment, one booking and zero completed visits, while
  withholding unsupported profit and trends. Employee-service evidence also
  rendered with zero completed assigned services/ratings and an explicit
  insufficient-sample notice. This establishes read-only owner UI behavior,
  not end-to-end cashier/customer/employee acceptance.
- The source and UI confirm the summary's sparse-data response is a deliberate
  fail-closed state, not a missing record mutation. Deno advisor/template
  tests passed **41/41** with a temporary runner; no project package was
  installed. Local PGlite remains **156/156** after the SQL-only employee
  evidence fix. No hosted business record changed and no paper print, payment,
  ETA, campaign, or production action occurred.
- The separate owner-chat screen returned the same cited EGP 180 / one-invoice
  result after deployment. This closes one previously pending live assistant
  acceptance; **11** of the earlier 12 gated acceptance cases remain.

## QA acceptance continuation and scope reconciliation — 2026-11-29

- Independently reconfirmed the target before changing it:
  `aspijgoujajgyfgvdcav`, `ACTIVE_HEALTHY`, `eu-central-1`, database host
  `db.aspijgoujajgyfgvdcav.supabase.co`. Applied
  `20261129200000_revoke_direct_cashier_confirmation_helpers` to QA only.
  It removes direct `authenticated` execution of the two private refund/card
  confirmation implementations while retaining each guarded public wrapper.
  Readback: both private functions deny `anon` and `authenticated`; both
  public wrappers remain callable by authenticated sessions, deny anon, are
  `SECURITY DEFINER`, and pin `search_path=pg_catalog`.
- Audited the live catalog set of 29 authenticated-callable public
  `SECURITY DEFINER` functions: **29/29** have `search_path=pg_catalog`,
  **0/29** grant anon. One separate Auth leaked-password-protection setting
  remains an owner configuration item. Counts do not prove all 29 routes
  passed runtime tests under every role.
- The advisor also reported 326 informational RLS-enabled/no-policy tables.
  Catalog checks split them into 316 `private` and 10 `public` tables; direct
  `anon`/`authenticated` table grants are zero for both groups. This is
  default-deny, so no broad policy was added. `flutter analyze --no-pub lib`
  completed with no issues; test-scope analysis had only two style infos.
- Added matching local ACL assertions to the PGlite integration regression
  and reran all migrations plus the complete suite, including this revocation:
  **156/156 passed**. Full Flutter completed **1,199 passed / 13 skipped /
  0 failed**. The Deno Edge Function suite completed **96/96** with fake
  local env values and network denied. First Deno attempt lacked the narrowly
  required env capability; rerun with scoped `--allow-env` passed and did not
  access a provider or external network.
- Local Python backup/archive/metadata/restore tests completed **21/21**.
  No Docker, hosted restore target, or QA backup data was used.
- Reconciled the 27-group register against `PROJECT_HANDOFF.md`; company/fleet
  active contracts, effective-date pricing, consolidated invoices and
  receivables were omitted. Row 28 now records this genuine programming gap.
  It depends on owner-approved terms before implementation; provisional
  estimate is 8–16 programming hours plus 2–4 acceptance hours after those
  decisions. Register totals: 20 locally evidenced, 7 acceptance/external,
  1 known programming gap, 0 unaudited within the register. The repository
  still has no signed, versioned master specification.
- No independent customer/employee credentials or mailbox were available,
  and no session was borrowed or impersonated. The authenticated owner browser
  was the sole interactive context. No role-based sale/refund/payroll
  acceptance is claimed from local fixtures. No paper-print job, new hosted
  payment/refund, ETA request, campaign, production change, or release occurred.

## Fleet transfer approval, billing cycles and alerts — 2026-11-30

- QA target reconfirmed as `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`),
  `ACTIVE_HEALTHY`; production was not changed.
- Added and applied three QA migrations, with local filenames aligned to the QA
  migration history: bank-transfer evidence submission/review, weekly/monthly/
  custom-period statement lineage and owner-configurable due/overdue/credit
  alerts, then approved-transfer invoice payment status. Proof approval is
  branch-scoped, requires a different finance-authorized reviewer, and only
  then creates one canonical bank-transfer payment event. Statements reference
  original invoices and ledger/payment events; they do not post another sale
  or receivable.
- Alerts are idempotently prepared in an internal outbox only. No external
  dispatcher is enabled; no email/SMS/push was sent. Sabiha AI now surfaces
  branch-scoped open/overdue company balances and pending transfer evidence,
  distinguishing receivables from revenue/cash and unapproved transfers from
  paid invoices. QA `owner-evidence-advisor` is version 30 with JWT verification
  enabled.
- QA structural readback: proof/alert tables have RLS enabled and no direct
  authenticated row reads; anonymous access is denied; evidence storage is
  private; no proof files, prepared alerts, or bank-transfer sale events were
  created during this change.
- Tests: isolated PGlite integration **161 passed** (including synthetic
  due-soon, overdue, credit-limit, no-dispatch and idempotency behavior); fleet
  Flutter UI **2 passed**; focused Dart analysis clean; Deno advisor tests
  **31 passed**, lint clean.
- Authenticated QA acceptance remains: submit a permitted proof as an
  authorized finance user, confirm it remains pending/unpaid, review it as a
  different authorized owner/manager, then verify one payment event, invoice
  status, statement lineage and branch reports. Use no real transfer or
  customer payment. External notification delivery remains off until approved
  and configured separately.

## Docker restore and ClamAV QA drill — 2026-12-01

- With the owner's confirmation that Docker Desktop is running and the free
  commercial-use terms apply, completed isolated local Docker drills only.
  No hosted QA or production project was connected or changed.
- Verified an encrypted backup/restore between disposable local Supabase
  stacks, including database rows and one private Storage object. Database and
  Storage readback, object bytes/checksum, object ID, owner/custom metadata,
  bucket settings and archive tamper rejection all passed. Fixture included
  one synthetic branch/customer/zero-value invoice and no payment events.
- Corrected local restore handling in `tools/local_backup.py` for the local
  CLI demo JWT shared across stacks, Storage API-only object deletion, Storage
  `user_metadata` not returned by list API, and `updated_at` trigger behavior.
  Metadata reconciliation is transactional; archive integrity and final exact
  metadata digest are verified. Backup/restore unit tests: **22/22 passed**.
- ClamAV 1.5.5 with 28,196 signatures scanned a clean synthetic PDF and a
  synthetic PDF containing the EICAR test attachment; clean/infected verdicts
  were correct, and digest mismatch returned HTTP 409. Bridge tests **4/4**;
  full Deno Edge suite **98/98**. No real CV was submitted. Hosted scanner
  operation still needs an owner-approved HTTPS QA endpoint and QA-only
  secrets; no paid service was added.
- PGlite database integration: **161/161 passed**. Resource-reduced Flutter
  regression completed **1,233 passed / 13 fixture-gated skipped / 0 failed**;
  the run reported success and all completed tests had zero failures.
- Read-only Supabase status for the verified QA ref remains `ACTIVE_HEALTHY`.
  The latest inspected 24-hour window contains no `PGRST003`; the previously
  observed burst ended 2026-11-30 10:54Z. There are 20 exact database SQLSTATE
  `42501` denials; their cashier contexts call
  `private.require_cashier_pin_session` while reading/reviewing cart/catalogue
  data, last seen 2026-11-30 22:17Z. This is evidence of missing/invalid/expired
  employee PIN sessions, not a terminal revocation finding. A normal owner-led
  PIN login/restart check is still necessary to confirm device-session
  persistence.
- Added, but did not install, Debian/Ubuntu systemd and Nginx templates for a
  self-hosted scanner. Server hostname/TLS, service credentials and QA-only
  Edge secrets remain owner-controlled; no public endpoint was created.
- Cashier UI acceptance: the authenticated QA tab showed a three-line EGP 325
  draft, version 22, with no payment before tab closure. Reopening port 8768 in
  the same browser profile displayed employee PIN directly, not terminal
  pairing. No payment or PIN was entered. This confirms tab-level pairing
  persistence only; post-reopen draft readback, full browser-process/OS restart,
  and actual role-based cashier flow still need the employee's normal PIN.
- The cashier on local port 8768 remains at PIN entry. No PIN was entered,
  device was not re-paired, and authenticated role/device restart acceptance
  remains owner-gated. No print job, sale, collection, production change,
  ETA request, or live campaign occurred.

## 2026-12-07 — Manager PIN issuance retry repair

- Fixed Employee Management PIN issuance so the owner form remains visible on
  server rejection, displays the server’s actionable validation error, and
  sends only one issuance request per click. This prevents closing over a
  failed request and prevents an accidental second PIN rotation after success.
- Deployed `cashier-pin` v17 to isolated QA with JWT checks enabled and safe
  validation-category diagnostics. No PIN or sensitive request content is
  logged.
- Confirmed by read-only QA query that the QA Manager worker has no PIN row
  after the rejected attempt. Rebuilt and served QA owner UI on port 8777; the
  compiled bundle passed QA-versus-production host checks.
- Verification: Employee Admin Flutter suite **21/21 passed**; analyzer,
  Deno type check, and whitespace checks clean. The owner’s one-time code
  display, copy, and PIN acceptance test remain pending the owner’s private
  submission; no code is to be entered in chat or captured by the agent.
