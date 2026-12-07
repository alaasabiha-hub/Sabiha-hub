# Receipt layout correction — source and synthetic QA previews — 2026-11-28

- Fixed the thermal roll-height conversion from PDF points to millimeters and
  made field-wrap estimates conservative for each 58/80 mm print width. Each
  thermal invoice now uses one content-sized page, including the final amount
  and QR; preview checks found the earlier one-page output had clipped content.
- The A4 layout stays separate and paginated for long invoices, with compact
  spacing and a 22 mm QR. The ordinary three-line synthetic A4 receipt now
  fits on one page with its QR below the total.
- Direct print, reprint and saved PDF all call the same invoice PDF builder;
  both system print paths now permit the custom page layout. Synthetic preview
  PDFs and raster checks are under
  `outputs/internal-qa-2026-11-28-receipt-layout-review/`.
- Evidence: standard Arabic QA receipt is one page on 58 mm, 80 mm and A4;
  visual review shows the approved logo, lines, discounts, loyalty, amounts
  and QR without page clipping. A 500-line stress document stays one continuous
  thermal PDF page and paginates on A4. Focused print/receipt/invoice tests
  **38/38**, analyzer clean, whitespace check clean.
- This is local source and synthetic-PDF verification only: no QA hosted
  transaction, payment, printer dispatch, physical output or production
  change occurred. Final physical 58/80 mm output, paper-feed clipping and QR
  scanning still require the owner-supplied printer during acceptance.

# Current QA checkpoint — supplier returns and local integrated recovery — 2026-11-28

## Fulfillment assignment capability follow-up — local only, not applied

- Source audit found a mismatch beyond the initial branch-scoped courier
  directory: manager role alone exposed a queue/RPC path, while the existing
  assignment guard required explicit `booking_management`. Added
  `20261128030229_explicit_booking_management_fulfillment_scope.sql` to require
  that capability for branch-wide queue access, courier lists, and assignments.
  Managers without it and employees can see only product orders already
  assigned to their own account and use courier-progress transitions only.
- Added an authorized product-order entry to the employee dashboard. Its
  displayed scope follows the capability payload, and the database remains the
  final authorization boundary.
- Local evidence: PGlite **150/150**, targeted Flutter tests **16/16**, Dart
  analyzer clean, and `git diff --check` clean. Both fulfillment migrations
  (`20261128023958` and `20261128030229`) remain local only. They have not been
  applied to QA; production was not accessed; no order or payment was created
  in a hosted environment.
- Group owner access, manager with and without the explicit grant, assigned
  courier progress, wrong-branch courier rejection, and employee/customer/
  anonymous denials in the final QA acceptance session.

## Product fulfillment manager assignment — code local, not applied

- Courier choices now load through a fixed-search-path, branch-scoped RPC for
  each visible fulfillment branch. It returns only active employee/manager IDs
  and names, requires an existing order in that branch, and does not change
  staff-profile RLS. The existing fulfillment update RPC continues to verify
  that the chosen courier is active and a member of the same branch.
- The migration
  `20261128023958_branch_scoped_fulfillment_assignment_directory.sql` is local
  only and has **not** been applied to QA. Local evidence: PGlite **150/150**,
  fulfillment Flutter **8/8**, targeted analyzer and diff checks clean.
  Group its owner/branch-manager/other-branch/employee/customer/anonymous
  acceptance with the customer-care assignment-list review below. No hosted
  user or business operation was used.

## Customer-care manager assignment list — code local, not applied

- The manager complaint/warranty queue now requests a minimal active staff list
  for each case branch through a role/branch/case-gated RPC. No raw
  `staff_profiles` policy was broadened; the manager remains unable to read
  other staff directly. The local migration is
  `20261128103000_branch_scoped_complaint_assignment_directory.sql` and has
  **not** been applied to QA.
- Local evidence: PGlite **149/149**, customer-care Flutter **4/4**, targeted
  analysis and diff checks clean. After approved QA migration review, test a
  manager assignment in their branch and prove that a second branch's staff,
  unrelated manager, employee, customer and anonymous caller are denied.
  No hosted account was used.

## Supplier returns / credit notes — code local only, not applied to QA

- The local migration `20261127194908_supplier_return_credit_note_fifo_reversal.sql`
  now records an owner/finance-authorized return against the exact physical
  receipt/FIFO lot and an existing supplier credit-note reference. The stock
  and remaining FIFO layer reverse atomically, one request cannot create
  duplicate movements or audit entries, and settlement/report contexts show
  the pre-tax credit separately. It performs no cash movement and does not
  determine tax. The migration is not applied to QA; no supplier return or
  settlement was recorded on QA, and no production data was accessed.
- Local evidence: database integration **148/148**, focused inventory Flutter
  **15/15** (included in the combined **34/34** inventory/owner-finance/report
  Flutter run), local backup/restore synthetic suite **21/21**, Python compile,
  targeted analyzer and diff checks. These are synthetic tests, not an
  authenticated QA return.

## Integrated encrypted database and file recovery — code path ready for local Docker drill

- The local-only backup command now supports a separate target-stack status
  file with exactly `API_URL`, `SERVICE_ROLE_KEY`, and `DB_CONTAINER`, mode
  `0600`, plus an encrypted key outside the archive. Both endpoints must be
  direct loopback, the target key and database container must differ, and the
  Docker-reported container IDs are compared before destructive steps. A
  preflight counts non-migration, non-extension-owned rows in the selected
  business/Auth/Storage schemas and refuses nonempty targets. The command then
  restores `public`, `private`, `auth`, and `storage` schemas into that isolated
  local stack, moves the encrypted object bytes through Storage, reapplies the
  exact source Storage row identity/owner/metadata, and checks hashes, IDs,
  owners/custom metadata and final database/API inventory.
- Docker is not installed in the current workstation, so no stack was started
  and no restore command was run. The CLI's integrated mode has synthetic
  guards only; allow **0–2 h** for adjustments after the first real local-stack
  drill and **1–2 h** for acceptance. This is application-schema restoration
  within a compatible local Supabase stack, not a backup of host-global
  container/role/extension configuration.
- Do not populate target status from QA or production. Use a disposable second
  loopback stack only. The restore intentionally replaces the selected target
  schemas after its emptiness check; preserve its encrypted backup and report,
  and do not run it against any valued environment.

---

# Historical QA checkpoint — local supplier settlement and backup restore status — 2026-11-27

## Supplier settlement reconciliation is local-only and is not installed on QA

- Local migration: `20261127193000_owner_supplier_payment_reconciliation.sql`.
  It adds an immutable ledger for externally confirmed settlements, capped by
  received inventory value, and a separate owner cash-flow disclosure. It does
  not initiate or send money. No QA migration or row was written for this work.
- Local evidence: database integration **147/147**, focused purchasing/cash-flow
  Flutter tests **17/17**, targeted analyzer clean. QA acceptance remains
  read-only unless the migration is separately approved. Do not record any
  settlement unless it already occurred outside the app; no real payment is
  needed or requested for testing.
- The inventory module is not declared complete: supplier return/credit-note
  reversal is still a coding gap, and the broader module has not been freshly
  rescored.

## Owner history availability is installed on isolated QA

- Applied migration 20261127181158_owner_offline_history_runtime_controls to
  sabiha-hub-qa (aspijgoujajgyfgvdcav). The owner-only runtime switch is
  version-checked, requires a reason and explicit acknowledgement, and writes
  an immutable private command receipt plus the existing owner audit log.
- Readback confirms the setting remains disabled at version 1, with zero
  runtime-change events, zero offline claim requests and zero trusted links.
  Anonymous execution is denied; authenticated calls reach owner-checked
  SECURITY INVOKER wrappers; direct reads of the private event ledger are
  denied.
- Enabling the switch does not automatically link a customer or show history.
  A reviewed identity link and separate customer visit-history consent remain
  required. Points history has a separate consent; redemption is not enabled.
  No phone-only or email-as-phone-ownership proof was added.
- The owner switch is not rendered until the owner-checked context is loaded;
  denied sessions do not see the control or an “unavailable setting” card.
- Security Advisor after this migration: 323 private RLS/no-policy INFO
  findings, 23 authenticated public SECURITY DEFINER warnings, and one
  leaked-password-protection warning. The additional INFO is the new
  intentionally closed private audit table; no new public definer warning was
  introduced and no blanket policy was added.
- Local evidence: PGlite 146/146, focused account-link/history/points Flutter
  tests 45/45, analyzer clean. No QA owner/customer login or live account
  change occurred. Do not turn on the switch until the grouped owner/customer
  acceptance is completed.
- Added and locally tested a source-metadata consistency gate: before an
  archive is published, Storage API bucket/object listings must agree with the
  database snapshot on paths, object IDs and exposed content metadata. The
  separately gated loopback restore still checks target bytes and bucket/content
  metadata. Docker is unavailable and no real local Storage target was started.
  Exact target object IDs/owner metadata and one-stack end-to-end recovery
  remain incomplete; see the acceptance plan. No hosted backup was run.

## Historical QA checkpoint — Walk-in/VIP inspection — 2026-11-27

## Walk-in vehicle inspections are installed on isolated QA

- Applied `vip_walk_in_vehicle_inspections` to `sabiha-hub-qa`
  (`aspijgoujajgyfgvdcav`); hosted migration version is `20261127165114` and
  local migration filename now matches that version.
- Readback confirms the three typed inspection subject columns. The old
  `typed_inspection_adapter_required` markers are absent from service-work
  context, resource-start admission and completion paths; the real before and
  after inspection checks are present. No Walk-in order or inspection record
  was created: current QA counts remain zero for both.
- Authorization readback confirms `vehicle_inspections` RLS is enabled;
  anonymous table reads and anonymous inspection-context RPC execution are
  denied; authenticated access remains mediated by row policies and the
  guarded helper. The public context wrapper is `SECURITY INVOKER`.
- Security Advisor after migration: **322** private RLS/no-policy INFO,
  **23** authenticated public `SECURITY DEFINER` warnings and **1** leaked
  password-protection warning, unchanged from the previous QA checkpoint. No
  new public definer warning or blanket policy was added.
- Local evidence after migration: PGlite **144/144**, focused Flutter
  inspection/service-work tests **20/20**, targeted Dart analyzer clean, and
  `git diff --check` clean. These are synthetic/local tests, not an authenticated
  hosted service transaction.
- No QA login, operating transaction, payment, campaign, real customer data,
  production change or release occurred. Hosted role-based UI, photos/signature
  on a device, and physical printer output remain acceptance items.

# Historical QA checkpoint — service quality analytics and owner review workflow — 2026-11-27

## Per-service delay/complaint analysis — QA schema and assistant deployed

- Applied the owner-only analytics migration to `sabiha-hub-qa`
  (`aspijgoujajgyfgvdcav`) as hosted version `20261127160450`. Applied
  `owner-evidence-advisor` version **28**; `verify_jwt` remains true.
- Read-only ACL check: `anon` cannot execute the public RPC; authenticated
  clients can reach the guarded route; neither `service_role` nor
  authenticated clients can directly execute the private calculator; public
  wrapper is invoker-only with fixed private wrapper `search_path`.
- Security Advisor remains at **322** private RLS/no-policy informational
  findings, **23** authenticated public definer warnings and **1** leaked
  password-protection warning. No finding references the new RPC. No broad
  policies were added.
- No owner session, QA business row, payment, campaign, or production resource
  was used or changed. Hosted rendering still requires ordinary QA owner
  authentication and at least five qualifying records in each compared
  period; if sample data is needed, use an approved isolated fixture path and
  do not insert fabricated operating history directly.
- Local proof: PGlite **143/143**, Deno **96/96**, Flutter **26/26**, targeted
  analysis clean. This is not a live populated-data acceptance result.

## Quality period comparison and owner evidence deferral — 2026-11-27

- Applied `owner_service_quality_period_comparison` to isolated
  `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) as hosted version `20261127143409`.
  Readback confirms the existing owner-only API/wrapper permissions remain,
  public API remains invoker-only, anon is denied, and the private calculator
  remains fixed-path and owner-checked. QA currently has 0 quality checks and
  0 saved templates, so no live trend is shown.
- Applied `owner_evidence_task_deferral`. The migration tool reports two
  history entries, `20261127143912` and `20261127143941`, for that same
  idempotent migration. Readback confirms the deferred state constraint,
  fixed-path owner-checked command, authenticated public wrapper and anon
  denial; there are 0 evidence tasks and 0 invalid states. Preserve both
  history entries; do not delete or rewrite history ad hoc.
- Security Advisor remains at 322 private RLS/no-policy informational findings,
  23 authenticated public SECURITY DEFINER findings and 1 leaked-password
  protection finding. No new public definer or RLS finding was introduced.
- Local verification: database integration 142/142; focused
  owner-evidence/quality-pattern/service-quality/employee-admin Flutter tests
  38/38; targeted analyzer, JS syntax and `git diff --check` clean. QA had no
  business/user rows created or changed by these schema applications. No owner
  login, real payment, campaign delivery, SMS, production write or release.
- Pending acceptance: owner should review at least five quality checks in each
  equal period, step comparisons and small-sample suppression. Owner should
  also defer a synthetic evidence proposal with a reason and verify its
  immutable snapshot, audit history, and the fresh-proposal path. Full steps
  are in `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`.

## Service quality steps and owner quality analytics — 2026-11-27

- On isolated `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`), applied
  `20261127124811_quality_service_step_templates.sql` as hosted migration
  `20261127130746`, then
  `20261127131000_owner_service_quality_patterns.sql` as
  `20261127132226`, followed by
  `20261127140000_service_quality_manager_override.sql` as hosted version
  `20261127135825` after read-only migration, table-grant, branch-scope and
  advisor preflight.
- QA readback: the versioned private template table is RLS-enabled, has no
  policies/direct grants, and contains **0 saved templates**. The quality
  aggregate is public invoker-only and callable by authenticated sessions;
  anonymous execution is denied. The fixed-path private live wrapper is
  callable only after its owner session check; the core calculator is not
  directly executable by application roles. No QA owner login or business
  quality entry was created or changed.
- The migrations add service-specific step snapshots and aggregate quality
  reporting and a separate administrative override. Only an active owner or a
  branch-access manager with the explicit `service_quality_override` profile
  permission can override failed, explicitly non-safety steps. Every override
  stores actor/role, branch, service/template, exact step IDs, reason and
  server time in an immutable ledger and audit event. The original check stays
  failed; branch-wide legacy checks and all safety-critical steps are not
  overrideable. The server still blocks completion when safety fails. Booking
  and typed Walk-in service starts both freeze a matching service checklist.
  No branch policy, template, order, quality result, customer, worker, invoice,
  shift or payment row was created by deployment.
- QA readback shows every private quality table has RLS and no direct table
  SELECT grant for anon, authenticated or service_role. Public RPCs remain
  invoker-only and authenticated-only; anon is denied.
- Security Advisor after the new migration: **322** private RLS/no-policy
  informational findings, **23** authenticated public definer warnings,
  **1** leaked-password-protection warning. The new private table accounts for
  the one informational increase; it has no grants. No public quality definer
  finding or broad policy was added.
- Local QA-equivalent evidence: database integration **141/141**; focused
  database integration includes manager-role denial, explicit-manager audit,
  retry idempotency, booked and Walk-in snapshots, and blocking completion on a
  failed safety step. Focused service-quality/employee-admin widgets and
  targeted analyzer pass. These use synthetic local fixtures and do not
  establish hosted owner/worker operation. No production change, live
  dispatch, real payment, SMS or paid service was used.
- Pending owner/manager acceptance: sign in normally, choose a branch/date window,
  view service/step aggregates with at least five checks, verify small-sample
  suppression and cross-branch clearing, then test template version freezing,
  valid/invalid worker assignment and fail-closed completion. Exercise typed
  Walk-in separately; review the override audit evidence and verify a failed
  safety step still blocks completion. No employee login or business operation
  was run by this migration deployment.
  See the full steps in `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`.

## Offline-profile loyalty redemption — isolated QA migration applied; owner acceptance pending

- Migration `20261127101117_offline_loyalty_signed_redemption_approval.sql`
  adds customer-signed, exact-invoice consent and separate, branch-authorized
  manager PIN approval for offline profiles. It is applied to this isolated QA
  project as hosted version `20261127110626` only.
  Earning code already waits for completed service and confirmed full collection;
  no branch-level earn/redeem setting was enabled by this work.
- The cashier must record an independent original service invoice from the
  same offline wallet and verify the vehicle/identity in person. The customer
  signs after reviewing the exact points, discount and invoice total. Phone or
  signature alone does not establish wallet ownership. An active manager with
  explicit owner-granted redemption permission must approve; cashier
  self-approval and a role-only Manager grant are denied. The approval is
  revalidated at invoice issue and consumed once against the original invoice.
- Local evidence: PGlite/database **140/140** synthetic scenarios, full
  Flutter suite **1121 passed, 13 skipped**, focused consent/owner-policy/
  permission tests **31/31**, targeted analyzer clean, and full Deno suite
  **97/97**. Two stale UI tests now assert the signed-manager route and isolate
  the shop navigation route from Supabase initialization. Hosted readback confirms both evidence
  tables are RLS-enabled, have no direct role grants, hold zero business rows,
  and the approval RPC is service-role-only. Security Advisor's private RLS/no-
  policy informational findings changed **318→320** for these deliberately
  closed tables; authenticated public definer warnings remain **23** and the
  leaked-password warning remains **1**. No QA account, branch policy, points,
  invoice or payment was changed. No production resource was accessed.
- Remaining for this slice: **0 h code**, **2–4 h** owner-led cashier/manager
  business acceptance. Reuse the existing
  verified-account history-claim flow later; email or a phone match alone does
  not claim an offline wallet.

## Recruitment CV malware scan — installed, scanner setup pending

- Applied `20261127092732_recruitment_cv_malware_scan` to isolated QA
  `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) as hosted migration
  `20261127094516`. Hosted readback confirms the expected private CV columns
  and the pre-existing owner-reader wrapper. QA contains **0 CV rows** and
  **0 scan-event rows**.
- Deployed `recruitment-cv` Edge Function version **4** to QA, preserving
  `verify_jwt=false` because public applicant upload uses its one-time
  capability; owner actions are separately verified against the owner JWT and
  database role. This work did not add scanner secrets or submit a scan. The
  owner must verify QA scanner settings before acceptance; missing/invalid
  configuration fails closed. QA has no CV rows or scan events, so no CV bytes
  were sent in this work.
- The new private scan-events table has RLS enabled and no direct role grants;
  authenticated users cannot forge receipts, service-role writes are permitted
  only through the guarded RPC, and the event ledger is append-only. Security
  Advisor now shows **318** private-schema RLS/no-policy informational findings
  (the new private table is intentionally closed), **23** authenticated public
  SECURITY DEFINER warnings (unchanged), and the existing leaked-password
  protection warning. No broad grants or generic policies were added.
- Local synthetic verification at the CV checkpoint: database integration **139/139**, recruitment
  UI **10/10**, Edge/bridge contracts **13/13**, full Deno suite **97/97**,
  targeted analyzer clean.
  This does not establish live authenticated owner scanning: QA has no applicant
  file, and this machine has no ClamAV/Docker runtime.
- Production, campaign dispatch, payment providers, and real applicant files
  were untouched.

## Current acceptance classification

- **Programming complete for this slice:** private quarantine, owner-triggered
  scanner request/result path, infected-download blocking, safe retry handling,
  append-only/idempotent result storage, and optional loopback ClamAV bridge.
- **External setup still required:** owner provides an organization-controlled
  DNS/TLS scanner endpoint and random token; infrastructure installs ClamAV and
  signature updates plus a TLS reverse proxy; only then may those three secrets
  be set in QA. Estimated setup **2–6 hours** depending on existing hosting.
- **Acceptance after setup:** owner-authenticated scan of synthetic clean and
  infected PDFs, confirm the clean file can be downloaded with a clean label,
  infected download is blocked, and scanner outage leaves the file unscanned.
  Estimated **1–2 hours**. Do not use real candidate CVs for the initial run.
- Whole-module programming estimates remain unscored where the status file
  marks only scoped coverage; the old project-wide hour band is not asserted as
  a fresh estimate. See `docs/IMPLEMENTATION_STATUS.md` for the current
  evidence boundary and the unified owner/device/provider acceptance list.
- The earlier conditional estimate for the no-app loyalty protocol is
  historical and superseded by the implementation above. The migration is
  applied to QA; real cashier/manager acceptance remains pending. Keep the
  branch policy off until that acceptance is completed.

## Owner AI/finance case decisions — installed on isolated QA

- The financial-review decision wrapper now requires the same active-branch
  condition as the case-list/count readers, in addition to a current owner
  session and branch access. Hosted migration
  `20261127084330_owner_financial_review_active_branch_decision` was applied to
  `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) only. Function readback confirms
  `SECURITY DEFINER`, fixed `search_path=pg_catalog`, `authenticated` execute,
  and denial to `anon` and `service_role`.
- No finance case, decision, branch state, payment, expense or payroll row was
  changed in hosted QA. The local synthetic replay confirms inactive-branch
  decisions fail without an audit row and an active-branch retry records one
  idempotent decision. Local PGlite **138/138**; finance/cash-flow/What-if,
  payroll and recruitment Flutter selection **41/41**.
- Post-migration Security Advisor remains at 317 private-RLS/no-policy INFO
  findings, 23 authenticated public SECURITY DEFINER warnings and one
  leaked-password-protection warning. No table grants/policies were broadened.
  Production untouched; no authenticated owner decision or populated-data
  forecast acceptance has been run.

## Internal mobile QA builds — 2026-11-27

Android debug APK and iOS arm64 device debug bundle were built using only the
isolated QA configuration. The iOS Simulator build launched on the available
iPhone 16 / iOS 18.6 simulator. The iOS device bundle is unsigned and needs the
organization's Apple signing identity/profile for physical-device use; no
Android device was attached. Artifacts and checksums are in
`outputs/internal-qa-2026-11-27/`. Customer/booking/loyalty/offers/invoice/
receipt regression selection passed **160/160** locally; marketing/inbox,
assistant, HR/payroll, inspection, printing, and branch-localization Flutter
selection passed **101/101**. Deno Edge contract tests were run from the
temporary install at `/tmp/sabiha-deno` and passed **89/89** with mocked HTTP
and synthetic data. No production target, live campaign, payment
provider, or app-store/TestFlight submission was used.

## Cashier PIN reset-only hardening — installed on QA

- Migrations `20261127061646` and `20261127062117` were applied only to
  `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) as hosted versions `20261127062045`
  and `20261127062117`. Current PINs can no longer be recovered: the legacy
  public RPC is an invoker stub with no execute permission for authenticated
  or anon. Rotation stores the salted verifier and removes prior encrypted
  recovery copies without changing active PIN hashes or sessions.
- Employee Management and the `cashier-pin` Edge API no longer expose a reveal
  action. Reset/disable still require active owner permission and fresh TOTP
  MFA. Both client and Edge checks accept `totp` only; generic `otp` (email/SMS
  one-time code) is rejected. The PIN is generated on the existing issuance
  path and shown once; no SMS route is used. QA Edge `cashier-pin` version **12**
  is active with JWT verification enabled. `cashier-terminal` version **5**
  also accepts only fresh TOTP for owner actions; `verify_jwt=false` remains
  only because its device-pairing branch validates one-use codes and all owner
  actions verify the in-body Auth session and owner role.
- QA readback: **2** active PIN records remain, encrypted recovery copies **0**,
  reveal function mode `SECURITY INVOKER`, authenticated execute `false`, anon
  execute `false`. Security Advisor now has **23** authenticated public
  SECURITY DEFINER warnings (down from 24). No PIN issue/reset/login or sale
  test was performed. Production untouched.
- Local verification: PGlite **138/138**, Employee Admin Flutter **15/15**,
  targeted analyzer clean, `git diff --check` clean. A normal QA owner must
  rotate any PIN needed for final acceptance; existing hashes were preserved.
- Individual warning review: the remaining `get_public_customer_coupons()`
  definer is an owner-table-policy read gateway with fixed search path and
  caller/target-customer filtering. It returns only current public coupon
  fields. No broad coupon-table read grant or invoker conversion was applied.
- Two more hosted warning definitions were checked: booking discount approval
  requires the current branch cashier session and an independent authorized
  manager PIN bound to the original invoice terms; marketing-open is limited to
  the authenticated customer's own recipient row and writes once. Both use a
  fixed search path; neither showed a verified unsafe bypass.

## Previous QA checkpoint — scoped function security and branch promotions — 2026-11-27

## Supabase function-surface hardening — installed on QA only

- Migrations `20261127054016_cashier_shift_totals_invoker_guard.sql` and
  `20261127054508_guarded_definer_wrappers_invoker.sql` were applied only to
  `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) as hosted versions `20261127054215`
  and `20261127055147`. No production change or business-row write occurred.
- `public.cashier_shift_totals(uuid)` is now invoker-mode. Its private
  fixed-search-path calculator explicitly checks authenticated cashier-branch
  access and the owner/finance scope before accessing shift ledger totals.
- Nine public delegators/orchestrators for cashier, marketing, owner AI, inventory,
  payroll and employee activity now invoke existing private guarded helpers
  without a second public definer layer. The helper routines retain their
  fixed search path and actor checks; only authenticated execution is granted,
  anon remains denied, and no general RLS policies were added.
- Hosted readback: all ten affected public endpoints are invokers, available to
  authenticated users, and not executable by anon. Security Advisor now reports
  **24** authenticated public definer warnings (down from **34** before this
  work), **317** private-schema RLS informational findings, and one
  leaked-password-protection warning. A separate ACL aggregate found 307 private
  RLS/no-policy tables and zero direct anon/authenticated read or write grants.
  The 24 remaining function warnings were not blindly revoked because they
  include transactional and account-bound functions that still need individual
  role-scope review. No broad table policy was added.
- Local PGlite migration/integration: **138/138**. It includes guest/employee
  denials, guarded private calls, owner/cashier calls, idempotency, branch scope,
  helper/public ACL assertions, and negative cases for cashier tender/checkout,
  owner commission, and payroll helpers. No live QA Auth-issued owner/cashier
  JWT was used, so authenticated hosted UI/API behavior remains an acceptance
  item.
- Leaked-password protection remains disabled in QA. Enabling it requires an
  owner-reviewed Auth setting; it was not changed in this migration. The private
  RLS INFO entries remain intentionally closed to direct API table access; they
  are not a reason to create blanket policies.

Project-wide programming and operational acceptance estimates remain the
canonical **9–89 h** and **43–99 h** ranges in the implementation status file.
No whole-module percentage changed from this security-only slice.

## Previous QA checkpoint — branch-scoped owner promotions and campaigns

Migration `20261127050000_owner_branch_scoped_service_promotions.sql` is
installed only on `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) as hosted migration
`20261127050653`. It adds selected-branch read/save RPCs for owner service and
offer management. Catalog verification confirms the public wrappers are
`SECURITY INVOKER`, executable by `authenticated` only; private implementations
are owner-checked, and anon cannot execute either wrapper. The local UI build
has not been deployed to the QA preview and still needs authenticated owner
visual/read-after-write review across two branches.

The follow-up `20261127051000_owner_campaign_offer_branch_guard.sql` is
installed only on QA as hosted migration `20261127051813`. For campaigns
targeting one branch, the database now rejects an offer owned by another
branch; the editor filters the picker to the selected branch and clears a stale
offer after branch switching. Global/non-branch campaign behavior is unchanged.
Read-only QA consistency check found zero existing branch-targeted offer
mismatches. Trigger readback confirms a private fixed-search-path function with
no direct authenticated or anon execute privilege. At that earlier checkpoint
the Advisor count was 34; the current count is 24 after the scoped wrapper
hardening above. The 317 private-schema RLS INFO findings and the existing
leaked-password-protection warning remain. No QA campaign or notification was
created or sent, and no business rows were changed. Campaign UI source is
local-only pending owner visual review.

Synthetic evidence: PGlite migration/integration **135/135**, owner offer UI
**6/6**, owner coupon UI **4/4**, campaign UI **16/16**, focused analyzer clean.
The broader current planning baseline remains **9–89 h** programming/integration and **43–99 h**
QA/device/provider acceptance (**52–188 h** combined); it is not a readiness
claim. Other whole-module percentages remain unscored in this checkpoint.

# Previous QA checkpoint — cashier and invoice service-return views — 2026-11-27

## Authoritative status and estimate baseline — 2026-11-27

This is the current Staging checkpoint; other hour ranges and percentages in
older dated entries below are historical and superseded. Scoped programming
readiness: POS **87%**, booking integration **92%**, customer invoice/return
display **76%**, loyalty **77%**, booking commissions **82%**. Approximate
project-wide remaining effort: **9–89 h** programming/integration plus **43–99
h** authenticated/device/provider acceptance (**52–188 h** combined). No new
authenticated business transaction was executed for this estimate. The coupon
branch selector is local source only, not deployed to QA. QA has the database
service-return migrations listed in this file; customer/cashier/owner role
acceptance and physical printing remain pending. The other unit percentages
have not been recalculated here because the earlier per-unit estimates conflict
with subsequent implementation entries; do not present them as current.

## Local-only marketing follow-up — coupon branch selector — 2026-11-27

Owner coupon management now lets the owner select a branch, reloads that
branch's services and coupons, and saves the selected `branch_id`. The existing
database RLS/branch policy remains authoritative; no migration was required.
Local Flutter test **4/4** and focused analysis passed. This UI code is not
deployed to hosted QA and no coupon or branch data was changed. Campaign
audience scheduling/provider delivery still requires the separate grouped QA
acceptance and notification credentials.

- Applied `20261127031000_cashier_service_return_workflow.sql` only to isolated
  `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) as hosted migration `20261127032251`.
  The change adds the server-computed per-service queue action, safe line and
  return-history readers, actor name for owner/authorized manager review, and
  preserves the existing guarded quote/confirm workflow. No QA operational
  rows were written.
- Cashier UI now requires the queue's explicit `can_return_service` flag and
  shows exact amounts, frozen tax/discount, point and commission impact,
  inventory status, required permissions, reason and a separate review/confirm
  sequence. In-progress service cancellation requires physical clearance.
- Owner/manager and customer invoice pages now display the per-service return
  history when opening an original `BOOKING-*` invoice. The invoice snapshot is
  unchanged; the return is a separate audited record. Card settlement/refund
  stays disabled, and no official tax-credit document is issued by this route.
- Hosted readback confirms public RPCs are invoker wrappers, no anon execution
  is granted, and the internal permission gate cannot be called directly.
  Security Advisor remains at 34 legacy authenticated public definer warnings,
  317 private RLS informational findings, and the existing Auth password
  protection notice. No production action was taken.
- Manual acceptance is still pending: existing QA owner, manager/cashier and
  customer sessions must review the same synthetic booking through cashier,
  owner invoice/history, reports, shift reconciliation and customer booking
  detail. No synthetic transaction was created during this code/schema pass.

# QA/Staging implementation checkpoints — 2026-11-26

## Product fulfillment refund proof table — RLS enabled on QA

- Before changing policy state, reviewed all references in the installed
  migration: only `private.refund_product_fulfillment(...)` inserts/reads proof
  rows; `private.guard_product_fulfillment_refund()` and
  `private.restore_product_fulfillment_stock_after_refund()` are its two
  transaction-local trigger consumers. The RPC checks authenticated identity,
  branch, cashier and refund permissions, open same-branch shift, full cash
  collection, exact retry payload, and restock eligibility. The table had no
  direct grants to API roles.
- Added and applied
  `20261126110000_product_fulfillment_refund_proof_rls.sql` only to isolated
  QA `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`), hosted migration
  `20261126073523`. RLS is enabled without FORCE and without policies; direct
  access remains denied. The canonical definer RPC/triggers remain available
  through their guarded path. Readback confirmed zero proof rows.
- Security Advisor no longer lists this table under disabled-RLS findings. The
  policy-free table appears in the informational `rls_enabled_no_policy`
  category (count **302**, previously **301**); this is expected because no
  client needs direct proof access. The separate 27 exposed authenticated
  definer warnings and leaked-password-protection setting remain unchanged.
- Local PGlite migration replay/integration passed **125/125**. This includes
  denying authenticated direct proof reads/writes and completing the existing
  cash refund/restock/audit/idempotent-retry path through the guarded RPC after
  RLS is enabled. No hosted refund, sale, shift, or proof row was created. The
  real QA cashier acceptance requires an existing authenticated cashier and a
  normal synthetic QA order/shift; do not seed or impersonate either.

## Cashier reuse of an existing customer booking — 2026-11-26

- Forward-only migration `20261126103000_cashier_existing_booking_work_queue.sql`
  adds the branch-scoped queue and original-invoice cash-settlement RPC. It is
  applied to isolated `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) as migration
  `20261126071402`, and replayed by the isolated local PGlite integration
  harness. Production was not selected.
- Local tests verified the original booking/order/invoice identity, assigned
  staff/customer/vehicle details, owner-granted cashier plus booking-management
  permissions, denial after revocation, branch isolation, open-shift binding,
  recorded cash tender/change, and idempotent retry. No hosted rows or payment
  events were written.
- Hosted schema/ACL readback passed, but no authenticated customer/cashier
  operation was run and no QA business row was created. Use existing authorized
  QA customer/owner/cashier sessions and one synthetic confirmed appointment
  to verify queue visibility, start on
  the original work order, settlement, receipt/report/shift readback, and
  permission denial. Do not use production or real money.
- This adapter deliberately does not yet adopt the original invoice into the
  full cashier quote pipeline. Add-ons, discounts/PIN, reward redemption,
  partial/card payment, inventory, commission, and reward posting/reversal
  remain blocked for existing app bookings until a separately reviewed atomic
  adoption workflow is implemented. Reward-covered bookings cannot use the cash
  action. After a cash settlement, the UI opens the existing cashier-authorized
  receipt view filtered to the original service order. Pending bookings remain
  hidden until confirmed. Actual hosted receipt access and device print output
  are acceptance checks, not locally proven.

## Latest QA delta — owner profit assessment invoker boundary — 2026-11-26

- Changed the exposed `get_owner_finance_profit_assessment` RPC to
  `SECURITY INVOKER`. It now calls one private fixed-search-path `SECURITY
  DEFINER` boundary that checks a current owner session before invoking the
  existing private aggregation. Direct authenticated execution of the
  aggregator remains denied; the live gate is not granted to anon.
- Applied only to active QA `sabiha-hub-qa`
  (`aspijgoujajgyfgvdcav`) as hosted migration `20261126061325`. SQL readback
  verified public wrapper invoker mode, authenticated-only execute, private
  aggregate denial, and the fixed `pg_catalog` search path on the live gate.
- The QA Security Advisor exposed-definer warning count fell **28→27**. The
  other warnings remain and were not blanket-disabled. Local database
  integration passed **121/121**, including owner success, finance-report
  manager denial for owner profit, employee/customer denial and anon denial.
  No hosted business rows were written; production was not selected.
- Authenticated owner and non-owner screen verification remains pending.

## Latest QA delta — stopped recurring-expense coverage — 2026-11-26

- Patched `private.owner_finance_profit_assessment(uuid,date,date)` so an
  intentionally voided recurrence row is recognized as an existing occurrence,
  while an occurrence row that was never created still blocks full expense
  coverage. This preserves audit history and changes no expense/payment rows.
- Applied on isolated QA only as hosted migration
  `20261126055601_owner_recurring_expense_voided_occurrence_coverage`; production
  was not selected. Post-migration readback confirms the new predicate, original
  `pg_catalog` search path and definer mode, authenticated use through the
  existing owner-gated public RPC, and no `anon` or direct authenticated access
  to the private core.
- Local database integration passed **121/121**, including stop-series,
  paid-history, repeat-request, and access-denial checks. No hosted QA business
  rows were created or changed. Normal owner-session verification of the
  finance screen remains pending.
- Post-migration Security Advisor totals are unchanged: 28 authenticated
  definer warnings, one Auth leaked-password-protection warning, and 301 private
  RLS/no-policy informational findings. The migration added no exposed endpoint
  or table access.

## Latest QA delta — branch-consistent owner employee evidence — 2026-11-26

- Confirmed target project identity is `sabiha-hub-qa`
  (`aspijgoujajgyfgvdcav`), status `ACTIVE_HEALTHY`; no production project was
  selected. Existing `business_branches`, `staff_branch_access`,
  `staff_profiles`, `bookings`, and `employee_service_reviews` columns were
  checked before the additive migrations.
- Applied `owner_employee_evidence_branch_scope` as hosted version
  `20261126035112` and `owner_employee_evidence_invoker_wrapper` as hosted
  version `20261126035339`.
- Readback: selected-branch RPC exists and is authenticated-callable; anon is
  denied. The private aggregate core is not directly callable by authenticated
  users. The legacy default-branch public RPC is now invoker, with anon denied
  and its guarded private owner-checking boundary callable only through the
  authenticated role. No synthetic employee, booking, review, invoice, sale,
  payment, or loyalty rows were added.
- Post-change Security Advisor: the authenticated public `SECURITY DEFINER`
  warning count decreased from **29 to 28**, and neither employee-evidence
  public RPC is flagged. Remaining warnings: 28 other exposed definer RPCs need
  function-by-function authorization review; leaked-password protection is
  disabled in Auth; 301 informational RLS/no-policy findings concern private
  tables and require exposure/grant review, not blanket policy creation. See
  the owner evidence section in `IMPLEMENTATION_STATUS.md`.
- Local verification: database migration/integration **121/121**; owner
  evidence UI **5/5**; free owner assistant **24/24**; targeted Dart analysis
  clean. No authenticated QA owner session was used; branch-to-branch visible
  acceptance remains pending. No production changes, payments, campaigns, or
  device actions occurred.

## Owner customer lifecycle analytics — 2026-11-26

- Isolated project: `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) only. Applied
  hosted migration `20261126032355_owner_customer_lifecycle_segments`; deployed
  `owner-evidence-advisor` v27 with `verify_jwt=true`.
- New output is branch-scoped aggregate recency of completed bookings as of the
  owner's chosen period end. The SQL helper is private and directly executable
  by neither `anon`, `authenticated`, nor `service_role`; the public wrapper
  remains callable only by authenticated users and enforces owner/active-branch
  checks. The result contains counts only, never customer identifiers.
- If the total sample is under 20, counts are withheld. If any nonzero segment
  is under 20, all lifecycle segment values are withheld together so the small
  bucket cannot be inferred by subtraction. Recency is not marketing consent;
  no audience, campaign, or notification was created or sent.
- Readback confirmed the migration record and function ACLs. Security advisor
  still surfaces the pre-existing `SECURITY DEFINER` advisory on the public
  aggregate RPC; it is owner-gated and has no anon grant. This finding is not
  evidence of owner-rendering acceptance and remains listed for security
  review.
- Local evidence: database/migration integration **120/120**, Deno assistant
  tests **28/28**, Flutter assistant tests **24/24**, targeted Dart analysis,
  and Deno type check passed. No QA business rows were added or altered; no
  payment or production operation occurred.
- Still pending: authenticate as the normal QA owner and view a branch with an
  eligible sample and one with suppressed buckets; verify branch switching,
  Arabic/English output, and that a staff account is denied. Confirm the data
  does not create/send any campaign. Do not create a new QA identity for this
  acceptance.

## Cashier branch isolation — local-only code checkpoint — 2026-11-25

- The cashier now clears branch-specific till rows during branch reload, stages
  query results behind request/actor guards, and renders only shifts belonging
  to the selected branch. This prevents a prior branch's close/collection
  actions from remaining visible while another branch is selected.
- Local suites passed **7/7** for branch filtering and shift-close validation;
  targeted analysis and `git diff --check` pass. No Staging database was
  queried or changed in this checkpoint; no sales, payments or shift actions
  occurred.
- Hosted acceptance remains open: sign in with authorized QA cashier and owner
  sessions, switch between branches, reconcile each branch's own shift and
  confirm reports remain isolated. Production was not accessed.

## Employee/payroll local safeguard — 2026-11-25

- This code-only checkpoint rejects stale employee payroll/activity and
  branch-roster responses and clears the previous selected employee/branch
  values while loading a replacement. Invalid/non-finite compensation,
  attendance, and rating fields render unavailable instead of zero.
- QA/Staging database was **not changed** and no payroll, attendance, employee,
  invoice, or payment record was created. Local evidence: HR/payroll **11/11**,
  employee dashboard **8/8**, targeted analyzer and `git diff --check` pass.
- Still required on hosted QA: an authenticated owner/employee reconciliation
  using ordinary synthetic payroll and attendance records, plus cross-branch
  authorization checks. Production was not accessed.

## Customer product checkout durable restart recovery — QA schema checkpoint — 2026-11-25

- Applied `20261125093554_customer_store_durable_checkout_recovery` to isolated
  QA project `aspijgoujajgyfgvdcav` only. The existing private recovery reader
  now reconciles both customer-store orders and fulfillment-backed delivery
  orders; the prepare path accepts the frozen store payload/RPC shape while
  retaining authenticated customer/live-session checks. The mobile/web client
  persists only the request UUID locally and recovers the payload/status from
  the private customer-owned server record after restart.
- QA readback: migration version is present; direct `anon` and `authenticated`
  reads of `private.customer_checkout_retries` remain denied; exposed RPCs still
  require the live customer invoice session; retry/order/payment fixture counts
  are zero. No hosted sale, payment, loyalty event or inventory movement was
  created. Production was not accessed.
- Local verification: migration replay and DB integration **112/112**;
  checkout uncertainty suite **14/14**; customer order/receipt/loyalty/offer
  regression suites **14/14**; targeted analyzer and `git diff --check` clean.
  These checks do not establish authenticated hosted checkout acceptance.
- Acceptance still needed: use a normal synthetic QA customer session and the
  approved harness to simulate a lost response, restart the app, authenticate
  as the same customer, recover/acknowledge the exact order, then switch to a
  different customer and verify it cannot see/replay the first customer's
  result. Do not use a real payment. Customer-app code estimate is now **64%**
  (was 63%); the consolidated estimate is **110–252 h**. This stage does not
  claim a live business-flow pass.

- Customer cancellation now has an explicit bilingual confirmation explaining
  that fulfilment cancellation does not perform a financial refund. This is a
  local UI safeguard only; status ownership and refund rules remain server-side.
  `delivery_support_test.dart` passed **7/7** and targeted analysis passed. No
  QA order or payment was changed.

## Consolidated engineering estimate — 2026-11-25

- Current project planning range is **110–252 hours**: **67–153 hours** for
  remaining software/data integration preparation and **43–99 hours** for
  authenticated, provider, device and acceptance work. The unit rows total
  106–243 hours; 4–9 hours are reserved for cross-unit integration.
- A prior checkpoint repeated **116–258 hours** due to a 5-hour-per-boundary
  arithmetic/copy drift in the software subtotal. No corresponding project-scope
  increase occurred; the current source-of-truth is the range in
  `docs/IMPLEMENTATION_STATUS.md`. Historical dated estimates below are retained
  as history and are not current totals.

## Local loyalty/runtime and staffing-review UI — 2026-11-25

- Local code now restores loyalty runtime switches to the persisted server
  state when activation is rejected, and the owner assistant can display the
  existing branch-protected staffing comparison using branch-local timestamps.
- Campaign audience preview now rejects malformed counts and drops stale counts
  after the owner edits the audience while a query is pending.
- QA was not changed for this UI-only stage. No business rows, shifts, loyalty
  settings, campaigns or notifications were written or sent. Authenticated
  owner acceptance with populated QA bookings and roster shifts remains pending.

## Latest QA checkpoint — applied receipt schema; new local POS, payroll and print safeguards — 2026-11-25

- Isolated QA `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) now has the partial
  purchase receipt migration (hosted `20261125073521`) and its indexes
  (`20261125073723`). RLS and ACL readback deny anon direct access and retain the
  authenticated branch-guarded workflow. The receipt tables remain empty; no
  purchase, stock movement, sale, payment or supplier operation was run.
- Migration audit compared 365 local SQL filenames with 366 hosted entries.
  Differences were empty placeholder files or source/hosted name aliases whose
  key live objects were verified; no non-empty pending migration remained to
  apply. No old history row was edited or deleted.
- Additional local code: shift-close input checks, truthful unknown payroll
  payout displays, HR payroll Excel export and LAN print document-name
  validation. Focused functional suites passed **48/48**, analysis and
  whitespace checks passed. This is local evidence only; no hosted payroll/shift
  record or actual print job was created. Production is untouched.
- Remaining QA action: use normal authorized inventory, cashier, owner and
  employee sessions to perform synthetic receipt/sale/shift/payroll readbacks;
  physical printer output remains a hardware acceptance item.

## Inventory ledger UI refresh — local checkpoint, 2026-11-25

- Successful stock counts and physical purchase receipts now reload the selected
  branch inventory reader and refresh the catalogue callback; failed receipt
  retries retain their request identity. Inventory UI tests **10/10** and
  targeted analyzer passed. No Staging business rows or schema changed.

## Cashier close reconciliation UI — local checkpoint, 2026-11-25

- Close dialog now displays the authorized server shift summary before cash is
  counted; invalid/unavailable expected cash blocks the dialog. It calls out
  legacy cash receipts with missing tender/change detail and distinguishes net
  cash from tender and customer change.
- Verification: cashier shift/localization, checkout and sealing **28/28**;
  PGlite database integration **111/111**; targeted analyzer and
  `git diff --check` clean. This UI change was not exercised with a signed-in
  hosted cashier session and changed no hosted schema or rows.

## QA checkpoint — recruitment CV capability endpoint — 2026-11-25

- Deployed `recruitment-cv` to isolated QA `aspijgoujajgyfgvdcav` as active
  version 1 with `verify_jwt=false`, matching the existing one-time upload
  capability protocol. The download action still requires an owner JWT inside
  the Edge Function; no service-role credential is exposed to the app.
- Read-only QA query: `recruitment-cv-quarantine` is private, allows only PDFs
  up to 2 MiB, has no matching storage object policies and contains no objects.
  QA endpoint probes rejected upload without capability (**403**) and download
  without owner authentication (**401**). No applicant or attachment was
  created. Local `recruitment_cv_test.ts` passed **5/5**.
- Applicant submission plus upload and owner retrieval against a normal
  authenticated QA vacancy remains pending; files remain explicitly
  unscanned. No migration was needed for this deployment. Production untouched.

## QA checkpoint — payroll commitments in owner assistant — 2026-11-25

- Added hosted migration `20261125061018_owner_payroll_cash_commitment_context`
  to isolated QA project `aspijgoujajgyfgvdcav`. It extends the owner-gated
  commitments RPC with branch-allocated approved payroll less payouts recorded
  for that branch. It does not infer payroll due dates, include unallocated
  payroll, or claim owner-entered payouts are transfer verification.
- Read-only QA checks confirm the private reader, public invoker wrapper and
  index exist; anon lacks public RPC execution and authenticated can use only
  the guarded public path. The general hosted security/performance advisors
  continue to report existing project-wide findings; no finding mentions this
  new RPC or index security. The new index is naturally unused while the QA
  payroll table has no rows.
- Deployed `owner-evidence-advisor` QA v24 with JWT verification still enabled;
  an unauthenticated request returned **401**. The QA payroll snapshot and
  payout tables are both empty, so the owner's populated output still requires
  an authenticated owner session and approved QA payroll rows. No payroll,
  payment, sale, campaign or customer record was added; production was not
  accessed.
- Local verification: database scenarios **111/111**, Flutter owner assistant
  **18/18**, Deno Edge tests **26/26**, targeted analysis, Deno format and diff
  checks passed.

## Local code checkpoint — AI arithmetic and payroll gateway — 2026-11-25

- What-if calculations fail closed if finite inputs overflow. The HR gateway
  requires an explicit branch-allocation implementation instead of a runtime
  `UnimplementedError` fallback.
- Local proof: What-if **2/2**, HR/payroll and PDF **12/12**, targeted analysis
  and `git diff --check` pass. No QA migration or business data was changed for
  this increment. QA `owner-evidence-advisor` remains version 23 with JWT
  verification; authenticated owner acceptance is still pending.

## Campaign queue failure outcomes and safe retry — 2026-11-25

- Added owner-initiated retry scheduling for a failed one-time campaign only
  when every recorded recipient/device outcome is a confirmed transient Push
  rejection, with no partial acceptance, in-app display, unknown network result
  or permanent error. The retry is tied to the original failed run in a private
  append-only audit table and must be scheduled at least five minutes ahead.
- Applied to QA only: hosted migrations `20261125042641` and `20261125042842`.
-  Added hosted migrations `20261125043727` and `20261125043832` to show safe
  aggregate device-failure categories in owner run history and use an
  invoker-scoped metrics wrapper. Read-only verification confirmed both public
  campaign wrappers are invoker-scoped, anon cannot execute them, authenticated
  calls reach owner checks in private helpers, the private retry-audit table has
  RLS/no direct app-role grants, and retry audit is empty. QA had one existing
  campaign, no run or delivery-attempt records; this change created no campaign
  and sent no notification. `dispatch-marketing-campaigns` is not deployed in
  QA, so no hosted dispatch was attempted.
- The free owner assistant now includes selected-branch device-attempt totals
  and explains that attempts do not prove recipient delivery; uncertain results
  are not retried automatically. QA migration
  `20261125045333_owner_ai_campaign_failure_metrics` is applied, and the
  JWT-verified `owner-evidence-advisor` Edge Function is version 23. Forecast
  code rejects malformed weekly counts and invalid minimum-volume input;
  What-if returns unavailable if its arithmetic overflows. No live owner query
  or notification send was performed.
- Local proof: integration **110/110**, campaign UI tests **12/12**, focused
  Dart analysis, owner-assistant tests **18/18**, Edge contract tests **26/26**,
  statistics tests **5/5**, What-if tests **2/2**, and `git diff --check` passed. The QA security
  advisor no longer flags campaign-detail metrics or retry wrappers; it still
  reports the pre-existing authenticated
  `get_owner_campaign_performance_for_branch` SECURITY DEFINER RPC, whose
  private body checks owner and branch. The no-policy private-table INFO
  is intentional because no role can read that table directly. Owner-authenticated
  retry acceptance and configured sender/device acceptance remain pending.

## Campaign immediate-send guard — 2026-11-25

- The owner UI no longer offers an active immediate-send action. Campaign save
  has no immediate-dispatch path; scheduled sends must be at least five minutes
  ahead. A final database trigger checks the normalized branch-local timestamp,
  so direct inserts/updates cannot bypass the minimum.
- Applied only to `sabiha-hub-qa` as hosted migration
  `20261125040449_marketing_minimum_schedule_guard`. Readback confirmed the
  trigger, non-definer helper and denied direct execution for anon/authenticated;
  zero campaigns were due or within the five-minute window. No campaign,
  recipient or delivery-attempt row was created, and no provider was called.
- Local proof: database integration **109/109**, campaign UI tests **11/11**,
  focused Flutter analysis clean. Staging UI acceptance and authorized delivery
  acceptance remain separate checks.

## Customer offers account-switch safety — 2026-11-25

- Customer-specific coupons, points and visit balances now discard stale
  responses after account switches and clear the previous account's data before
  reloading. Public promotions remain available to signed-out visitors.
- The isolated QA project `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) now has
  migration `20261125034856_customer_legacy_points_private_hint` applied. It
  emits only a generic private hint on the existing customer-specific topic;
  each client re-reads through its authorized balance query. The legacy points
  table remains outside `supabase_realtime`, and whole-table SELECT remains
  denied to authenticated users. Readback confirmed migration, trigger,
  SECURITY DEFINER, and both privacy boundaries.
- Local proof: scoped response test **1/1**, private-hint tests **3/3**, and
  database suite **108/108**. No points transaction was created in QA, so
  event delivery still needs a signed-in customer acceptance session. No
  production settings or data changed.

## Customer delivery order refresh — 2026-11-25

- Added an idempotent QA-ready migration to publish
  `business_order_fulfillments` to `supabase_realtime`; order history and the
  dedicated delivery tracking screen subscribe to fulfillment changes, ignore
  event data and reload through RLS. Status, zone and fee changes can refresh
  promptly instead of waiting for the tracking screen's 20-second fallback.
  The tracking screen's status, method, amounts, actions and errors are now
  bilingual (Arabic RTL and English LTR).
- Applied to isolated QA project `sabiha-hub-qa`
  (`aspijgoujajgyfgvdcav`) as hosted version `20261125030222`. Readback confirms
  publication membership, authenticated SELECT grant, RLS enabled and the
  existing customer ownership policy. No order/payment row was written and
  production was not accessed.
- Local integration checks publication membership, RLS enabled state and the
  existing customer ownership policy; delivery tracking/label tests **5/5** and
  delivery checkout/scope tests **18/18** pass. Authenticated websocket
  delivery remains unproven until a signed-in QA customer checks an existing
  order update.

## Customer delivery order totals — 2026-11-25

- Customer order history now includes the authenticated customer's fulfillment
  row, delivery/pickup mode, delivery zone and fee. The UI reconciles the saved
  fulfillment total against product subtotal, coupon discount and delivery fee;
  it does not show a computed total if the saved values conflict.
- This was an application/read-path change only. No Staging order or payment was
  created. The SQL row-ownership scenario passes locally, but customer-session
  visibility and the rendered fee still require a normal authenticated QA
  customer check. Do not place the order during that visual acceptance.
- Local proof: **107/107** database scenarios and **6/6** customer-order UI
  presentation tests; analyzer and diff check clean. No migration was applied.

## Branch-isolated finance report update — 2026-11-25

- Applied additive migration `owner_finance_dashboard_branch_payroll` to the
  isolated QA project `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) as hosted
  version `20261125022300`. No production project was accessed.
- The owner finance dashboard payroll summary now reads branch allocations
  and service-branch commission lines instead of repeating each employee's
  entire approved payroll snapshot. It returns allocated base, commission,
  signed adjustments and cost, plus explicit unallocated amounts. It withholds
  subtype totals when those amounts cannot be attributed to the selected
  branch. A cross-boundary payroll period for another branch no longer blocks
  this branch's summary.
- The finance screen and exports distinguish payroll paid from this branch
  from the employee-wide remaining liability; the all-branch liability is not
  shown as this branch's remaining payroll cost.
- Readback: `private.owner_finance_branch_payroll_summary` exists and is called
  by the dashboard function; anon and authenticated cannot call that helper
  directly, while the existing authenticated public owner-gated dashboard RPC
  remains callable. This confirms schema wiring and grants, not a populated
  owner session read.
- A follow-up audit found that a `manager` role alone previously exposed
  financial fields in the admin console. Migration
  `admin_console_manager_finance_report_permission` was applied QA-only as
  hosted version `20261125023646`. Readback confirms managers need the separate
  `financial_reports` capability, the public endpoint is still an invoker
  wrapper, anon is denied, and the old private implementation is inaccessible
  to authenticated callers. This is schema/ACL evidence, not an authenticated
  manager-session response.
- The migration is function-only. No orders, invoices, payroll, attendance,
  payment, payout or audit rows were inserted or modified. No payment, campaign
  or production action occurred.
- Local proof: 107 PGlite integration scenarios, including exact two-branch
  payroll reconciliation and a manager denied access to an unassigned branch;
  13 dashboard/PDF/Excel tests; targeted Dart analysis passed. The database
  regression also confirms a manager without the explicit grant receives no
  financial admin-console payload.
- Current coverage estimates for this bounded change: owner reporting **76%**,
  multi-branch isolation **76%**, HR/payroll **69%**. Whole-project remaining
  engineering and integrated-QA estimate remains **117–259 hours**; this is not
  a launch-readiness estimate.
- Pending: the existing QA owner must review the branch comparison using a
  normal authenticated session and populated QA payroll/attendance records. Do
  not seed those records through a privileged shortcut. Add this check to the
  consolidated live acceptance session.
- Customer entry follow-through: the main `Product shop` now links to the
  existing branch-aware `FulfillmentShopScreen` for pickup/delivery checkout,
  saved addresses and delivery-zone pricing. Its backend and account-isolation
  logic were already implemented; the customer navigation was missing. Local
  delivery checkout auth-scope/retry/uncertainty tests passed **18** and the
  main/delivery Dart analysis passed. A signed-in QA customer should verify the
  route opens, branch selection and address selection work, then stop before
  submitting an order. No Staging order was placed.

## Attendance-based salary allocation across branches — QA Staging — 2026-11-24

- The approved rule is now implemented: payroll base salary and adjustments are
  distributed by closed, branch-tagged attendance minutes for the payroll
  period. Service commissions are attributed to the branch on the frozen service
  line, not spread by attendance. Old or incomplete punches with no branch stay
  unallocated; unknown amounts are not guessed.
- Owner may append a full base-salary allocation override with a required reason.
  Overrides cannot exceed approved base pay, require finance-write access to
  each active branch, are bound to a unique request id, and are immutable. The
  audit event records actor, payroll, allocation, reason and timestamp. The
  payroll screen shows attendance minutes, branch totals, remainder and latest
  owner reason; PDF shows the allocation basis and unallocated payroll amount.
- Applied migrations to `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) only:
  `branch_allocated_payroll_costs` hosted as `20261124192407` and
  `branch_payroll_unallocated_sign_guard` as `20261124192834`, followed by
  `payroll_allocation_audit_actor_index` as `20261124193306`, then
  `owner_payroll_branch_allocation_components` as `20261124194903`, and
  `owner_payroll_allocation_basis_label` as `20261124200548`. The latest
  owner allocation version accepts base salary and net payroll adjustments as
  independent components; adjustment values must keep the approved sign and
  cannot exceed the recorded snapshot. The sign guard
  prevents an unassigned negative adjustment from cancelling unassigned salary
  and falsely confirming profit; the actor-index migration indexes the audit
  actor foreign key.
- Hosted readback confirms attendance branch storage and HR payroll allocation
  payload, corrected owner report basis label, plus the sign guard. `anon` cannot
  execute the owner allocation or P&L RPCs; authenticated clients can reach the
  public owner-gated endpoints,
  but cannot execute the private implementation or read the private audit table
  directly. Health advisor returned no findings. After indexing the audit
  actor, no new unindexed FK remains. The advisor reports the two new indexes as
  unused while the QA override ledger is empty. The public owner-gated endpoint
  adds one expected `SECURITY DEFINER` warning; its server checks owner and
  branch finance permissions, and private function/table direct access remains
  denied. Existing project-wide advisory findings remain.
- The owner allocation dialog exposed an early-controller-disposal issue during
  its closing animation; it is fixed and covered by the owner save test. The UI
  also verifies that a multi-branch employee chooses an authorized branch
  before clock-in.
- Owner edits can explicitly allocate base and adjustment components and leave
  either remainder visibly unallocated. Payroll PDF now shows each component by
  branch and separate unallocated balances. The employee export omits the owner
  audit reason; the owner screen retains it.
- Local PGlite integration passed **107/107**, including branch allocation by
  hours, incomplete attendance, owner override/idempotency/over-allocation and
  authorization, and a regression where negative unassigned adjustments must
  not mask unassigned base pay. Focused HR, payroll PDF, owner finance PDF and
  dashboard tests passed **23/23**, including employee PDF audit-detail privacy.
  Targeted analysis and `git diff --check`
  passed after lint cleanup.
- Staging was changed by DDL only. No QA attendance, payroll, override, business
  audit, invoice, payment or payout rows were written. A normal authenticated
  owner must still accept the payroll screen and branch P&L using a populated
  QA payroll period; employee clock-in branch choice also needs a signed-in QA
  session. No production project, payment, payout or release was touched.

## HR payroll payout reconciliation — QA Staging — 2026-11-24

- Applied additive migration `hr_payroll_screen_payout_reconciliation` to
  `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) as hosted version `20261124184555`.
  The authorized payroll read adds totals from the existing owner payout ledger;
  no payroll or payout rows were inserted or modified.
- SQL readback confirms `paid_amount` and `remaining_amount` are present. ACL
  readback confirms `anon` cannot execute `hr_action`, `authenticated` can use
  only the public wrapper, and `authenticated` cannot execute the private
  implementation directly. This migration does not change those grants.
- Local PGlite integration passed **106/106**; its payout scenario checked
  recorded totals at 0/150, 70/80, and 150/0. PDF export test and targeted Dart
  analysis passed. QA's HR payout ledger is still empty, so populated Staging
  rendering and owner acceptance remain unproven. No real payout, sale, payment,
  or production change occurred.

## HR completed-service history branch guard — QA Staging — 2026-11-24

- Applied migration `hr_completed_activity_branch_access_guard` to isolated
  project `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) as hosted version
  `20261124181908`. It adds a live `can_access_branch` predicate to each service
  history workline. Existing self-only employee selection and owner-selected
  staff checks remain.
- Readback confirmed the predicate is present; anon cannot execute the public
  RPC, authenticated can execute only the public wrapper, and the private helper
  is not directly executable by authenticated. No payroll or business rows were
  inserted or modified, and production was untouched.
- Local PGlite integration suite: **106 passed**, including a work-history read
  with an active branch grant and an empty result immediately after that grant is
  revoked. This is local functional evidence plus hosted schema/ACL evidence;
  a signed-in employee's actual Staging request is still pending.

## Owner AI forecast variability — QA Staging — 2026-11-24

- Added three branch-scoped evidence values to the free owner assistant: median
  absolute historical deviation from trend for revenue, recorded collections,
  and partial shift-till flow. They are labeled as variability, not as a
  prediction interval. Existing minimum-history/activity/record gates still
  suppress projections when evidence is sparse.
- Local validation: 17 focused Flutter assistant tests passed; 30 assistant and
  statistics tests passed under Node's local TypeScript runtime. The Deno binary
  was unavailable, so its test harness itself did not run. Direct estimator and
  answer-template checks, analyzer and whitespace validation passed.
- Deployed `owner-evidence-advisor` as Staging version **21** with
  `verify_jwt=true`. A request without a session returned **401** as expected.
  No database migration or business-data write was made. Authenticated forecast
  rendering remains pending a normal QA owner session; the response was not
  tested against populated Staging data.
- No production deployment or change occurred.

## Owner notification live refresh — QA Staging — 2026-11-24

- Applied additive migration `admin_notification_realtime_hints` (hosted
  version `20261124174630`) to `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) only.
  No production project was accessed or changed.
- Realtime uses per-user private topics. The database trigger targets only active
  configured staff with the notification category enabled and a matching branch
  grant; owner visibility follows the existing owner notification settings. The
  payload is a fixed refresh hint with no customer, booking, financial or campaign
  content. The app reloads through `list_admin_notifications`; existing polling
  remains as a fallback. Client publishing to this namespace is denied.
- Readback confirmed `realtime.messages` RLS, the receiver and dispatcher
  functions, authenticated-only receiver helper execution, the insert trigger,
  and private notification-event access. Notification event and Realtime hint
  row counts were both zero; no test event or customer record was inserted.
- Local recipient-policy fixture confirmed a staff account without that
  branch grant receives no hint. It also confirmed clients cannot subscribe to
  another staff member's topic or publish to the private namespace.
- Local proof: 105 PGlite integration scenarios, 36 focused notification/admin
  console Flutter tests, targeted Dart analysis, `git diff --check`, and a QA-only
  Web build passed. These are not proof that an authenticated browser received a
  live notification.
- Remaining: use normal owner/manager QA sessions and a QA-only notification
  event to verify the visible refresh and recipient settings. Existing security
  advisor notes about private tables without direct policies and project-wide
  performance lints remain; the private content path is intentionally via the
  authorized RPC. No owner/manager session or event was used in this change.

## Customer order-history realtime — QA Staging — 2026-11-24

- Applied `customer_activity_realtime_publication` (hosted version `20261124165550`) and `customer_order_details_realtime` (`20261124170019`) to project `aspijgoujajgyfgvdcav` (`sabiha-hub-qa`) only.
- Readback confirms `bookings`, `business_orders`, `business_order_items`, and `business_invoices` are in `supabase_realtime`. RLS is enabled on all four; existing customer-own-order/booking, authorized order-item, invoice-session and branch-boundary policies remain. No customer, order, booking, item, invoice, or payment rows were created or changed.
- Schema and ACL advisor readback completed after DDL. Health returned no findings; security/performance returned the project's existing aggregate lints, with no new order-history-specific change indicated. Production was not queried or modified.
- The client ignores Realtime payloads and performs a fresh customer-scoped reload after a short debounce; a 30-second fallback refresh runs only while order history is open. Authenticated websocket delivery and a customer-visible refresh remain pending a normal QA customer session and a QA-owned test booking/order mutation. No real payment or customer message was used.
- Local evidence: 104 PGlite scenarios, including publication membership and RLS enabled assertions; 21 customer-history, presentation, and account-switch policy tests; QA-configured Web build; targeted analyzer and diff checks clean.

## Employee portal separation — QA Staging — 2026-11-24

### Dashboard title, locale controls and logout acceptance

- Renamed employee header to **لوحة الموظف / Employee Dashboard**, disabled the implicit back button on that dashboard only, and added a source-language toggle. It uses the app's saved `app_language`, updates complete dashboard localization and root RTL/LTR direction.
- Logout now calls `signOut(scope: local)`, clears navigation history and opens `/staff-login`. In the QA Discount Approver browser session, logout displayed the employee login form; directly navigating to `/#/staff-home` after sign-out returned to that login form rather than employee data. No credentials were entered during that direct-route check.
- QA visual language check toggled AR→EN and EN→AR and reloaded after each; each chosen locale was restored. Official logo, notifications/profile/logout icons, employee-only metrics and explicitly granted controls remained visible as appropriate.
- Web, Android debug APK and unsigned iOS debug app all built locally with QA definitions. Android/iOS packages were not installed on devices. No upload, app-store action or production change.
- Focused dashboard, language-controller and employee-admin tests **23/23** passed; `dart analyze` and `git diff --check` clean. The user is signed out on the separate 8901 QA origin now.

### Responsive dashboard polish and signed-in visual check

- Added the official brand logo, dense performance tiles, constrained desktop width and responsive two-column desktop composition. Attendance status/clock action and shift schedule are clearer. Arabic and English remain supported.
- Rebuilt `build/staging_web` with QA-only definitions and opened it in the signed-in QA Discount Approver session. Visually confirmed the account name, personal work/commission/review summary, personal pay and attendance, and the two explicit capabilities. Opening the cashier control reached the PIN entry screen; it was left without a PIN or sale.
- Flutter dashboard/layout, employee-admin and service-work tests **23/23** passed (dashboard includes phone 390px and desktop 1440px sizes). `dart analyze` and `git diff --check` clean. This is local QA build plus live employee-session visual evidence, not a test of owner/manager sessions or actual payments.

- Applied `staff_employee_dashboard_permissions` and `staff_dashboard_auth_without_cashier_session` to `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) only. Verified both migrations are recorded; production ref was not used.
- `get_my_staff_dashboard()` reads only the authenticated employee/manager profile, assigned work, own commissions/payroll/attendance and ratings. It returns only explicit cashier, discount-approval and booking-management booleans. The authenticated wrapper denies anon; the private helper is not anon-executable. The dashboard allows email/password staff sessions without requiring cashier PIN/invoice session; cashier and service-action RPCs keep their live-session protections.
- `booking_management` is a separate owner-controlled permission. Manager role alone grants no reports, finance, staff directory or branch-wide booking/service access.
- Local evidence: employee dashboard + employee-admin + service-work Flutter tests **22/22**; PGlite migration/integration tests **97/97**; targeted Dart analyzer and `git diff --check` clean. These are local fixtures, not proof of all hosted roles.
- Hosted evidence: migration application and function ACL/definition readback passed. QA profiles: 1 active owner, 6 active employees and 0 active managers. QA Discount Approver is an active employee with cashier and discount-approval enabled. No employee, payroll, shift, order or payment record was created.
- The hosted `staff_operations_scoped_reader.sql` transaction could not complete its simulated role calls because `has_live_invoice_session()` correctly requires a real authenticated invoice session. Rejected runs rolled back; post-check found zero test branches. Do not bypass that guard. The 8895 preview served the new bundle, but the current browser continued displaying its cached prior interface. Fresh visual acceptance requires a normal sign-in in a fresh QA preview origin; auth is origin-scoped.
- Fresh QA preview is available at `http://127.0.0.1:8901/#/staff-home` (read-only static server, app API writes still governed by authenticated QA RPCs). Its separate origin will require the employee to sign in normally; no session or password was copied. GET/HEAD verification returned 200.
- Security-advisor readback showed existing project-wide findings (private RLS tables without per-table policies, authenticated SECURITY DEFINER functions and leaked-password-protection warning). No target-specific finding for the dashboard functions was returned; broader findings were not modified in this task.

## Customer order-to-receipt link — QA Staging — 2026-11-24

- Applied `customer_order_invoice_link` to isolated project `aspijgoujajgyfgvdcav`, hosted migration version `20261124081711`. The only database change is adding the already-authorized invoice’s `order_id` to the invoice-list RPC response. No business rows were written.
- Readback verified the helper remains `SECURITY DEFINER` with `search_path=pg_catalog`, requires `has_live_invoice_session()` and `can_read_invoice(invoice_id)`, and includes `order_id`; private/public RPC execution is denied to anon and available to authenticated users. This is an ACL/schema readback, not an authenticated customer journey.
- Local replay: **96** database integration scenarios passed, including owner/customer separation for invoice resolution/listing; customer Flutter coverage: **32** tests across order total/status, exact order-to-invoice filtering, coupon terms, booking changes and invoice-history authorization; targeted analyzer and `git diff --check` clean.
- Staging contains no test customer session for a full sign-in-to-order-to-receipt visual journey. No production, payment, tax setting, customer, invoice or order data was changed; no messages were sent.

## Owner roster and staffing analysis — QA Staging — 2026-11-24

- Applied `owner_branch_staff_shifts` (hosted migration `20261124065248`), `owner_staffing_future_attendance_guard` (`20261124065636`), and `owner_cross_branch_shift_overlap_guard` (`20261124070653`) to project `aspijgoujajgyfgvdcav` only. These guards keep open attendance out of future estimates and prevent one staff member from being scheduled simultaneously at two branches.
- Staging verification: `private.hr_staff_shifts` exists, RLS is enabled, anon/authenticated direct SELECT are both false, row count is 0, and schedule/context/cancel public RPCs are executable by authenticated only (anon denied). Private staffing helper has no authenticated direct execution. No owner shift was inserted.
- Deployed `owner-evidence-advisor` version 19 with `verify_jwt=true`. An unauthenticated request returned HTTP 401. Edge deployment metadata confirms JWT verification remains on.
- Local tests: database suite **93 passed**; HR/payroll widgets **8 passed** (including English and Arabic narrow-screen roster UI); assistant/statistics Deno tests **30 passed**; targeted analyzer clean. Local tests cover branch ownership, schedule idempotency, same/cross-branch overlap and approved-leave guards, audit records, cancel retry, attendance-vs-future scheduled comparison, and assistant response validation.
- An authenticated owner Staging create/cancel/read flow has not been tested. No session was impersonated or bypassed. The next hosted step requires the owner to sign in normally to QA so the roster editor and staffing answer can be checked with the existing account. Production schema/data, real payments, external messages, and releases remain untouched.

## Staffing, replenishment and expense commitments — 2026-11-24

- Applied `owner_staffing_and_replenishment_inputs` at hosted version `20261124061245`, then `owner_cash_commitment_review` at `20261124062358`, project `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) only.
- Verified Staging function ACLs read-only: `public.get_owner_cash_commitment_review(uuid,date)` is `SECURITY INVOKER`, callable by authenticated but not anon. The private implementation is guarded by the finance branch predicate. Owner staffing and inventory recommendation wrappers retain the same authenticated-only behavior. No production project was accessed or changed.
- Deployed the updated `owner-evidence-advisor` as Staging version 18, `verify_jwt=true`. A request without authorization returned HTTP 401 after deployment. No owner credentials were available, so a signed-in invocation was not attempted. No expense/sale/payment data was inserted.
- Local PGlite confirms the new RPC outputs aggregate categories only and rejects non-finance staff/anon. This is local proof of logic, not a hosted authenticated data-flow test. The available Staging schema currently has no test owner session to read actual obligations or run the live assistant.
- Recommendation semantics: only confirmed ordered, unreceived purchase orders count as inbound; order placement does not increase on-hand stock. Cash commitments include owner-entered expense records with explicit dates and separately report missing due dates. They are not total cash-flow/liquidity, and unrecorded payroll/commission schedules are excluded.

## Service material consumption and cost — QA Staging — 2026-11-23

- Applied migration `20261123210000_service_material_consumption_costs.sql` to isolated project `aspijgoujajgyfgvdcav`; hosted migration version `20261123134035`.
- Database controls: 5 private service-recipe/usage tables with RLS; anon/authenticated direct privileges = 0; anon cannot execute either recipe RPC; authenticated wrappers are available but owner checked; cost report remains `SECURITY DEFINER` with `search_path=pg_catalog`; the inventory movement constraint includes `service_use`.
- Read-only data check: recipe, frozen recipe, service assessment, consumption, and service-use movement counts are all 0; QA invoice/payment-event counts remain 0. Migration did not create service/customer/payment test data.
- Local PGlite replay **82 passed**. The new path consumed two material units from a 7.50 EGP FIFO lot once on completion, recorded 15.00 EGP service material cost, preserved unknown/unconfigured coverage, and denied manager recipe editing. Focused UI/report/PDF/Excel Flutter tests **19 passed**; analysis and whitespace checks clean.
- Hosted authenticated service completion and owner report propagation remain untested because there is no eligible authenticated QA cashier/manager execution available. No sale or payment was made; no production changes occurred.

## Inventory FIFO cost-of-goods ledger — 2026-11-23

- Applied `20261123200000_owner_inventory_fifo_cost_ledger.sql` to isolated QA project `aspijgoujajgyfgvdcav` (hosted migration version `20261123131145`). Purchase receipt layers use the recorded purchase-line unit cost; product-sale movements allocate FIFO cost; restocked product refunds reverse the original cost allocation; count/opening balances are retained as unknown-cost until consumed. The owner RPC reports known COGS and unknown-unit coverage for the branch/invoice period.
- Read-only verification: all three private cost tables have RLS enabled, authenticated/anon direct reads and writes are false, the report wrapper is authenticated-only, and its internal function uses `SECURITY DEFINER` with `search_path=pg_catalog`. QA contains one opening layer with unknown cost, zero cost allocations, and zero return allocations. No sale, purchase, refund, or payment record was created by verification.
- Local integration: **81 PGlite scenarios passed**, including known FIFO lots at 50/70 EGP, expected 240 EGP sale COGS, a one-unit restock returning 50 EGP of original basis (net known COGS 190 EGP), unknown stock coverage, and owner/customer access checks. Finance dashboard/PDF/Excel tests: **10 passed**; targeted analyzer and `git diff --check` clean.
- The owner dashboard and exports now show only known-source product COGS and coverage. They keep total cost of goods/services and net profit unavailable when service material, payroll/expense period, tax, or inventory coverage is incomplete. No profit has been manufactured.
- Not proven on hosted Staging: a real receipt→sale→restocked refund with an authenticated cashier/owner and populated owner report. No production schema/data change or payment occurred.

## Owner payroll payout ledger — 2026-11-23

- Applied local migration `20261123190000_owner_payroll_payout_ledger.sql` to isolated QA project `aspijgoujajgyfgvdcav`; hosted migration history records version `20261123123958`. The append-only ledger records owner-confirmed partial/full payroll disbursements against approved payroll snapshots, caps total payout at approved net, supports exact request replay, rejects changed replay/overpayment, and writes an audit event. It does not initiate a bank transfer.
- Read-only QA checks confirmed RLS on payout and audit tables, no direct authenticated table reads, no anonymous RPC write access, an authenticated owner-checked wrapper, and a pinned `pg_catalog` search path. Both tables contain zero rows. No salary or payment record was inserted.
- Local verification: PGlite **80 integration scenarios passed**; finance dashboard/PDF/Excel tests **9 passed**; targeted analyzer and diff validation clean. The widget path records a partial owner-confirmed salary payout and carries the reference/reason/method into the gateway call.
- Not yet proven on Staging: an authenticated owner creating a real payout record, salary payment outside the app, or a populated payout appearing in an owner report. Production unchanged.

## Owner commission payout ledger — 2026-11-23

- Applied local migration `20261123170000_owner_commission_payout_ledger.sql` to isolated QA project `aspijgoujajgyfgvdcav`; hosted migration history records version `20261123122350`. It introduces append-only owner payout and audit tables, owner-only recording RPC, amount cap against earned/unpaid commissions, exact request idempotency, rejection of changed retries/overlapping date windows, and branch/staff association. It records an owner-confirmed payout made outside the app; it does not move funds.
- Read-only verification: both tables have RLS; authenticated direct reads are false; anonymous execution of the write RPC is false; authenticated wrapper execution is true; the internal function is `SECURITY DEFINER` with `search_path=pg_catalog`; payout and audit row counts are both zero.
- Local PGlite integration: **79 scenarios passed**. The payout case covers partial and remaining balance, exact retry, changed payload, overpayment, overlapping window, manager/customer/anon denial and no duplicate audit. Finance dashboard and Excel tests: **7 passed**; focused analyzer and diff validation clean.
- Not proven: normal owner session entry and subsequent report read on hosted QA, nor any external payment transfer. No payout, sale, customer or payment row was written in Supabase QA; no production change occurred.

## Branch-local booking clock — 2026-11-23

- Same continuation: owner finance dashboard now includes a read-only Excel workbook export alongside PDF. Sheets cover summary, daily totals, payment methods, commissions, payroll snapshot, P&L, and expenses. Missing costs or payout values remain unavailable instead of being inferred. Workbook archive/content and dashboard-button tests passed locally; this required no Staging or production data write.
- Current verification: 5 owner finance Excel/dashboard tests and 6 booking-clock/customer booking-change tests passed; focused Flutter analysis clean. Local database integration harness passed 79 scenarios after the booking migration changes.
- Still unverified: authenticated customer browser booking flow, real concurrent booking contention, file picker save/open on target OS, populated Staging sale/report reconciliation, employee commission payout, inventory COGS allocation, and physical Android/printer behavior. No production access or payment rails were used.

- Applied migration `branch_local_booking_clock` to isolated QA project `aspijgoujajgyfgvdcav` only. Supabase returned success and recorded remote version `20261123102926`.
- Applied `branch_timezone_customer_reschedule` to the same QA project; Supabase recorded remote version `20261123103615`. Reschedule validation now uses the booking's configured branch timezone and current available slots.
- Read-only verification of `pg_proc` confirmed the function exists as `SECURITY DEFINER`, pins `search_path=pg_catalog`, grants execution to `authenticated`, and denies execution to `anon`.
- Local PGlite migration/integration verification passed **79 scenarios**; focused Flutter branch-clock and customer booking-change tests passed **6**; targeted analyzer clean. No QA booking, customer, payment, or other business data was created by this change.
- Live authenticated customer booking has not been exercised because no customer login/session was available. The owner/cashier account was not substituted for a customer. Capacity remains enforced by the booking trigger and existing shared-resource locks; this migration only supplies the correct branch-local clock to the client UI.
- Production was not queried or modified; no payment, tax classification, or deployment action occurred.

## Android FCM device-test APK — 2026-11-18

- QA ARM64 debug APK: `build/staging/android/sabiha-hub-qa-android-arm64-debug.apk` (about 219 MiB), debug-signed, sideload only; SHA-256 `ce4d7a48ba7ad7f08b3c67619269567b66d323531c23d2048f023fb693bf4db0`.
- Build and artifact inspection passed: `com.sabihahub.app`, notification permission declared, Firebase Messaging service/receiver merged, generated Google Services app/sender resources match QA config, QA Supabase URL included, production project URL absent, APK signature verified. Firebase config and key values are excluded from docs.
- QA RLS read-check passed for per-user Push token and preference rows. Each policy binds rows to `auth.uid()`; Push tokens further require the caller's matching active customer/staff identity.
- Real Android device tests are pending: no Android device was attached to this Mac. Permission prompt, token registration, and receipt with app foreground/background/terminated have not been observed. No message has been sent.
- QA currently has one confirmed Auth account linked to the active owner/staff identity, one customer profile on that same identity, zero device tokens, and zero preferences. A separate QA customer identity is required; do not test customer messaging with the owner account.
- No server FCM dispatcher exists/deployed. After install and customer opt-in, obtain explicit user approval for one test to the user's device only. Keep all customer-wide delivery disabled. The attempted optimized release build stalled for 274 seconds and was interrupted; this debug APK is the deliverable.

## Latest mobile notification configuration — 2026-11-18

- Firebase files from Downloads were checked without printing values. Android and iOS both point to Firebase QA project `sabiha-hub-qa` and app ID `com.sabihahub.app`; sender IDs match. Per-platform Firebase API keys differ, so the Flutter client now selects Android/iOS values independently.
- `tools/prepare_firebase_qa_config.py` installs local ignored native config files and emits `local-config/firebase-qa-dart-defines.json`. It validates Firebase QA identity and the separate Supabase QA project plus `sb_publishable_` key. Values are not logged; local files are mode 0600 and Git-ignored. Supabase remains the database; FCM is transport only.
- Android Google Services plugin is set to 4.6.0. QA-configured Android debug APK and iOS simulator debug app both build; inspected artifacts use `com.sabihahub.app`. Android Google Services-generated app/sender IDs match the QA file.
- iOS `remote-notification` background mode and APNs entitlements already exist. Debug uses APNs development; Profile/Release use production. An Apple Team/signing profile and APNs key are not available in this workspace.
- Targeted Flutter notification and campaign tests: **24 passed**; affected Dart analyzer clean. No device was launched and no FCM token/message was produced.
- Owner campaign scheduling/recipient controls and operational event inbox are present, but no server scheduler/dispatcher is deployed; scheduled campaigns and operational Push are not sent. Gates remain closed. No production, Firebase console, Apple account, store, payment, or notification service was changed.

### Owner setup still required

1. In Firebase QA console, review the existing registered Android/iOS apps and keep Spark/free. No app was created from this workspace.
2. In Apple Developer, verify Push Notifications capability, create an APNs `.p8` key, then add it to Firebase Cloud Messaging with Key ID and Team ID. Do not share the key. Apple Developer enrollment can incur a fee; do not purchase without approval.
3. Prepare the local config with `python3 tools/prepare_firebase_qa_config.py`; build/run using `--dart-define-from-file=local-config/firebase-qa-dart-defines.json`. The QA Supabase URL and publishable client key are guarded against production/service keys.
4. Physical Android/iPhone permission, token registration, background delivery, and APNs delivery remain untested. Do not send a test push without separate approval.

## Latest QA verification — 2026-11-23

- Full Flutter test run: **944 passed, 13 skipped, 0 failed**; the skipped cases require actual isolated document fixtures/output locations, a live owner-assistant diagnostic file, a local QA session, or report-export fixtures. These remain unverified integration/device paths.
- Targeted analyzer: no issues. `git diff --check`: clean. The local database harness passed **79 integration scenarios** for the booking-clock/timezone migrations.
- Isolated Supabase QA project `aspijgoujajgyfgvdcav` received only migrations `20261123102926` and `20261123103615`. Read-only ACL inspection confirmed authenticated access to the branch clock RPC and no anon/public execution. This did not create bookings or payments and did not touch production.
- QA Android arm64 debug artifact: `build/staging/android/sabiha-hub-qa-android-arm64-debug-20261123.apk`, package `com.sabihahub.app`, build `20261123`, SHA-256 `fbdbf310ebefd4d8e3f21e8feb01c9caba2e9e4261593bb94d8e6453160742be`.
- iOS Simulator no-code-sign artifact: `build/staging/ios/SabihaHub-QA-iOS-Simulator-20261123.app`, package `com.sabihahub.app`, build `20261123`. Installed and launched on iPhone 16 Simulator; public home screenshot is `build/staging/screenshots/sabiha-hub-qa-ios-home-20261123.png`. No authenticated transaction workflow or physical-device behavior was tested.
- The finance dashboard now exports a read-only XLSX snapshot (summary, daily, tender, commissions, payroll snapshot, P&L and expenses). This is a local feature/test result; saving/opening through Android's real file picker and reconciliation against populated QA books remain unverified.
- No production deployment, schema change, payment, external customer message, or store distribution was performed.

# Private Flutter Web staging

## Owner branch loyalty controls — 2026-11-23

- Applied migration `20261123101340_owner_branch_loyalty_controls` to the isolated `sabiha-hub-qa` project (`aspijgoujajgyfgvdcav`) only. It adds an owner-only, audited, idempotent branch runtime control and supports per-completed-service or percentage-of-paid-service earning terms, per-service caps, eligibility, redemption limits, and stacking/cancellation rules. Branch settings remain separate.
- The Staging branch still has earning and redemption disabled. Server activation checks current branch tax review and eligible-item classifications; redemption also checks the customer-consent policy and live point holds. Current blocker: `eligible_tax_classifications_pending` (zero approved classifications). No tax classification or exemption was created or assumed.
- Runtime changes emit private per-customer refresh hints. The customer app displays each branch's redemption status; the cashier guards read the branch state server-side. The new command ledger has RLS with no authenticated direct access; only the guarded owner RPC is granted to authenticated users, and `anon` is denied.
- Post-migration Staging readback: one runtime row, both flags false, zero invoices, zero point lots, zero reservations, and zero invoice loyalty snapshots. No hosted sales or point movements were created. There was no authenticated owner write/readback or real customer websocket test in this pass.
- Local verification: PGlite replay/integration **78 scenarios passed**; **25 focused owner loyalty/customer points Flutter tests** passed in Arabic and English; targeted Dart analysis and `git diff --check` passed. The local synthetic tax-review fixture is confined to PGlite test data and is not hosted or production configuration.
- Production was not accessed or changed. Before activating a branch, the owner/accountant must complete tax classification review for every eligible service/product; the actual authenticated owner UI write/readback and customer live refresh still need a normal Staging login.

## Latest mobile splash update — cinematic reference and cold-start review — 2026-11-18

- Implemented the user-provided cinematic launch image as a distinct Flutter startup screen; the existing app icon remains separate and unchanged by this update (the 10 Android/iOS launcher PNGs match the prior icon checkpoint byte-for-byte). The exact 864×1536 image is `assets/sabiha_cinematic_splash_reference.png`. The full composition sits on a full-viewport navy/blue background using contain-fit so the logo, bilingual lines, and car are not clipped on narrow/tall screens. Animated shimmer, sparkles, and headlight glow are Flutter overlays; Reduce Motion bypasses them. The transition waits for both startup destination readiness and 2.4 seconds, then fades to the destination over 320ms.
- Android native splash remains a short navy/icon bridge (Android 12+ configured for 200ms). Flutter's FCM initialization was moved off the blocking first frame; Supabase is still initialized before the app because it is needed for session validation.
- Verification passed: 29 targeted Flutter tests, targeted analyzer with no issues, Android QA v13 debug APK build and signature/package check, and iOS simulator no-code-sign build/install/launch. The iPhone 16 simulator screen recording and a focused preview are in `build/staging/video/`.
- APK v13: `build/staging/android/sabiha-hub-qa-android-debug-v13.apk`, package `com.sabihahub.app`, versionCode 2013, SHA-256 `4afaca4833dbd0bf8e1729cea739ec01cebe3538a943f32f3d1f5e1e4c4a1b13`; signing certificate is unchanged from prior QA debug APKs.
- Simulator recording is not physical-device evidence. No Samsung or physical iPhone is connected to this session; test the v13 update in place on Samsung and confirm physical iOS later. Do not delete the installed QA app. No user data, production, official site, push delivery, payment, or deployment changed. Restore point: `work/checkpoints/cinematic-splash-v13-20261118T1640Z/` (15-file SHA-256 manifest verified). See `PROJECT_HANDOFF.md` for exact test outputs and remaining device checks.


## Latest status — operational customer notifications and media — 2026-11-18

- Applied five forward migrations to Supabase QA project `aspijgoujajgyfgvdcav` only. Database versions: `20261118053440_customer_operational_inbox_and_campaign_media`, `20261118054253_customer_operational_notification_idempotency_fix`, `20261118054752_customer_operational_booking_reminder_reschedule_keys`, `20261118055646_customer_notification_unlinked_visit_safety`, and `20261118055919_customer_booking_reminder_cancel_due_unread`. Production project and official site were not queried or modified.
- Booking triggers were exercised inside QA transactions and rolled back: booking received/confirmed/rescheduled/cancelled events, scheduled reminder creation, moving the appointment away and back (new active reminder survives; previous reminders are canceled), and cancellation of outstanding reminders. The final edge case forced a reminder due but still unread, then verified cancellation hides it while preserving one previously read reminder as history. A separate rollback-only event-key test proved duplicate suppression and schedule/cancel behavior. QA is clean afterward: zero operational inbox rows, zero push outbox rows, zero notification media objects.
- Service-status and paid loyalty-earned triggers are installed. QA verification confirms unlinked offline earned visits skip the app inbox safely. The QA project had no eligible paid completed customer journey for a positive service/loyalty event check; this remains a documented test gap rather than a synthetic points event.
- Customer Flutter inbox now displays these operational events next to marketing notifications, uses self-scoped RPC list/read, clears data when the account changes, and opens only booking/order routes. Tests cover Arabic/English, phone/desktop sizes, read/unread, session change, and rejection of unexpected links.
- Campaign image storage is configured as a public-read promotional-media bucket, with owner-only upload, random file paths, 3 MiB and JPEG/PNG/WebP restrictions, and no authenticated/anonymous overwrite or delete. Public-read is intentional for campaign artwork; do not store private content there. Owner-positive upload is not live-verified because no owner session was used. Local file checks validate signature, extension, size, and MIME.
- `CUSTOMER_PUSH_DELIVERY_ENABLED` and `CUSTOMER_IN_APP_CAMPAIGN_DELIVERY_ENABLED` remain unset/closed. No Edge sender/scheduler is deployed; no Firebase config/APNs key or device delivery test exists. No push, email, SMS, WhatsApp, payment, public deploy, paid service, or production change occurred. The QA-only password-recovery function noted in prior staging history remains unrelated and unchanged.
- Tests: five targeted Flutter files, 24 passed; affected-file `dart analyze` clean; `pglast` parsed all five local notification migrations; QA rollback integration and read-only ACL/bucket verification passed. Final privilege checks: anon list/read false, authenticated list/read true, direct private-table SELECT false for both anon/authenticated. See the latest `PROJECT_HANDOFF.md` entry.

### App identifier update — 2026-11-18

- The locally approved Android Application ID and iOS Bundle ID are both `com.sabihahub.app`. Android `namespace`, `applicationId`, and `MainActivity` package now agree; all iOS Runner configurations and RunnerTests suffixes were updated consistently. This is a source configuration change only; no Firebase app or store record was created or changed.
- Public App Store lookup returned no listing and Google Play returned 404 for this candidate. This does not prove availability against private/unpublished apps or registrations in the owner’s developer accounts. Confirm in those accounts before final store registration.
- No app-specific deep-link scheme or Associated Domains were configured in the native manifests; existing notification links are Flutter internal routes and remain unchanged. APNs entitlements already exist for development and distribution; no APNs key or Apple Team signing setup is present. `android/key.properties` is absent, so a signed release is not configured.

### Owner action required for Firebase/APNs (no secrets in chat)

1. Register a Firebase QA Android app with approved local ID `com.sabihahub.app` and the app currently reads Firebase app values from local build defines; see `docs-push-notifications-setup.md` (there is no Google Services plugin/config file in the repo).
2. Register a Firebase QA iOS app with approved local bundle ID `com.sabihahub.app` and place `GoogleService-Info.plist` locally at `ios/Runner/`. The current Dart code uses compile-time Firebase values rather than generated `firebase_options.dart`; follow the values documented in `docs-push-notifications-setup.md`.
3. In Apple Developer account, enable Push Notifications and Background Modes / Remote notifications; create an APNs `.p8` key and add the key, Key ID, and Team ID to Firebase Cloud Messaging. Do not send the key here. Apple Developer membership may involve fees; do not purchase/renew without owner approval.
4. Test on a QA Android device/emulator with Google Play services and a signed physical iPhone. No message should be sent until separate approval for a test to the owner-controlled device. Store server credentials only in QA Edge secrets after approval; never in Flutter/Git.

## Latest status — customer notification work — 2026-11-18

- QA project remains `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`). Customer marketing/in-app migration `20261118045400` and follow-up source file `20261118053000_customer_marketing_inbox_list_volatility` were applied to QA only; the QA migration inventory records the follow-up as version `20261118051622`. Read-only checks show the inbox list/read functions are `VOLATILE` as required by the session row-lock guard. Production project `cujfeqsuanwxobtupxaz`, the official website, and customer data were not accessed or changed in this work.
- No campaign or recipient rows were created. No FCM sender, marketing dispatcher, booking/service/loyalty customer dispatcher, or notification scheduler is deployed to QA. The customer Push and in-app campaign gates remain unset/closed. No email, SMS, WhatsApp, payment, or real customer message was sent.
- Flutter owner campaign authoring now includes active branch targeting and an explicit queue-now action; the customer inbox can list/read campaign notifications through session-bound RPCs and route only to offers/booking. The campaign dispatcher re-checks consent per channel and uses idempotent recipient rows. UI and local Edge contract tests passed; see the latest `PROJECT_HANDOFF.md` entry and `docs-push-notifications-setup.md` for exact coverage and gaps.
- Firebase Flutter packages/service code are present, but Firebase application config and APNs key are absent. No device delivery has been verified. Owner login was not used in this task. The existing QA-only `qa-password-recovery` Edge Function (`verify_jwt=false`) is a known unrelated leftover from the prior recovery investigation; it is not a customer-notification sender and was not changed here. Review/remove it separately before any broader staging exposure.
- The existing QA owner, cashier, customer, campaign UI, or browser role flows were not re-run or claimed successful. There are no customer campaign rows to inspect. Cloudflare/Pages deployment remains unavailable and no staging URL is published.

Next safe step: prepare a QA-only Firebase project/app configuration after the owner supplies/approves the platform identifiers and APNs setup, then test only with a dedicated owner-controlled device and recipient after an explicit approval to send. Before that, complete operational customer-event producers (booking/reminder, service/vehicle ready, loyalty-earned), secure campaign-image Storage upload, and live owner/staff RLS/browser checks when authorized.

## Current decision

This repository is a Flutter Web application; it has no Streamlit application entrypoint. Streamlit Community Cloud is therefore not the correct host for this product. Its private-app option is useful for Streamlit apps, but Community Cloud also limits a workspace to one private app. See the official [Streamlit sharing guide](https://docs.streamlit.io/deploy/streamlit-community-cloud/share-your-app).

Cloudflare Pages is the suitable static host to evaluate for Flutter Web. Pages supports static HTML assets and isolated preview deployments. Preview URLs are public by default, so Cloudflare Access must be configured before any URL is shared. Protect both preview URLs and the `*.pages.dev` hostname; Cloudflare documents them as separate access-policy steps. See [Pages preview deployments](https://developers.cloudflare.com/pages/configuration/preview-deployments/), [Pages static deployment](https://developers.cloudflare.com/pages/framework-guides/deploy-anything/), and [Access for pages.dev](https://developers.cloudflare.com/pages/platform/known-issues/).

## Fail-closed staging build

## Current QA project status (2026-11-17, updated)

A separate `sabiha-hub-qa` project (`aspijgoujajgyfgvdcav`, `https://aspijgoujajgyfgvdcav.supabase.co`) is active in the Sabiha Hub organization on the Free plan in `eu-central-1`. It was created within the confirmed Free quota without requesting a paid quote or upgrade. Its baseline and migrations come from the repository only; no production rows, credentials, or secrets were copied. The latest Supabase migration inventory confirms these additional QA-only migrations are applied: `20261117140715_harden_public_security_definer_privileges`, `20261117141047_harden_public_anonymous_sequence_privileges`, and `20261117143708_hourly_verified_service_completions`.

The QA security audit verified: all public tables have RLS enabled; public tables without policies remain closed by RLS; anonymous table DML grants are zero; anonymous public sequence grants are zero; and the targeted internal loyalty finalizers, Auth trigger handlers, and stock trigger function are not executable by `anon`. The local PGlite integration suite passed **64 scenarios** after aligning its simulated Supabase default ACLs. A temporary hosted role/RLS check also passed for customer isolation, owner catalog/staff access, and cashier shift access/denials; all fixtures were rolled back and persistent probes confirmed zero test Auth users, customers, business catalog rows, and shifts. An additional anonymous read/insert denial scenario passed and was rolled back.

This is not a completed login test. Supabase Auth requires email confirmation (`signup_enabled=true`, `email_autoconfirm=false`); no test email was sent and no Auth accounts were created. Actual password sign-in, PostgREST calls with real Auth-issued sessions, and browser role flows remain unverified. The `pg_cron` job is registered; a separately observed scheduled execution has not been proven. Eight remaining authenticated `SECURITY DEFINER` functions were inspected: their definitions require `auth.uid()`, scope their operations to the authenticated customer, and use a restricted `pg_catalog` search path with qualified object names. Keep them in the review queue for real-session role tests. The Advisor also reports informational findings in the private schema; do not describe the audit as finding-free.

The current local `build/staging_web` bundle was built successfully after the hourly completion update with the dedicated QA URL and QA publishable key only. Artifact inspection confirmed the QA URL is present, while the official site hostname and the production-comparison sentinel are absent; no literal service/secret key value is present. The publishable key is browser-visible by design and is not a secret. This is only a local build: it has not been uploaded, deployed, or tested in a browser against QA.

The hourly report now keeps billed invoice value grouped by invoice issue time and separately reports verified completed service visits by the actual service end event. It derives the visit count from private physical-service spans whose end is backed by a completion event; old work with no captured physical span is intentionally not inferred. Local database integration passed **65 scenarios**, including a new case where a completion is counted by its service-end hour with no invoice in that hour. The focused Flutter report/export tests passed (9 passed, 1 environment-only artifact test skipped), and analyzer passed for the affected Dart files. The QA migration was applied only after the local suite passed; read-only QA verification confirmed the field exists, the owner report RPC remains unavailable to `anon`, private spans retain RLS, and persistent QA Auth-user count remains zero.

No Cloudflare deployment credentials, Access policy, or authenticated browser session are available. No Cloudflare deployment has occurred and there is no staging URL to share. The official site `sabiha-auto.streamlit.app` remains unchanged. Cloudflare previews and `*.pages.dev` remain public unless Access is configured and verified; do not upload artifacts or share a Pages URL before testing unauthenticated denial for both surfaces.

`tools/build_staging_web.sh` builds to `build/staging_web` only. It requires:

- `STAGING_SUPABASE_URL`: the dedicated QA project's HTTPS URL.
- `STAGING_SUPABASE_PUBLISHABLE_KEY`: the QA publishable key or legacy anon key only.
- `PRODUCTION_SUPABASE_URL`: used only to assert the QA host differs; it is not passed to Flutter or written to the output.

The guard rejects the production host, non-Supabase URLs, insecure HTTP, malformed URLs, and service-role/secret keys. Temporary build defines are mode 0600 and deleted on exit. The final browser bundle necessarily contains the QA publishable key, as Supabase publishable/anon keys are intended for client use; it must be constrained by QA RLS and must never be a service key.

The normal/local build remains bound to loopback URLs. The staging build uses an explicit compile-time staging opt-in and fails closed otherwise. Online payments, reward spending, and external notification dispatch remain disabled by the server-side QA setup; this script does not enable or invoke any of them.

## Deployment gate

Do not upload `build/web` or the existing stale build output. A fresh QA-configured `build/staging_web` is available locally, but do not upload it until a separate QA project has usable isolated Auth accounts and tested role data. Before sharing any staging URL:

1. Verify the build used the dedicated QA URL and publishable key only.
2. Enable Cloudflare Access for both previews and `*.pages.dev`; verify an unauthenticated browser is denied.
3. Verify only approved reviewers can authenticate. Do not invite customers or reuse production customer/staff credentials.
4. Test all roles and core flows against QA, with card and cash simulation only; confirm online payment and external message dispatch are disabled.

Current blockers: confirmed no-cost QA Auth sign-in accounts/method are not yet available without sending real confirmation mail; Cloudflare deployment/Access credentials and policy are unavailable; and Android/iOS Firebase configuration is absent. Therefore no staging deployment has been made. The local migration files were generated with the free `npx supabase@latest` command; no local Supabase runtime was installed.

## Resume check — 2026-11-17 15:37 UTC

### QA facts confirmed read-only

- Project `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) is `ACTIVE_HEALTHY`; the Sabiha Hub organization plan is `free`. No project, paid resource, or upgrade was created during this check.
- The QA migration inventory includes `20261117145346_owner_branch_daily_closures`. Current QA counts: zero Auth users, zero staff profiles, zero catalog items, zero rows in the five owner/cashier tax configuration/review tables, and zero daily closes. One active branch is present. All enumerated public tables have RLS enabled. No production data was queried or changed.
- Daily close is integrated in the Flutter owner reports and server RPCs, not only a local mock: `prepare_branch_daily_close` locks and snapshots actual closed-and-approved `business_cashier_shifts`, `business_payment_events`, expense rows, and the authorized admin report. Owner approval is a distinct RPC; approved snapshots are immutable and corrections are append-only. Existing focused UI tests (6) and prior local DB scenarios (67) remain the recorded evidence; they were not rerun because no related code changed.
- No live Auth session, row-level flow, browser-to-QA session, populated daily close, or owner approval has been verified. Empty QA records prevent those claims.

### Exact steps required before protected Staging

1. In the Supabase dashboard, select only the QA project (`aspijgoujajgyfgvdcav`). Use a QA-only mailbox controlled by the owner to create and confirm a test owner account. Do not share its password or any secret key in chat. Creating an Auth user is not sufficient: because QA currently has no owner and no self-promotion path, a trusted QA administrator must bootstrap exactly one `public.staff_profiles` row for that confirmed Auth UUID with role `owner`; then use the owner UI to create the cashier employee. The customer test account can use normal signup with a test mailbox. Avoid production accounts. Supabase documents dashboard user administration and the email-confirmation behavior in [Auth users](https://supabase.com/docs/guides/auth/users) and [Auth signup](https://supabase.com/docs/reference/javascript/v1/auth-signup).
2. For each QA service/product that will be used in tax-sensitive checkout, provide the reviewed tax treatment and, where applicable, the ETA/EGS/GPC classification from the accountant/owner. The QA tax tables are empty. Do not assume the general VAT rate or invent a code; keep issuance and positive loyalty checkout blocked until a valid test fixture is reviewed.
3. Sign in to the free Cloudflare account in this environment using `npx wrangler login` (or connect the Cloudflare account through the dashboard without placing tokens in chat). Select/create a Pages project on Free, then configure Access on both preview deployments and the `*.pages.dev` hostname. Cloudflare documents that preview deployments are public by default and that protecting the preview URLs does not, by itself, protect `*.pages.dev`; follow its [preview deployment guide](https://developers.cloudflare.com/pages/configuration/preview-deployments/) and [pages.dev Access steps](https://developers.cloudflare.com/pages/platform/known-issues/).
4. Only after those steps, build with QA URL/public key, test owner/cashier/customer browser sessions, and verify unauthenticated denial on both surfaces. Deploy only the private staging artifact after these checks; never alter `sabiha-auto.streamlit.app`.

The current local build remains QA-targeted and unpublished. Its `index.html` timestamp is 2026-11-17 19:15 +04; the daily-close source timestamp is 19:14 +04, and no application code changed during this resume check, so no rebuild was needed. `wrangler` is not installed/available as a command, Cloudflare account variables are absent, and no browser denial test or Staging URL exists. No QA account, tax setting, campaign, payment, or notification was created/sent during this resume check.

## Cloudflare account connection — 2026-11-17

Cloudflare documentation currently lists Pages Free limits of 500 builds/month, one concurrent build, and up to 20,000 files per site. Cloudflare Access advertises a $0 Free plan for teams under 50 users. The planned deployment uses static Flutter assets only; do not enable Functions, R2, or any add-on. See [Pages Free limits](https://developers.cloudflare.com/pages/platform/limits/) and [Access pricing](https://www.cloudflare.com/sase/products/access/).

An interactive Wrangler OAuth login completed but presented a broad scope set unrelated to this deployment. It was not used; `npx --yes wrangler logout` was run and a following `whoami` confirmed the local session is unauthenticated. Cloudflare's Wrangler docs state logout invalidates the OAuth token and removes stored credentials. No Cloudflare project, deployment, GitHub connection, or Access policy was created.

### Minimal credential step

To continue programmatically without connecting any GitHub repository, create a **Custom API Token** in Cloudflare Dashboard named `sabiha-qa-pages-access` with only these permission groups, both restricted to the single Cloudflare account that will host QA:

- `Cloudflare Pages: Edit`
- `Access: Apps and Policies: Edit`

Do not include User, Zone, Workers, AI, Queues, or repository permissions. Keep the token out of chat and out of the repository; store it in macOS Keychain or a user-readable-only local secret file outside the checkout, then report that it is available locally. Supply the account ID separately; it is not a secret. Cloudflare documents Pages token requirements in [Pages API setup](https://developers.cloudflare.com/pages/configuration/api/) and Access application permissions in [Access API](https://developers.cloudflare.com/api/resources/zero_trust/subresources/access/subresources/applications/methods/create/).

After credentials are available, create a separate Pages project using Direct Upload (no GitHub integration), set the owner-only Access allowlist for both preview deployments and `*.pages.dev` **before uploading**, then deploy only `build/staging_web`. Verify unauthenticated denial on both host surfaces before sharing the URL. Pages previews are public by default, and the preview Access setting does not independently protect `*.pages.dev`; follow [preview deployment protection](https://developers.cloudflare.com/pages/configuration/preview-deployments/) and [pages.dev Access setup](https://developers.cloudflare.com/pages/platform/known-issues/).

### Local token supplied — 2026-11-17

The user stored the Cloudflare API token in macOS Keychain with service `sabiha-hub-staging-only`, account `sabiha-hub`. It was read into a shell variable only and tested with Cloudflare's `/user/tokens/verify` endpoint. The sanitized result was `success=true`, `status=active`, expiration `2026-11-24T19:59:59Z`. The value was never printed, added to the repository, or passed as a command-line argument.

Permission-scoped Pages/Access endpoints have not yet been queried because the Cloudflare Account ID has not been supplied. Request only that non-secret ID; then test `GET /accounts/{account_id}/pages/projects` and `GET /accounts/{account_id}/access/apps`, emitting only HTTP/success status and no response bodies. No project, policy, or deployment has been created. No GitHub repository was connected.

## QA owner account — 2026-11-17 15:45 UTC

The project owner confirmed that the only QA Auth account is theirs and that its email is confirmed. A guarded, QA-only bootstrap created one active row in `public.staff_profiles` using the application's established role model: role `owner`, display name `QA Owner`, and empty extra permissions. The bootstrap required exactly one confirmed Auth user and zero existing staff profiles, and recorded one `bootstrap_qa_owner` event in `business_audit_log`. Post-write metadata confirms one active owner, confirmed Auth email, and the audit record. No email, UUID, password, or key is included here. The Auth password and Auth row were not changed.

RLS on `staff_profiles` remains enabled; read policies allow an authenticated user to read their own profile and allow owner/manager to read the staff directory. There is no client-side/self-service role promotion policy. Supabase Auth reports a prior sign-in timestamp for this user, but no authenticated Flutter browser session was available in this turn, so the owner dashboard and its RPCs have not yet been tested end-to-end.

Current QA state after bootstrap: one confirmed owner account; no cashier profile, customer account, catalog items, tax classifications, or daily-close records. The next user step is to authenticate Cloudflare on this device with `npx wrangler login`, enable Access for both Pages preview deployments and `*.pages.dev`, and allow only the owner's email. Once the access wall is verified, build/deploy only the QA artifact and sign in using the owner's existing credentials. Do not share the password or any token. Cloudflare states Pages previews are public by default and the preview policy does not protect the `*.pages.dev` hostname by itself; see [preview deployments](https://developers.cloudflare.com/pages/configuration/preview-deployments/) and [protecting pages.dev](https://developers.cloudflare.com/pages/platform/known-issues/).

### Owner permission check

Using the confirmed QA account's current Auth session metadata inside a read-only transaction, then switching to the `authenticated` database role, the test returned `active_staff_role=owner`, `has_live_invoice_session=true`, and permission to call `get_branch_daily_close` for an empty day. The transaction was rolled back and created no business rows. A preceding attempt without a session ID was rejected by the live-session guard, as intended. This validates server role/RPC authorization against an actual live QA session record, but it is not an end-to-end Flutter or HTTP login test. No credentials were requested or changed; the owner should use their existing password when the protected staging URL is ready.

## Pause checkpoint — 2026-11-17 14:56 UTC

- Work was paused at the user's request. The last local PGlite database suite completed successfully with **67 scenarios** (`work/runtime/daily-close-integration.log`). No tests or builds are running.
- Local-only daily-close migration `supabase/migrations/20261117150000_owner_branch_daily_closures.sql` is present and covered by the local integration suite. It has **not** been applied to QA. Its RLS and real authenticated role behavior still need review and tests before application. A Flutter daily-close UI does not exist yet.
- The latest `build/staging_web` predates this daily-close migration/source work. No Pages upload or deployment occurred. Cloudflare Access is still unavailable, so no public preview should be uploaded or shared.
- Git HEAD remains `674e655c237e46f38cb53c908b2469cf6eb82910`; existing modifications/untracked files were preserved. No production database/site was changed. No real payment or notification was sent.
- Restore point: `work/checkpoints/owner-daily-close-paused-20261117T1456Z/`; checksum manifest is `SHA256SUMS.txt`. To resume: review and test the local daily-close migration and access controls, then proceed to QA only if the local review passes. Do not repeat the 67 passing scenarios unless related inputs change.

## Resume status — 2026-11-17

The handoff's previous statement that the daily-close migration was not on QA was stale. The current Supabase migration inventory lists `20261117145346_owner_branch_daily_closures`. Read-only metadata checks confirm both private tables exist with RLS enabled, zero direct grants/policies for API roles, and four authenticated RPC wrappers that are not executable by `anon`; both tables are empty and QA has zero Auth users. The organization remains on the Free plan. The branch timezone is `Africa/Cairo`.

The owner-facing Flutter daily-close screen is now implemented and connected to the guarded RPCs. Five focused widget tests passed (Arabic/English, cashier access denial, expired session, separate prepare/approve actions, and idempotent retry). `flutter analyze` and `git diff --check` passed for changed files. The existing 67-scenario database suite was not rerun. A fresh QA-only `build/staging_web` completed locally and artifact inspection confirmed QA URL present, production project URL absent, no literal secret key, and the close screen included. The artifact has not been uploaded.

The four recent local migration filenames now use the version numbers registered in QA (`20261117140715`, `20261117141047`, `20261117143708`, `20261117145346`) to prevent a future QA CLI sync from attempting duplicate DDL; SQL contents were not changed by the rename. Actual owner/cashier/customer login remains untested because there are no QA Auth users and email confirmation requires a QA mailbox or an administrator-provisioned user. No Auth records were inserted directly and no email was sent.

Private staging remains blocked: `wrangler` and Cloudflare account credentials are unavailable, so Pages/Access cannot be configured or verified. Do not upload or share a Pages artifact. No production project, official site, real payment, or customer notification was changed or activated.

Next: obtain a QA-only Auth provisioning route and a Cloudflare Access-enabled account session, test real role sessions, then verify daily-close prepare/owner-approve/correction via authenticated QA sessions. Continue local notification/loyalty/AI work while these external prerequisites are unavailable.

Latest continuation update (2026-11-17 15:18 UTC): the daily-close page now also presents the hourly breakdown, recorded commissions, pre-discount sales, and net sales before tax. Six targeted widget cases pass, including 390px mobile and 1440px desktop widths; analyzer and diff checks are clean. A fresh local QA Web build was artifact-checked after the UI change, with QA endpoint present and production endpoint/secret-format value absent. QA has zero catalog rows, so there is no approved test item for a positive loyalty redemption. No upload occurred. `wrangler`, Cloudflare account ID, and API token are unavailable; QA Auth remains empty and confirmed-email provisioning is unavailable. No private URL can safely be supplied yet.

### Pause checkpoint: `qa-security-audit-paused-20261117T134138Z`

- Local PGlite integration suite: 64 scenarios passed, including checks that anonymous clients cannot directly mutate public tables or invoke internal loyalty money RPCs, and that future public tables/functions default closed to `anon`/`PUBLIC` execution. Latest final log: `work/runtime/qa-sequence-security-local.log`.
- Several intermediate test attempts failed during harness alignment (trigger-only function absent in PGlite, then a default-ACL emulation/assertion mismatch); the harness was corrected and the final complete run passed. No failed SQL migration is currently running.
- At that checkpoint the QA-only corrective migration was prepared locally but not yet applied. It has since been applied to QA, along with the separate sequence-privilege migration listed above. The original Supabase project and production data/schema were not changed.
- No local tests, builds, HTTP servers, Flutter processes, or migration processes remain running. `git diff --check` was clean at checkpoint time. All work remains uncommitted in the current worktree; no commit, push, deploy, real payment, or push send occurred.

### Account scope check and Access activation prerequisite — 2026-11-17

The user supplied Cloudflare Account ID `96a8170ab02d9cd371a1dedb1090cd0a`. Using the API token from macOS Keychain, read-only checks returned:

- Pages projects: HTTP 200, successful response, zero existing projects.
- Access apps: Cloudflare error `access.api.error.not_enabled` (code 9999), explicitly requiring Access to be enabled in the Cloudflare Dashboard. This is an account setup prerequisite; no Access app or policy exists yet.

Do not upload the staging build. The owner must enable **Zero Trust → Access controls → Applications → Enable Access**, selecting **Free / $0 only**. If the dashboard presents any charge, paid upgrade, or required payment authorization, stop. Once enabled, recheck the Access API, then create an owner-only policy protecting both previews and the `*.pages.dev` hostname. Test unauthenticated denial before uploading `build/staging_web`. Ask for the owner's QA sign-in email only when the policy is ready to be created; never request passwords or tokens in chat.

No Pages project/deployment, Access app/policy, billing action, production change, Supabase change, GitHub connection, or real notification/payment occurred. The QA artifact remains local and unchanged.

### No-card protected preview option — 2026-11-17

Cloudflare Zero Trust activation is **not** proceeding because its dashboard requires a payment method and the owner declined adding one. No card was added and no paid plan was enabled.

A free, temporary alternative was verified before serving the Sabiha Hub build: Cloudflare Quick Tunnel does not require a Cloudflare account/domain and supports `--allowed-mail` to require a one-time email PIN. Official documentation: [Quick Tunnels](https://developers.cloudflare.com/tunnel/get-started/quick-tunnels/). A smoke test used an empty local HTML page on `127.0.0.1:8765`, not the app or any QA data. `cloudflared` v2026.11.1 was downloaded to `/tmp` and its SHA-256 matched the published release digest. The allowed-mail option was recognized; startup stated the tunnel was protected with One-Time PIN, and an anonymous request received HTTP 302 to `login.trycloudflare.com/authorize`. No user entered an email/PIN, no email was sent, and no Sabiha Hub content was exposed. The tunnel and local HTTP server were stopped afterward.

This proves a temporary authenticated preview path is available without payment. It is not permanent hosting: its random hostname changes each run, it has no uptime guarantee, and the tunnel must remain running. Quick Tunnels also do not support SSE; verify Realtime behavior separately or use polling for review if needed. No app deployment or upload has happened.

Before serving `build/staging_web`, obtain the owner's own email address for the single `--allowed-mail` entry, or remain on localhost. Do not use a wildcard/domain-wide allowlist. Then serve the QA-only build on loopback, start the protected tunnel, confirm unauthenticated redirect before sharing the URL, and stop both processes when the review session ends. No Cloudflare API token is needed for this method.

### Protected QA preview actually running — 2026-11-17

Because Zero Trust checkout required a payment method, it remains disabled. A no-account/no-card Cloudflare Quick Tunnel is running with one owner-supplied email in `--allowed-mail`, forwarding only to `http://127.0.0.1:8766` serving `build/staging_web`. No Cloudflare API token is used by this tunnel. The temporary host was shared in the current conversation only; it changes/stops with the process and is intentionally not recorded as a stable project URL.

Security checks before sharing the link:

- Quick Tunnel startup explicitly reported a protected One-Time PIN tunnel.
- Anonymous requests to `/`, `/main.dart.js`, `/owner`, `/cashier`, and `/rest/v1/staff_profiles` each returned HTTP 302 to `login.trycloudflare.com/authorize`; no Flutter asset or route was returned unauthenticated.
- The local build has QA Supabase URL/publishable anon key only. On the QA project, 24 sensitive public tables had RLS enabled and zero anon/public policies. Direct anonymous REST reads returned 0 visible rows for `customers`, `vehicles`, and `staff_profiles` (the owner profile exists but remained invisible); `business_loyalty_balances` returned 401. Anonymous invocation of owner daily-close RPC returned 401, and PostgreSQL reports `anon` cannot execute that RPC.
- Browser visual render was captured after Flutter/CanvasKit finished loading: Arabic and English public page at 1440×1000 desktop and 390×844 CSS px mobile. The first automated screenshot was captured before renderer load and appeared white; after waiting, the real rendered UI appeared. That early screenshot was not treated as a product failure.

Still pending by design: the owner must complete the email PIN step in the opened browser, then sign into the QA owner account (password entered privately by the owner) so the authenticated owner dashboard and staff/cashier/customer views can be tested. Do not ask the owner to send a password. No payment, notification, DB write, production change, or official-site change occurred. The tunnel and loopback server remain active for this review; stop them when the user says the session is finished. Quick Tunnels do not support SSE, so live Realtime claims remain untested through this channel.

### Current temporary link refreshed — 2026-11-17

A final liveness check found the earlier Quick Tunnel had stopped (HTTP 530), so that URL is retired. A fresh single-recipient tunnel was started and its connection registered. Anonymous checks were rerun: `/`, `/main.dart.js`, `/owner`, `/cashier`, and `/rest/v1/staff_profiles` all returned HTTP 302 to the email-auth gate; loopback origin remained HTTP 200. The new random URL was shared in the current conversation and opened in the browser; use that latest message link only. Do not record the hostname here because it is temporary. Owner must complete email PIN and privately sign into QA; owner dashboard is not yet verified.

### White-page report triage — 2026-11-17

The local diagnostic origin responds HTTP 200; an unauthenticated request to the temporary tunnel still gets HTTP 302 to the One-Time PIN gate. The in-app browser and the newly opened Chrome tab had not made any request to the local origin at the time of inspection (diagnostic log empty), so Flutter JS/assets had not yet been requested in that session. Cloudflare's email/PIN login HTML itself returned successfully; no evidence yet of an app JavaScript/resource error in the user's session.

The permitted next step is for the owner to complete the one-time email PIN in the opened Chrome tab. The local-only diagnostic server will log sanitized runtime/resource categories and Flutter startup state, without page text or credentials. Then confirm Flutter asset requests/rendering, and open the staff footer login for the user to enter QA credentials privately. Do not declare the white page fixed until the authenticated browser actually renders the app. Existing local Chrome evidence showed the same QA build renders after CanvasKit initialization; app source/build remain unchanged. The tunnel and diagnostic origin remain protected/running, and anonymous route tests still redirect.


### White-page follow-up — 2026-11-17 21:30 Asia/Dubai

- Confirmed in the active Chrome tab that the browser is still at the Cloudflare Quick Tunnel one-time email-code screen (`Sign in · Cloudflare Access`), not at the Flutter app. The owner has not entered the gate code in this browser session yet, so no authenticated Flutter browser test is possible yet. No owner password was requested or captured.
- Rechecked unauthenticated access to `/`, `/flutter_bootstrap.js`, `/main.dart.js`, `/assets/AssetManifest.bin`, `/owner`, `/cashier`, `/rest/v1/staff_profiles`, and `/__diag`: all returned HTTP 302 to the email-auth gate. No unauthenticated route exposed application assets or data.
- Verified local staging build contains `index.html`, `flutter_bootstrap.js`, `main.dart.js` (7,349,551 bytes), `flutter.js`, `assets/AssetManifest.bin`, `assets/FontManifest.json`, `favicon.png`, and CanvasKit. Local root and the temporary diagnostic script return HTTP 200. These are local artifact checks, not proof of the tunnel browser render.
- The loopback diagnostic server and one-recipient Quick Tunnel remain running; diagnostics report only sanitized resource/runtime categories and renderer state. No changes were made to Flutter source, QA or production data, the official website, payments, or notifications.
- Next step: in the already-open Chrome tab, complete the emailed one-time code. After it returns to the staging URL, verify the browser requests bootstrap/main/assets, read sanitized diagnostics, confirm visible Flutter render, then navigate from the public page footer to Staff Sign In for the owner to enter QA credentials privately. Do not mark preview fixed until that render is observed.


### White-page diagnosis and local preview fallback — 2026-11-17 21:45 Asia/Dubai

- The local origin had stopped during the temporary diagnostic-server restart while Cloudflare Quick Tunnel still pointed to port 8766. This made the tunnel origin unavailable during that interval. The local server was restarted in a persistent foreground session; it is currently listening on `127.0.0.1:8766`.
- Anonymous tunnel requests were still redirected to the Cloudflare email gate (HTTP 302) for the app, Flutter assets, staff/cashier routes, and QA staff REST path. No access rule was disabled.
- On a previously authenticated tunnel page, the browser-side resource snapshot showed a stalled Flutter startup: bootstrap/CanvasKit appeared, but a snapshot had `flutterView=0`, `canvasCount=0`, `manifest.json` response status 0, and no captured runtime/console error. A subsequent navigation returned Chrome to the Cloudflare sign-in screen, so this temporary PIN gate did not provide a stable browser session for a reliable remote render. No further sign-in attempts were made; the Quick Tunnel process was stopped and no external link is being offered.
- Compared the same `build/staging_web` artifact locally in Chrome on `http://127.0.0.1:8766/`: Flutter reached `flutterView=1`, CanvasKit canvas `2880×1424`, WebGL available, zero captured console/runtime errors. `main.dart.js` (7,349,551 bytes), manifest, fonts, SH logo and landing-page images returned HTTP 200. This confirms the QA Flutter build renders locally; the prior local screenshot also showed the app after CanvasKit initialization.
- Direct Chrome DevTools UI automation was blocked by macOS (`System Events` denied synthetic keystrokes; Chrome AppleScript JS execution is disabled). The sanitized in-page performance/error instrumentation was used instead. Its observer was corrected to avoid observing its own diagnostic POSTs; it reports only resource paths/statuses, renderer state and error categories, not page content, cookies, or credentials.
- Current safe review method: open `http://127.0.0.1:8766/` on this Mac. The local server is loopback-only and serves the QA build. Do not use the old Quick Tunnel link; the tunnel is stopped. Owner login has not been tested in this local session.
- No Flutter source, Supabase QA/production data, official site, payments, notifications, or paid services were changed.

- QA isolation rechecked in the local staging artifact by inspecting embedded Supabase hostnames only: the build contains `aspijgoujajgyfgvdcav.supabase.co` and no production Supabase hostname. No key values were printed.

### Staff admin notification center — QA only — 2026-11-18

- Applied QA migrations `20261118035759_owner_admin_notification_center` and `20261118040138_admin_notification_bounds_and_order_copy`; the same versioned files are in `supabase/migrations/`. No production project was accessed.
- The durable private inbox has nine owner-controlled categories and default owner-only visibility. Categories cover booking create/status, cashier order/payment review, inventory quantity reaching zero, expense creation, document expiry alert, complaint create/status, service review, recruitment submission, payroll approval and compensation adjustments. No PII, complaint/review text, monetary amount, password, or source payload is displayed or transported; the client receives fixed bilingual templates.
- Recipient scope is checked at read time against the current active staff session, current staff role, role/category settings, branch membership, and explicit cashier permission. All event/settings/receipt tables have RLS and no direct authenticated/anon table grants. `anon` cannot execute the public RPCs. Every category retains owner visibility when enabled. Staff cannot load settings.
- Internal events are append-only; owner setting changes are versioned and audited; read requests are idempotent; duplicate source revisions are ignored. Triggers are transaction-local only. No outbound delivery, push token, FCM/APNs, campaign dispatcher, email, SMS, WhatsApp, or external schedule is activated.
- QA verification returned: 9 categories, all default owner-only; all five private tables have RLS enabled; direct table access denied; anonymous RPC execution denied; 11 source triggers installed; 0 persisted events. A rollback-only SQL test exercised the event helper twice with the same source and left 0 fixture rows.
- Supabase security advisor reports `RLS enabled no policy` informational findings for these five private tables; this is intentional because API grants are revoked and only guard-checked RPCs access them. It is not evidence of a direct access path.
- `flutter test test/admin_notification_center_test.dart`: 3 passed; Arabic notice/read state at 390×844; owner setting UI at 1440×900; non-owner does not see owner settings. `flutter analyze` on the screen, dashboard integration and test: clean. Both SQL files passed PostgreSQL grammar parsing and were applied successfully to QA.
- Real positive Owner save/read and staff/branch boundary tests are pending the user's private owner login and actual QA staff identities. The login issue was not touched. QA currently has no notification events, so production-triggered business flows remain unproven end to end.
- The Sabiha AI surface remains a free bounded evidence-template assistant with nine supported questions. It is not general natural-language AI; loyalty/offers, documents, complaints, purchasing and per-employee analytics are still gaps. QA counts remain insufficient for actual-profit, trend, forecast, or marketing-attribution claims. No fabricated figures were added.
- Temporary implementation failure: first QA migration attempt rejected PostgreSQL `NOT <@` syntax and rolled back (catalog check confirmed no partial objects). The corrected migration was then applied, and the follow-up migration added strict null input bounds and a separate cashier-order template. Both versions are present in QA migration history.

### Sabiha AI and notifications QA checkpoint — 2026-11-18

- The QA Supabase project remains `aspijgoujajgyfgvdcav` (`ACTIVE_HEALTHY`). Read-only checks confirmed `get_owner_business_insights(date,date)` exists, `authenticated` can execute the guarded RPC, and `anon` cannot. Current QA counts are zero for recent invoices, expenses, bookings, and active catalog rows; no synthetic figures were introduced.
- Updated the owner evidence advisor's default browser CORS origins to exactly `http://127.0.0.1:8790` and `http://localhost:8790` when no explicit allowlist is configured. No wildcard. Deployed `owner-evidence-advisor` to QA only, version 1 with `verify_jwt=true`.
- Live HTTP checks: local-origin preflight 204; untrusted-origin preflight 403; unauthenticated POST 401. This is an authorization/transport check only; no owner credentials were used and no positive owner answer was fetched. The authenticated owner test waits for the user's own login tomorrow.
- `npx --yes deno test supabase/functions/tests/owner_evidence_advisor_test.ts`: 10 passed, 0 failed, including exact-origin CORS and no paid-provider calls.
- Notification inventory: marketing campaign drafts/scheduling UI and the recovery-only in-app inbox exist. The durable inbox schema currently allows only visit-recovery events for customers/owner pool. Business-wide employee/cashier operational notification categories, owner category settings, and their authorized event producers are still missing. Legacy `business_notifications` remains closed to app roles. No order/document/marketing Edge dispatcher is deployed to QA; FCM secrets/scheduling are not configured. No push, SMS, WhatsApp, or customer campaign was sent.
- Existing source-inventory checkpoint (before this change): `work/checkpoints/ai-notifications-before-20261118T025231Z/`, with SHA-256 manifest. No change to production, official site, payments, customer records, Auth account, or Auth password. No deploy to a site. All repository changes remain uncommitted.
- Resume: after the owner independently signs in, test one Arabic and one English question in the existing owner evidence UI against QA. Then implement a separate, role-scoped durable staff notification center with owner-configurable category switches and idempotent triggers; use isolated test data and do not enable external delivery. Preserve the explicit gaps: free templates are not general AI, forecast/actual profit/marketing attribution require sufficient real data, and notification operations are not complete.


### QA owner sign-in investigation — 2026-11-17 22:00 Asia/Dubai

- Scope was read-only on project `aspijgoujajgyfgvdcav` (`sabiha-hub-qa`, ACTIVE_HEALTHY). No production project was queried or changed.
- The QA build points to `https://aspijgoujajgyfgvdcav.supabase.co`; its embedded legacy anon key matched the active legacy anon key returned for this same QA project (values were not printed).
- QA Auth settings endpoint accepted the QA key (HTTP 200): email provider enabled, signup not disabled, auto-confirm off. The existing owner is already confirmed, so confirmation settings do not block this account.
- Exactly one QA owner profile was found: role `owner`, active, linked to an existing Auth UUID (masked `112ad89b…db06`), confirmed, not deleted, not banned. Its masked Auth email is `al***a6@gmail.com`; it does not match the previously supplied Cloudflare-access email. Do not use the Cloudflare allowlist address as the app login unless it exactly matches the Auth user email. No account was created, deleted, edited, or reset.
- Auth logs for the inspected two-hour window contained six `400 invalid_credentials` password-grant failures, but identifiers were deliberately excluded, so they cannot be attributed to this specific owner row. A prior successful sign-in is recorded for the owner, at 2026-11-17 17:23 UTC. Auth does not expose password values for comparison.
- The staff-login screen has no password-recovery control. The existing customer sign-in flow does include “Forgot password?” and a 3-step recovery flow (`resetPasswordForEmail` → recovery OTP → `updateUser` → sign out). Owner can use that flow with the exact email displayed on the existing QA Auth user, set the password privately, then use the same email/password on Staff Sign In. This updates the existing Auth identity and preserves its UUID and `staff_profiles.role`; no new account is created. No recovery email was sent by Codex.
- Current evidence points first to an email/account mismatch or a password not actually applied to this existing Auth user; it does not indicate a wrong Supabase project, missing owner role, unconfirmed account, deleted account, or ban.


### Owner password reset prepared — QA only — 2026-11-17 22:10 Asia/Dubai

- Rechecked QA project `aspijgoujajgyfgvdcav` (ACTIVE_HEALTHY) read-only. Existing owner Auth account remains confirmed, active, not banned/deleted; masked UUID `112ad89b…db06` still links to the active `staff_profiles` row with `role=owner`. No password, Auth row, profile, or permission was changed; no email was sent by Codex.
- The existing Flutter app contains a self-service recovery flow on the customer sign-in screen: “Forgot password?” → request recovery code → verify `OtpType.recovery` → enter/confirm new password through an obscured form → `updateUser` → sign out. This updates the current Auth user and preserves the same UUID and staff role. The staff sign-in screen itself has no reset link, so enter through customer sign-in to start recovery, then return to Staff Sign In.
- Account identifier for the owner to verify privately in Supabase QA Auth > Users: masked email `al***a6@gmail.com`, masked UUID above. Do not use the Cloudflare Access email unless it is the same full Auth email.
- Next: owner initiates recovery using the exact email on that Auth row and enters the recovery code/new password only on the local QA app. After the owner reports completion, sign in through Staff Sign In and confirm the Owner dashboard; never request or capture the password/recovery code.

### Owner evidence metrics expansion — QA only — 2026-11-18

- Applied migration `20261118041625_owner_operational_ai_evidence_metrics` to QA only. It extends the existing owner-guarded evidence RPC with card-terminal net collections; order-linked loyalty movements; coupon redemption count; active-flag offers; complaint count; company-wide expiry count; and pending recruitment count. No identities, complaint text, staff-level rows or customer details are returned.
- Function catalog verification: `SECURITY DEFINER`, fixed search path, authenticated execute allowed, anon execute denied, active-owner check present, 366-day input bound present, active-default-branch requirement present. The current UI remains bounded to the active default branch, except document counts which are explicitly company-wide.
- Deployed Edge `owner-evidence-advisor` QA version 3 with JWT verification still required. Anonymous POST returned 401; permitted localhost preflight returned 204; untrusted origin preflight returned 403.
- Added matching fact/topic validation to Flutter and Edge, plus curated Arabic/English phrasing variants for card collections, loyalty/coupons, complaints, document expiry and recruiting. Unknown questions are not answered. No paid provider is used; actual-profit, fee, causal attribution and forecast claims remain unavailable.
- Actual QA aggregate counts for the previous 30 days: 0 active invoices, 0 payment events, 0 expenses, 0 bookings, 0 complaints, 0 recruitment applications. This supports no trend or profit claim.
- Tests: Flutter targeted suite 29 passed; Flutter analyze clean for six touched files; Deno evidence/advisor suite 26 passed; SQL parse, fixture JSON and whitespace checks passed. UI widget coverage includes Arabic/English at 390px/1440px and notification settings via a fake UI gateway. It does not prove a live owner session or actual branch-scoped staff token.
- Remaining verification: the Owner must sign in privately to QA for live evidence/settings tests. Actual employee/cashier role and branch isolation, actual source-event flow, browser/device login, push delivery and FCM remain pending. No external notifications were sent, no production change or site deployment occurred, and no paid service was enabled.

### Latest QA evidence expansion — 2026-11-18 08:37 Asia/Dubai

- QA migration `20261118043609_owner_ai_quality_purchase_metrics` adds only aggregate `quality_pass_rate` and received purchase costs to the guarded owner evidence response. The quality metric is null with zero checks; purchase totals only represent received records and are not recommendations. The response still excludes identities and free-text details.
- Live catalog check: the migration is recorded; authenticated can execute the guarded RPC, anon cannot; both new metric keys and the active-owner guard are present. Edge function `owner-evidence-advisor` is QA version 4 with JWT verification enabled.
- Live HTTP authorization checks: unauthenticated POST 401, exact QA-local CORS preflight 204, foreign-origin preflight 403.
- Recent QA source counts: 0 active invoices, 0 payment events, 0 expenses, 0 bookings, 0 complaints, 0 service quality checks, 0 received purchase orders. No synthetic records were written; operational conclusions remain unavailable.
- Tests: targeted Flutter tests passed (29); analyze clean (6 changed files); Deno tests 26/26 passed; SQL parse, fixture JSON and diff whitespace checks passed.
- Still pending: private Owner sign-in and authenticated live response; actual cashier/employee branch-boundary checks; live notification trigger coverage and FCM/device delivery. Owner sign-in remains deferred by request. No production changes, publication, external notifications, payments, or paid service use.
- Notification status reconciliation: QA catalog inspection confirms 11 installed source triggers (bookings, cashier orders/postings, zero-stock movements, expenses, document alerts, complaints, reviews, recruitment, payroll approvals/adjustments) and nine configured categories. Persisted event count remains 0; therefore no live durable source-to-inbox delivery is claimed. RLS is enabled and direct `authenticated`/`anon` reads of the private event table are denied.

### Public Careers entry and anonymous application QA — 2026-11-18

- Added a distinct Careers item to the public side drawer and desktop public navigation, plus a prominent homepage “Join the Sabiha Hub Team” CTA. Both navigate to `/careers`. Staff sign-in stays in the public footer; Careers is not linked from the staff-login screen.
- Existing public recruitment flow remains account-free. Published vacancies are read through the public `jobs` action; the application form accepts name plus email or phone, and optional CV remains optional and private/quarantined.
- QA verified anon can call the public recruitment RPC and read published jobs (currently none). A temporary vacancy and synthetic application were inserted and submitted as anon inside a rollback-only QA transaction; submission returned `received`, and post-rollback counts for the vacancy, applicant, and notifications were all zero. Anonymous `owner_read` was rejected. No CV was uploaded.
- Targeted Flutter tests: 18 passed across Arabic mobile and English desktop, CTA/sidebar/desktop navigation/footer, account-free application, optional CV upload/retry. Analyze clean for five files.
- No publication or production write. A real QA vacancy must be published by the Owner before its customer-visible details can be verified live; the Owner login remains deferred.
## Samsung QA device-only FCM test — 2026-11-18

- New installable versionCode 2 ARM64 Debug APK: `build/staging/android/sabiha-hub-qa-android-arm64-debug.apk`, 121,458,487 bytes; SHA-256 `f808f0bd5d2e30f1925d7f86362243d8cd9cc53465ab481121190649123dcfbe`.
- A Debug+staging-only tool is accessible from Customer Sign In. It requests permission and fetches/copies this installation's FCM token locally, with no Supabase write or account link. It has no send control. The Android owner reports a previous QA build installed and notifications permitted; the v2 package is not yet installed/verified by this workspace.
- Four focused Flutter tests pass; analyzer clean; versionCode/package, QA-only host, Firebase services/resources, Android notification permission, and signature verified.
- QA policy read-check confirms token/preferences RLS are bound to the current `auth.uid()`. There is one QA Auth/profile identity, which is the active owner/staff, and no Push registration. Do not use it as a customer test. Account-free FCM transport can be tested from the local token; account-to-token binding still requires a separate QA customer identity.
- No Android device is attached to the Mac, and no FCM test message was sent. No server sender exists. The user can paste the locally copied token into Firebase Console's single-device test flow only after explicitly approving the send. Do not share the token in chat.


## Flutter QA auth/navigation and app icon — 2026-11-18

- Flutter QA now uses server-validated customer session gating for customer-only routes and vehicle mutations. Public home/services/catalog/offers/shop/careers remain accessible without login. Staff sessions do not become customer sessions. Customer UUID must match its Supabase customer profile; vehicle operations additionally rely on QA RLS ownership checks.
- RLS was inspected read-only in the isolated QA project: customer and vehicle RLS are enabled and scoped to `auth.uid()`. No schema/policy changes were made in this task.
- The exact user-provided icon reference is applied to Android legacy/adaptive launcher resources and all iOS AppIcon sizes. Application ID and iOS bundle ID remain `com.sabihahub.app`.
- QA artifacts: Web release build succeeded; iOS simulator no-codesign build succeeded; ARM64 debug APK succeeded at `../build/staging/android/sabiha-hub-qa-android-arm64-debug-v2.apk` (versionCode 2002). SHA-256 `0954de91a74da555e8232799bc4f2b38a7ddb50d6afe471d863682dfd052372d`. Same application id and debug signing certificate as the previous QA APK; no uninstall should be needed.
- Focused auth/navigation/widget tests: 25 passed; targeted analyzer clean. Full Flutter suite: 770 passed, 13 skipped, 13 failed in unrelated report/offline/cashier/loyalty suites; one initial welcome UI issue subsequently passed focused tests; full suite has not been rerun after that small fix.
- Hardware validation remains pending: Samsung was not attached to this Mac. iOS simulator install stalled (build passed; runtime not verified). Install/launch and run guest/session-expiry/logout/vehicle ownership scenarios on the Samsung; test iPhone only with appropriate signing/device configuration.
- No production/site changes, no Supabase QA writes, no payment, no real push, and no account/password changes.

### Language switching, customer notification preferences, and QA build — 2026-11-18

- Fixed the deactivated-ancestor crash by routing language changes through the app-level controller rather than searching for app state with a page/drawer `BuildContext`. The controller guards delayed preference work after disposal. Added regression coverage for repeated Arabic/English changes, preference persistence, stale async reads, and disposed state.
- Fixed the separate web booking-login intent regression found by the Chrome navigation suite: guests who choose booking are routed through `/login` and the intended booking is retained for successful authentication.
- Added first-run notification education and a permission request for supported native platforms, real permission-status display, OS-settings handoff after denial, separate operational and marketing controls, and explicit marketing opt-in. Token registration requires OS authorization, consent, a verified Supabase identity, and a matching active customer profile; token refresh and sign-out unregistration are handled. No token or customer identity is logged.
- Targeted Flutter and Chrome regression suites: 33 passed on each run; analyzer clean. Flutter Web QA build succeeded. Local Chrome runtime was inspected at desktop 1440x857 and mobile 390x844 after Flutter's first paint. Screenshots: `../work/runtime/visual-evidence/language-push-desktop-1440.png` and `../work/runtime/visual-evidence/language-push-mobile-390.png`.
- Android QA ARM64 debug APK v6: `../build/staging/android/sabiha-hub-qa-android-arm64-debug-v6.apk`; package `com.sabihahub.app`; SHA-256 `fac8039fee978c28b956781cb26b15d67cc2528915d24868e5df13de0f2202d`. Ready for sideload; no physical Samsung was connected for this session.
- iOS QA simulator build succeeded with no code signing and was installed/launched in the available simulator. No physical iPhone/APNs delivery test.
- Push remains unverified end-to-end: no sender/scheduler is deployed and no FCM message was sent. A real-device test requires the user's explicit approval. iOS requires Apple Developer signing/provisioning plus APNs credentials configured in Firebase; a separate QA customer identity is needed to verify account-bound registration without using the owner account.
- No production/official-site changes, production database changes, external customer messages, payments, or paid-service activation occurred.
- A direct desktop Chrome interaction switched the visible public page Arabic → English → Arabic at 1440px. English rendered LTR and Arabic was restored. Captures: `../work/runtime/visual-evidence/language-web-english.png` and `../work/runtime/visual-evidence/language-web-arabic-restored.png`.
- No raw Samsung stack-trace file was present in the workspace; the reported lifecycle error was traced to the unsafe ancestor lookup and stale callback route and covered by regression tests.


## Final adaptive-icon safe-area build — 2026-11-18

- Applied the approved transparent icon source without redrawing. Android adaptive foreground and launcher fallback now use a centered 66% scale over the coordinated blue background so the full SH artwork and Sabiha Hub wordmark stay within a circular launcher safe area. The iOS icon remains opaque as required. Sources: `assets/sabiha_app_icon_reference.png`, `assets/sabiha_app_icon_cropped.png`, and `tools/prepare_sabiha_app_icon.py`.
- QA APK v11: `build/staging/android/sabiha-hub-qa-android-debug-v11.apk`, versionCode 2011, package `com.sabihahub.app`, universal arm64-v8a/x86_64; SHA-256 `62dc504d46d631d7077d3c443a6511021e603d661072cb573f86607e3d8742df`. It installed over the same package on the Android x86_64 emulator, which reports versionCode 2011. Package ID and QA signing identity were preserved. APK v11 signing-certificate SHA-256 matches the earlier QA v6 APK: `e664e1877d4ba03fbf647fae60fdf115053946b5830320da4f79f315684762c5`. Use this APK for the next private Samsung update; do not uninstall first.
- Actual emulator screenshots: `build/staging/screenshots/android-home-icon-v11.png`, `android-appdrawer-icon-v11.png`, and `android-app-startup-v11.png`. The circular emulator shows the complete wordmark. The app drawer capture includes an unrelated old test package; the home-screen capture is the clean screenshot. `build/staging/icon-previews/sabiha-icon-adaptive-circle.png` and `sabiha-icon-adaptive-oneui.png` are mask simulations only.
- iPhone 16 simulator screenshots: `build/staging/screenshots/ios-home-icon.png` and `ios-app-startup.png`. No physical Samsung or iPhone is connected; a real One UI screenshot does not exist yet. Physical-device appearance remains pending.
- Splash/header/Careers focused Flutter tests: **29 passed**; targeted analyzer clean. Flutter Web QA release build, iOS simulator no-code-sign build, and Android universal APK build/install passed. Startup evidence is a still frame, not a full animation recording.
- Restore point before the latest Android safe-area adjustment: `work/checkpoints/adaptive-icon-safe-zone-before-20261118T150500Z/`. Latest post-change checkpoint: `work/checkpoints/latest-project-checkpoint.txt` and its `MANIFEST.json`.
- No production/database/site change, public deployment, payment, or real push occurred. Outstanding: physical Samsung One UI screenshot and icon check; physical iPhone check if available. APK is ready for private QA sideloading, but do not mark Samsung icon acceptance complete until checked on that handset.

### Owner panel sections, POS entry, coupons, and visit-reward picker — 2026-11-18

- Added owner navigation categories and direct owner overview shortcuts for Cashier/POS, Sabiha AI, and Promotions. Routed existing POS, invoices, cashier shifts, visit-reward policy, business insights, AI payment analytics, and offers screens into their corresponding sections. Added an owner-only Discount Coupons entry.
- Implemented a localized coupon management screen backed by `business_coupons` and the active QA branch. It supports create/edit, fixed or percentage discount, validity, redemption limits, eligible services, first-purchase rules, and activation/publication controls. It does not delete historical coupons. The database's owner-only RLS policy was inspected read-only; no QA row was changed.
- Fixed the visit-reward actual-service picker to load active/public catalog services and require a selected real service before publishing. If the QA catalog is empty or inaccessible, the screen now explains the cause and provides a direct route to owner service management.
- Read-only QA check: the active QA owner profile exists; `business_coupons` has RLS and an active-owner policy. The main QA branch currently has zero services (including zero active/public services), so a real visit-reward service cannot yet be selected or used in an end-to-end reward redemption test. No fake service or reward was inserted.
- Targeted Flutter tests: 27 passed across owner navigation, visit-reward service selection/empty state, and coupon create/validation. Targeted analyzer and `git diff --check` passed.
- Debug Android QA APK built at `../build/app/outputs/flutter-apk/app-debug.apk` (190 MB), package `com.sabihahub.app`, staging config points to QA Supabase `aspijgoujajgyfgvdcav` and Firebase QA project `sabiha-hub-qa`. SHA-256: `573c60489991954d64815326c0efe5aaf7abc970d517f6b94923899aa19eb162`.
- APK build succeeded, but no Samsung device was connected, so this build was not installed or verified on the physical phone. Signing compatibility with the already-installed Samsung build was not confirmed; do not uninstall the existing app until its signing identity is compared.
- The three screenshots referenced in the request were not available as workspace files during this pass, so specific screenshot defects could not be matched pixel-for-pixel. New owner shortcuts and coupon/empty-state panels use high-contrast navy styling.
- No production or official-site changes, deployment, paid service, customer notification, payment, or live reward redemption occurred. Next: owner adds correctly classified QA services through the catalog UI; then verify coupon persistence and visit reward earning/redemption with owner and cashier QA accounts, and install this APK on Samsung after checking its signing identity.


## Owner finance dashboard — QA only — 2026-11-18

- Added owner-only, branch-scoped finance dashboard and audited expense entry/edit/status flows; QA Supabase migration `20261118152212_owner_finance_dashboard_expenses.sql` and FK index migration `20261118174000_owner_finance_fk_indexes.sql` are applied only to QA.
- Dashboard shows invoice sales, actual payment-event collections, pending balances, completed-service car counts, booking/invoice statuses, average invoice, daily series, employee service commissions, separated payroll snapshot items, managed/legacy expense totals and data-quality gaps. It supports Arabic/English and responsive layouts.
- Export PDF is read-only and Arabic/English, with the current server snapshot, period, branch, sales, collection/pending split, commissions, approved payroll components, expense rows and truthful P&L availability.
- The finance screen includes free descriptive Sabiha AI signals computed from current/previous QA snapshots (sales/expense deltas, pending balance, missing cost basis). It does not call paid AI or forecast when history is insufficient.
- Owner RPC and audited expense create/replay/status/duplicate-rejection checks passed inside rollback-only QA transactions. After rollback, QA counts are zero in expense records, audit and idempotency tables. All private finance tables have RLS enabled and direct anon/authenticated SELECT denied. Security linter's “RLS without policy” notices are expected for private tables with direct grants revoked. Five new finance FK indexes are present; advisor marks them unused until QA has enough workload.
- Targeted Flutter dashboard/PDF tests: 5 passed; targeted analyzer: clean. Flutter Web release and iOS simulator debug/no-codesign builds also passed from the same QA definitions; neither was published or installed on a physical phone. PDF generation passes and uses the bundled Noto Arabic font fallback; device glyph rendering remains to review. Debug APK: `build/staging/android/sabiha-hub-owner-finance-qa-debug-20261118.apk`, `com.sabihahub.app`, versionCode 2014, SHA-256 `6e6eea6385ae728609edf119758a805368d7cc0b741e934a2fc47fb34f4ea807`; signing digest matches previous QA debug builds. APK was not installed on a phone in this session.
- QA currently contains no finance rows for a full reconciliation exercise. P&L profit remains unavailable because inventory/service cost and period accrual are incomplete; commission paid/remaining is unknown without a payout ledger. Local PGlite harness fails on the private audit insert although actual Supabase QA owner rollback path passes; isolated harness retained at `work/finance-dashboard-verification/finance_pglite_harness_anomaly.mjs`. No production edit, deployment, real payment or real customer notification occurred.
- Next: create properly classified disposable QA service/product and safe test invoice/payment/work records via official flows, then validate discounts, commission, refund and shift-close totals end-to-end; install APK on Samsung for visual PDF/RTL review.
## Mobile owner navigation and dropdown regression — 2026-11-18

- QA-only source changes: dynamic catalog/service/supplier/product/branch dropdown options are unique by stable ID and selection is validated; inventory purchase dialog now avoids an intrinsic-size `LayoutBuilder` failure; narrow owner screens use a drawer for all admin sections while tablet/desktop retain horizontal navigation; Android native launch is navy-only so the full Flutter cinematic splash is not preceded by a centered logo. App icon assets remain unchanged.
- Supabase QA read-only check for the screenshot UUID found exactly one current catalog row. No row mutation or test fixture was written to QA. This cannot prove the state at the time the screenshot was captured.
- Tests: 33 focused Flutter tests passed; affected Dart analysis clean. Flutter Web QA artifact built locally to `build/staging_web`, not served or deployed. iOS Simulator no-code-sign build passed to `build/ios/iphonesimulator/Runner.app` (build 2016).
- Android QA APK: `build/staging/android/sabiha-hub-owner-mobile-nav-dropdown-qa-debug-20261118.apk`, versionCode `2016`, package `com.sabihahub.app`, SHA-256 `3d7b5814845e27307d961c33f9da35c4df286d168175d6f432503e0255b4678d`. Debug certificate matches the prior QA build. QA host is present; production host and official site host are absent.
- Physical Samsung/iPhone verification remains outstanding. The empty reception screens have not been populated with fake visits; the purchase button's active-supplier/stock-count requirements need a populated QA fixture before a positive receive flow can be exercised. No production, payment, push delivery, or deployment occurred.
- Restore point: `work/checkpoints/dropdown-regression-20261118/` with verified SHA-256 manifest. Resume by installing the APK in place on Samsung and visually checking Cold Start and the mobile drawer, then continue outstanding integrated QA scenarios recorded in `PROJECT_HANDOFF.md`.

## Vehicle-class service pricing — 2026-11-18

- QA-only migration `20261118170152_service_vehicle_class_pricing.sql` is applied to project `aspijgoujajgyfgvdcav`. It provides owner-managed Sedan/SUV and extensible vehicle classes, optional branch-specific service rates, immutable price history, secure quote/checkout RPCs, and booking/order/invoice snapshots. Private price tables deny direct API-role reads; access is through authorized RPCs. Production remains unchanged.
- Flutter customer booking, POS, owner catalog, and offer displays use the class-specific price. A missing class rate is explicit and prevents a sale; legacy flat prices are not silently substituted. Commission continues to use the frozen original class rate before discount. No duplicate services were created.
- QA currently contains two active services but no configured class-price rows, vehicles, or invoices. Consequently, real positive Sedan/SUV invoice, commission, and report reconciliation remains pending. Do not seed guessed prices. Enter owner-approved rates in the QA owner catalog and run the end-to-end check with authenticated QA roles.
- Automated check: 28 targeted Flutter tests passed; targeted analyzer and `git diff --check` passed. QA Web release build succeeded at `build/staging_web_vehicle_prices`. Android QA APK is `build/staging/android/sabiha-hub-vehicle-class-pricing-qa-debug-20261118.apk` (versionCode 2017; SHA-256 `73954240dfd69b16b6d2bd650ac4623ebd924f8bec9f1cb8ae7b882390364f87`) and matches the existing QA debug signing certificate.
- No physical Android/iPhone was attached. The first emulator capture was navy/blank; a fresh boot did not reach Android `sys.boot_completed` and its package service stayed unavailable, so the capture is inconclusive about app rendering. The emulator was stopped cleanly and visual Android acceptance is not claimed. iOS physical-device verification remains pending. Nothing was deployed or sent to customers; no production, payment, or notification action occurred.
- Restore point: `work/checkpoints/vehicle-class-pricing-after-20261118/`. Next: set approved QA rates, repeat Sedan/SUV through booking and cashier using authenticated test accounts, and reconcile frozen invoice/commission/report amounts; then retest APK on Samsung and check iOS when available.

## VAT price convention and immutable invoice treatment — 2026-11-18

- The QA schema already has an owner-only, audited tax display default per branch and a separate versioned/reviewed tax classification for each eligible service/product. The owner UI now shows the selected branch's current method and explicit inclusive/exclusive options. The default guides new classification proposals only; invoice calculation still requires an individually reviewed classification, preserving item-specific exemption/non-taxable exceptions and preventing guessed legal treatment.
- QA calculator assertions passed: a verified EGP 200 inclusive item at 14% yields net base 175.4386 + tax 24.5614 = total 200; the same EGP 200 entered exclusive yields base 200 + tax 28 = total 228. No second 14% is added to inclusive prices. These are quote-only arithmetic checks, not issued invoices.
- Existing server-side snapshots keep the approved tax treatment/rate and exact amounts with a posted invoice; invoice posting is immutable. Refund slices reference that original snapshot. Commissions use service base before discount but exclude VAT. The owner finance P&L subtracts VAT from revenue when tax data is complete; it does not label output VAT as business revenue.
- QA has 0 branch tax defaults, 0 reviewed item classifications, and 0 issued invoices. Do not infer or seed the user's intended legal rate/classification. Owner approval and documented classification for eligible test items are required before a real authenticated quote/issue/refund/P&L lifecycle can be exercised. No new DB migration was needed and no data was written.
- Verification: 9 `owner_tax_invoice_settings_test.dart` tests passed; targeted Dart analysis and `git diff --check` passed. SQL assertions ran against QA successfully. Flutter Web QA release build is `build/staging_web_vat_20261118`; no deployment occurred. Android APK `build/staging/android/sabiha-hub-vat-inclusive-exclusive-qa-debug-20261118.apk`, versionCode 2018, SHA-256 `5ab396ac92f0868bb9e4233b53a08bda13782ccb37bcd27ce34b272f706e00fe`; debug signing certificate matches the previous QA install.
- Physical-device visuals remain unverified. No official invoices, ETA integration, payments, notifications, production changes, or deployment occurred. Next: configure a QA branch default, review each eligible test item's classification with its legal basis, then test Sedan/SUV invoice flows and reconcile discount, VAT, commission, refund, and P&L. Legal readiness must be confirmed before official tax issuance.
- Restore points before/after: `work/checkpoints/vat-price-display-before-20261118/` and `work/checkpoints/vat-price-display-after-20261118/`.


## Temporary protected web preview — 2026-11-18

- Latest QA-only Flutter Web build: `build/staging_web_qa_20261118`. It includes current cashier/catalog/vehicle-class/VAT/commission source and a persistent Arabic/English QA strip. No official-site URL or production Supabase reference is in the artifact; only the QA publishable client key is bundled.
- Temporary HTTPS URL: `https://surround-accomplished-giants-likewise.trycloudflare.com`. Cloudflare Quick Tunnel is restricted by email one-time PIN to the user's already authorized address; unauthenticated requests for `/`, bootstrap, Dart JS, font manifest, and brand assets all received HTTP 302 to `login.trycloudflare.com`. No app file was returned without the gate. User must enter the email PIN before the app is accessible; setup did not trigger a PIN email.
- This is an ephemeral development tunnel, not a durable deployment. It requires the Mac's local QA server `127.0.0.1:8891`, network, and live `cloudflared` process. Cloudflare describes Quick Tunnels as temporary and without an uptime guarantee; anyone with the URL reaches the email gate. The allowed-email policy is retained. See [Cloudflare Quick Tunnels](https://developers.cloudflare.com/tunnel/get-started/quick-tunnels/).
- Browser QA completed locally using Chrome DevTools Protocol: desktop 1440×1000 Arabic, mobile 390×844 Arabic, and desktop language toggle to English rendered. No browser runtime exceptions. Evidence: `build/staging_web_qa_20261118/smoke/desktop-1440.png`, `mobile-390.png`, `desktop-language-toggle.png`. These are local Chrome captures, not screenshots from the user's phones. External post-PIN login and save verification await user access.
- QA anonymous boundary probe: customers/vehicles/staff_profiles yielded no visible rows; invoice, shift, and payment-event endpoints returned 401. This does not test an authenticated cashier role.
- QA profile state: one active Owner only; staff role constraint permits `owner`, `manager`, `employee`. A cashier must be created as employee plus `cashier=true` and branch access, leaving refunds, invoice discounts, finance reports, expenses, inventory, and owner settings disabled. User confirmed `alaasabiha633+cashier@gmail.com`. Account provisioning and Owner-authorized permission grant remain incomplete: the Auth user-created trigger auto-creates a customer record, `staff_profiles` is not insertable by authenticated users, and the owner cashier switch only applies to existing staff. No safe Auth Admin invite/profile-provisioning operation is available in this session; no email was sent and no direct `auth.users` write is permitted.
- QA test records remain empty for vehicles/invoices, per-class prices, branch VAT defaults, and reviewed tax classifications. No guessed pricing/legal tax treatment or fake financial transaction was inserted. The real positive integration test still requires owner-entered class prices and reviewed tax classification. No phone login, invoice/PDF/printer, or before/after reception-photo capture is claimed here.
- Build/test evidence: `flutter build web --release --dart-define-from-file=local-config/firebase-qa-dart-defines.json --output=build/staging_web_qa_20261118` succeeded; `flutter test test/qa_environment_banner_test.dart` 2 passed; focused `dart analyze` and `git diff --check` clean. No Pages or official deployment, production change, real payment, or customer notification.
- Restore point before UI wrapper: `work/checkpoints/qa-preview-banner-before-20261118/`; post-build snapshot: `work/checkpoints/qa-preview-web-ready-20261118/`.
- Resume: user enters the OTP at the tunnel URL, then tests login/save on phone/browser; proceed with owner-authorized staff onboarding for the confirmed alias, provision through Supabase Auth Admin/verified invitation, apply the cashier flag and branch access using owner authority, then verify isolation. Owner must set QA Sedan/SUV prices and item tax review before POS invoice and cancellation tests.

## QA preview refresh and cashier account status — 18 November 2026

- Refreshed QA Flutter Web build is `build/staging_web_qa_20261118`, configured for Supabase QA `aspijgoujajgyfgvdcav` and Firebase QA only. Static artifact inspection confirmed the official website hostname is absent, only a client publishable Supabase key is configured, and no service/secret-key file is present in the web root.
- Public `get_public_home()` now includes safe active vehicle-class price rows for published services. Anonymous roles can call that public read RPC but cannot select the private price table. Current QA has two active vehicle classes and zero configured service-class rates; cards show Sedan/SUV as unavailable, not the old flat EGP 100. No prices were seeded. QA currently contains two distinct active service records with the same Arabic name and different durations; they were preserved for owner review.
- Fixed duplicate service IDs in the owner linked-offer dropdown. `flutter test test/customer_catalog_tile_locale_test.dart` (3) and `flutter test test/offer_management_test.dart` (5) pass; focused Dart analysis and `git diff --check` are clean. Desktop services page was inspected in Chrome at 1440×1000. Current mobile captures are at 390×844 in Arabic and English; no browser errors or writes were observed. See `build/staging_web_qa_20261118/smoke/`.
- Temporary protected preview: [Open Sabiha Hub QA](https://surround-accomplished-giants-likewise.trycloudflare.com). Cloudflare email-PIN gate is restricted to `alaasabiha633@gmail.com`; unauthenticated page and Dart bundle return 302 to Access. This Quick Tunnel is temporary and depends on the Mac's local server at `127.0.0.1:8891`, network, and the running tunnel process. It is a preview only, not a Pages deployment or a stable customer-facing URL.
- User confirmed cashier QA alias `alaasabiha633+cashier@gmail.com`. QA Auth check confirms the account does not exist yet; no email was sent. No safe Auth Admin invitation tool or owner session is available in this work session. Because the signup trigger creates a customer and authenticated staff-profile inserts are blocked, do not use customer signup or direct SQL promotion; first provide a server-side Auth Admin invitation plus an owner-authorized employee/cashier onboarding action.
- Android QA APK: [sabiha-hub-qa-catalog-pricing-cashier-dropdown-2019.apk](/Users/user/development/sabiha_hub/build/staging/android/sabiha-hub-qa-catalog-pricing-cashier-dropdown-2019.apk), `com.sabihahub.app`, versionCode 2019. Debug certificate matches the preceding QA APK. SHA-256 `2af1bb21c4206f14fcbb7758a3891f8548711ac9fda8fa77bb6b5f54f8f5c096`. Not installed on a physical phone during this session.
- Still pending: authenticated owner and cashier login/save, class price entry, reviewed item tax classification and branch VAT default, positive invoice/commission/P&L test, physical Samsung/iPhone checks. No production change, public deployment, payment, or real push notification.

## Final access and account check — 18 November 2026

- User confirmed the cashier QA mailbox `alaasabiha633+cashier@gmail.com`. The address is ready to use, but QA Auth/staff checks show no account/profile yet. No invitation or email was sent. This session lacks Auth Admin invitation capability and an authenticated Owner session, so provisioning must wait for the authorized onboarding path; no customer signup or direct role-table write was used.
- External unauthenticated probes of `/`, `/flutter_bootstrap.js`, `/main.dart.js`, and `/assets/FontManifest.json` returned HTTP 403 at Cloudflare Access. The approved email PIN remains required. Preview URL: [Sabiha Hub QA temporary preview](https://surround-accomplished-giants-likewise.trycloudflare.com). The tunnel is ephemeral and requires the Mac and its preview processes to remain online.
- Mobile evidence JSON was corrected to record the actual Services-tab taps (Arabic x=274, English x=117) at 390×844; no browser errors, blocked requests, or writes. These are local browser captures, not physical-device tests.
- Restore point refreshed: `work/checkpoints/qa-class-prices-dropdown-20261118/`; checksums regenerated and verified. QA-only index migration `20261118191500_vehicle_price_fk_indexes.sql` is included.
- Android APK details and limitations remain as above: versionCode 2019, matching QA signing certificate, SHA-256 `2af1bb21c4206f14fcbb7758a3891f8548711ac9fda8fa77bb6b5f54f8f5c096`; no connected phone for installation validation. Owner-entered prices, tax review, and authenticated Owner/cashier functional tests remain pending.
- Final read-only QA check: migration registry has `20261118191840` (`vehicle_price_fk_indexes`) and both private FK indexes exist. The confirmed cashier alias still has no Auth user/profile. Existing Edge Functions and staff RPCs do not provide Auth Admin invitation/provisioning.

## iOS Personal Team QA configuration — 18 November 2026

- Shared Xcode scheme: `qa-free`. It uses separate Debug/Profile/Release configuration variants, `Runner.QA.entitlements` (no APNs entitlement), and `Info-QA.plist` (no remote-notification background mode). Existing standard configuration settings, `Runner.Debug/Profile/Release.entitlements`, and standard `Info.plist` were verified unchanged.
- QA-only compile flag `IOS_QA_DISABLE_PUSH=true` prevents Firebase Messaging initialization/token registration on iOS Personal Team builds; the default is false, preserving normal builds, and Android behavior is unchanged. FCM delivery is deferred.
- Run `./tools/build_ios_qa_personal_team.sh` after local QA defines exist. It builds an unsigned arm64 device app from Supabase QA config and opens `ios/Runner.xcworkspace`. Successful output: `build/ios/iphoneos/Runner.app`, bundle ID `com.sabihahub.app`, binary SHA-256 `ca4b9b257f37995563e5a28c55e8e21c89fc69f4bed785225915b6c658398e4f`. The Xcode build completed successfully; installation awaits selecting Personal Team and a connected device.
- Verification: 3 new push build-policy tests passed; focused Dart analyzer clean; plist/PBX lint passed; build artifact inspection confirmed correct bundle ID, QA Supabase define, Push-disable define, no APNs entitlement and no remote-notification background mode. Existing production configuration dictionaries and entitlements compared unchanged with backup.
- Device status: iPhone 17 Pro Max is listed as unavailable to this Mac, so no physical install/runtime test was possible. Connect/unlock/trust the device, open the workspace, choose scheme `qa-free`, choose the iPhone, select Personal Team under Runner Signing & Capabilities with automatic signing, then Run. No paid membership is required for this local run; Apple's free provisioning is temporary and requires periodic re-sign/reinstall after seven days. Push, iCloud and other gated capabilities remain off/unavailable. See [Apple Personal Team account limits](https://developer.apple.com/help/account/basics/about-your-developer-account/).
- Restore-before: `work/checkpoints/ios-personal-team-before-20261118/`; post-change snapshot: `work/checkpoints/ios-qa-personal-team-after-20261118/` (14-file SHA-256 manifest verified).

## Visit route lifecycle guard and Owner Finance PDF — 19 November 2026

- Built the QA-only Android APK `build/staging/android/sabiha-hub-visit-lifecycle-pdf-qa-debug-20261119.apk` (`com.sabihahub.app`, versionCode 2020). SHA-256 `5cc13e0784f3fc6cc831007ccd7b436db976155f34ee007509628cf0ed776cae`; debug certificate remains `e664e1877d4ba03fbf647fae60fdf115053946b5830320da4f79f315684762c5`. Artifact contains QA Supabase only; no production project ID or official-site host.
- Cashier handoff callbacks no longer retain registration/walk-in route BuildContexts for async route replacement; they use the mounted cashier NavigatorState and one-shot replacement guards. Safe replacement regression test passed. Registration unit/widget tests (9), owner PDF test (1), targeted analyzer, and diff whitespace check passed.
- Two existing broader walk-in tests fail on missing visible test targets (`Print / Reprint` and `prepare_walk_in`) and remain unresolved. No connected Samsung is available in this session, no complete stack trace was provided, and no live QA visit was created; the reported Flutter framework assertion is not yet conclusively attributed to a widget or considered fixed in the field.
- Arabic and English owner finance PDF fixture pages were generated and rendered for visual review. Bilingual cells and directional values were adjusted; mobile PDF viewing remains untested. Unit test passes with a generic pdf/Helvetica Unicode warning.
- Next: install APK as an update on Samsung, capture full Logcat stack, then run actual QA visit create/open/edit/cancel and route/language navigation. Do not uninstall the current app or write QA visit records until using the authenticated, authorized cashier flow.
- Restore before: `work/checkpoints/visit-assertion-pdf-before-20261119/`; post-change: `work/checkpoints/visit-assertion-pdf-after-20261119/` with SHA-256 manifest.

## VIP walk-in reception and class-aware intake follow-up — 19 November 2026

- Added normal and VIP receive actions to the staff inspection/reception hub. They start the existing direct walk-in registration path without requiring a booking or a queue row. VIP is an audited priority-only change and does not start service or mark an invoice paid.
- Walk-in intake now requires Sedan/SUV and accepts an odometer value. Migration `offline_walk_in_vehicle_class` is applied to QA; the current API enforces branch-specific explicit class prices, reports unpriced services, extends the queue reader with visit details, and keeps anon execution disabled for VIP placement. Queue tap opens walk-in detail/invoice, while bookings retain the existing photo-inspection route.
- QA values observed after migration: classes 2; approved class rates 0; active employee profiles 0; current EGP employment 0; walk-in visit/command rows 0. No operational fixtures were inserted. A positive cashier visit cannot yet be issued without owner-configured QA rates and actual authorized cashier/worker records.
- Passed: 21 targeted registration, CTA localization and reception queue tests, plus 1 isolated VIP replay/idempotency controller test; focused Dart analysis; `git diff --check`; both SQL files parsed. The broader walk-in UI suite retains one earlier unrelated scroll/print-row failure. No actual Samsung or iPhone test occurred; Android SDK lists no attached device, so the requested device crash and photo evidence remain unverified.
- APK: `build/staging/android/sabiha-hub-walk-in-vip-qa-debug-20261119.apk`, package `com.sabihahub.app`, versionCode 2021, SHA-256 `ebb4980794ac43a69480c39049273af301e5858add18c5cd0d5f98336dd99558`. The debug signature matches the v2020 QA APK. QA configuration verified; not installed or run on physical device.
- Not completed: walk-in image capture/metadata, customer signature and consent record, Arabic intake PDF, post-service photos/delivery, actual cashier/worker QA visit, and on-device regression for `_dependents.isEmpty`. Existing booking inspection support does not cover walk-in records. Use checkpoint `work/checkpoints/vip-intake-after-20261119/` to resume.
- Post-migration advisor snapshot remains non-empty across the wider QA database (`rls_enabled_no_policy`: 235 private-schema tables; `unindexed_foreign_keys`: 399; other existing findings remain). The touched ledgers are private/RLS-enabled and are not granted direct client access; authorized access is through scoped RPCs. This is not a blanket “security audit passed” claim.

## Staff profile self-edit and private avatar — 19 November 2026

- QA-only migrations `staff_self_profile_edit` and `staff_profile_avatar_policy_session_safe` are applied to `aspijgoujajgyfgvdcav`. New avatar bucket is private, <=3 MiB and JPEG/PNG/WebP only. Storage RLS restricts writes/deletes to an active staff member's own UID folder and permits owners to read staff avatars. Self-profile RPC updates only `staff_profiles.full_name`; role/permissions/branch access remain protected.
- Owner and employee dashboard now has an always-visible profile shortcut. Profile UI supports changing display name, taking/choosing a photo, replacing/removing it, and bilingual feedback. Dashboard header refreshes name/photo immediately after save. Public directory photo suggestion is separate and remains unpublished pending owner approval; if the public profile is missing it is created safely by QA RPC.
- Passed: 28 focused Flutter tests; targeted Dart analysis clean; Supabase QA transaction simulations for read/update role-preservation and missing-public-profile proposal passed with rollback; post-rollback checks show no test rows/objects persisted. QA Storage is private. The full project advisor findings remain open baseline findings and were not claimed clean.
- Built `build/staging/android/sabiha-hub-profile-edit-qa-debug-20261119.apk`, package `com.sabihahub.app`, versionCode 2022, SHA-256 `d7147f12d70d594c757752cab47b5acbcc1c747efcfa571a9a0961472887c666`; signer matches the previous QA build. Static artifact inspection confirms QA Supabase host and no production host. Install as an update; do not uninstall/clear app data. iOS `qa-free` simulator build completed unsigned.
- Not physically verified: no Samsung or iPhone is attached. Real gallery/camera permissions, upload, display, remove, and persistence after force-close/reopen remain to be checked on device. Next: install APK v2022 over the existing app, sign in with QA owner or active QA staff, test Arabic/English name and avatar save/remove, relaunch, and confirm persistence plus cross-account denial. Production was not changed; no push/payment was sent.

## iPhone QA install readiness — 19 November 2026

- Latest source produced an arm64 device-targeted `Runner.app` via `tools/build_ios_qa_personal_team.sh`; QA Supabase only, bundle ID `com.sabihahub.app`, version `1.0.0` build `1`, Push disabled. Artifact: `build/ios/iphoneos/Runner.app`. It is unsigned and cannot yet be installed.
- The workspace `ios/Runner.xcworkspace` has been opened; use shared scheme `qa-free`. iPhone 17 Pro Max is connected, but Developer Mode/DDI availability is not ready. The Mac has zero valid code-signing identities. No Xcode Personal Team signature, installation, or physical UI test has succeeded yet.
- On iPhone enable Developer Mode under Settings → Privacy & Security and restart/confirm; keep unlocked and trust the Mac. In Xcode sign in to the user's Apple ID if needed, choose `qa-free`, select the iPhone, and set Runner Signing & Capabilities to automatic signing with Personal Team. Preserve `com.sabihahub.app`; do not change it automatically if Xcode reports a conflict. Press Run after Xcode provisions the device. Personal provisioning expires after 7 days; Push/APNs remains off/unavailable.
- The requested splash/login/language/navigation/red-screen checks are pending a signed physical install. The 2022 build-number override attempt failed due to no Development Team; successful current artifact is build 1. No production changes, push sends, payments, or App Store submission occurred.
- Restore point: `work/checkpoints/ios-qa-device-prepared-20261119/` (SHA-256 manifest included).

## Current iPhone install blocker — 19 November 2026

- iPhone 17 Pro Max is connected and paired, Developer Mode enabled, but `devicectl` reports DDI services unavailable and cannot mount the developer disk image. Device OS is iOS 27.2.1.
- Mac has macOS 15.8.1 and Xcode 16.4 only. Apple system requirements show Xcode 27.2 supports iOS 27.2 and requires macOS Tahoe 26.6 or later. The host OS/Xcode upgrade is required before device installation; it was not performed. [Apple Xcode requirements](https://developer.apple.com/xcode/system-requirements)
- No valid signing identities are installed. After updating the host to a compatible macOS/Xcode, add the user's Apple ID under Xcode Settings → Accounts, choose `qa-free` and Personal Team with automatic signing, select the connected phone, and Run. Preserve `com.sabihahub.app`; stop if Xcode asks to change it.
- QA artifact stays unsigned, Supabase QA only, APNs disabled only for `qa-free`. Installation and physical splash/login/language/navigation checks remain pending; no source, production, App Store, or real push changes occurred.
- Restore docs: `work/checkpoints/ios-qa-install-blocker-20261119/`.

## QA recovery status for Mac transfer — 19 November 2026

- Read-only Supabase QA inspection: `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) is active; 219 migrations applied through `20261119034652_staff_profile_avatar_policy_session_safe`. No QA data/configuration changed in this backup pass.
- Connected Supabase tools expose no database backup/export download or backup-status action, and the Supabase CLI is not installed. A recent managed backup cannot be verified here; migration files recover schema only, not QA data. No database export/dump was created.
- Private local configuration is excluded from Git and the shareable archive; it is copied separately with restricted permissions under `SabihaHub_Backup/private-config-DO-NOT-SHARE`. FileVault is On. Transfer this folder only using a secure Mac-to-Mac migration or encrypted storage; keep FileVault enabled on the MacBook Air.
- The latest tested Android artifact recorded in this handoff is profile-edit QA APK v2022. iOS remains an unsigned QA build; on the new Mac install a macOS/Xcode combination that supports the iPhone's iOS version, then sign `qa-free` with the user's Personal Team. APNs is disabled only in this QA scheme.
- No Streamlit application source is present in this repository; Flutter/Supabase is the application stack here. No application tests were rerun in the backup-only pass.


## Current Flutter Web QA preview — 19 November 2026

- Rebuilt current Flutter source to `build/staging_web_qa_20261119` in release mode using `local-config/firebase-qa-dart-defines.json`. Build succeeded with Flutter 3.47.9. Static review confirms QA Supabase host only and excludes production project/site references and any service-role/secret key. `service_role` / `sb_secret_` text in the compiled app is only the guard logic which rejects these key types.
- Read-only origin is `127.0.0.1:8891` (not exposed directly). Static local checks passed: `/`, `/flutter_bootstrap.js`, `/main.dart.js`, `/assets/FontManifest.json`, `/owner`, `/cashier` return 200; POST is rejected with 405. Local in-app browser rendered the Sabiha Hub QA home navigation and offer/package content.
- Current temporary HTTPS URL: `https://italia-magnitude-graph-hunter.trycloudflare.com`. Cloudflare Quick Tunnel was started with `--allowed-mail` limited to the previously authorized single mailbox. The tunnel reported One-Time PIN authentication and exactly one allowed recipient. An unauthenticated public-edge check returned 302 to `login.trycloudflare.com` for app documents/assets, owner/cashier routes, and attempted Supabase API paths; no app/API payload is exposed before the gate. No email code was requested or triggered by us.
- To review: open the HTTPS link on phone or desktop and complete Cloudflare's email One-Time PIN yourself; after the gate, verify the app and enter any QA account details privately. The external browser inspection could not fetch the gated app; post-OTP rendering, sign-in and authenticated writes remain unverified in this session.
- Keep the Mac online while testing. Both the local static server and `cloudflared` process must remain alive; Quick Tunnel has no permanent hostname or uptime guarantee, and its URL changes after restart. This is not a Cloudflare Pages deployment.
- Build fingerprints: `main.dart.js` SHA-256 `e787c3804b74032139a8e16673b2c8bed31fc7e7fcc81a1ff3764d44aee5c812`; `index.html` SHA-256 `53b1baade25e6de48a7679fe773b784a84a3eb3bab56c141fcbf58f3355c45d3`. Pre-update docs and restore hashes are preserved in `work/checkpoints/qa-web-preview-20261119/`.
- Production, QA database rows/settings, owner credentials, payment systems, customer notifications and official site were not changed. No persistent deployment or live transaction/send occurred.

## 19 November 2026 — cashier auth and QA preview refresh

- Applied `cashier_empty_quote_draft_bootstrap` to `sabiha-hub-qa` only. It adds an authenticated, audited, branch-guarded, idempotent empty quote shell so cashier can bind a real customer/vehicle before selecting a service priced by Sedan/SUV class. The shell is quote-only and cannot issue or collect. `anon` execute is false; authenticated execute is true through a `SECURITY INVOKER` wrapper.
- Repaired the client session guard: it now survives access-token rotation within the same Supabase `session_id`, while invalidating on sign-out, account switch, or a new Auth session. Empty-draft start and class-price refresh are wired into POS. No direct table grants or client-supplied prices were added.
- The open QA cashier shift is unchanged and read-only verified: 1 open, active Owner, active default branch, explicit branch access. Current QA catalog: 2 active services, zero active products, zero branch/class service prices. Therefore a positive real service invoice remains blocked until approved QA pricing/product/tax configuration is added through owner workflows. No rows or transactions were fabricated.
- Auth logs showed rejected `invalid_credentials`, a later successful Owner login, current recovery request accepted by Auth (HTTP 200), and historic `429 over_email_send_rate_limit`. Delivery to the mailbox is not proven by Auth request acceptance. No reset email was resent, and no password, provider, redirect, production, payment, or push setting changed.
- Validation passed: 23 focused cashier tests; 9-file targeted Flutter analysis; `git diff --check`; release web build. UI test for starting empty draft → binding vehicle → enabling a class-priced service uses a fake gateway; no authenticated QA invoice action was performed.
- Current temporary link: https://italia-magnitude-graph-hunter.trycloudflare.com. Local root is HTTP 200. Unauthenticated external requests for root, Flutter bootstrap, compiled app, font manifest, and cashier route all return 302 to Cloudflare's OTP gate. OTP/post-login must be completed by the user; the Mac tunnel must remain alive. Build SHA-256: `main.dart.js` `e787c3804b74032139a8e16673b2c8bed31fc7e7fcc81a1ff3764d44aee5c812`; `index.html` `53b1baade25e6de48a7679fe773b784a84a3eb3bab56c141fcbf58f3355c45d3`.
- QA Owner identifier previously confirmed by user: `alaasabiha633@gmail.com`; password is neither known nor stored. No active cashier account is present. The separate `+cashier` account still requires approved onboarding. Remaining: user OTP and private Owner login, configure QA class prices/tax/products, then run true save/reopen/invoice tests; verify mailbox delivery with provider logs before declaring recovery fixed.
- Follow-up migration `cashier_empty_quote_draft_reopen_payload` aligns shell payload keys with the existing draft recovery reader (`discount_mode`, `discount_value`). QA function-definition check passed; anon execution is denied, authenticated execution is allowed; no shell/test rows were created during verification. Final compiled app SHA-256: `e787c3804b74032139a8e16673b2c8bed31fc7e7fcc81a1ff3764d44aee5c812`.
- Recovery snapshot: `work/checkpoints/cashier-auth-pos-after-20261119/` with SHA-256 manifest; the pre-change checkpoint `work/checkpoints/cashier-auth-refresh-before-20261119/` also verified.
- The connected Supabase tools do not expose QA Auth SMTP configuration, provider delivery status, Site URL, or Redirect URL allowlist. Auth request logs alone cannot prove mailbox delivery; no Auth settings were changed.

## QA refresh — 19 November 2026 (notification retry + current Android artifact)

- The internal Admin Notifications screen now times out gateway RPCs after 20 seconds and exposes a Retry button on recoverable errors. Regression test simulates a hanging list request and verifies recovery; all 5 tests in `test/admin_notification_center_test.dart` pass, focused Dart analysis is clean, and `git diff --check` passes.
- Rebuilt Flutter Web at `build/staging_web_qa_20261119`; `main.dart.js` SHA-256: `99b5d3eb940ef9e6132db473c65023b5981603b7431acc55326c1b52988b811c`. Existing OTP-gated Quick Tunnel URL remains `https://italia-magnitude-graph-hunter.trycloudflare.com`; tunnel/server must remain running. This is temporary preview, not durable hosting. Do not infer authenticated browser verification from the static rebuild.
- New Android QA debug APK: `build/staging/android/sabiha-hub-comprehensive-qa-debug-20261119.apk`; versionCode 2023; package `com.sabihahub.app`; SHA-256 `86363c253beccad1dc1f70e17dd753162371a85f54a2e92a0f3f1f1f995d349d`; signer unchanged and matches the prior QA APK. Built only; physical install/launch is not verified.
- No Supabase migration or database row/settings change in this follow-up. QA still lacks active products, configured Sedan/SUV prices, and an active cashier profile, preventing positive invoice and cashier-role tests. Continue only after owner configures legitimate QA data and onboards a separate cashier.
- Outstanding system-level gaps: supplier edit/archive flow, monthly recurring expense accrual ledger, verified offer scheduling/campaign delivery lifecycle, commission paid/remaining payout evidence, owner/staff end-to-end role isolation, and recovery-email provider delivery proof. No production or actual customer push was touched.
- Restore points and hashes are recorded under `work/checkpoints/comprehensive-qa-before-20261119/` and `work/checkpoints/comprehensive-qa-after-20261119/`.

## Owner Settings Hub — 19 November 2026

- Added a bilingual, responsive, owner-only index with grouped cards linking into existing branch, delivery/WhatsApp, profile, tax/invoice, payment, printer, staff/payroll/commission, catalog/inventory, promotions/loyalty, notifications, system health and finance/report modules. It reuses the existing setting screens and does not create duplicate configuration stores.
- Delivery & WhatsApp settings labels and errors now support Arabic/English; numeric values accept Arabic digits and minimum subtotal is validated before save. Existing owner RLS and saved-value reload path are retained.
- Verification: settings hub widget test passed in Arabic/English and phone/desktop layouts; delivery support tests passed (3); targeted Dart analysis and `git diff --check` passed. Web release rebuild passed; local preview HTTP 200; public tunnel is still gated (302 to OTP). No OTP, owner login or authenticated write was performed.
- QA database/settings and production were not modified. Persistence and server permission tests need a private active Owner session. Some sections requested in the comprehensive specification do not yet have verified underlying data/edit screens, including business identity/tax-registration profile and expense accrual close. Current QA catalog/prerequisites also block invoice/purchasing end-to-end checks. No physical-device test was performed.
- Latest web app SHA-256: `2092f535a7e311ec90d6390f652e3c1967c230534bb273a7ffae165b707e2f34`. The previous QA Android APK (build 2023) is unchanged and predates this UI update; there is no new APK in this pass.
- Restore points: `work/checkpoints/owner-settings-hub-before-20261119/` and `work/checkpoints/owner-settings-hub-after-20261119/`.

## Admin layout redesign — 19 November 2026

- AdminConsole now uses grouped responsive navigation: collapsible desktop sidebar (>=1000px), compact section chips on tablet, and a grouped phone drawer. All previous sections remain available. A breadcrumb shows the current group/page. AdminConsole tables now include search, sorting and 10-row paging. Shared admin theme applies Sabiha colors and denser desktop buttons, fields, tables and cards while preserving 48px touch height on phones; dashboard module routes receive the same theme.
- Report tabs wrap within the content width. Regression discovered/fixed: Payment tab had been placed outside the viewport after adding a desktop sidebar. The report-payment navigation test now passes.
- Passing checks: AdminConsole/settings hub widget tests (23); catalog/branch localization/tax settings tests (17); targeted Dart analysis; Web release build. `main.dart.js` SHA-256 `7611fbf6a215311ee2a3c59bb9bc67dde0674de14a0525c75469bf76f4adff6a`. Local QA HTTP 200; temporary public URL still redirects unauthenticated visitors to OTP gate (302): `https://italia-magnitude-graph-hunter.trycloudflare.com`.
- No auth login, actual Supabase setting writes, migration, production, or payment changes. An authenticated before/after screenshot and manual POS/forms review could not be completed without Owner OTP/login. No new APK built; current Android artifact predates this UI work.
- Some nested screens intentionally define their own component styling, so a complete page-by-page visual uniformity audit remains. Check the nested page and POS layouts after private Owner login on desktop/tablet/phone.
- Restore points: `work/checkpoints/admin-redesign-before-20261119/` and `work/checkpoints/admin-redesign-after-20261119/`.

## Employee invite + payroll QA refresh — 19 November 2026

- Fixed the employee invite dialog's silent no-op: validation failures now remain visible in the dialog, including when fields are below the fold; name, email, duplicate email, job title, branch, salary and commission are validated. The form scrolls, the invite action shows progress and prevents repeated submissions, and errors are translated to safe actionable messages. Technical logging records the operation and exception type only, not email addresses or tokens. A profile-photo failure after an accepted invite is reported as a partial completion and instructs the owner to check the employee list before retrying.
- Deployed `staff-admin` Edge Function v3 to QA project `aspijgoujajgyfgvdcav` with JWT verification enabled. Server-side validation now rejects incomplete employee records before invoking Auth Admin; a confirmed cleanup failure after profile persistence error is reported as partial/unknown, rather than advertising success or encouraging a duplicate retry. Deployment SHA-256: `52d37cd88c2789074b07f4c597cf140dd495fb81ba2054db8758074f2717e326`. A request without a JWT returned HTTP 401. Auth logs from the prior 24 hours contained no identifiable invite event; four email-rate-limit events were present but were not attributable to invitations. Current SMTP provider/allowlist settings could not be read with the available QA connection, so real delivery is unverified.
- Flutter regression tests: **13 passed** across `test/employee_admin_test.dart`, `test/hr_payroll_test.dart`, and `test/hr_service_commission_presentation_test.dart`. They cover invite payload without a password, required-field feedback, duplicate email rejection, in-flight repeat prevention, friendly backend error without false success, self HR view, idempotent request retry, Arabic mobile RTL, and frozen commission explanation. Targeted Dart analysis and `git diff --check` passed.
- Built current QA Flutter Web to `build/staging_web_employee_hr_fix_20261119`; `main.dart.js` SHA-256 `fd30be44eba2dcc8f8c7361fe9c80fa112ad0c5d71f9824867f730cf6c18e433`. Bundle contains QA Supabase host and does not contain the production Supabase host. The OTP-protected temporary link remains [Sabiha Hub QA](https://italia-magnitude-graph-hunter.trycloudflare.com); the static host is now serving this build, local HTTP returns 200, external unauthenticated HTTP redirects to Cloudflare OTP (302). It is a Mac-hosted preview, not durable/public hosting; keep the Mac, loopback server and tunnel running.
- Existing HR system remains backed by `hr_action`: owner-controlled salary/commission, employee self-scoped attendance and leave, bonus/deduction/advance ledger, immutable approved payroll snapshots, completed-service commissions split by assigned workers, before-discount and tax-excluded basis, and request-id idempotency. This refresh did not change HR schema or create any payroll/test fixture.
- **Not complete / live verification pending:** no authorized fresh QA mailbox or owner-authenticated browser session was provided for this operation. No employee account, invitation, 3000 EGP / 10% employment record, service assignment, commission, advance or payroll row was created; no invite email was sent. Employee login, owner/employee data isolation through real sessions, delivery state, and persistence after reload therefore remain unverified. Existing compensation UI does not yet provide the requested daily/weekly/monthly completed-car/service drilldown, bilingual payroll-statement PDF export, or explicit advance installment schedule/balance model. Do not claim these end-to-end requirements complete.
- No production account/database/site or historical QA records were changed. Current full repository has other pre-existing uncommitted changes; preserve them. To finish live checks, the owner must sign in through the OTP-gated QA URL and provide/confirm a controlled test mailbox that is not an actual employee/customer address; only then send one QA invitation.

## Employee management QA preview — 19 November 2026

- Added the owner-only Employees screen and deployed its QA Edge Function. The screen is available in the admin **Employees** section as “Employee accounts & permissions.” The function is `staff-admin`, active in Supabase QA project `aspijgoujajgyfgvdcav`, and requires a verified JWT. Its first authorization check requires the authenticated user to have an active Owner profile. Missing/invalid authentication was tested against the deployed URL and returned HTTP 401.
- Applied QA migrations `20261119092137_employee_admin_secure_workflow` and `20261119102458_employee_admin_preserve_branch_price_access`. QA metadata checks: private staff details/audit RLS enabled; authenticated direct reads and mutations denied; server-role mutation allowed. Staff IDs remain stable. Direct owner Auth email updates require an explicit owner attestation that the employee controls the new email; Supabase's Admin API does not send a confirmation flow for this update. Disable uses inactive profile as the RLS/app gate and a supplementary Auth ban; it cannot retroactively revoke an already issued JWT. Archive is soft; history and Auth identity remain intact.
- Flutter tests: `test/employee_admin_test.dart` 3 passed using a fake gateway. Targeted analyzer clean; `git diff --check` clean. QA Web release built at `build/staging_web_employee_qa_20261119_r3`; `main.dart.js` SHA-256 `d05a3743578f7329d2ce57870251f34cc713f62d6d31452787d64d58a5dbfcdc`. Compiled output contains only the QA Supabase host; production host and service-role environment variable are absent.
- Local HTTP checks for `/`, `flutter_bootstrap.js`, `main.dart.js`, `assets/FontManifest.json`, and an SPA route returned HTTP 200. External unauthenticated checks of the same app paths and `functions/v1/staff-admin` returned HTTP 302 to Cloudflare's existing email OTP gate. Use [Sabiha Hub QA](https://italia-magnitude-graph-hunter.trycloudflare.com); access remains restricted to the previously approved mailbox. This Quick Tunnel depends on the Mac, server on loopback port 8891 and `cloudflared`; it is temporary and must not be described as a public deployment.
- Positive role/session/end-to-end tests are still pending because no active owner browser session was used and no test employee mailbox was selected for this operation. No Auth user, invitation/reset email, photo, employee change, or historical record was created/modified. To complete: user passes Cloudflare OTP and signs in as QA Owner; then select a controlled test mailbox before authorizing a single employee invitation. Do not use real staff/customer mailboxes. Do not infer successful email delivery from Auth accepting an invite/reset request.
- Restore points and SHA-256 manifests: `work/checkpoints/employee-management-before-20261119T131516/` and `work/checkpoints/employee-management-after-20261119/`.

### Final employee QA refresh — 19 November 2026

- The `staff-admin` Edge Function is now version 2 (`verify_jwt=true`; Supabase JS dependency pinned to `2.57.4`). It reports an audit-write warning when Auth email/reset work has already been requested but the audit event could not be persisted. Anonymous direct invocation remains HTTP 401.
- Current served Flutter Web artifact: `build/staging_web_employee_qa_20261119_r4`, `main.dart.js` SHA-256 `a2118f2850bc59014d9de63b161fb120e9632dc3b5529fa777aa759c6984ab6c`. It contains the QA project URL only; local static/SPA paths are HTTP 200. The external Quick Tunnel continues returning 302 for application files/routes until its email OTP gate completes.
- The link is [Sabiha Hub QA](https://italia-magnitude-graph-hunter.trycloudflare.com), still temporary and protected; Mac + loopback server + `cloudflared` must stay running. Owner-authenticated CRUD, invitations, password-reset delivery, and device/photo actions remain unverified pending the user's OTP/login and a controlled test mailbox.
- Final restore snapshot with docs, source, migration/function files and build fingerprint: `work/checkpoints/employee-management-final-20261119/`.


## Sales Summary Revel-style QA review — 19 November 2026

- QA-only Web release built locally to `build/staging_web_sales_summary_review_20261119` using the ignored QA Dart define file. `main.dart.js` SHA-256: `c93ddb5afb75de949c9c7f2b47e25c9c72db098e22736548cea570b024d8376d`. Inspection confirmed the dedicated QA Supabase project and client publishable key; no production site host or service/secret key value was embedded.
- This artifact has not been uploaded, deployed, or exposed through the external QA tunnel. No production code/configuration or Supabase data was changed.
- The visual prototype and widget tests use an isolated mock transport with empty/unknown finance data. The report intentionally labels missing totals; they are not live QA figures. Owner-authenticated report data, filter persistence, and export contents remain to be verified after Owner login.
- Targeted checks: 26 AdminConsole tests passed; analyzer clean for the changed screen, tests, and local preview; `git diff --check` clean.
- Approval gate: the owner approved rollout on 2026-11-19. See the approved-design checkpoint and rollout status appended below; only the navigation/subsection and HR additions described there have been completed so far.

## Approved admin design checkpoint — 19 November 2026

- Owner approved the Revel-inspired Sales Summary design as the final visual basis. A pre-rollout restore point was created at `work/checkpoints/approved-revel-admin-foundation-before-rollout-20261119T133650Z/`; its seven-file SHA-256 manifest verified.
- Continued the approved design in `lib/admin_console.dart`: section actions now render as compact horizontal subsection tabs instead of large wrapped action buttons. Kept primary navigation, mobile drawer, Sabiha identity and role-gated action callbacks. Employee dashboard copy now distinguishes the older advance-balance table from canonical HR records.
- Added a QA-only read RPC for completed cashier service work, restricted to the authenticated employee's own records except when the live owner role selects an employee. Applied QA migrations `20261119135000_hr_completed_service_activity` and `20261119135200_hr_completed_service_activity_acl`. Read-only privilege inspection confirmed `anon` cannot execute either function, `authenticated` can execute only the public wrapper, and the private implementation is not directly executable by API roles. A no-session SQL call failed closed with `42501 Active staff access required`. No rows were inserted or changed.
- Added HR completed vehicle/service details with today/current-week/current-month selectors and explicit empty/error states, plus PDF export from the immutable approved payroll snapshot in Arabic/English. PDF test creates bytes using a synthetic in-memory snapshot only; no QA payroll data was created.
- Latest focused run: **42 tests passed** across AdminConsole, employee admin, HR payroll/activity/export, and commission presentation. Targeted analysis had one informational lint (`use_null_aware_elements`) and no errors before the final small range/PDF edits; rerun clean analyzer after resume. Earlier PDF generation emitted a missing-glyph notice for Helvetica punctuation, which was replaced with ASCII separators; the updated PDF test has not been rerun after that final glyph change.
- Wider QA code suite: last run finished **118 passed / 11 failed**. Known failures: 6 `cashier_touch_design_test.dart` cases and 2 `cashier_live_catalog_test.dart` cases do not mark their service fixtures as having a verified available vehicle-class price, so the POS correctly disables the service and downstream test setup fails; 2 `cashier_checkout_test.dart` mixed-issue retry cases observed 3 mutations where the test expects 2. One additional failing case was in the truncated combined output; rerun the affected grouped suite before any release build.
- Latest employee HR Web artifact `build/staging_web_employee_hr_fix_20261119` predates the approved subsection tabs and new HR activity/PDF UI, so it is **not** the final artifact. Do not treat it as complete or publish it. Temporary tunnel and local web server have been stopped per owner request; the QA URL is currently offline until explicitly restarted.
- Still pending: authorized QA Owner browser session and controlled test employee mailbox; real employee invitation/delivery, 3000 EGP/10% compensation, completed assignment/commission, advance, self-only cross-account HTTP tests, and reload persistence; explicit advance repayment/installment schedule and balance; updated web build plus broad regression pass; live cashier, booking, catalog, report export, settings save and printer checks. No production access/change, official publication, or customer/employee mail was performed.
- To resume: verify the restore manifest, rerun the mentioned POS cases and targeted analyzer after the final edits, finish payroll repayment rules and PDF visual review, obtain a controlled QA test mailbox and Owner OTP session for live QA only, then build/inspect the updated QA Web artifact. The prior staging URL needs its server and Cloudflare tunnel restarted; current allowlist is `alaasabiha633@gmail.com`.


## QA resume checkpoint and current preview — 19 November 2026

- Verified stop-safe restore source `work/checkpoints/stop-safe-handoff-20261119T141927Z` (45/45 SHA-256 entries). No Git reset/stash/clean or destructive file action; the existing working tree is intentionally still dirty. New working source is preserved in `work/checkpoints/resume-safe-qa-20261119T152900Z/` with a checksum manifest.
- Target Supabase is QA project `aspijgoujajgyfgvdcav`; status `ACTIVE_HEALTHY`. No production project/data accessed. No QA business-row writes during this resume.
- Current QA Web build: `build/staging_web_resume_20261119`; JavaScript SHA-256 `3881ac48271554b4eb81fbd748fe43fe4d6f40aa076c5a3565512524e226c329`. The compiled artifact uses the QA Supabase host and excludes the production project host. Local root and SPA assets returned HTTP 200; static preview rejects writes.
- Protected temporary preview: [Sabiha Hub QA](https://jvc-afford-customize-surge.trycloudflare.com). External requests return HTTP 302 to Cloudflare's pre-existing OTP gate; this is not an unauthenticated public deployment. Mac, loopback preview on port 8891, and `cloudflared` must stay online. Authenticated behavior after OTP was not verified.
- Regression results: focused related suites **86 passed**; targeted `flutter analyze` clean; `git diff --check` clean. Full Flutter suite **859 passed / 6 failed / 13 skipped**. Remaining failures: four offline walk-in/registration widget lookup failures and two loyalty unavailable-balance-label failures. No assertions were altered to conceal them.
- Invite form fixes and QA `staff-admin` v3 are present; no live staff, invitation, password reset or mailbox delivery test was performed. Owner OTP/session plus a controlled, approved test mailbox is needed.
- Real POS/invoice coverage remains blocked by current QA catalog state: no active products, no active cashier profile, and no service with Sedan/SUV prices. Do not populate invented data or report successful invoice/tax/commission end-to-end verification. Payroll UI/tests are partial; installment schedule, full service activity/payroll statement requirements and authenticated employee isolation still need completion. No physical-device test or new APK was performed.


## Regression closure and refreshed QA artifacts — 19 November 2026

- Reproduced and fixed all six failures from the earlier full run. The loyalty card's unavailable/zero states now explicitly say its lifetime visit balance is not redeemable and remains separate from legacy points. The Arabic registration widget fixtures now select the vehicle class using the active locale. The walk-in recovery screen exposes a disabled preparation affordance when a saved reception context is present but not ready; the widget test scrolls the virtualized list item into view before reading its enabled state. Invoice printing uses the consistent label “Print / Reprint”, and its exact-label regression assertion follows the new casing. No business assertion was removed or weakened.
- Full suite after fixes: **865 passed / 0 failed / 13 skipped**. The four directly affected test files passed 36/36; the additional loyalty/invoice regression group passed 29/29. Flutter analysis passed for the changed resume/failure files and `git diff --check` passed.
- Latest QA Web release: `build/staging_web_verified_20261119`; `main.dart.js` SHA-256 `06afe7519527600ccee604ce41ad8d351464cc16cc195fb2786024a86bd02cbd`. Bundle scan found Supabase QA host `aspijgoujajgyfgvdcav.supabase.co` and no production host. Local root/SPA returned HTTP 200 and POST returned 405. The currently served temporary, OTP-gated preview is [Sabiha Hub QA](https://jvc-afford-customize-surge.trycloudflare.com); an outside request returned HTTP 302 to the Cloudflare email OTP gate. The link requires the Mac, loopback port 8891 and the Cloudflare tunnel process to remain active. No authenticated post-OTP browser flow was performed.
- New arm64 QA debug APK: `build/staging/android/sabiha-hub-qa-debug-20261119-resume.apk`, package `com.sabihahub.app`, versionCode `2024`, SHA-256 `c955728442577d6558ef0aa207f28e2a3285afb32bf8a8e120fc3baa7cebfbd0`. APK metadata and embedded QA/production-host scan passed. The prior `app-debug.apk` was preserved byte-for-byte at SHA-256 `86363c253beccad1dc1f70e17dd753162371a85f54a2e92a0f3f1f1f995d349d` and separately copied to `build/staging/android/sabiha-hub-pre-resume-debug-20261119.apk`. APK signature verification and physical install were not possible in this environment because the Android signing verifier could not locate a Java runtime and `adb` is unavailable/no device is connected.
- The browser artifact and debug APK were built from QA defines only. No release signing, production deployment, official-site change, test employee, invitation, reset email, payment, or QA business-row mutation occurred.
- Still blocked from proving real employee and cashier transaction workflows: no active authenticated Owner session for this pass; QA still has no active cashier profile, active products, or Sedan/SUV service rates. Consequently actual employee salary/commission/advance persistence, invite delivery, role isolation, real saved invoice/tax/commission, catalog updates, report persistence/printing, and owner setting writes remain unverified. The APK is a successful build but was not installed on a physical device.
- Current local preview and both artifact outputs are preserved without replacing earlier builds. The worktree remains intentionally uncommitted; no reset/stash/clean/delete/force-push was used.

## 2026-11-19 — Latest Revel/cashier QA build and authentication blocker

- Web build: `build/staging_web_revel_cashier_20261119`, built from `local-config/supabase-qa.local.json`. Local `/` and `/main.dart.js` returned HTTP 200. Bundle scan found only the configured QA Supabase host.
- Focused UI regressions: **65 passed** across admin navigation/report, Arabic/English brand layouts, cashier catalogue/class pricing, quote draft and customer binding. Flutter analyze on the changed admin/cashier/chart code passed. Latest chart regression shows an explicit no-data state when rows lack server `cairo_hour`; no demo numbers are inserted.
- The before-edit checkpoint `work/checkpoints/revel-cashier-before-20261119T175544Z/` has 9/9 files verified by SHA-256. No reset/stash/clean or production change was made.
- Cloudflare Access finding: `--allowed-mail` correctly starts a protected Quick Tunnel OTP flow, but after login the browser is sent to MyIdentity (`sso.cloudflare.dev`, `APP-CFA-cf-sec`) instead of completing Quick Tunnel auth. The Cloudflare dashboard account has not completed Zero Trust setup and has no QA Access policy configured. The active tunnel remains protected; its process and auth policy were not changed. Cloudflare's official cloudflared issue #1752 describes a still-open protected Quick Tunnel post-OTP session/callback failure; the installed CLI is 2026.11.1. Do not treat the current external link as a verified login route.
- Actual live owner-console/cashier interactions are still blocked. Safari local QA had an unsaved service edit open, which was not discarded. Do not reload that tab without the owner confirming the form is safe to abandon. No service click/save/payment was performed against live QA data.
- To make a stable alternative protected route, configure a Cloudflare Zero Trust Access application for the QA hostname with One-time PIN and the approved email allowlist. This is a security-policy change and must receive action-time confirmation before applying. Otherwise wait for Cloudflare to fix Quick Tunnel auth.

## 2026-11-19 — Cashier empty-draft recovery and current Access callback

- Reproduced the cashier dead end in the actual QA owner session: reopening an empty quote-only draft displayed a stale-catalogue warning, hid customer/car binding, and disabled the start-draft control. `get_cashier_reviewed_context`, `get_cashier_reviewed_draft`, and `get_cashier_draft_subject` calls returned HTTP 200; the failure was client-side state logic.
- Fixed recovery so catalogue reviews run only for saved drafts with at least one line. An empty shell has no saved prices to invalidate and now stays clean, keeping the customer/vehicle selector available. Added a regression test for reopening a persisted empty draft with a simulated catalogue review warning. Focused cashier draft tests: **10 passed**; `flutter analyze` on the affected source/tests and `git diff --check` passed.
- Built QA Web artifact `build/staging_web_cashier_empty_draft_fix_qa_20261119` using the QA Supabase project plus explicit staging/remote-staging guards. JavaScript SHA-256: `b51a19f3400a50b02d282d1d7c292c981717a84813e7eb1b2d44c9a8a787a035`. Bundle scan found the QA host and no known production host. The verified approved SH logo asset is included. Local root, bootstrap, JS and logo return HTTP 200; POST returns 405. Safari visibly rendered the QA banner, approved logo and application home.
- Before-edit recovery snapshot: `work/checkpoints/cashier-empty-draft-before-20261119/`; targeted source/test copies and prior web artifact retained. No reset/stash/clean and no production change.
- Cloudflare: replaced the temporary tunnel with a new Quick Tunnel restricted to the confirmed owner mailbox, correcting the prior recipient typo. It shows Cloudflare's email/OTP form (not MyIdentity) and remains protected. After a user-submitted OTP, Cloudflare returned `Forbidden`; the tunnel log reports `broker assertion identity is not authorized` before origin selection, so this attempt did not reach Flutter/Supabase. The exact allowed address is the primary owner mailbox; awaiting confirmation that the same address was used, then a fresh OTP attempt. Do not disable the allowlist or bypass the callback.
- Operational QA snapshot (read-only): 1 customer, 0 vehicles, 3 active services, 0 active products, 0 Sedan/SUV service price rows, 1 active staff profile, 0 open shifts, 0 invoices, 0 payment events; 11 persisted quote-only empty drafts. Consequently customer/vehicle/service+product/worker commission/payment/report workflow remains **untested** and is blocked by owner access plus missing QA fixtures. No real payment or invoice was created.

## Cloudflare OTP recipient correction — 2026-11-20

- Root cause for `identity is not authorized`: the QA owner auth record is `alaasabiha6@gmail.com`, but the stopped Quick Tunnel had been started with a different allowlisted address (`alaasabiha633@gmail.com`). This was recipient mismatch at the OTP broker, before the app origin; it was not a MyIdentity credential issue.
- Restarted the protected Quick Tunnel with a single allowed recipient matching the QA owner Auth email. Corrected protected URL: `https://shareware-layers-swap-cute.trycloudflare.com/`. The Cloudflare Access email/OTP form is visibly loading. No auth code was requested or entered by the agent.
- Origin is loopback-only at `127.0.0.1:8891`, serving the pinned QA artifact `build/staging_web_cashier_empty_draft_fix_qa_20261119`. GET/HEAD work; writes are rejected (405). The artifact's `main.dart.js` SHA-256 is `b51a19f3400a50b02d282d1d7c292c981717a84813e7eb1b2d44c9a8a787a035`; static inspection confirms the configured Supabase QA project ref.
- Live QA inventory is insufficient for the requested cashier scenario: one existing customer, no vehicles, one owner staff profile (no worker), three active services, no product, one closed shift, and no invoices. Existing customer/shift were not used or changed. After owner login, create visibly labeled synthetic QA customer/vehicle, a worker through the approved owner flow, and a QA product through the UI; use the existing service only if its Sedan/SUV prices are available, otherwise add a clearly QA-labeled service fixture. Keep all actions in QA, no gateway payment, and verify persistence by reopening the draft/invoice.
- Pending user action: owner must submit their QA email to Cloudflare and enter the OTP personally. Never request or record the OTP in chat. After authenticated owner screen is visibly present, continue the browser-driven cashier flow.

## Direct POS QA build — 2026-11-20

- Current candidate: `build/staging_web_pos_direct_qa_20261120` (QA Supabase defines only), JS SHA-256 `af8da0190be90eebe437f5eb3975c460fc1b1af10369db90ad8bcc26859adc99`.
- Direct item add, optional customer association, class-priced service selection, and draft autosave/reopen are implemented. Targeted cashier verification passed **42 tests**, including the 30-second reopen scenario. Local loopback root and main JS return 200; Cloudflare external URL remains OTP gated (302). No public exposure or production update.
- QA database has no active class-specific Sedan/SUV rates, products, or non-owner active workers. Real sale/commission/payment/report scenarios remain unverified; invoice issue path still requires customer/car for service and needs a secure guest-cashier route. No real or QA payment was issued.
- To resume browser testing, owner must complete OTP personally at `https://shareware-layers-swap-cute.trycloudflare.com/` while the Mac's read-only QA server and tunnel remain running, then say when the owner console is visible. Before checkout testing, prepare clearly synthetic QA catalog/staff data and use a non-gateway QA payment path.

## 2026-11-20 — Unified admin visual system and sales chart

- QA-only source update applies compact Sales Summary styling through shared admin components across reports, cashier, employees, catalog, inventory, finance and settings; preserves existing functions and SH assets. Supports Arabic RTL and English LTR.
- Owner overview and Sales Summary now share an interactive chart: hour/day/week/month/year, line/bar, prior-period comparison, point values, responsive layout and explicit zero state. Daily series comes from existing owner-only `get_branch_owner_report` using Cairo dates and active invoices. It represents sales, not payment collection; unsupported detailed filters show a message. The financial strip separates sales, collected cash, verified terminal card amounts when available, unclassified electronic payments, discounts and taxes.
- Focused admin/report/chart tests: **41 passed**; targeted analyzer and diff check clean. Widget goldens updated for bilingual zero-data report; no live owner screenshot has been captured yet.
- QA release candidate: `build/staging_web_admin_sales_chart_20261120`, JS SHA-256 `7c43c4ce6dcb9c4b8a5c1b9171acef2ac9068fc72f21aa12744ac4b8ae99383a`; built with QA defines, bundle scan found only QA Supabase host `aspijgoujajgyfgvdcav.supabase.co`. Loopback read-only origin `127.0.0.1:8891` returns 200 for root and JS and rejects writes; protected URL remains `https://shareware-layers-swap-cute.trycloudflare.com/`, redirects to Cloudflare email OTP (302), not public.
- Live visual check awaits owner entering OTP personally. After access, capture actual owner overview and Sales Summary and verify live data/zero state. No production access, schema/data mutation or sample sale was performed. Restore point: `work/checkpoints/admin-sales-chart-before-20261120/`.

## 2026-11-20 — Owner catalogue save/edit repair

- Root cause confirmed from QA Postgres error logs: catalogue writes failed server validation with `22023` (`Explicit valid bilingual catalogue item required`). The UI did not validate all required fields or surface a useful error; no evidence indicates production was involved.
- Implemented bilingual description support, required-field and numeric validation, clear localized failure feedback that retains input, success feedback only after RPC confirmation, explicit row edit controls, and audited inventory ledger use for product stock changes. Existing owner RLS/RPC restrictions, idempotency and audit trail remain in place.
- Applied migration `20261120101500_owner_catalog_bilingual_descriptions.sql` to QA project `aspijgoujajgyfgvdcav` only. Read-only verification: authenticated owner RPC allowed, anonymous denied, stock-count RPC present. Migration changed no catalogue rows.
- Targeted editor tests **6/6 passed**; focused analyzer and `git diff --check` clean. Build: `build/staging_web_owner_catalog_fix_20261120`; JS SHA-256 `b1815e52adf4725aec1b68cc23ae0365080c84ee5193383fb1cac2db85e4e7f0`. Local QA origin `127.0.0.1:8891` serves app assets and rejects write methods; protected Cloudflare URL remains OTP-gated.
- **Not operationally verified yet:** creation/edit/disable/reenable for QA-labeled service and product via the authenticated UI, persistence after reload, and updated service price in cashier. Waiting for owner to finish OTP. No existing catalogue item was changed and no business fixture was created. Do not claim live completion until the interface and persisted QA rows are confirmed.

## Live owner UI — service create and edit — 2026-11-20

- In the protected QA owner UI, created QA-only service `خدمة QA تجريبية 20261120` / `QA Test Service 20261120` (EGP 137, 45 min; sedan 137 / SUV 180). The page showed the post-RPC save confirmation and the new row appeared without restarting.
- Edited the same test row to `خدمة QA معدلة 20261120` / `QA Edited Service 20261120` (EGP 145, 50 min; sedan 145 / SUV 190). UI save confirmation appeared. The editor's Reload action reloaded it; read-only QA SQL independently confirmed these persisted values and `is_active=true`, `is_public=true`. QA item ID: `49f44701-d862-4dcd-a305-7833fed9bd3e`.
- Product workflow, service disable/reenable, cashier price display, and browser full-refresh verification are still outstanding. Full browser reload redirected the temporary tunnel session to MyIdentity; no credentials were entered. The QA test service is left active/published for cashier validation. No existing business records changed and no payment made.

## Live QA follow-up — owner service toggles and POS blocker — 2026-11-20

- Owner OTP succeeded and the real owner console loaded through the protected QA tunnel `https://shareware-layers-swap-cute.trycloudflare.com/`. The owner overview showed the original SH logo, the sales chart, and a true no-sales zero state. QA only; no protection changes.
- Real owner UI toggles were tested on QA service `خدمة QA معدلة 20261120` (ID `49f44701-d862-4dcd-a305-7833fed9bd3e`): deactivate/save, reactivate/save, unpublish/save, republish/save. UI confirmed disabled/active status; final service state is active and published. No other catalogue items were changed.
- Cashier UI displayed this QA service at EGP 145. Existing services without a configured Sedan rate correctly showed an unavailable message rather than using a generic rate.
- POS draft/quote save failed with the server validation `55000: Active owner-reviewed tax classification required`; read-only QA check found no active owner-reviewed tax classification for the test service. No invented tax value, invoice, or payment was created. Until the owner provides/records the approved classification and its evidence, live invoice/commission/report scenarios remain blocked.
- Product UI creation/edit and persistence were not completed. Existing stale draft visible in cashier was left untouched. Full reload persistence and historical invoice pricing were not verified.
- Direct-catalog POS widget test now models selecting a service, Sedan, then a product. Focused owner/cashier test group passed **8/8**; focused analyzer and whitespace checks passed.
- Checkpoint retained: `work/checkpoints/catalog-editor-before-20261120T072300Z/`. No production writes, real customer changes, payment gateway use, invitation email, or Cloudflare Access policy changes occurred.

### QA product UI save/edit continuation — 2026-11-20

- Created the clearly labeled QA product `منتج QA تجريبي 20261120` / `QA Test Product 20261120` in the real owner catalogue UI at EGP 25. It appeared in the list and survived the editor reload. Product was marked active and published and given one labeled QA stock-count unit.
- Edited its price to EGP 35 with an audit reason; the refreshed catalogue list displayed EGP 35 and active status. This verifies real owner-UI creation/edit persistence. No existing product was touched.
- Could not stably reach POS from the owner menu during this browser session, so cashier product-card visibility remains unverified. Product fixture remains in QA with a clear label.


## QA cashier sales and commission run — 2026-11-20

- Verified the pre-change restore manifest `work/checkpoints/catalog-editor-before-20261120T072300Z/manifest.sha256`: all six entries match. No application source or database schema was modified in this run.
- Read-only QA verification: test service `خدمة QA معدلة 20261120` / `QA Edited Service 20261120` (item `49f44701-d862-4dcd-a305-7833fed9bd3e`) is active/published with Sedan EGP 145 and SUV EGP 190; test product `منتج QA تجريبي 20261120` / `QA Test Product 20261120` (item `1ff94497-fcd6-4364-a26f-cbe182e50ebe`) is active/published at EGP 35. Both are clearly marked QA fixtures.
- The QA branch currently has **0 active owner-reviewed tax classifications**, **0 invoices**, **16 pre-existing saved drafts** (left untouched), **0 open cashier shifts**, **0 active legacy business_workers**, **1 active Auth staff profile**, and **0 service commission policies**. The checkout/quote server correctly blocks an unreviewed item with `55000: Active owner-reviewed item tax classification required`; no tax class or legal evidence was invented.
- Code-level focused cashier/catalog/report/commission regression run: **24 passed / 0 failed**. This verifies local behavior only, not real QA invoice, payment, report or commission posting.
- Local QA origin `127.0.0.1:8891` responds HTTP 200 for app shell, bootstrap and compiled Flutter bundle; ports 8892/8893 have no listener. Fresh Cloudflare Quick Tunnel: `https://encoding-hong-demand-conditional.trycloudflare.com/`, OTP gate restricted to the previously authorized owner email; unauthenticated probes for the app shell/bootstrap/bundle each returned HTTP 302 to the OTP page. No Access policy was weakened. Cloudflare documents Quick Tunnel URLs as temporary and tied to the running `cloudflared` process; this host changes when a new tunnel is started.
- Owner login and live UI verification are waiting on the owner to enter the OTP in the open browser. Current blocker after login remains missing owner-reviewed tax evidence. The existing cashier uses authenticated `staff_profiles` IDs for service crews/commission; the legacy `business_workers` table is not exposed to the app and cannot be used as three non-login crew records under the current reviewed path. No fake auth users were created.
- No invoice, payment, refund, customer, worker, tax-review, production, or existing draft row was created, edited, or deleted in this run. Cash checkout and report/commission proof remain pending.

## QA preliminary draft and tax-review continuation — 2026-11-20

- Updated the Owner Settings tax section with clearly labeled official ETA subtypes (V003–V010), plus the exact inputs required before owner review. The owner must supply each item's legally applicable treatment, explicit rate, basis and evidence/specialist-review reference. The UI does not select a rate, claim legal validation, or submit to ETA.
- Added and applied migration `20261120113000_cashier_preliminary_unpriced_drafts.sql` to QA project `aspijgoujajgyfgvdcav` only. It introduces an authenticated, branch/session-bound preliminary-draft RPC and adds preliminary status to the cashier draft list. It accepts item IDs, quantities, optional car class and permitted worker IDs; it stores no client prices/totals/tax. It sets `can_issue=false`, `payment_enabled=false`, and `earned_commission=false`. Normal tax review, quote, issue and payment gates remain in force. Verified the RPC exists, authenticated can execute, anonymous cannot, and the draft reader exposes preliminary status.
- The cashier now offers a saved unpriced request only after the server reports missing active owner-reviewed tax classification. It displays an explicit no-invoice/no-payment/no-earned-commission status and lets the cashier reopen the saved item lines to recalculate after review. This behavior has widget coverage; no real QA preliminary draft was written in this pass.
- QA read-only verification: **0** active reviewed tax items, **0** pending tax proposals, **0** invoice postings, and **0** active non-owner employment rows. The already-existing 16 drafts were not edited. There is no valid worker profile for the requested crew-selection/commission test, and creating fake Auth users or bypassing the worker profile/branch constraints is expressly excluded.
- Focused tests: cashier draft + draft reader + owner tax settings **26 passed / 0 failed**. Includes Arabic and English at narrow and desktop widths, unreviewed-tax fallback, and reopening without checkout. `git diff --check` passed.
- Built QA web release to `build/staging_web_tax_preliminary_qa_20261120`; `main.dart.js` SHA-256 `9439119a6a189b60bcfd780444276533adbbad060a8ac87268089bf0ae3e0a11`; scanned bundle contains only `aspijgoujajgyfgvdcav.supabase.co`. The read-only origin at `127.0.0.1:8891` now serves this artifact. Root, `/index.html`, Flutter bootstrap, `main.dart.js`, and the SH SVG return HTTP 200; POST returns 405. The preceding served artifact is preserved and verified at `work/checkpoints/live-qa-origin-before-20261120T0938Z/`; source-before-change files are preserved and verified at `work/checkpoints/tax-preliminary-draft-before-20261120T/`.
- The protected Quick Tunnel `https://encoding-hong-demand-conditional.trycloudflare.com/` currently returns Cloudflare's OTP authorization redirect (HTTP 302) for unauthenticated requests. OTP stays limited to the previously authorized owner email. A Cloudflare named/stable Access hostname is not configured/available in the current account context; Quick Tunnel URLs can change and should not be described as permanent. Do not weaken Access or attempt MyIdentity.
- Not yet tested in the actual owner UI: create/reopen the new preliminary draft after login, final classified quote, worker commission, sale/payment simulation, invoices/reports/chart reflection, and screenshots. The owner must provide specialist-reviewed tax treatment evidence for each QA catalogue item and complete the owner acknowledgment before any final invoice scenario. An active authorized non-owner QA employment profile with branch access is also required for a real worker commission run. No real payment or production action occurred.
- Owner's latest protected-login attempt reached `sso.cloudflare.dev` MyIdentity (`APP-CFA-cf-sec`) after the Quick Tunnel broker instead of completing an email OTP session. No MyIdentity credentials were entered. This is upstream of the local QA server. The current Quick Tunnel hostname is temporary and its login path is not reliably completing; a Cloudflare admin must configure/repair a named, protected Access application with One-time PIN and the existing single-owner allowlist. Keep Access protection enabled; no policy was changed.
- Owner approved designing a separate operational crew roster without login accounts. This is a design approval only: no roster migration, owner management screen, cashier assignment integration, or test roster records exist yet. Build it branch-scoped with owner-authorized server commands, its own identifiers, audit history and explicit commission rules. Do not reuse the legacy `business_workers` table as if it were already part of POS or create dummy Auth profiles. Real earned commission and payroll/reporting require the associated completion ledger integration and verification.
- Owner will send specialist-approved classification values. No final priced quote, tax invoice, payment or sales test can proceed until each QA item has approved mode, explicit rate, ETA subtype, legal basis, supporting evidence reference and owner acknowledgment.
### 2026-11-20 — latest resume check

- Cloudflare OTP attempt ended in an error. Browser evidence showed Quick Tunnel redirects to Cloudflare MyIdentity (`sso.cloudflare.dev`) before the app origin. No bypass, credential guess, or Access policy change was made. Need a Cloudflare administrator to configure a stable protected Access application using the approved email OTP flow (or repair the tunnel broker); until then, live QA owner testing is blocked.
- Tax approval data is still pending from the owner/specialist. Active reviewed QA classifications remain zero. The preliminary unpriced draft path can save/reopen an order shell only; issuing a tax invoice, confirming payment, or earning commission remains blocked pending verified tax setup.
- Owner approved the design direction for branch-scoped operational workers without login accounts. Existing Auth staff/commission schemas cannot safely accommodate this by fake profiles: `staff_profiles.user_id` references `auth.users`, and the frozen commission ledger references `staff_profiles`. Legacy `business_workers` is disconnected. No workers were inserted and a full adapter for selection, commission ledger, completion eligibility and payroll/report output remains outstanding.
- No QA invoice, payment, customer, or worker data was added in this inspection. Checkpoints and test/build details are recorded in `PROJECT_HANDOFF.md`.
### 2026-11-20 — no-login worker feasibility and Access check

- No-login workers need a separate operational identity. `staff_profiles.user_id -> auth.users.id` and cashier commission FK constraints prevent safe use of fabricated staff profiles. The old `business_workers` table is not wired into POS quote/assignment, service completion earnings or employee commission reports. No worker fixtures have been inserted; avoid creating partial rows until a complete operational-worker adapter is implemented.
- Quick Tunnel still redirects through Cloudflare Access `login.trycloudflare.com`. There is no named-tunnel credential/config or Cloudflare admin connector on this host, so a stable protected Access app cannot be provisioned here. Keep Access enabled; named tunnel/One-time PIN configuration requires an authorized Cloudflare admin.
- QA still has no owner-approved tax classification. The existing preliminary unpriced save path remains the only allowed invoice draft path for unclassified items; final invoice/payment stays blocked. Do not claim live POS, commission, reporting, or chart verification until tax approval and owner UI access are available.

## 2026-11-20 — operational worker and commission QA update

- QA-only operational worker schema and adapters are applied. Three isolated worker fixtures (`عامل تجريبي 1` through `عامل تجريبي 3`) exist on the QA branch with EGP 3,000 salary, 10% default commission, no Auth identities, and no invitations.
- The staff admin Edge Function v4 is deployed to QA with JWT verification enabled; unauthenticated POST was rejected with 401. Direct access to operational worker/commission tables is denied to anon/authenticated; private RPCs and branch/owner checks are the data path. Per-service commission rules support percentage/fixed amounts, snapshots are before-discount, crew split is even, earning is gated on service completion plus confirmed sale, and refunds create reversal ledger entries. A QA read-only calculation returned EGP 5 per worker for EGP 100 at 10% split between two workers.
- Fixed the commission report gateway so the public wrapper executes the owner-checked private function under its definer context; owner validation remains inside the private report. QA `staff-admin` list/create/update/archive/reactivate/link actions were not tested with a live owner JWT in this pass.
- New Web QA artifact: `build/staging_web_operational_workers_qa_20261120` (bundle SHA-256 `88acdb6b15b6bbd3b0dc4fd5f0af7c76f3f6497f32f88e8c7112e9cf27830b6f`). Loopback port 8891 serves it read-only; root, bootstrap and bundle are HTTP 200, POST is 405. The previous origin artifact/server script are preserved at `work/checkpoints/qa-origin-before-operational-workers-20261120/`.
- Tests: 55 focused Flutter tests passed; employee UI/tests analyzer clean; diff whitespace check clean. QA private tables appear in the Security Advisor's RLS-enabled/no-policy INFO lint because they are intentionally private RPC-only tables with no direct anon/authenticated grants. Other pre-existing advisor warnings remain.
- Not verified live: authenticated owner UI worker creation, draft save/reopen on QA, completed service, invoice, payment/refund, earned commission, report/chart rendering. No real or QA sale/payment was posted. The existing 16 QA drafts were left unchanged.
- Tax gate: there are zero active owner-reviewed QA tax classifications. Final quote, tax invoice, and payment stay disabled pending specialist-provided tax mode/rate/ETA subtype/legal basis/evidence reference and owner review. Do not infer these values.
- Cloudflare: temporary Quick Tunnel URLs are OTP-protected (unauthenticated HTTP 302 to Access) but may redirect to MyIdentity and are not stable. A Cloudflare account administrator must provision a named tunnel/host credentials, route the QA hostname only to `http://127.0.0.1:8891`, and create a self-hosted Access application for that hostname with the existing single-owner email allowlist and One-time PIN enabled. Do not disable Access or create a public/bypass policy. Current temporary URL checked: `https://encoding-hong-demand-conditional.trycloudflare.com/`.
- Read-only DB contract test `supabase/tests/operational_worker_commission_estimate.sql` passed on QA: pre-discount commission split, direct-table access denial, and snapshot idempotency constraint verified. No business transaction was created.

### 2026-11-20 — per-line vehicle classes and live POS QA

- QA-only cashier patch now carries Sedan/SUV independently on each service line. Live QA log diagnosis found and repaired the JSON key alias error; the fixed forward migration is `20261120131000_repair_cashier_per_line_vehicle_key_validation.sql`.
- Authenticated local QA UI saved a preliminary draft with Sedan 145 EGP, SUV 190 EGP, product 35 EGP, and operational test worker assignment. Initial displayed estimate was EGP 370 before tax. The record remains unissuable/unpayable; no invoice, payment, or earned commission was created. DB readback verified the line payload and flags. Reopening was exercised; later QA fixture lines are retained in draft `3607585b-4f18-425b-ba9e-4d481626eae5` version 10.
- Flutter analyze clean, focused POS suite 51/51 passed, `git diff --check` clean. Local viewport was 584px, so desktop visual QA is outstanding.
- Full POS redesign and secure PIN session lifecycle are still outstanding. Final invoice/payment/commission testing awaits specialist-approved and owner-reviewed tax values for each QA item. Stable protected Cloudflare hostname requires an account administrator. Production untouched; no real payment.

### 2026-11-20 — owner tax registration status setting

- Applied `20261120131533_owner_tax_registration_status` to QA project `aspijgoujajgyfgvdcav`; production was not modified. The branch status starts unconfirmed and records registered/not-registered only after an explicit owner attestation and reason. This is not legal verification and does not enable tax collection, issue, or ETA.
- Owner tax settings UI now exposes the branch status in Arabic and English. The database table has RLS enabled and direct reads denied; public RPC wrappers are invoker functions and anon execute is denied. QA check: table exists, RLS true, 0 status rows. No owner attestation was submitted.
- Validation: `flutter analyze lib/owner_tax_invoice_settings.dart test/owner_tax_invoice_settings_test.dart` clean; `flutter test test/owner_tax_invoice_settings_test.dart` 10/10 passed.
- Current browser remains on local cashier open drafts rather than owner settings, so no visual owner submission was verified. Ordinary walk-in invoice issuance/receipt, cash collection, PDF/print and report reflection remain unimplemented/unverified as an end-to-end QA sale. Existing service invoice issuance still requires reviewed tax classification and customer/car binding. Preserve these gates; no invoice or payment was created.
- QA web bundle `build/staging_web_tax_registration_qa_20261120` (SHA-256 `9511ae751b2695482e6d20514eb2945dd320c7339037c07c870ece146b1aebfa`) is served read-only on 127.0.0.1:8891; bundle scan found only `aspijgoujajgyfgvdcav.supabase.co`. Root, Flutter bootstrap, main JS and approved SH PNG return HTTP 200; POST is blocked with 405. The real authenticated UI displayed the registration status card and both options in Arabic; owner canceled before acknowledgment/save. QA database remains at 0 registration rows.

### 2026-11-20 — owner tax session continuity and QA receipt status

- Owner saved the explicitly selected QA-only tax-registration declaration from the authenticated owner screen. Read-only QA verification: branch `cdfebc95-f914-46a7-af66-25feb5e472ee`, version 1, status `registered`, reason explicitly says the owner attested in QA and documents were not reviewed in-app. The schema/function keeps software verification false, VAT/issuance unlock false, ETA disabled. This is an owner declaration, not proof of registration.
- Fixed auth-event handling so session refreshes and same-user auth updates do not disable owner tax settings; sign-out/user change still invalidates access. Added regression coverage. Focused Flutter tests 11/11 passed, analyzer clean, diff check clean. Rebuilt QA Web to `build/staging_web_tax_receipt_session_fix_v2_20261120`, JS SHA-256 `164b5ee9df1dc7ab12e7b9c971592fa6a91e7842f305066fe81c2c29ebfab7ab`. QA-only host verified; current read-only loopback origin `127.0.0.1:8891` returns 200 for root/JS and 405 for POST. Actual owner UI after reload showed the persisted status and enabled owner controls while keeping VAT/ETA and tax issuance blocked.
- The protected temporary Cloudflare URL still redirects unauthenticated traffic to `login.trycloudflare.com` (HTTP 302). Protection and allowlist were not altered. It is not a stable named hostname.
- PDF builder supports a tagged internal commercial receipt and A4/58/80mm layouts; focused renderer suite passed 3/3 in this continuation. End-to-end commercial receipt issuance is not implemented/verified: there is no safe mixed Walk-in service/product issuer feeding stock, cash confirmation, service completions, earned commissions, sales reports/chart, and printable document snapshot. No invoice, payment, stock movement, commission, or sale was created in this run.
- No production data/site, actual customer data, or real payment was touched. See `PROJECT_HANDOFF.md` for the remaining server workflow and legal evidence gate.

### 2026-11-20 — walk-in cashier and draft persistence check

- Authenticated owner UI on `127.0.0.1:8891` displayed an optional customer link and the saved QA draft with Sedan/SUV lines and a product. Applied a 20% draft discount: EGP 620.00 subtotal, EGP 124.00 discount, EGP 496.00 estimated before tax. This is an estimate, not an amount collected or a receipt.
- Selected QA-only `عامل تجريبي 1` for a service. Saved and re-opened the same five-line preliminary draft after browser reload; UI and read-only QA database both confirmed it remained open at version 14, without a customer. QA payload contains independent Sedan/SUV vehicle class values and that worker assignment.
- Sales dashboard remained EGP 0.00 with zero-state chart. QA has no reviewed tax item classifications and no business invoices/payment events. No issue, payment, stock movement, or commission earning was triggered.
- A true simulated checkout/receipt surfaced in production sales reports has not been implemented. Do not fabricate that result or contaminate real financial reports. Continue with an isolated QA simulation ledger/report if a display test is needed; canonical issuance/payment remains guarded until the tax specialist values and evidence are reviewed and applicability is confirmed.
- Legal use in Egypt still needs confirmation of VAT registration/charge treatment, item classification/rates and e-receipt mandate applicability for this taxpayer; owner attestation alone is insufficient. ETA remains off and is not the cause of the current gate.
### 2026-11-20 — owner declaration updated: establishment in formation

- The owner authenticated in the local QA app and saved `غير مسجل ضريبيًا` with the stated reason that Sabiha Hub is in formation and currently has no commercial registration, tax card, or VAT registration.
- Verified from the owner UI and a read-only query to QA project `aspijgoujajgyfgvdcav`: branch `cdfebc95-f914-46a7-af66-25feb5e472ee`, version 2, status `not_registered`. The UI reports VAT collection/tax-invoice issuance unavailable and ETA disabled; software verification remains false.
- The branch's price-display default still reads tax-inclusive. That display preference is not tax registration or an active reviewed classification; no VAT is being collected from this declaration. No classifications were approved, so canonical invoice issuance/payment and earned commission remain blocked by the existing reviewed-tax gate.
- No source, migration, catalog, invoice, payment, stock, commission, or customer data was changed. No simulation-only sales ledger is implemented, so no simulated receipt/report integration is claimed. Existing preliminary draft behavior remains separate from a posted sale.
- Next: implement a QA-only simulated sale lane with prominent test labeling, idempotent records, and dedicated reporting, isolated from canonical customer, financial, inventory, and payroll ledgers; test it from the actual QA owner interface. Keep the live-issuance guard in place until legal registration and item treatment are reviewed. Do not publish or touch production.

### 2026-11-20 — isolated POS simulation result

- QA-only tax status was set by the owner to `not_registered` (establishment in formation, no commercial registration, tax card, or VAT registration). VAT collection, tax invoice issue and ETA remain disabled. This is an owner declaration only.
- Before-change restore point: `work/checkpoints/qa-pos-simulation-before-20261120/`. Existing user changes were retained. Applied QA-only fix migration `20261120161500_qa_pos_simulation_price_lookup_fix.sql` for the `class_code` ambiguity found when saving the test cart.
- Actual owner UI at `127.0.0.1:8891`: saved, browser-reloaded and reopened Walk-in simulation `QA-SIM-20261120-000002`, then simulated cash. Contents: Sedan service 145 EGP / worker 1, SUV service 190 EGP / worker 3, QA product 35 EGP; total 370 EGP, discount 0, VAT 0. UI status became “paid simulated”. No real money was charged.
- Read-only QA DB confirmation: simulation row is `paid_simulated`, version 2, total 370 EGP and marked “QA SIMULATION — NOT A REAL SALE OR TAX DOCUMENT”; estimated commissions are 14.50 EGP and 19.00 EGP; one unit was deducted only from the isolated simulation inventory ledger. No canonical invoice exists with this simulation number. Real sales/payment/inventory/payroll ledgers were not posted.
- The dedicated simulation report showed total 405 EGP (the 370 EGP order plus a prior isolated 35 EGP test receipt), daily bar, 0 EGP discount, commission estimates and simulated inventory. It is separated from real sales.
- Actual UI generated A4, 58 mm and 80 mm PDFs; Chrome confirmed all downloads complete. A4 was opened and visually confirmed to have SH logo, QR, order number and test-only/non-tax/non-ETA warnings. A4 currently spans two sparse pages; 58/80 layout still needs visual inspection. Print preview opened; canceled before sending to a physical printer. No physical print verified.
- No non-zero discount was tested. Commissions are estimates only. This proves the isolated QA demonstration, not legal readiness or live checkout. Remaining: refine/inspect PDF layouts, check printer output, test nonzero discount and reversal/idempotency paths, obtain tax/legal review before real receipts. No production edits or payments.

### 2026-11-20 — audit of connected cashier, inventory, customer and loyalty request

- Read-only QA check confirms owner declaration `not_registered` remains at version 2; simulation `QA-SIM-20261120-000002` remains EGP370, paid simulated, EGP0 discount and VAT, explicitly labeled test-only. No duplicate transaction was created.
- Important boundary: this simulation is a separate ledger. It exercises the QA catalog and test-worker commission configuration, but its RPC explicitly does not write canonical invoices/payments, real inventory, or earned payroll. Its charts and stock/commission views are simulation-only. Thus the request for a connected system test has not been completed.
- QA contains canonical cashier/customer/loyalty/inventory routines, but current cashier checkout context declares offline customer-profile issuance unsupported. No safe customer-owned phone verification may be fabricated. The separate simulation has no customer or loyalty hooks.
- Remaining/unverified: connect a clearly test-marked QA order through supported cashier issuance and safe dependent ledgers/reports; customer creation/search plus consent/number ownership; points accrual/refund reversal; actual QA branch stock before/after and idempotent reversal; nonzero discount; tax-inclusive/exclusive preview in a sandbox-only calculation; inspect 58/80 PDFs and physical printing. Keep registration status, VAT and ETA restrictions in place. No customer, loyalty balance, canonical stock, invoice or payment rows were changed in this audit.

### 2026-11-20 — tax decoupling and QA integration scope check

- Inspected the current owner tax UI: registration attestation, price-display mode/rate default and per-item classification proposals exist. A registration-verified VAT enable switch, receipt tax-line preference, and non-persisted tax preview are not implemented. Keep VAT/ETA off.
- Existing QA simulation can run without ETA/classification, but does not link a customer, tax-preview state, or loyalty accrual. Its stock/commission/reports are isolated simulation records, not the normal operational ledgers. No new simulated payment, customer, inventory, points, or tax-setting records were written in this pass.
- Thus the user’s requested connected cashier→customer→sales→stock→worker→loyalty QA lifecycle remains incomplete. Do not report it complete until each integration and its reversal/idempotency behavior are exercised in QA with test labels.

### 2026-11-20 — Integrated POS simulation and cancellation (QA)

- QA project `aspijgoujajgyfgvdcav`, branch `cdfebc95-f914-46a7-af66-25feb5e472ee`; production untouched. Restore points: `work/checkpoints/qa-pos-integrated-simulation-before-20261120/` and `work/checkpoints/qa-origin-before-integrated-simulation-20261120/`.
- Applied simulation-only migrations `20261120175500`, `20261120180000`, `20261120181500`. Sale, payment, test customer/loyalty, inventory baseline/reversal, commission/reversal, chart and report remain in private QA simulation ledgers; canonical records are not written.
- Actual owner UI: Walk-in `QA-SIM-20261120-000003`; Sedan service EGP145 + SUV service EGP190 + product EGP35; workers 1 and 3 at 10%; subtotal EGP370, discount EGP37, simulated cash EGP333. Draft survived refresh/reopen; simulated pay and subsequent void worked. `QA-TEST-0001` earned 33 points; unverified redemption was blocked.
- Before / paid / after void: active simulation sales EGP405 / EGP738 / EGP405; discount EGP0 / EGP37 / EGP0. Fixture stock opening 10: balance 8 / 7 / 8 (gross sold 2 / 3 / 3, returns 0 / 0 / 1). Commission estimates worker 1 + worker 3: EGP33.50 / EGP67 / EGP33.50; the new sale’s EGP33.50 was reversed. Test customer points 0 / 33 / 0. UI and database agree after the report correction.
- 14% examples were preview only: on EGP333, inclusive tax EGP40.89 with total EGP333; exclusive tax EGP46.62 with preview total EGP379.62. VAT not saved or charged. Owner declaration stays `not_registered`; VAT and ETA off.
- A4 PDF with internal QR was generated and visually checked as test-only/non-tax/non-ETA. Initial PDF displayed “Not recorded” for payment method; source fix is in v5 but that label needs a fresh visual check. A4/58/80 renderer tests passed 4/4; physical printer and 58/80 rendered layout remain unverified.
- Build `build/staging_web_integrated_simulation_qa_20261120_v5`; JS SHA-256 `d74021a2350de2e34b1749e170bbdfc9f6da4dbba4ac57adf298515f4bd92259`. Local read-only QA preview at `http://127.0.0.1:8891/`. Scoped analyzer clean; invoice/PDF test 4/4 passed.
- Persistent owner tax toggles/preferences and legal-gated activation still need review; current 14% control is simulation preview only. Keep real receipts/payments disabled until legal requirements are confirmed. Cloudflare Access and production were not changed.
### 2026-11-20 — POS-entry QA simulation v6

- Recovery checkpoint before code changes: `work/checkpoints/operational-pos-link-before-20261120T172259Z/` (manifest included). No Git cleanup or destructive workspace operation was used.
- `QA_POS_SIMULATION_MODE` is a compile-time opt-in, default false. The app checks both `APP_ENV=staging` and the dedicated QA Supabase URL before routing the owner’s POS entry to the isolated simulation screen. This prevents selecting the simulation path for production or another Supabase project. The actual operational cashier route remains the default elsewhere.
- v6 build: `build/staging_web_pos_operational_qa_20261120_v6`; local read-only preview: `http://127.0.0.1:8891/`. Static app, JS, and approved SH logo loaded; preview rejects write requests (405). JS SHA-256 `7dc0f2fed38f9f162ace2be763c9006a998690e1b769372e3a0c8ae9edadadff`. It was not deployed publicly.
- Actual owner UI steps: opened the normal POS entry, which displayed the clearly labeled QA simulation screen; created a Walk-in with Sedan EGP145 + Worker 1, SUV EGP190 + Worker 2, and QA product EGP35; displayed total EGP370, saved, simulated cash confirmation, then voided `QA-SIM-20261120-000004`. UI confirmed simulation reversals for stock, commissions, and loyalty. This was not a real payment and did not test canonical operational ledgers.
- A4 simulation PDF download was initiated from the UI. Do not count that as a new visual PDF inspection. No physical printer was connected. 58/80 rendering and physical output remain to be checked.
- `flutter test test/qa_password_recovery_config_test.dart` passed; targeted Flutter analyze passed. The route guard was verified for QA staging, production project, production environment, and disabled flag.
- Outstanding: connect and test canonical operational POS sale/void/refund and its normal sales, stock, commission, and loyalty ledgers; implement Revel touch layout, PIN login and owner PIN controls, operational new-customer flow and verified loyalty; visually inspect fresh A4/58/80 PDFs and print when hardware is available. Current test-only simulation UI does not complete those requirements.
- Owner tax declaration remains not registered/in formation; VAT, ETA, tax invoices and actual receipts remain disabled. No production data/configuration, actual payment, customer data, or physical print was touched.

### 2026-11-20 — QA POS split layout v8

- Recovery point: `work/checkpoints/operational-pos-qa-workflow-before-20261120T174204Z/`.
- Implemented a responsive computer layout with ticket/total pane left and service/product tile grid right; Sedan/SUV controls add directly to the open Walk-in, and All/Services/Products filters are interactive. Mobile keeps the stacked layout. VAT and ETA remain off and the test-only banner remains.
- Build: `build/staging_web_pos_operational_qa_20261120_v8`; JS SHA-256 `39f3a2bb181c4348b14746c97cf8e242149d9683fd54062a45b0d0f16d931b2d`. Read-only localhost preview is on port 8891. Targeted analysis is clean and route/catalog tests pass.
- The owner POS entry visibly opened a split simulation workspace, but the browser changed during server refresh; the last view still showed tax preview beside the catalog. Confirm a hard reload before accepting that final layout detail. A paid-simulated `QA-SIM-20261120-000005` appeared but was not created or modified by this agent; source/action is unverified and should not be counted toward acceptance without checking it in the owner report.
- Canonical sale/refund, employee PIN, operational customer creation and verified loyalty remain incomplete. No physical printer was available; A4/58/80 device output is still unverified. This v8 build remains QA-only and was not publicly deployed.


## 2026-11-20 — QA v9 operational POS route check

- Preserved v8 and its pre-change checkpoint. Built `build/staging_web_pos_operational_qa_20261120_v9` from the current working tree with the QA-only Supabase defines and `QA_POS_SIMULATION_MODE=false`; JavaScript SHA-256: `3cde575752a8f91eb148068b7e356d59859ab61694e7ea629dcd0f6b5affd255`. Bundle scan found only `aspijgoujajgyfgvdcav.supabase.co`. The read-only local preview on `127.0.0.1:8891` now serves v9; GET app shell/bootstrap/JS/logo returned 200 and POST returned 405. No production deployment or data mutation was made. v8 remains available at `build/staging_web_pos_operational_qa_20261120_v8` and its preserved server script can restore it.
- Authenticated owner UI opened the operational multi-item POS, not the QA simulation route. At 2880×1600 the screen displayed a persisted QA reviewed draft (5 line items; EGP 620 subtotal, EGP 124 discount, EGP 496 estimate; no payment recorded), current draft id prefix `3607585b`. A read-only QA query confirmed this draft exists in `private.cashier_reviewed_drafts` and has no invoice posting. Existing draft was not edited. The catalog displayed services/products and a clear unavailable-price tooltip on a service missing its Sedan/SUV rates.
- Separate read-only QA counts: reviewed drafts 17; canonical `cashier_invoice_postings` 0; canonical `business_invoices` 0; QA simulation sales 5 (2 paid-simulated totaling EGP 560, 3 void); simulation inventory rows 4, commission rows 7, loyalty events 3. The simulation remains explicitly isolated from the canonical ledgers. Owner registration status remains `not_registered` (version 2).
- QA v8 simulation layout was visually opened on desktop; All/Services/Products filters switched successfully. The v9 operational POS was visually opened, but further interactive checks stopped when Chrome changed under user activity. No physical touchscreen device was available; touch-layout tests cover 390 px and 1024 px in Arabic and English only.
- Validation: targeted `flutter analyze` clean. Cashier catalog/touch, checkout, employee admin and owner-tax tests passed 45/45. These tests do not substitute for the unfinished live UI checkout/refund/PDF workflow.
- Outstanding: no employee PIN tables or server-side PIN functions exist; live cashier customer search has no create-customer action; v9 live sale/void/refund and receipt/PDF have not been operationally completed; canonical inventory/commission/loyalty effects remain unverified by an issued invoice; owner tax settings remain VAT/ETA-disabled and the not-registered state is retained. Need continue with isolated QA transactions only after the owner confirms the intended test draft/session, and use a physical touch display for hardware verification.

### 2026-11-20 — QA v9 operational cashier continuation

- Read-only QA confirmation: 0 canonical cashier invoice postings, 17 saved reviewed drafts, 5 isolated simulation sales, 3 test operational workers, and no server-side PIN tables. The owner’s active v9 draft is version 18; it was left unchanged.
- Live local UI at `127.0.0.1:8891` displayed the operational POS, 5 pending lines, EGP 770 subtotal, EGP 154 discount, and EGP 616 estimated pre-tax total. Its status says tax classification is pending and no invoice/payment exists. Exterior wash currently lacks branch Sedan/SUV rates.
- Automated verification only: 30 focused invoice/PDF, checkout, customer-binding, and draft tests passed; focused analyze was clean. All three PDF page-size outputs were generated in tests, with font Unicode warnings. This does not verify a live invoice PDF or physical printing.
- Still outstanding: employee PIN and server-enforced cashier permissions; create-customer from POS with optional car; operational Walk-in mixed service/product issue/payment/receipt; stock, commissions and loyalty on canonical ledgers; cancellation/refund reversals; live dashboard/report reflection; visually inspect A4/58/80 PDFs and test a printer. No production changes, customer writes, invoice, payment or stock movement were made in this pass.
- Preserve the tax-classification/customer-binding gates and the active owner draft. A properly isolated QA-only non-tax issuance path and complete test fixture are needed before an end-to-end sale can be claimed.


## 2026-11-20 — QA v10 POS tile density and browser reload

- Recovery copy before the visual iteration: `work/checkpoints/pos-operational-touch-density-before-20261120T183000Z/`. Kept v8/v9 artifacts and current QA data unchanged.
- Reduced catalog tile dimensions (104px minimum height, 22px icon, 13px title) while preserving the configured touch target. Focused catalog/touch tests passed 11/11; focused analyze was clean.
- QA artifact: `build/staging_web_pos_operational_qa_20261120_v10`, JS SHA-256 `46d06f66c826eda6df2c302c16e492094889e8dc3b5ebeb0daa92a803bc4764d`. Preview remains at `http://127.0.0.1:8891/` and is read-only (GET/HEAD only; writes return 405). App shell, bootstrap and JS entrypoint return HTTP 200.
- Actual browser result: the existing POS view showed the saved five-line owner draft. Reloading to v10 showed the SH logo and QA banner but remained stuck on “Starting the app…”. Visual acceptance is pending; diagnose Chrome runtime/asset startup errors before calling it fixed.
- The owner draft `3607585b-4f18-425b-ba9e-4d481626eae5` version 18 remains unpaid and unmodified; no database writes occurred. VAT/ETA remain disabled.
- Still incomplete: secure employee PIN lifecycle/server authorization; customer creation and verified loyalty from POS; operational invoice/payment/stock/commission/loyalty posting and reversals; live report/chart; PDF visual checks and physical printer. Continue independent safe work but preserve existing security, tax classification and customer-binding gates.

### QA v10 visual verification addendum — 2026-11-20

- After the initial splash delay, the same Chrome owner session eventually rendered the dashboard and operational POS. SH logo displayed. Visible DevTools Console had zero messages, with one filtered/hidden entry and a browser breaking-change notice; no Flutter runtime error was visible. The precise reason for delayed startup is still unconfirmed.
- Dashboard showed EGP 0.00 and a zero-sales empty state, matching the absence of canonical posted sales. Actual POS filters All / Services / Products worked and displayed the corresponding QA catalog items. The saved five-line draft stayed unchanged at EGP 770 subtotal, EGP 154 discount, EGP 616 pre-tax estimate, with no payment.
- V10 tile-density visuals are confirmed on desktop after startup. This was a read-only UI check; no invoice, payment, stock, commission, loyalty, refund, or settings changes were made. Current owner draft remains untouched.

## 2026-11-21 — QA v13 employee PIN and cashier customer-intake foundation

**Environment:** dedicated Supabase QA project `aspijgoujajgyfgvdcav`; no production deployment, production DB mutation, Cloudflare change, real payment, or external message.

- Added server-verified employee PIN foundation: owner-only issue/reset/disable/list, salted bcrypt hash, one-time code display, lockout after five failed attempts, 15-minute wait, expiry/revocation, branch/worker active checks, audit, and existing Auth/branch authorization. `cashier-pin` is configured with JWT verification; no-auth request returned 401 after fixing its initial Edge v2 boot failure in v3.
- PIN setup remains uninitialized in QA: zero worker PINs and zero PIN sessions. The owner must sign into the local QA v13 preview before an authorized owner can issue a test worker PIN. The PIN currently permits cashier only; discount/refund/inventory/shift-close permission enforcement and complete operator attribution remain unfinished.
- Added optional offline customer service-contact profile creation to the cashier no-match flow, only after explicit bilingual consent. It saves an unverified profile without Auth/vehicle/account linking or loyalty. Duplicate/uncertain profiles stop for owner review. Request journal stores only consent metadata and a profile reference; no phone/name is copied to it. No test profile was created because the owner session was absent and this requires actual customer-style consent.
- Current customer profile flow does not yet bind a no-car profile to a cashier invoice. Canonical cashier invoice issuance still requires existing eligible customer/car binding. Walk-in with no phone remains available for draft creation, but integrated invoice issuance for that case has not been demonstrated.
- Remote QA migration ledger verified through `20261121040805`; touched private tables have RLS enabled. Counts: PINs 0, PIN sessions 0, intake request rows 0. VAT/ETA remain disabled and tax status is `not_registered`.
- Focused Flutter analyze: no issues. Focused suite: 17 passed (customer intake, employee UI, session binding). QA Web v13 built at `build/staging_web_pos_operational_qa_20261121_v13`, SHA-256 `346725da93c3b1de95c707d64cc87f2a5a364db58c68711cf8058850a84a86a2`, served read-only at `http://127.0.0.1:8892/` (GET 200, write methods 405). Browser displayed landing page/logo, not owner panel; owner is signed out.
- Recovery checkpoint: `work/checkpoints/qa-v13-pin-customer-foundation-20261121T0415Z/`. No canonical invoice/payment/stock/commission/loyalty posting was performed. Continue only after owner login, and use a clearly isolated QA test worker/customer; do not bypass the existing vehicle, consent, or authorization gates.

### Live QA session check — 2026-11-21

- Owner session is on v12 (`127.0.0.1:8891/#/staff-home`), not v13. v13 (`127.0.0.1:8892/#/staff-login`) is currently at employee sign-in. The v12 tab was preserved; no credentials were submitted.
- Read-only QA query found three already active synthetic workers, `عامل تجريبي 1–3`, at the QA branch. No worker was created. QA still has zero PINs/sessions/intake commands; no customer or sale was written.
- Next required handoff: owner completes sign-in in the v13 tab at `http://127.0.0.1:8892/` and confirms the owner dashboard is visible. Then issue one PIN through owner UI to an existing QA worker and test cashier access.

## 2026-11-21 — QA v13 employee admin recovery

- Fixed QA `staff-admin` list failure in two QA-only forward migrations: expose the existing owner-checked operational worker RPC through a service-role-only public wrapper (`20261121052847`) and rename a conflicting SQL alias in its list branch (`20261121053300`). Deployed `staff-admin` Edge Function v5 with JWT verification enabled.
- Verified from the real owner UI at `http://127.0.0.1:8892/`: three existing synthetic QA workers display with branch and pay details. Safe QA query confirms RPC privileges (`service_role` only), three active workers, zero PINs/sessions.
- Recovery checkpoints: `work/checkpoints/qa-v13-staff-rpc-before-20261121T0528Z/` and `work/checkpoints/qa-v13-worker-list-fix-before-20261121T0534Z/`.
- Owner must create and enter a test worker PIN privately; do not read or record the PIN. No PIN, customer, invoice, payment, inventory, commission, or loyalty writes occurred in this pass. Production was untouched.

### 2026-11-21 — cashier PIN owner RPC correction

- Root cause of owner PIN setup 400: `cashier-pin` Edge Function called the public RPC name, but the owner operation existed only in `private`. Added `20261121060500_cashier_pin_owner_rpc_service_only.sql` on QA, exposing a public invoker wrapper executable by `service_role` only. `authenticated` and `anon` remain denied.
- Read-only verification confirms wrapper privileges. QA has no active PIN/session for the test worker yet; owner must retry from the UI and privately enter the one-time code. No PIN value was inspected. No customer or transaction data changed.
- Pre-fix recovery checkpoint: `work/checkpoints/qa-v13-pin-rpc-before-fix/`.

### QA v13 — PIN owner list and login RPC follow-up

- The owner `set` PIN request succeeded (HTTP 200) and wrote an active test PIN with cashier-only permissions. PIN/hash were not read. The following list request failed due PL/pgSQL alias collision `w.full_name`; QA-only migration `20261121060848_cashier_pin_owner_list_alias_fix.sql` fixes it.
- Login verification also needed a public RPC name for the service-role Edge call. `20261121061036_cashier_pin_owner_list_alias_and_login_rpc.sql` adds the `cashier_pin_issue` wrapper. Both public PIN admin/issue wrappers remain `service_role` only. Read-only ACL check confirms `anon` and `authenticated` are denied.
- No PIN verification succeeded and there is no active PIN session yet. Owner must enter the one-time PIN privately (or issue a replacement if it was not saved). No sales/customer/inventory effects were written.

### 2026-11-21 — v13 cashier PIN retry and draft continuity (06:25 UTC)

- QA v13 at `http://127.0.0.1:8892/`: owner privately retried PIN; the cashier Edge verification returned HTTP 200 and Chrome visibly showed POS. PIN value/hash were not inspected. Database metadata for synthetic Worker 1 confirms active cashier-only PIN and successful last login; invoice-discount/refunds/inventory/shift-close remain false, no failed-attempt lock.
- Live UI showed the saved draft with a Sedan service (EGP145) and QA product (EGP35), Worker 1 selected on the service, and quote EGP180. Recheck saved draft version 6. Classification is pending; no invoice/payment is available. The PIN-only UI has no discount input.
- QA migration `20261121062119_cashier_pin_permission_enforced_for_discount` is present in remote ledger. It checks PIN-session `invoice_discount` permission in the quote RPC and its capability context. It does not yet establish least-privilege employee identity across all RPCs: this PIN flow remains layered on the owner's underlying Auth session. Do not test or describe owner-sensitive actions as employee-authorized until server enforcement is audited end to end.
- Checkpoint before the permission change: `work/checkpoints/qa-v13-pin-discount-permission-before/` (manifest verified). Focused Flutter suite passed 11/11 (`cashier_session_binding_test.dart`, `employee_admin_test.dart`); `git diff --check` clean.
- Still pending: employee-scoped authorization audit beyond discounts; customer creation; canonical invoice/payment; stock, earned commissions, loyalty and reversals; final report/chart reflection. No canonical sale/payment or production/customer data was changed.

## 2026-11-21 — QA v14 supplier lifecycle repair and live verification

- Reproduced a real supplier-save error in the authenticated owner UI. The QA Postgres function failed because `jsonb_object_length(jsonb)` is not available on this server version. Applied forward-only QA migration `local file `20261121070500_supplier_payload_validation_pg17.sql` (QA migration ledger version `20261121065655`, name `supplier_payload_validation_pg17`) to use a safe `jsonb_object_keys` count while retaining field validation, branch authorization, idempotency, revision checks, lifecycle transitions, and auditing.
- In the v14 owner page at `http://127.0.0.1:8892/`, created a synthetic supplier explicitly named as QA test data, edited it, archived it with a reason, then reactivated it. Each action returned a visible success message and the list refreshed. Read-only QA verification found one matching test row active and four audit events: create, update, archive, reactivate. No existing supplier was modified, and no purchase/receipt/stock operation occurred.
- Screenshot-level visual check showed the original SH logo and QA banner, inventory/purchasing page, supplier search and status filter, and active test supplier with edit/archive controls. Chrome was on a full-width desktop viewport. The build path is `build/staging_web_supplier_qa_20261121_v14` with hashes:
  - `index.html`: `3efbc12c64e9bcea6f061b36c60624ed0732c4586ed6b6e87fa4d40b15c94ac9`
  - `flutter_bootstrap.js`: `3b4398249c16b25b4748c5e6fcd3f42f22958a7b7e07460fffe0cee5a43717be`
  - `main.dart.js`: `4d07adec431dab51fbf56b295f9da18daf515f1ec8109d34711e2eb2afd566e7`
- Focused verification: `flutter test test/inventory_purchasing_test.dart` **8 passed**; `flutter analyze lib/inventory_purchasing.dart test/inventory_purchasing_test.dart` **no issues**; `git diff --check` clean.
- Restore point: `work/checkpoints/qa-v14-supplier-lifecycle-fixed-20261121T0703Z/`; manifest verification recorded there. QA only; no production DB/site changes, real payments, or external messages.
- **Not complete:** the user-requested current-PIN reveal is not provided. PINs remain one-time shown on creation/reset; use reset/rotation rather than recoverable PIN storage or plaintext retrieval. Employee PIN remains layered on the owner's Auth session; full action-by-action least-privilege enforcement, regular POS invoice/payment/receipt, cancellation/refund, canonical stock/commission/loyalty posting, live chart reflection, service/product UI CRUD, and printer hardware checks still need separate completion and proof. This supplier test does not demonstrate a sale lifecycle.


### QA v14 catalog-edit UI follow-up — 2026-11-21

- In the authenticated owner UI at `127.0.0.1:8892`, the synthetic QA service editor exposed bilingual names and separate Sedan/SUV prices. A save attempt surfaced the minimum-reason validation message. Accessibility values and the rendered form were inconsistent during computer interaction, and a subsequent input attempt was interrupted, so no save receipt or persisted update was verified.
- Read-only QA verification found no proposed renamed service row; its existing synthetic fixture remains unchanged. No real catalog item or transaction data was modified.
- Status: **service/product edit persistence remains unverified**. Retry with normal keyboard entry, confirm the rendered values, and only accept completion after a visible save receipt plus read-after-write confirmation. Do not bypass expected-revision or owner authorization checks.

### 2026-11-21 — QA thermal receipt PDF layout

- Before-edit checkpoint: `work/checkpoints/qa-v15-thermal-receipt-before-20261121/` (source copies plus SHA256 manifest); existing uncommitted work was retained.
- Updated the shared receipt renderer for dynamic thermal roll height, extra wrap allowance at 58 mm, compact margins/spacing, the approved SH logo, optional branch/cashier/POS/linked-customer details, line quantity/unit price/discount, subtotal/tax-if-present/total/paid/balance, notes/thanks, QA-only non-tax wording, and secure invoice QR. Existing authorized preview/reprint and audited print-job flow were preserved.
- Built local PDFs from an isolated synthetic fixture: two Sedan/SUV services, a product, discount, simulated cash, no VAT. Output under `build/qa_receipt_preview_20261121/`. `pdfinfo`: 58 mm one page (164.409 x 677.480 pt); 80 mm one page (226.772 x 620.787 pt); A4 one page (595.276 x 841.890 pt). Rendered preview images are saved next to each PDF.
- `flutter test test/invoice_receipt_pdf_test.dart test/invoice_printing_test.dart test/invoices_test.dart`: **19 passed**. `git diff --check`: passed. Visual inspection of the generated 58/80/A4 images confirmed the logo, QA disclaimer, sample lines/totals and QR fit on one page for this fixture.
- This was a local fixture only: no Supabase insert/update, no invoice/order linkage, and no real payment. No printer was available; physical output, cutter behavior and device-specific Arabic rendering remain untested. No tax settings were changed. The last recorded QA legal status remains `not_registered`, VAT off, ETA off; this run did not independently re-read or alter those values.

### 2026-11-21 — QA v15 receipt POS bundle and catalog status action

- Build: `build/staging_web_receipt_pos_qa_v15`, compiled with the dedicated QA dart-define file only. Local read-only listener `http://127.0.0.1:8893/`; index/bootstrap/main JS GET=200, write methods POST/PUT/PATCH/DELETE/OPTIONS=405. Bundle QA Supabase host count=11; official-site hostname count=0. Existing 8891/8892 and Cloudflare tunnel were not changed.
- Hashes: `index.html` `3efbc12c64e9bcea6f061b36c60624ed0732c4586ed6b6e87fa4d40b15c94ac9`; `flutter_bootstrap.js` `3b4398249c16b25b4745c8e6fcd3f42f22958a7b7e074fffe0cee5a43717be`; `main.dart.js` `a0ce67dbd096d8e9dd5b48f685bcc564cad632170fe23897656406eddda6eee4`.
- Both the invoice-document workflow and QA POS simulation use the shared `buildInvoicePdf`; existing invoice URL/token and print authorization flows are unchanged. Owner session is signed out on v15, so no owner setting or business data write was performed. Actual authenticated order/invoice/UI-to-database proof remains pending.
- Added safe catalog deactivate/reactivate action. It confirms intent and a 5+ character reason, then reuses the existing owner-only optimistic-revision/idempotent audit save; the record and issued invoice history remain. Focused owner catalog tests: **7 passed**; analyze clean. This code test does not establish a live QA row update.
- Tests this pass: receipt/printing/invoice **19 passed**; owner tax settings **11 passed**; owner catalog **7 passed**. Focused Dart analyze and `git diff --check` passed. The three local sample PDFs remain one page each; see `build/qa_receipt_preview_20261121/`.
- Restore points: `work/checkpoints/catalog-disable-before-20261121/` (before catalog UI change), `work/checkpoints/qa-v15-thermal-receipt-ready-20261121/` (receipt sources/previews). No QA DB transaction or tax setting was written, and no production change or real payment occurred.
- Pending before follow-up: owner tax settings save/reload; operational QA POS sale and invoice/download; downstream sales, inventory and commissions; physical printer output/cut. No real payment is needed or authorized.

### 2026-11-21 — QA v15 live owner settings and catalog lifecycle check

- Owner signed into the protected local v15 page at `127.0.0.1:8893`. The tax settings screen showed owner-attested `not_registered`, branch display mode `inclusive`, and copy that VAT collection/invoice issuance and ETA remain off. The existing optional branch suggestion of 14% was preserved; it was not applied as a tax classification.
- The owner saved the branch display default through the UI. Supabase QA audit action `owner_tax_defaults_saved` recorded reason `QA save verification; VAT and ETA remain disabled.`, version `3 -> 4`, `display_mode=inclusive`, `default_rate=14`, `requires_item_review=true`, `changes_existing_invoices=false`. The screen still showed the same setting after reload. No item classification was proposed or approved.
- In the actual owner catalogue UI, edited only the description of synthetic service `خدمة QA معدلة 20261120`; the UI confirmed “تأكد حفظ بيانات الكتالوج.” A QA-only read verified the saved description `QA edit verified 2026-11-21`, unchanged list price `145.00`, and class prices Sedan `145.00` / SUV `190.00`.
- The same service was deactivated and reactivated from the owner UI with separate audit reasons. UI showed `متوقف` then `نشط`; QA database now has `is_active=true` and the original class prices. This is a reversible status control; no catalog row was deleted.
- A cashier PIN was entered by the owner and the v15 POS screen opened. It exposed existing open draft `f4a21928-062d-46ab-a19b-7ace7efe6ca7` with two lines and estimate `180.00 EGP`; it was left untouched. POS showed some legacy services have no branch Sedan/SUV price, while this synthetic QA service has both prices.
- QA branch `cdfebc95-f914-46a7-af66-25feb5e472ee` currently has **no issued rows** in `public.business_invoices`. Thus no actual POS invoice/PDF/report flow was completed in this check. Actual issue/payment simulation, customer-free issuance, product/inventory, commission and opening/downloading a receipt remain pending. No customer/payment/inventory/commission/loyalty data was changed.


## QA v15: actual POS draft flow and issuance blocker (2026-11-21)

- Re-entered the cashier using the owner's previously provisioned QA worker PIN; the PIN itself was not recorded.
- In the real QA POS, started a separate Walk-in draft, clicked the test product (35 EGP), selected the test service Sedan rate (145 EGP), and assigned QA Worker 1. The UI immediately showed a 180 EGP pre-tax estimate.
- The POS saved draft `2a56fbec-312d-4621-af0d-c6dde78d8d91`, version 5. It was listed under Open Invoices and reopened in the actual POS with both lines, Sedan, and worker assignment intact. The original open draft `f4a21928-062d-46ab-a19b-7ace7efe6ca7` was not changed.
- QA database read-after-write confirmed `cashier_preliminary_draft_v1`, `can_issue=false`, no posting, zero issued invoices for the branch, no inventory movement, product stock unchanged at 1, registration `not_registered`, and zero active owner-reviewed tax classifications (including both test items). No payment, customer, points, sales, stock or earned commission was created.
- Current server `quote_cashier_cart_reviewed` rejects missing owner-reviewed item tax classification, while `issue_cashier_invoice` requires an app-customer and owned registered car. `issue_cashier_mixed_invoice` also requires a customer/owned car, future service time and worker configuration. Therefore the actual POS does not expose checkout for this unpriced draft, and a real invoice/PDF-from-invoice, payment simulation, reports, inventory posting, commission recognition and loyalty cannot yet be verified from this flow. Do not bypass these gates or assign legal tax classifications.
- Earlier owner UI testing on QA v15 confirmed saving invoice/tax display settings and reloading them, with VAT/ETA disabled and branch registration marked not registered. The synthetic service description edit and reversible deactivate/reactivate lifecycle were verified in the owner UI; physical delete was not performed.
- Focused Flutter tests run on 2026-11-21: 52 passed across cashier checkout/draft, receipt PDF, owner tax settings and owner catalog editor. These do not replace the blocked issuance acceptance above.

## QA v16: PIN issuance failure diagnosis and RPC repair (2026-11-21)

- Owner reported that issuing a cashier PIN showed no code. Read-only QA Edge logs confirmed `cashier-pin` version 4 requests returned HTTP 400 for PIN set (186-byte request); list requests returned HTTP 200. No PIN was successfully set/revealed during the report window, and the QA database still had two active PIN records and zero encrypted recovery copies.
- Root cause: the Edge function called `cashier_pin_owner_set_recoverable` through PostgREST, but the RPC existed only in the unexposed `private` schema. Added a public RPC wrapper in `20261121093500_cashier_pin_recovery_rpc_public_service_only.sql`; it delegates to the private owner-checked implementation and is executable only by `service_role`. QA privilege verification: `anon=false`, `authenticated=false`, `service_role=true`.
- Deployed `cashier-pin` Edge Function v5 to QA only. It maps the inactive-worker prerequisite to a clear response without returning arbitrary database errors or logging PIN values. Updated owner UI to validate the returned code before display and show a clear failure message rather than a blank PIN dialog.
- QA worker records 1–3 read active and remain test fixtures. The owner must personally press Reset/Create PIN and enter the resulting credential; no PIN was created or viewed by the agent. After the build is served and the owner retries, confirm the code display and cashier login before claiming PIN flow success.
- VAT/ETA remain disabled; prior saved QA drafts and sales data were not modified. No production schema, users, sales, stock, payments, or customer records were touched.
- Verification pending: updated Flutter web build, focused analyzer/UI tests, owner retry in actual QA UI, MFA reveal, and cashier PIN login.
- Follow-up verification: web build for `build/staging_web_pin_recovery_qa_v16` succeeded from `local-config/firebase-qa-dart-defines.json`; served `127.0.0.1:8893/main.dart.js` returned HTTP 200 (7,962,939 bytes), containing 11 QA project references and 0 production project references. Flutter analyze on `employee_admin.dart` and `cashier_invoice_draft.dart` passed; targeted employee admin and cashier draft tests passed (24 total). Actual QA owner dashboard and employee management list loaded after refresh. The owner has not yet retried PIN issuance after the fix.

## Historical QA v17: owner MFA-gated PIN recovery (superseded 2026-11-27)

> Historical record only. Current policy is one-time PIN display on issue/reset;
> never reveal an existing PIN. See the current checkpoint at the top of this
> file. For acceptance, rotate the selected test worker PIN via the owner TOTP
> flow; do not follow the old reveal instructions below.

- Root-cause confirmation from QA logs: `cashier-pin` v4 PIN-set requests returned HTTP 400; the later v5/v6 requests in the observed window were list calls, not a successful set. Database read-only checks found two pre-existing active PIN records, both without encrypted recovery ciphertext, zero verified owner MFA factors, and no paired kiosk terminals. No PIN values were read, created, reset, or revealed during this verification.
- Created checkpoint `work/checkpoints/pin-mfa-gate-before-20261121/` and verified its SHA-256 manifest before the follow-up changes.
- Applied QA-only migration `20261121110000_cashier_pin_fresh_owner_mfa.sql`. The owner reveal RPC now independently checks a recent AAL2 MFA method timestamp (five-minute window); `anon` cannot execute it, and authenticated execution remains guarded inside the function. QA readback confirmed the fresh-MFA guard is installed, no active device/pairing was created, and no active PIN has encrypted recovery yet.
- Deployed `cashier-pin` Edge Function v6 and new `cashier-terminal` Edge Function v1 to QA only. PIN set/reset/disable/reveal now require owner authorization and recently completed MFA on the server. Pairing-code issuance and terminal revocation require owner MFA; terminal listing remains owner-checked. Pairing codes are one-use, expire in ten minutes, and are stored only as SHA-256 hashes. No terminal was paired; the route uses `verify_jwt=false` only because device pairing verifies its one-time bearer code itself, while owner actions verify the user token and owner role.
- Added an owner authenticator enrollment UI, explicit recent-MFA step-up before PIN changes, and clearer failure persistence in `lib/employee_admin.dart`. A reset is not silently repeated after failure, and no PIN is shown unless the server confirms both persistence and the returned code.
- Built `build/staging_web_owner_mfa_qa_v17` (owner build) and `build/staging_web_cashier_kiosk_qa_v17` (isolated kiosk mode), both using only the QA project config. The kiosk browser visibly opens the Sabiha Hub device-pairing screen and QA banner. Static artifact inspection: 11 QA host references, 0 production host references; no service-role credential was embedded.
- Validation: `flutter test test/employee_admin_test.dart` passed 9 tests; focused `flutter analyze` reported no issues; `deno check` passed for both cashier Edge Functions; `git diff --check` passed. QA SQL confirmed `anon_can_reveal=false`, `fresh_mfa_guard_live=true`, `active_terminals=0`, `unused_pairings=0`, and `recoverable_active_pins=0`.
- Superseded action (historical): the owner once needed to perform MFA before PIN maintenance. Current action is documented at the top of this file; no reveal action remains.
- Still unverified: actual pairing against the QA owner session, employee PIN login, per-action permissions/manager approvals, checkout and payment simulation, invoice/receipt, canonical sales/stock/commission/loyalty linkage, cancellation/refund, and printer output. No production project, real customer, real payment, VAT setting, or ETA setting was changed.

## QA v17 follow-up: owner MFA and PIN recheck (2026-11-21 10:42 UTC)

- Reviewed the QA owner browser at `http://127.0.0.1:8895/`. Chrome currently displays the app sign-in form, not an authenticated owner dashboard. Both loopback previews return HTTP 200; no public deployment was made.
- Read-only QA check: one active owner, **zero verified owner MFA factors**, two active worker PIN records, zero active PINs with encrypted recovery, zero active terminals, and zero valid unused pairing codes. PIN values and ciphertext were not queried.
- QA logs show owner-checked PIN/device list calls succeeded (HTTP 200), but this does not show that a PIN was issued. The most recent PIN verification returned HTTP 401 and generated one `pin_failed` audit event. The active rows have at most one failed attempt and none is locked. No new `pin_set`, `pin_revealed`, or terminal pairing was verified.
- No reset/reveal or pairing-code issuance was attempted because fresh owner MFA is required. The two older PINs have no encrypted recovery copy. Do not keep retrying PIN login before the terminal is paired and the owner issues a fresh test-worker PIN.
- Next step: sign in to the local owner page, open Employee Management, enroll and verify the authenticator, then reset one QA worker PIN and enter it privately. After that, issue a short-lived pairing code and pair the kiosk; only then continue the actual cashier login and sale lifecycle checks.
- The QA v17 checkpoint and builds remain available. This recheck made no database writes; production, customers, payments, VAT, and ETA were untouched.

## QA v17 follow-up: MFA completion claim rechecked (2026-11-21 10:50 UTC)

The owner reported completing MFA. Read-only checks against QA `aspijgoujajgyfgvdcav` still show no Auth MFA factor rows and all ten owner sessions at `aal1`; the local owner page remains on the QA build. Therefore the claimed setup has not yet registered a verified factor on the QA owner account (it may have been completed on a different project/account or enrollment was not verified). No PIN reset/reveal or terminal pairing was attempted. Resume only after the owner signs into the owner page on port 8895, completes TOTP enrollment and verification there, and QA Auth shows a verified factor/AAL2 session.
## QA v18: cashier terminal pairing failure fix (2026-11-21)

- Root cause confirmed from QA Edge/Auth logs: the owner-issued pairing code was valid and unexpired; the consume RPC returned success. Device enrollment then failed because the generated Supabase Auth password was 86 characters, exceeding Auth's 72-character maximum. Since code consumption preceded Auth user creation, the one-use code was consumed even though no terminal was registered.
- Created verified restore point `work/checkpoints/cashier-terminal-auth-fix-before-20261121T1205Z/` for the Edge function and kiosk source.
- Fixed the QA terminal function to use one cryptographically random 43-character generated password (within Auth's limit), report structured safe error codes, and distinguish an invalid/expired/reused code from a downstream device setup failure. Logs omit credentials, raw Auth error text, and request bodies.
- Updated the kiosk to show explicit Arabic/English guidance, including when a consumed code must be reissued. Deployed `cashier-terminal` Edge Function v2 to QA only. Built kiosk v18 at `build/staging_web_cashier_kiosk_qa_v18` and served read-only at `http://127.0.0.1:8896/`; bundle checks found QA Supabase references and no production Supabase host.
- Verification: 11 targeted Flutter tests passed; focused Flutter analyze, Deno check, and `git diff --check` passed. Kiosk page loaded from the local QA build. QA confirms no terminal registered and the failed attempt's pairing record is consumed; no secrets were queried or logged.
- Actual pairing/PIN transition remains pending: owner must issue a fresh code from Employee Management → Approved Cashier Terminals → Approve Device, complete the fresh MFA prompt privately, and enter the displayed one-use code directly into the kiosk at `http://127.0.0.1:8896/`. Do not send the code in chat. No production change or real payment occurred.
## QA v19: isolated kiosk Auth and refresh-token recovery (2026-11-21)

- Follow-up to the reported `AuthApiException: Invalid Refresh Token`. QA Edge/Auth log query for the reported window did not show a cashier-terminal request with that error, so the failure was on the client Auth/session path rather than the owner pairing authorization handler.
- Kept the trust boundary unchanged: owner pairing issuance still requires a signed-in owner and fresh server-verified MFA; kiosk pairing still requires the owner-issued one-use code; employee login remains PIN-only after device pairing. No employee email/password flow was added.
- Kiosk builds now use a dedicated, project-scoped Auth storage key rather than sharing the normal app's Auth storage. Pairing invokes `cashier-terminal` from a stateless publishable-key client, so an expired kiosk refresh token cannot block the one-use-code exchange. The fresh returned access+refresh token pair is restored directly (and the previous local kiosk session is cleared first), avoiding an unnecessary refresh-token grant during initial pairing.
- Owner terminal approval now clears a locally invalid owner session and shows a clear Arabic re-login/MFA prompt. Kiosk shows localized session/network/consumed-code errors without rendering raw Auth exception details.
- Built kiosk v19 at `build/staging_web_cashier_kiosk_qa_v19`, served read-only at `http://127.0.0.1:8897/`. The visible QA pairing form loaded after refresh. Bundle inspection: 13 QA Supabase host references, zero production host references. Tests: 13 targeted pairing/employee-admin tests passed; focused Flutter analyze passed; `git diff --check` passed. No DB migration or Edge deployment was needed; the existing QA `cashier-terminal` v2 remains active.
- Restore points: pre-edit `work/checkpoints/cashier-kiosk-refresh-token-before-20261121/`; post-fix `work/checkpoints/cashier-kiosk-session-fix-after-20261121/`; both have verified SHA-256 manifests.
- End-to-end pairing is still awaiting the owner to issue a fresh code and enter it privately: the previous code was consumed before device creation completed. The QA pairing form is open at `http://127.0.0.1:8897/`. Do not share pairing codes or PINs in chat. No terminal creation, production change, or real payment occurred in this pass.

## QA device pairing root cause and fix — 2026-11-21

- Investigated the latest pairing attempt against QA project `aspijgoujajgyfgvdcav` on the 8897 kiosk. Owner issuance requests reached `cashier-terminal` and returned successfully (HTTP 200), and the submitted pairing request reached the Edge Function. The device Auth password grant succeeded (HTTP 200), but the function immediately issued Auth logout (HTTP 204); the app's subsequent user/session verification returned `session_not_found` (HTTP 403). This isolated the cause to server-side revocation of the just-created device session, not Owner permissions, pairing-code validation, or QA connectivity.
- Fixed `cashier-terminal` to retain the newly minted device session while still using a non-persisting ephemeral client. Registration now follows successful Auth sign-in, so an Auth failure does not leave an active terminal. The function does not log credentials or PINs. Deployed Edge version 3 to QA only; `verify_jwt=false` remains as before because this handler implements its own owner/MFA or one-use-pairing-code checks.
- Kiosk maps `session_not_found` during session establishment to a clear localized pairing-session error instead of the generic owner-session/network message. Regression test added.
- Validation: focused pairing/employee-admin tests passed (14); targeted Flutter analyze and Deno type-check passed; `git diff --check` passed. Built kiosk v20 and confirmed local 8897 responds HTTP 200. Supabase reports `cashier-terminal` ACTIVE version 3.
- Current QA DB read-only aggregate: 5 active terminals, 0 with a corresponding Auth session; 2 already-revoked terminals. These five are failed-attempt orphan records. Owner consented to revoking the five. They have not yet been revoked: the owner tab now shows sign-in, so revocation must be done in the owner UI after the owner privately reauthenticates/MFA. No direct database/service-role revocation was used.
- The kiosk pairing screen is open at `http://127.0.0.1:8897/` with its input cleared for a fresh owner-issued code. Practical pairing and transition to employee PIN remain pending: the user must revoke the five orphan records in the owner UI, issue a fresh pairing code, and enter it directly into the kiosk without sharing it here. Until the PIN screen appears and a valid Auth session is verified, pairing is not claimed successful.
- Checkpoint: `work/checkpoints/cashier-pairing-session-fix-after-20261121/` with SHA-256 manifest. No production project, real payment, or customer data was changed.

## 2026-11-21 — QA POS redesign v21

Reworked the standalone cashier screen to use Sabiha Hub branding and a responsive register layout: desktop shows current ticket and service/product catalogue side by side, while narrower touch screens switch between Catalog and Current order tabs. Catalogue tiles use larger touch targets and retain authoritative branch pricing and class selection. Search, draft save/reopen, customer binding, reports, shifts, checkout navigation, and kiosk lock remain connected to existing guarded flows. PIN entry remains server verified and employee scoped.

QA release build: `build/staging_web_cashier_kiosk_qa_v21`, served locally at `http://127.0.0.1:8897/`. Browser load and employee PIN screen visually confirmed. Focused tests: 20 passed across catalogue, touch design, responsive panes, and terminal pairing; affected analyzer clean; `git diff --check` clean. No real payment or transaction was created. The PIN was not entered during this visual review, so post-login dashboard, checkout, receipt, inventory, commission, and loyalty flows were not re-tested. Existing Open invoices view lists the signed-in cashier's branch drafts; Today/All historical order tabs and cashier clock-in/out controls are not provided by this screen. Shift management is available through the existing shift screen. Checkpoint: `work/checkpoints/cashier-revel-layout-after-20261121/`.

## QA cashier visual follow-up v26 — 2026-11-21

- Built the standalone kiosk with the QA-only local dart defines plus `CASHIER_KIOSK_MODE=true` at `build/staging_web_cashier_kiosk_qa_v26`; served locally at `http://127.0.0.1:8897/`. Visual check confirms Sabiha Hub brand, QA disclaimer, employee selector and natural LTR 1–2–3 PIN keypad. The employee name is legible against the selector field. The browser first showed PIN, then the device rejected login with “تم إلغاء اعتماد هذا الجهاز. اربطه مجددًا بموافقة المالك.” The user offered to enter PIN but this device-level revocation stopped the flow before PIN verification.
- Updated PIN keyboard extraction/order and authenticated cashier name display; added a reason-required cancellation control for the cashier's own open drafts using the existing version-checked `cancel_cashier_draft` RPC. Cancellation is auditable and does not settle/pay the draft.
- Visual QA before rebuilding v26 used the user's already signed-in v24 screen. Confirmed service catalogue plus current ticket in a side-by-side RTL layout. A QA service quote displayed EGP 145 (Sedan), with tax classification/review pending and payment/invoice blocked. Do not treat this quote-only draft as a sale. No payment or invoice was created.
- `flutter analyze` on the affected cashier files passed. Focused cashier suite passed **66 tests** across PIN order, responsive/touch catalogue, quote editing, checkout fake gateway, employee session, customer binding, and draft cancellation. `git diff --check` passed. v26 release web build succeeded.
- Remaining: Today/All completed-order history, cashier PIN-bound attendance/clock in/out, mixed payments, owner-authorized tax classification before invoice issuance, payment/final receipt/QR and actual invoice print, cancellation/return reversal flow, and end-to-end inventory/commission/loyalty reporting require implementation and QA verification. This run did not test a full payment; real gateways stay disabled. v26 was reopened to PIN after build, and no PIN has been sent in chat. No production schema/config, production data, or payment was touched.
- Checkpoint: `work/checkpoints/cashier-revel-layout-after-20261121-v26/`.

## QA cashier layout follow-up v28 — 2026-11-21

- Continued from v26. Refined desktop pane proportions and whitespace, increased catalogue touch-tile density/size, and compacted ticket rows to show unit price, quantity, line total, and removal. Added clear New Order, Orders, Hold Order, permission-gated Discount, and Payment actions while retaining existing pricing, tax, and permission checks.
- Built QA-only kiosk `build/staging_web_cashier_kiosk_qa_v28` from the QA config, served at `http://127.0.0.1:8897/`.
- After the user logged in, visually confirmed the split cashier workspace, employee identity and QA banner, ticket on the left, catalog/search/category filters on the right, and one QA product row at EGP 35.00. Payment guard was checked and correctly blocked progress pending pricing, permissions, and shift validation. No payment or invoice was created. A draft-save click did not show a confirmation, so save persistence is not claimed as verified.
- Focused invoice-draft/catalogue/workspace tests passed; focused analyzer and `git diff --check` passed. The live QA dataset still needs owner review of tax/pricing classification. Checkout, receipt/QR, and printing therefore remain blocked. Discount was not available under this test employee's permissions.
- Remaining: owner-approved tax classification; suitable-role discount and shift-close UI checks; checkout receipt/QR and 58/80/A4 printing; Today/All historical orders; and integrated return/cancel/audit, inventory, loyalty, and reporting verification. No production changes or real payment occurred.

## QA v30 — simulated split-tender and receipt export (2026-11-21)

- Preserved the owner-authenticated QA session by rebuilding v30 on the same local origin/port without kiosk-only mode. Entered the existing “محاكاة بيع QA المعزولة” route; no auth or permission bypass was used. This route is explicitly simulation-only and excluded from real sales.
- Completed a visible QA flow using synthetic service “خدمة QA معدلة 20261120”: EGP 145 subtotal, 10% discount (EGP 14.50), total EGP 130.50; simulated split tender of EGP 50 cash plus EGP 80.50 manual-card entry, optional reference `QA-ONLY-001`. UI confirmed “no real collection.”
- QA read-after-write confirmed simulation `QA-SIM-20261121-000007`, `paid_simulated`, total EGP 130.50, one `split_simulated` tender, cash EGP 50, card EGP 80.50, change EGP 0.00. The QA receipt snapshot explicitly states `real_payment_processed=false`, `canonical_invoice_created=false`, `canonical_payment_created=false`; canonical `business_invoices` count in the previous 24h remained zero.
- Opened Print A4 and saved the resulting one-page PDF at `/Users/user/Downloads/QA-SIM-20261121-000007-A4.pdf`; opened it in Preview and visually inspected branding, QA-only / non-tax status, invoice number and payment totals. Arabic field layout is readable but visibly needs spacing/alignment refinement. UI also exposes A4/58/80 print and PDF controls; only A4 PDF was actually saved/opened. Physical printer output was not tested.
- Important limits: this is a QA simulation receipt, not a real sale receipt. Its QR uses a `sabiha-qa-simulation://` scheme and does not open a public invoice page. The ordinary authenticated cashier draft still blocks payment when item tax/pricing review is incomplete. No canonical sales ledger entry or invoice was created. ETA/tax integration remains deferred, but actual tax settings/classification must still be owner-reviewed; no blanket 14% was applied. No production writes or real payments.

## QA v31 — canonical POS boundary and owner reports (2026-11-21)

- Read-only Staging status: `not_registered` owner attestation, 0 open shifts, 0 canonical invoices, 0 invoice postings, 0 payment events, 23 persisted drafts. Simulation records remain isolated from business sales.
- The current v30 browser is on the explicit QA simulation screen. Standard service issuance requires supported customer/owned car binding, confirmed vehicle class pricing, configured worker(s), and a future service time. Recording collection requires an authorized open shift; a card event needs terminal evidence. None was bypassed and no record was written.
- Owner overview/reports now silently re-fetch the existing authorized report RPCs every 20 seconds while visible. This is polling, not true database Realtime. Regression test passes. Wider admin report tests have 2 preexisting no-live-data screenshot golden mismatches; goldens were left untouched.
- End-to-end canonical sale, payment, real invoice QR, invoice-linked PDF/print, and owner-report propagation remain unverified. Existing A4 PDF and split tender were simulation-only.

## LAN printer transport preparation — 2026-11-22

- Added a separate `lan_bridge` printer adapter. It accepts only an explicitly configured loopback HTTP or private-network HTTPS bridge, requires an injected bridge credential, posts one bounded PDF job, validates a queue acknowledgement, and never automatically retries an uncertain request. It does not discover printers or open raw ESC/POS sockets; the bridge/vendor service remains responsible for driver and thermal commands.
- Added a no-hardware QA adapter and tests for 58/80/A4 target selection, PDF payload, rejected public/plain-HTTP endpoints, short credentials, malformed acknowledgements, timeout/no-resend, and unknown result semantics. The simulation records only an in-memory acknowledgement and does not contact the network or a printer.
- Verification: 23 targeted printer tests passed; focused Dart analyzer clean. No actual printer profile, bridge credential, database, Edge Function, or production setting was changed. Non-network profiles retain the system driver. Network profiles now select `lan_bridge` and fail closed until the app receives an explicitly configured bridge adapter; no secret or endpoint is persisted by this change.
- Previously persisted QA split simulation `QA-SIM-20261121-000007` was re-read: one simulated split tender, EGP 50 cash + EGP 80.50 manual-card, total EGP130.50, zero change, one payment row. This is not a gateway-confirmed card charge or canonical business payment. Current QA test identity still does not allow redemption; the most recent eligible simulation earned 13 synthetic points, and its loyalty balance is confined to the private QA ledger.
- Root cause of the migration replay failure: local customer-notification migration timestamps did not match the versions recorded in QA. The idempotency-fix migration sorted before the base migration, causing `CREATE FUNCTION` to be replayed after the function already existed. Renamed the seven local migration files to the exact QA migration-history versions. No notification migration was replayed remotely and no production schema was changed.
- The broader local PGlite replay then exposed a separate trigger bug: `public.guard_staff_assignment()` was `SECURITY INVOKER` but queried private `hr_employment`, so even a status-only booking update failed for employees. Added `20261122054942_secure_assignment_guard_hr_lookup.sql`. The trigger now runs as a restricted validator, preserves management-only assignment checks, uses the existing private eligibility predicate, reveals no payroll fields, and remains non-callable directly by authenticated users.
- Applied that DDL-only fix to isolated Supabase project `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`). Read-back confirms the migration is recorded, trigger function is security-definer, direct execution by `authenticated` is false, and authenticated users still cannot select `private.hr_employment`. No sale, payment, loyalty redemption, or production change was made in this verification.
- Local database verification: all **67 PGlite scenarios passed**, including invoice/payment idempotency, shift opening/closing/reconciliation, owner approvals, sales reports, loyalty idempotency/refund, invoice QR resolver, audit log, and assignment/work-stage checks. Full migration replay passed. PGlite does not faithfully enforce Supabase Storage `INSERT` RLS in the complaint-upload fixture; that test verifies the SQL predicate/read policies and uses only in-memory fixture seeding for the remaining checks. Therefore this is not evidence of a successful hosted Storage upload.
- Tablet/printer regression verification: targeted Flutter tests passed for LAN adapter and Arabic/English touch layouts at 390/1024/1600 px (11 tests). The LAN printer path remains a simulated bridge acknowledgement; no bridge device or thermal printer was contacted. Existing persisted QA split simulation remains `QA-SIM-20261121-000007`; it is not a canonical sale or verified card collection.
- Local v28 cashier preview continues returning HTTP 200 on port 8897, but this desktop session does not expose Chrome to visual automation; a fresh after-login screenshot was not captured during this check.
- Still unverified: a canonical sale/payment/invoice created through the authenticated cashier UI and propagated to owner reports in hosted Staging; a real card-terminal confirmation; eligible-user loyalty redemption; owner-approved production service/tax setup; and physical 58/80 mm or A4 printer output. Keep tax classifications pending accountant review. No production migration, production data, payment gateway, or hardware was used.
- Remaining before operational use: install/configure a trusted LAN print bridge on the cashier network; inject its short-lived/local credential through secure device configuration; verify actual 58/80 paper, Arabic layout, cut, and reprint on the intended printer. Complete verified-user loyalty redemption only through the approved identity verification process, canonical Staging owner-report propagation, a real permission-bound discount/cancel attempt, and physically counted/owner-approved shift close. Tax setup remains pending accountant approval; no classification or tax rate was changed.

## Staging integration follow-up — 2026-11-22

- Re-read the hosted target before any transaction: Supabase project `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) is `ACTIVE_HEALTHY` in the QA region. Hosted migration history is sequential through `20261122054942 secure_assignment_guard_hr_lookup`; the latest function readback confirms `SECURITY DEFINER` and no direct `authenticated` execution grant. No migration was replayed in this follow-up and no data was deleted.
- Read-only hosted counts: `business_invoices` 0, `business_payment_events` 0, `business_print_jobs` 0; isolated QA simulation sales 10, simulated tenders 4, simulated loyalty events 5. These confirm the existing simulated ledger is distinct from canonical invoices/payments; they do not prove that a real cashier sale propagates.
- Inspected hosted `storage.objects` RLS policy definitions for complaints, inspections, staff photos/avatars, catalog images, owner documents/expense receipts, and campaign media. Rules scope writes by authenticated identity/owner/authorized helper and bucket; catalog and notification buckets include restrictive guards. No Storage API upload/read was attempted because a valid, owner-authorized QA session is required to prove the authenticated path without forging identity or using a service credential.
- Opened the local QA owner screen in native Chrome as a visual fallback. The UI explicitly says there is no approved cashier device and fresh owner MFA is required to issue a short-lived pairing code. Consequently there was no authenticated cashier session to execute a canonical sale, payment, loyalty redemption, shift close, or Storage upload; no PIN or MFA code was requested or handled by the agent. User must complete owner MFA and approve/pair a synthetic QA cashier in the UI before those steps can be continued.
- Added Android `INTERNET` permission to the main manifest for installed builds. A debug APK build succeeded; merged manifests show Internet permission in both debug and release variants, while the release manifest does not enable cleartext traffic. The LAN adapter remains fail-closed to loopback HTTP or private-network HTTPS, uses one bounded request, and does not retry an uncertain queue result. No actual bridge or printer was contacted; device output remains hardware-dependent.
- No production target, payment gateway, sale ledger, customer record, tax classification, or production settings were changed. The outstanding hosted acceptance evidence remains a real authenticated Staging cashier workflow (sale, receipt, owner report, loyalty, permissions and shift close), authenticated Storage upload/read, and physical printer output after hardware is installed.

## Staging cashier session follow-up — 2026-11-22

- The user completed the QA cashier login in Chrome. Visually inspected the live `127.0.0.1:8897` app and opened the cashier shift/payment screen; the session was signed in as the synthetic QA employee. The app remained on the QA project and showed its non-production warning.
- Found and fixed the hosted draft-quote failure: PostgreSQL reported SQLSTATE `42702` (`ordinal` ambiguous) in `private.quote_cashier_cart_reviewed`, because the CTE ordinal column collided with a PL/pgSQL variable. Added `20261122063100_fix_reviewed_quote_tax_off_ordinal_ambiguity.sql` and applied it only to `aspijgoujajgyfgvdcav`. Hosted migration history records `20261122063152 fix_reviewed_quote_tax_off_ordinal_ambiguity`; subsequent authenticated draft-save request returned HTTP 200.
- Read-only verification found persisted draft `443ae602-4348-4f7c-9860-70c1c35e8149`, version 2, open, quote-only, `can_issue=false`, total EGP145, tax classification pending (`not_registered_quote_only`). The service line and vehicle class were QA data. This is a saved quote, not a sale, invoice, or payment. Canonical Staging invoice/payment/print counts remained zero at the last read.
- Opened a synthetic QA shift for the signed-in cashier with opening cash EGP0. A close request with actual cash EGP0 was submitted through the UI, but the app rejected it with “تعذر التنفيذ. تحقق من الصلاحية وحالة الوردية.” Read-only query confirms shift `e37f6160-28ca-4cb7-88e9-1186bc0c267f` remains `open`, with no close or approval timestamp. No alternate RPC, owner impersonation, or direct database write was used. Another older cashier shift was left untouched.
- The authenticated Staging Storage API, sale/payment, receipt, loyalty, owner-report propagation, and approved shift close are still unproven. Tax settings remain fail-closed pending accountant/owner review; no tax rate was selected. The QA quote cannot be issued/paid until approved configuration and an authorized workflow exist. No production migration, production data, or real payment was touched.

## Cashier discount and loyalty shortcuts — 2026-11-22

- Added large bilingual Customer, Discount, and Redeem Points actions to the current-ticket controls. Customer opens the existing saved-draft customer/car binding flow. Discount scrolls to the existing fixed-amount/percentage whole-order discount fields, which save through the server-reviewed quote RPC and retain cashier permission checks. The action remains visible for discoverability; an unauthorized employee receives a clear denial and cannot mutate the draft.
- Redeem Points requires a saved service quote and scrolls directly to the existing points reservation/consent panel when a verified app customer is bound. Otherwise it opens customer binding and explains that phone alone is not proof of balance ownership. The existing points workflow requires the configured owner policy, available eligible balance, explicit amount, independent identity evidence and customer assent; points are not deducted merely by opening the panel. The redemption UI is displayed only for eligible service drafts and committed points continue to require a successful downstream issuance/collection path.
- Added automated interaction checks for all three ticket actions, the empty-ticket guidance, permission-denial messaging, and no unauthorized mutation. Regression suites passed: `cashier_invoice_draft_test.dart` + `cashier_checkout_test.dart` (36 tests); points consent, loyalty intent, customer binding, owner points policy, and employee permissions (37 tests). Focused `flutter analyze` reported no issues and `git diff --check` passed.
- Limits not represented as complete: current manual discount is whole-order only; no item-specific discount UI, recorded cashier reason, owner-set per-employee maximum cap, or live manager override/approval dialog is wired. Owner-configurable points policy exists, but this session did not alter it. Tax review is pending, so no Staging sale/payment/invoice could be issued to verify the requested discount/points combinations in the canonical ledger. No production writes or payment occurred.
- Rebuilt the local QA kiosk artifact at `build/staging_web_cashier_kiosk_qa_v29` with the staging guard and the current source. The bundle contains the QA Supabase host only. It was not uploaded or deployed; the signed-in browser was not reloaded after this build, so visual confirmation of the new ticket controls in Chrome remains outstanding.

## Cashier shortcuts visual follow-up — 2026-11-22

- Loaded the current QA kiosk bundle at `127.0.0.1:8897` in Chrome. A normal reload initially showed stale UI; a hard reload picked up the current cashier screen. The signed-in page displayed the large bilingual Customer, Redeem Points, and Discount actions beside New Order, Orders, Hold Order, and Payment.
- Clicked Discount on the existing QA quote. The UI rejected it with “لا تملك صلاحية الخصم على هذا الجهاز” (no discount permission on this device). No discount was applied.
- Clicked Redeem Points. The customer/vehicle binding panel opened and explicitly stated that selecting a customer profile does not prove identity or allow redemption. The phone lookup and confirmation remained unsubmitted. No customer or points data was changed.
- No sale, payment, invoice, loyalty mutation, or production write occurred during the visual check. The open QA item remains a quote with tax classification pending; it cannot be issued or paid.
- This confirms the live visual presence and fail-closed behavior of the three shortcuts only. Item-level discounts, discount reason/audit data, per-employee discount caps, secure manager PIN override, verified customer consent, and payment-time loyalty settlement are still not complete or proven in hosted Staging. The existing focused regression suite passed 37 tests and focused `dart analyze` reported no issues; `git diff --check` passed.

## Approval-only PIN scope fix — 2026-11-22

- Applied QA-only DDL migrations `20261122150000_cashier_pin_approval_only_scope` and `20261122153000_allow_approval_only_pin_settings` to `aspijgoujajgyfgvdcav`. This fixes the mismatch that prevented approval-only PIN rows and allowed the owner's explicit `cashier:false` value.
- The database constraint now accepts an enabled cashier or manager discount approver while enforcing boolean capability values. Cashier PIN roster/context exclude approval-only workers, and server PIN login rejects an approval-only PIN. The approval RPC still checks the independently enabled employee permission and branch assignment.
- Read-only verification after application: both login roster/context filters are present, cashier-login guard is present, the owner PIN RPC allows explicit false while retaining boolean validation, and the existing PIN row counts did not change (2 PIN rows, 2 cashier-enabled, 0 with manager-approval permission).
- Local verification: 68 PGlite migration/integration scenarios and 113 focused POS-related Flutter tests pass. No QA account, PIN, sale, payment, loyalty balance, or employee permission was changed by the test; tests use synthetic in-memory fixtures. No production changes occurred.
- Not yet proven on hosted QA: the existing Discount Approver account is unconfirmed and no active manager-approval PIN exists. Real manager PIN accept/reject, one-time consumption, audit row and reporting require an authenticated, verified QA manager account. The DDL is ready; no email workaround, duplicate account or PIN was created.
- Remaining release gaps documented in `PROJECT_HANDOFF.md`: canonical Staging sale/receipt/payment/owner-report round-trip; verified loyalty redemption; tax/service approval; real printer hardware and Android tablet verification; mixed tender with a real test terminal; independent commercial tenant/data isolation. The app was not deployed and production remained untouched.
## 2026-11-22 — skipped tests and local receipt rendering

- Reviewed the 13 skipped assertions in the full Flutter suite. They depend on authentic server-created invoice/refund/reward documents, authenticated owner/customer sessions, or a live owner-chat Edge response. These remain skipped where a local fixture would misrepresent service behavior or require bypassing authentication.
- Three export/render-only groups ran safely with local synthetic fixtures explicitly marked as simulation: Phase 4 PDF artifact (1 pass), five offline invoices (30 passes), and report PDF/XLSX exports (8 passes). The 39 assertions validate local artifact generation only, not Supabase persistence, payment, issuance, or report read-after-write.
- Visual inspection confirmed Arabic text, Sabiha Hub logo, totals, simulation notice, and QR image in generated A4 and 58 mm PDFs. The QR is synthetic. Neither secure live receipt resolution nor physical 58/80 mm printing was tested.
- Original full Flutter suite remains 920 passed, 13 skipped, and 2 Admin Console golden mismatches (Arabic/English no-live-data chart renders). Goldens were not changed.
- No Staging or production data changed. Release still requires verified owner/manager/cashier and customer sessions, a canonical Staging sale/payment/receipt/report round trip, hosted manager approval and loyalty settlement evidence, tax/service approval, and Android/tablet and printer hardware tests. Other modules (HR, inventory, appointments, staff, notifications, reports) also need hosted workflow evidence; SaaS tenant separation is incomplete.

## 2026-11-22 — owner reward refund-review verification

- The `resolve_reward_refund_review` RPC was already present in the earlier reward migration; no new DDL was retained. Added local PGlite negative-role coverage for employee, manager, customer and a nonexistent review. The full local migration/integration replay passed 69 scenarios.
- Happy-path acknowledgment, retry, immutable ledger write and wallet/report effects remain unverified on hosted Staging because there is no authorized owner session with a genuine refund-review fixture. No Staging or production data changed.

## 2026-11-22 — owner sales live refresh

- Staging-only migration `20261122162113_owner_sales_private_live_hints` was applied to `aspijgoujajgyfgvdcav`. Read-back shows three sales invalidation triggers and four namespace policies; the helper is executable by authenticated users but not `anon`. The helper requires `private.active_staff_role() = 'owner'` and scopes branch topics to an existing branch. Broadcast payload is content-free and clients must re-read the existing owner report RPC.
- Hosted invoice and payment ledger counts stayed at zero. No QA sale, payment or customer data was created. Realtime connection and event delivery were not verified because no active owner session was used; the local PGlite Realtime stub only verifies migration replay and RLS predicate logic.
- Updated `AdminConsole` refresh code: private branch topic, active-session token refresh, debounced invalidation, quiet authorized RPC reread, fallback poll, cleanup/reconnect handling. New QA web build: `build/staging_web_owner_sales_hints_qa` (local only, not uploaded). Static bundle includes only `aspijgoujajgyfgvdcav.supabase.co`.
- Validation: 70 local PGlite DB scenarios; owner-sales content-free hint test; focused report-refresh widget test; focused analyzer; diff check all passed. Two existing Admin Console no-live-data goldens still differ in English/Arabic; they remain documented and were not regenerated. Production untouched.
- To prove hosted end-to-end refresh: sign in to an authorized Staging owner UI and, after the normal Staging sale workflow is unblocked by approved tax/service setup, create a QA sale and observe the report update without waiting for the fallback interval. Do not run this against production.

## 2026-11-22 — cashier cash received and change

- Cashier checkout now records how much cash the customer handed over, shows the change due, rejects insufficient tender and persists tender/change separately from the canonical amount collected. Supports Arabic numerals and decimal punctuation. No card flow changed.
- Applied additive migrations `20261122163007` and `20261122163818` to `aspijgoujajgyfgvdcav`. Staging read-back confirmed private RLS table, no direct table reads for anon/authenticated, authenticated-only guarded RPCs, and zero tender/invoice/payment rows after application. No sale or payment was created.
- Local QA: database replay 71 passed; cashier checkout widget 18 passed; targeted analyzer passed; release Web build `build/staging_web_cash_change_qa` compiled with QA-only config and statically contains the QA Supabase host only.
- A live cashier transaction has not been attempted. UI-to-Staging persistence and owner-report/invoice read-after-write remain unverified until an authorized QA cashier signs in and completes an approved synthetic sale. Production remains unchanged.

## Cash tender values on receipts — 2026-11-22

- Applied QA-only migration 20261122164736_invoice_cash_tender_receipt_display to aspijgoujajgyfgvdcav; production unchanged.
- The protected invoice reader now attaches tendered cash/change from the private append-only tender evidence to authorized invoice resolution, without modifying invoice snapshots or sale-event amounts. The owner/cashier receipt can show cash received, cash paid/collected, and change; change is excluded from revenue.
- Confirmed prior reader preservation, active reader/resolver presence, denied direct anon/authenticated access to the private function, and zero invoices/payment/tender rows.
- Local validation: 71 PGlite scenarios; 8 focused receipt/PDF tests across A4/58/80; targeted analysis and diff check clean.
- Still needs an authenticated Staging cash transaction before read-after-write/reprint behavior is demonstrated on hosted data. No sale, payment, or loyalty balance changed in this pass.

## Shift and owner reporting for cash tender/change — 2026-11-22

- Applied `20261122170000_shift_cash_tender_reporting` to Staging project `aspijgoujajgyfgvdcav` only. No production change.
- Shift totals and the owner admin report now return tendered cash, net collected cash, change, and missing-tender-evidence counts. `expected_cash` still uses net payment events and cash movements; customer change is excluded from recognized sales and expected till cash. Owner payment detail and shift rows are exported with these separate fields.
- Hosted schema checks: readers contain the fields; owner report RPC remains authenticated-only; anon is denied; the old report implementation is not directly executable; Staging invoice/payment/tender counts remain zero.
- Local integration replay: 71 scenarios passed, including EGP 120 tender / EGP 100 collected / EGP 20 change, refund netting, idempotent payment recording, shift cash-close arithmetic, and matching owner-report output. Focused shift/PDF/report-export tests and analysis passed. Existing two admin no-live-data goldens retain their known 0.32% rendering mismatch.
- No authenticated Staging transaction was created. Real owner/cashier read-after-write, loyalty settlement, card/mixed collection, cancellation/refund, and full shift approval still need valid QA identities/data. Partial collections are not supported by the present ledger.

- Additional focused UI/math/PDF tests: 27 passed for cash/change, simulated split arithmetic and partial-balance math, validation rejection, unpaid cancellation, refund preview/confirmation, retry identity and PDF. These tests are local only; Staging has no authenticated financial transaction, and actual partial/split payment persistence is not demonstrated.

## 2026-11-22 — cash retry and reconciliation follow-up

- Added a focused checkout regression that simulates a committed cash payment with a lost acknowledgement, then retries the identical request. It asserts the invoice due stays EGP 114.00, EGP 150.00 tendered is recorded separately, EGP 36.00 change is excluded from the net payment, and only one simulated ledger entry is created. A second case rejects a mismatched receipt response and reconciles it with the same request before finalizing. Cashier checkout suite: **20 passed**.
- Replayed the local PGlite migration/integration suite: **71 scenarios passed**. Existing synthetic database evidence covers a net cash sale, refund reversing net cash, till expected-cash calculation, tender/change in the owner report, and idempotent refund/movement retries. Fixtures are local and synthetic.
- Read-only Staging verification against `aspijgoujajgyfgvdcav`: cash-tender RPC and shift totals exist; `anon` cannot execute cash collection or owner reports; `authenticated` retains the intended RPC grants. Current counts: 0 invoices, 0 payment events, 0 cash-tender records, and 3 shifts. No rows were written.
- No authorized QA cashier transaction was performed. Request-to-payment-to-receipt-to-shift-to-owner-report read-after-write is **not yet proven on hosted Staging**. Actual mixed tender/partial payment is not supported by the current one-sale-event-per-invoice ledger; split arithmetic tests are simulation only. Real cancellation/refund authorization still needs an authorized QA identity and eligible Staging data.

## 2026-11-22 — direct cash tender RPC idempotency coverage

- Expanded the local PGlite integration harness with a synthetic cashier-issued invoice and isolated test branch, then invoked the authenticated `confirm_cashier_cash_payment_with_tender` RPC itself. The same request/tender retry returned the same payment ID and receipt amounts; changing either the tender or request ID was rejected; one sale event and one immutable tender record remained; invoice total stayed EGP 100.00; shift expected cash reflected only the EGP 100.00 collection, not the EGP 20.00 change.
- Local database replay now passes **72 scenarios**. No network or hosted data was used for this fixture.
- A fresh read-only Staging check still shows 0 invoices, 0 payment events, 0 tender records, and 3 shifts. The RPC exists, anon execution is denied, authenticated execution remains granted, and the single-sale-per-invoice unique index remains active. No authorized QA cashier session was available; no hosted transaction was attempted.
- Focused local Flutter rerun after adding the DB case: **29 tests passed** across cashier checkout, QA tender math, and invoice PDF/QR rendering. This covers arithmetic/presentation and retry UI behavior only; it is not mixed-payment ledger or hosted Staging evidence.

## 2026-11-22 — Partial and mixed payment ledger

Staging-only migration `20261122200000_cashier_installment_payments` is applied to `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`). It adds an append-only private payment-part ledger and a guarded authenticated RPC. Read-only hosted checks confirmed: ledger present; RLS enabled; no ledger rows, invoices, or payment events; authenticated role has RPC execution but no direct ledger read; anon cannot execute the RPC. No payment or sale was written; production was not accessed.

The checkout UI supports successive cash installments, records tender/change separately, displays the outstanding balance and per-part history, and lets the existing card flow contribute to a mixed settlement only when merchant terminal activation and external receipt attestation are enabled. One completed invoice yields one full-value sale event. Invoice, shift and owner-report readers distinguish collected cash/card, outstanding balance and customer change. Retries are idempotent and a changed retry, overpayment, closed shift or second card part is rejected.

Local-only evidence: 25 targeted Flutter tests passed and 74 PGlite integration scenarios passed. Included are partial cash/change, mixed cash/card-attestation, retry/duplicate prevention, one sale event, balances, shift/report totals, and fail-closed refund/cancellation cases. These tests do not establish hosted data persistence.

A real QA cashier-authenticated sale/read-after-write, shift close and points settlement remain unverified because no authenticated cashier session was used. Card collection is still gated on owner-approved merchant/terminal activation and was not performed. Partial/mixed refunds are not implemented in the canonical refund flow; a collected partial order cannot be cancelled until refunded, and these paths reject safely. Tax classifications remain pending and untouched.

## 2026-11-23 — mixed sale refunds

- Applied `mixed_sale_partial_refunds` and `refund_report_scope_fix` to `aspijgoujajgyfgvdcav` (`sabiha-hub-qa`) after confirming that invoice, payment-event, installment-part and partial-refund tables were empty and inspecting their columns. The Staging migration list records both migrations as the latest versions. Post-apply counts remain zero; no transaction data was inserted.
- This adds channel-bound partial refunds for fully settled mixed invoices and nets refund events into installment cash/card shift totals and owner report collection figures. Card refunds still require terminal evidence; no payment provider was called.
- Local PGlite replay/integration and focused Flutter tests cover the workflow. Hosted Staging has schema evidence only. A live sale/refund through an authorized cashier account, realtime owner dashboard propagation, and shift-close reconciliation still require a normal authenticated cashier session; no Staging or production authentication was bypassed.

## 2026-11-23 — open/partially paid invoice collection refunds

- Applied `20261123110000_outstanding_installment_refunds` and `20261123120000_refund_receipt_net_tenders` to `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) only. Production project `cujfeqsuanwxobtupxaz` was not modified.
- Read-only Staging verification: refund ledger exists and RLS is enabled; QA card simulation flag is `false`; installment refund rows, collection-refund events and sales are all `0`; anon execute on confirmation RPC is `false`; authenticated execute on the guarded wrapper is `true`; public confirmation wrapper is invoker security. Receipt reader exposes net cash/card, gross tender history, returned amounts and return rows. No transaction or customer data was written.
- Local PGlite: **76 integration scenarios passed**. The new open-invoice case returned EGP 15 of EGP 40 retained from a EGP 100 due, rejected amount beyond the available tender, preserved an idempotent retry, created one collection-return event and one audit row, reported net cash EGP 25 and outstanding EGP 75 in checkout, shift and owner report, then collected the remaining EGP 75 and asserted exactly one EGP 100 sale event. Card-return test rejects by default, and locally toggles the simulation flag only to verify a marked QA event; this was not enabled in Staging.
- Flutter checkout, payment-breakdown and receipt PDF suites: **31 tests passed**; targeted analyzer on checkout and invoice rendering passed. UI permits cash collection returns, shows return details on the receipt, and explicitly warns card returns require provider confirmation. No real provider call or card refund was made.
- Loyalty: pending/unsettled invoices do not commit redemption or earn points until the canonical sale event, so a collection return in that state does not change wallet balance. Settled sale refund reversals use pre-existing lot/visit reversal paths; full customer-balance effects were not exercised by this migration's tests or by hosted Staging.
- Cancellations: service cancellation remains rejected if the invoice has installment events, even after returns. A dedicated void/close flow is needed to prevent a cancelled service from leaving a receivable. Partial collection return alone leaves the invoice active and raises its amount due; it does not cancel the invoice.
- Remaining hosted proof: normal authenticated cashier session, QA invoice allowed by owner-reviewed tax setup, real app preview/confirm, receipt fetch/reprint, shift reconciliation and owner-report read-after-write. Tax classifications remain pending, and no auth/session was bypassed.

## 2026-11-23 — service cancellation after returned installment collections

- Added `supabase/migrations/20261123130000_cashier_cancel_after_full_collection_return.sql`. The guarded service-cancellation path can now void an unsettled invoice only when each recorded cash/card installment is fully matched by canonical collection-return events, no sale event exists, and no Paymob intent exists. It does not create a new refund. It cancels the service order and booking, releases service capacity where applicable, records audit events, preserves gross invoice and return history, reports zero net collection and zero due for the voided invoice, and idempotently releases any unspent points reservation tied to that invoice.
- Direct invoice void remains rejected; the database trigger requires a same-transaction cancellation proof and revalidates the full-return predicate. Settled sales still use the canonical refund path, and card refunds require provider confirmation. The QA simulation flag remains off.
- Staging project `aspijgoujajgyfgvdcav` reports migration `cashier_cancel_after_full_collection_return` as version `20261123082611`. Read-only verification: helper installed, anon cannot execute cancellation, authenticated retains the guarded RPC grant, invoices/money events/cancellations remain at zero, and simulation remains disabled. No hosted sales or refunds were created; production was not modified.
- Local synthetic PGlite replay: **78 database integration scenarios passed**. The new service scenario verifies full cash collection return, authorized cancellation, idempotent retry, void invoice, cancelled booking/order, no sale event, one return event and one audit record. This proves local database logic only.
- Supersedes the earlier note below that service cancellation after installment returns was unavailable. Remaining proof: an authenticated cashier has not executed the full sale/return/cancel/receipt/shift/report flow on hosted Staging. Loyalty reservation release is implemented on cancellation, but settled-sale point earn/reversal and customer balance reconciliation were not exercised in this scenario. Tax classifications are still pending. Actual card refund and printer behavior still require provider/hardware evidence.

## 2026-11-23 — cancellation action visibility follow-up

- Added `20261123140000_cashier_show_returned_invoice_cancellation.sql` to show the service cancellation action after a full return of an unsettled invoice's installment collections. The read model checks the live cancellation permission/PIN context; direct actions still pass through the canonical server validation.
- Applied only to `aspijgoujajgyfgvdcav`, migration version `20261123084347`. Read-only validation confirms the reader patch is installed, anon cancellation execution is denied, authenticated RPC access is preserved, hosted invoice/money-event/cancellation counts remain zero, and card simulation remains off.
- The full local PGlite replay remains **78 scenarios passed** and now asserts the cancel affordance is visible to the authorized test owner before cancellation and that the post-cancellation checkout reader reports `cancelled`, net collected `0`, and due `0`. This still does not prove the authenticated app flow on hosted Staging.

## 2026-11-23 — loyalty reservation release on verified service cancellation

- The local points-bound cancellation fixture found that the existing guard blocked release of an issued points hold even when the authorized service cancellation had fully returned every installment. Added `20261123085356_release_bound_points_on_verified_cancellation.sql`: the hold can now be released only against an immutable, same-transaction cancellation proof for the same invoice. Ordinary release and any invoice with a settled sale remain protected by the original guard.
- Local PGlite integration: **78 scenarios passed**. The new scenario attaches a synthetic unspent points reservation to the invoice, returns all collected cash, cancels once, verifies one release and a no-longer-live hold, then retries and confirms no duplicate release.
- Applied in QA/Staging `aspijgoujajgyfgvdcav`. Read-only verification confirms the guard update, no anon execution of cancellation, authenticated guarded RPC preserved, simulation false, and zero invoices/money events/cancellations/points releases. The hosted migration list contains two same-name records for this idempotent function definition; no financial or wallet data was changed.
- Not yet proven: earned-point reversal after a settled sale refund, customer balance refresh on hosted Staging, or real cashier end-to-end behavior. Card refund stays fail-closed until provider confirmation; no card simulation was enabled.

## 2026-11-23 — cancelled installment balances in owner reports

- A local cancellation scenario exposed that owner reporting still showed the original outstanding amount for a voided installment invoice. Added `20261123160000_owner_report_voided_installment_balances.sql`: invoice-payment balances now subtract all collection-return events; a void invoice is represented as cancelled with net collection and outstanding both zero. The collection return remains visible in its history and period report.
- The local PGlite suite passes **78 integration scenarios**. The cancellation scenario verifies the service and booking are cancelled, the invoice is void, one audit record and one loyalty reservation release exist, net shift collection and installment collected are zero, the owner report shows the returned amount and zero outstanding, and retry does not duplicate cancellation or release.
- Applied only to `aspijgoujajgyfgvdcav`, migration version `20261123090056`. Read-only hosted checks confirm report code and grants; invoices, payment events, cancellations and point releases remain zero. No hosted transaction ran.
- Card refund remains fail-closed: the existing terminal refund RPC rejects any client-supplied “verified” boolean, and this Staging project has no provider-confirmed refund transaction. A real provider refund API/webhook outcome is still required before card refund can complete. Deno is unavailable in the local workspace, so its Edge unit suite was not run; the database suite still tests the fail-closed card refund path.

## 2026-11-23 — mixed-tender loyalty earn and refund reversal

- Added and applied `20261123091845_mixed_points_mixed_tender_earning` to `aspijgoujajgyfgvdcav` only. Mixed settlements now earn eligible service points only after exact cash/card parts settle the invoice and the card portion has matching immutable terminal evidence. Earned-point refund matching supports both exact unit lists and the existing previous/cumulative quantity snapshot form; the lot key prevents a second reversal.
- Read-only Staging evidence: both patched predicates are installed; invoices, payment events, earned lots, reservations and returned-unit rows are all **0**; loyalty earning and redemption runtime flags are both off. No hosted sale, refund or points change was made.
- Local PGlite replay/integration: **78 database scenarios passed**. The extended synthetic scenario earns 3 points from a mixed settlement, verifies idempotent earning, offsets the earned lot when its service unit is refunded, restores 2 spent points under the frozen policy, and verifies a same-request refund retry does not duplicate movements. The fixture seeds completed service facts directly, so it is not proof of the guarded staff-work completion/customer-consent UI path.
- Migration check: 297 local SQL files have unique timestamp versions and descriptive names, and the full local replay passes in lexical timestamp order. Staging has two duplicate descriptive names across different versions: `cashier_cash_tender_rpc_wrapper_security` (`20261122163941`, `20261122164149`) and `release_bound_points_on_verified_cancellation` (`20261123085356`, `20261123085446`). Their version numbers are unique; the repeated records came from applying idempotent function definitions again. Local files now match the first hosted versions; hosted history remains intact to avoid a risky DDL replay.
- Branch runtime hardening: `20261123093826_branch_scoped_mixed_points_runtime.sql` is applied to isolated Staging as migration `20261123093826`. Mixed-points runtime reads now use a branch-keyed, default-off table. Staging has one branch row, with zero earning-enabled and zero redemption-enabled branches; the legacy singleton is still false/false. All five guarded earning/redemption functions read branch-scoped flags. Authenticated users have no direct table SELECT/INSERT privileges. Staging has 0 invoices, 0 payment events, 0 earned lots, 0 reservations, 0 refund offsets and 0 restorations after the migration. No loyalty activation or sale was performed. Tax classifications remain pending, so a production-use activation path stays unavailable.
- Awaiting real Staging proof: a normally authenticated cashier/customer and owner session is still needed for consent, sale, point commit, refund, wallet refresh and owner-report read-after-write. Card refund must remain pending until the provider confirms it. No auth bypass, production write or deployment occurred; tax classification remains pending.
- Focused Flutter loyalty balance presentation, live hints, cashier points checkout and owner policy suites: **27 tests passed**. These verify UI behavior against fake gateways only and do not count as live Staging integration.

## 2026-11-23 — service material consumption and branch FIFO transfer cost

- Applied `service_material_consumption_costs` (`20261123134035`) and `fifo_cost_aware_branch_stock_transfers` (`20261123135206`) to QA project `aspijgoujajgyfgvdcav` only.
- New owner-managed recipes are scoped by branch and service, freeze at work start, and consume FIFO stock at canonical service completion. Reports expose known material cost and unknown/unconfigured service coverage. Transfers retain FIFO cost cohorts in the destination branch; uncosted stock remains uncosted. Request keys protect retry idempotency.
- Read-only verification after the transfer migration: `private.inventory_transfer_cost_lines` has RLS enabled, with SELECT denied to anon/authenticated/service_role. The guarded transfer wrapper is executable by authenticated callers but not anon. Hosted transfers, cost lines, and invoices are all 0; service/material tables also contain no QA business records from this change. No QA sale, payment, transfer, or service completion was performed.
- Local PGlite suite passed **82 scenarios**, including recipe/FIFO consumption and transfer cost provenance, duplicate protection, and private ACL checks. Focused inventory/finance Flutter tests passed **17**; targeted analysis reported no issues.
- Staging still needs an authenticated owner/cashier session to save a recipe and complete service work through the app, plus authorized test purchase/transfer records for full read-after-write proof. Net profit remains unconfirmed until all product/service costs, tax basis, payroll, commissions, and period expenses are complete. Production remains untouched.

## 2026-11-23 — safe pause checkpoint

- Latest Staging-only schema version applied in this workstream: `20261123141015` (`branch_resource_maintenance_windows`) on isolated project `aspijgoujajgyfgvdcav`. Previous inventory cost versions: `20261123134035` and `20261123135206`.
- Read-only verification found RLS/no direct API access for private maintenance and transfer-cost data, authenticated guarded RPCs, and zero hosted maintenance blocks, transfers, invoices, sales or payments from these changes. No authenticated owner/cashier UI write/readback has been performed; do not treat schema/grant checks as end-to-end proof.
- Local evidence at pause: 83 PGlite integration scenarios, 18 focused Flutter tests, targeted analysis clean, and `git diff --check` clean. No local development/test processes remained running.
- Resume first with a normal authenticated QA session for owner maintenance creation/cancel and customer slot refresh, if available. If it is unavailable, continue a separate incomplete module while preserving all authentication and branch-scope checks. For inventory, obtain an authorized QA recipe/purchase/service-completion/transfer fixture before claiming live cost read-after-write.
- No production migration, business transaction, real payment, or release was made. Keep unresolved cost/tax/payroll/commission/expense coverage and all unknown costs out of confirmed net-profit claims.

## 2026-11-23 — resumed profit assessment and maintenance range

- Applied three schema-only migrations to isolated Staging project `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`): `20261123240000_owner_finance_profit_assessment.sql`, `20261123250000_owner_finance_operational_commission_profit.sql`, and `20261123260000_owner_finance_profit_commission_safety.sql`. Supabase records hosted versions `20261123155446`, `20261123160203`, and `20261123160554`.
- Read-only verification confirms `public.get_owner_finance_profit_assessment` is stable with fixed `pg_catalog` search path; anon cannot execute it; authenticated can execute the wrapper, which checks owner role and branch scope. API roles cannot execute the private helper. No sales, invoices, payments, customer, inventory, payroll, expense, or service rows were written in this phase.
- Live owner-context verification remains outstanding: no normal authenticated owner session was available, so the assessment RPC was not invoked as an owner. Synthetic PGlite arithmetic and grant checks are not a hosted sale or live owner-report result.
- Advisor snapshot: security includes private tables with RLS/no policies (API grants are withheld), a generic authenticated `SECURITY DEFINER` warning for RPCs including the owner/branch-guarded assessment, and disabled leaked-password protection. Performance reports 8 RLS initplan warnings, 14 multiple-permissive-policy warnings, plus informational unindexed-FK and unused-index findings. These are project-wide review items; no policies were weakened and production was not changed.
- Local report evidence: **84 PGlite integration scenarios**, **10 finance dashboard/PDF/Excel tests**, and **1 maintenance widget test** passed; targeted analysis and whitespace checks are clean. Exports now include operational worker commission cost, payroll base/commission, profit status, and blockers.
- Owner resource maintenance UI accepts separate start/end dates up to 30 days, matching the Staging function limit. Its widget test verifies the branch-scoped request and both date controls; no hosted maintenance block was created.
- Production untouched. Next: continue an independent booking or inventory increment. When an owner login is available, verify the read-only profit assessment through that normal authenticated session before claiming hosted P&L functionality.

## 2026-11-23 — owner inventory purchase reporting

- Applied `owner_finance_inventory_purchase_summary` from `20261123270000_owner_finance_inventory_purchase_summary.sql` to isolated Staging project `aspijgoujajgyfgvdcav`. It summarizes received purchase orders by receipt date in the branch timezone, supplier, value and units; unreceived draft orders are reported separately.
- The report clearly treats received purchases as inventory acquisition, not operating expense and not proof of supplier payment. It does not change purchase, cash, invoice, or stock records. Dashboard/PDF/Excel present it separately from cash collections, expenses and COGS.
- Read-only Staging ACL check: public wrapper uses fixed `pg_catalog` path and is `STABLE SECURITY DEFINER`; anon execute is false, authenticated execute true. Private helper execute is false for anon and authenticated. No authenticated owner RPC invocation or business-data write occurred; no live dashboard value has been verified.
- Local PGlite migration replay/integration passed **85 scenarios**; focused finance dashboard/PDF/Excel widget/export tests passed **11**; targeted Dart analysis and `git diff --check` passed. These are local tests, not a hosted purchase/read-after-write workflow.
- Production is untouched. A normal owner session and authorized QA supplier/purchase workflow are still needed to confirm a live report. Do not use service role or impersonation to manufacture that proof.

## 2026-11-23 — branch-local scheduling clock

- Applied `branch_local_maintenance_clock` from `20261123280000_branch_local_maintenance_clock.sql` to the isolated QA Staging project only. The owner maintenance context now includes the chosen active branch timezone and a server-derived local clock; each maintenance window already carries the captured timezone. The UI uses the server date for the next-day default and labels times with the branch timezone.
- Read-only checks show the private context implementation includes the branch clock and fixed `pg_catalog` path; the public wrapper remains invoker-security, authenticated-only, and anon is denied. The underlying private context remains owner/branch-guarded. No call as an owner and no booking or maintenance row was created.
- Local full PGlite replay/integration: **85 scenarios passed**, including timezone-shaped output. The owner maintenance widget passed with a test clock at 23:50 Cairo and showed the following branch-local date; targeted analysis and `git diff --check` passed.
- This is not live booking acceptance. A normal authenticated owner session is still required to verify the timezone returned by the hosted RPC and actual saved maintenance interval. Production untouched.

## 2026-11-23 — customer booking reschedule uses branch time

- Updated the customer reschedule UI to read `public.get_booking_branch_clock` for the booking's own branch before opening the date picker. It verifies that the returned branch ID matches, uses branch-local today/tomorrow and labels the date picker with that branch's timezone. Failure to verify the clock stops before submitting any booking change.
- No database migration was needed; this uses the existing authenticated clock RPC. Read-only Staging privilege check confirms anon execution is denied, authenticated execution is allowed, and the function uses fixed `pg_catalog` search path. We did not run it under service-role, an impersonated user, or an unavailable customer session.
- Local customer-booking suite: **6 tests passed**, including crossing the branch's midnight with a handset date intentionally different from branch date. No Staging booking was changed; production is untouched. Hosted availability and customer reschedule read-after-write still require a normal customer login.

## 2026-11-23 — branch-local marketing campaign scheduling

- Added `20261123290000_branch_local_campaign_scheduling.sql` and updated `lib/owner_notifications.dart`. Campaign authoring reads the active branch's server clock, displays the branch timezone, stores `scheduled_local` as a wall-clock timestamp, and lets a database trigger derive canonical `scheduled_at` and recurrence anchors. The app no longer assumes the device timezone or hardcodes Cairo in the campaign payload. Existing campaigns are backfilled from their stored timezone; older clients remain accepted and canonicalized.
- Added owner-only `get_owner_campaign_schedule_clock`; it has a fixed `pg_catalog` search path, rejects anon, and checks an active owner profile before returning branch clock data. The campaign trigger resolves an active target/default branch and uses its timezone. “Send now” still only queues the campaign; it does not dispatch a notification.
- Applied to isolated QA Staging `aspijgoujajgyfgvdcav` as migration versions `20261123172033`, `20261123172602` (dispatch completion remains independent of current branch-active state), and `20261123172928` (clock RPC volatility matches `clock_timestamp()`). Read-only verification reports: local-time column present/not-null, 1 existing campaign, 0 missing local timestamps, schedule-clock RPC present and volatile, anon execute false, authenticated execute true, fixed search path true, and the dispatch-safe trigger installed. No campaign was created/edited and no delivery was triggered on hosted Staging.
- Local evidence: full PGlite migration replay **86 scenarios passed**. Focused owner-campaign widget tests **8 passed** in Arabic/English and mobile/desktop sizes, including fixed server-clock scheduling, branch target and queued-only immediate mode. Targeted Dart analysis and `git diff --check` passed. This is not proof of a live authenticated owner save or push delivery; Firebase/APNs credentials and real-device delivery remain unverified. Production untouched.

## 2026-11-23 — recruitment interview scheduling UX

- Development-only changes in `lib/recruitment.dart` replace manual UTC text entry with date/time pickers. The app sends the selected local instant as UTC ISO-8601; the server's existing future timestamp validation remains authoritative.
- `test/recruitment_test.dart`: **7 passed**, including a deterministic conversion check; targeted Flutter analysis and `git diff --check` passed.
- No migration, Staging data write, invitation, applicant creation, or employee activation occurred. Live owner-side interview scheduling still needs the normal authenticated Staging owner session. CV attachments remain marked unscanned. Production untouched.

## 2026-11-23 — verified customer phone changes

- Applied Staging migrations `20261123293000_customer_profile_verified_phone_guard.sql` and `20261123293100_customer_profile_phone_column_acl_fix.sql` to `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) only. The profile RPC requires the caller's `auth.uid()` to own the customer row. A changed number must match that same Auth user's confirmed phone. The public wrapper is invoker-security; the private helper is definer-security with fixed `pg_catalog` search path.
- ACL readback after the corrective migration: inherited table-level UPDATE `false`; direct phone UPDATE `false`; direct name and birth-date UPDATE `true`; anon RPC execute `false`; authenticated RPC execute `true`. Staging customer count remained 14. No business rows or Auth records were modified, and no SMS or invitation was sent.
- Code uses Supabase Auth phone-change OTP and preserves the saved old number until successful verification. Duplicate SMS request found in review was removed; test asserts exactly one request.
- Local tests: profile gateway 4/4; recruitment 7/7; PGlite database integration 87 scenarios; targeted analysis and whitespace checks clean. These checks do not prove real SMS delivery or a live customer session.
- Blocker: project SMS delivery/provider and normal customer session were not available for end-to-end OTP/read-after-write confirmation. No production database, payment, or deployment action occurred.

## 2026-11-24 — no-SMS owner-reviewed phone-change flow

- The previous SMS design is superseded. Customer app now reauthenticates with the same email/password account and requires its email to be confirmed before opening a private pending request. This proves access to the account only. It does not prove control of the proposed phone number; the canonical phone is not changed at request time.
- Owner review is available in the owner settings hub. An owner must record a review reason and attest to an independent in-person check of control of the proposed number. Rejection leaves the current number unchanged. Approval changes only `customers.phone`; Auth phone, customer ID, prior receipt links, visit history, and loyalty history are not moved or rewritten.
- Applied migrations `20261124011459_customer_phone_change_owner_review.sql` and `20261124012506_customer_phone_change_null_decision_guard.sql` to `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`). Staging readback: customer count 14; pending requests 0; audit rows 0; authenticated direct read of private request table false; anon request/list/review RPC execution false; public wrappers invoker-security; null decision rejected by final function; approval requires the explicit in-person evidence kind. No QA request, contact update, Auth change, or SMS was executed.
- Local evidence: 4 customer-profile gateway tests, 1 owner-review UI test, 7 recruitment tests, and 88 PGlite scenarios passed; targeted analyzer clean and `git diff --check` clean. These are local synthetic fixtures, not live end-to-end account evidence.
- Remaining QA acceptance: normal verified-email customer with a password, followed by normal owner session review; passwordless-only customer accounts currently fail closed. No paid SMS provider is required for this flow. Production untouched.

### 2026-11-24 — branch-scoped free owner evidence

- The no-SMS customer number change remains a pending owner-review flow. Reauthentication is by the existing verified email/password; this proves control of the account email, not control of the new phone. No number changes until the owner records independent, in-person control evidence; no SMS or paid verification is called.
- Added branch selection to the free owner evidence assistant and passed the chosen branch to an owner-only server RPC. The server validates active-owner role, bounded date window, and active branch; anon cannot execute the public wrapper and authenticated non-owners are rejected in the private check. Existing fixed evidence citations and no-paid-provider/no-action boundaries remain. Company-wide document expiry count stays explicitly company-wide.
- Applied migration `20261124014500_branch_scoped_owner_evidence` to isolated Staging project `aspijgoujajgyfgvdcav`; deployed `owner-evidence-advisor` version 6 only to that Staging project with JWT verification enabled. Read-only ACL result: public wrapper is `SECURITY INVOKER`, anon execution false, authenticated execution true; Staging currently has one active branch.
- Local verification: **22 Flutter assistant/chat tests passed** with one diagnostic fixture test skipped; **17 Deno edge contract tests passed**; focused analyzer and `git diff --check` are clean. No authenticated owner-session query was made, and the branch picker has not been visually checked in a live QA session. No production project, financial row, customer record, or authentication factor was changed.
- Remaining evidence: owner independently signs into QA, picks an active branch and asks one question to verify the hosted function/RPC end-to-end. This is a read-only QA test. No migration or deployment was made to production.

## 2026-11-24 — free owner assistant daily report

- Added the bilingual `daily_report` topic to the free owner evidence assistant. It uses only the authenticated, selected-branch insights RPC and the separate guarded profit assessment. The report is pinned to one calendar day (the selected period's end date), displays the available invoice, collections, expenses, profit coverage, bookings, current zero-stock count, reviews, complaints and company-wide expiring-document count, and marks missing values instead of estimating them. It is descriptive only: no forecasts, employee ranking, purchase advice, campaign dispatch, or business mutation.
- Updated `supabase/functions/owner-evidence-advisor/free_assistant.ts` and `handler.ts`, `lib/free_owner_assistant.dart`, and focused tests. The endpoint rejects a multi-day daily-report request; auth, owner and active-branch gates remain in place. No paid provider is read or called.
- Staging `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) Edge Function `owner-evidence-advisor` is now version 8 with JWT verification enabled. Production was not changed.
- Verification: Deno assistant suite **21 passed**; Flutter assistant widget suite **10 passed**; focused `flutter analyze lib/free_owner_assistant.dart` clean; `git diff --check` clean. This is local automated evidence plus deployed Staging version metadata, not a live owner-data read: no normal authenticated owner session was available.
- AI functionality still incomplete: no validated revenue/cash-flow forecast, customer segmentation or campaign-impact recommendations, anomaly detection, per-employee productivity scoring, staffing forecast, causal What-if engine, or unrestricted natural-language/data chat. Existing closed-topic responses should not be described as those capabilities. Continue with a separately scoped marketing/employee/customer-app increment; keep unverified features unavailable.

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
- Revised rough whole-project engineering/integrated-QA estimate: **about 155–308 hours**; this remains approximate and excludes authenticated acceptance and external/device/legal work.

## Owner operational assistant analytics — 2026-11-24

- Applied migration `20261124032016_owner_operational_assistant_analytics` to QA project `aspijgoujajgyfgvdcav` only. The aggregate RPC returns branch-period refund review counts/rates, customer visit-frequency cohorts (suppressed below 20 customers), recorded-consumption stock review targets, scheduled booking peaks/assignment coverage, and partial till cash flow. It returns aggregate facts only, not customer/cashier identities or transaction recommendations.
- ACL readback: authenticated execute `true`; anon execute `false`; wrapper `SECURITY DEFINER`; `search_path=pg_catalog`. Private implementation has no direct authenticated execute. `owner-evidence-advisor` deployed as version **12** with JWT verification enabled. Production project `cujfeqsuanwxobtupxaz` was not changed.
- No owner-authenticated request or business-data write was performed. Therefore the hosted owner response and populated-data values have not been validated. This is verified migration/ACL/deployment metadata, not live analytics acceptance.
- Local test evidence: PGlite migration replay **89 scenarios passed**; Deno assistant/statistics **30 passed**; focused Flutter assistant/What-if **15 passed**; targeted analyzer clean. No broad Flutter suite rerun.
- Limits: refund activity is an aggregate review threshold, not fraud detection; stock target is a 14-day cover heuristic that omits lead time/open orders; staffing reflects bookings, not headcount; till flow omits bank and non-shift cash disbursements. No production or tax settings were changed.

## Till cash-variance review — 2026-11-24

- Applied migrations `20261124033830_owner_till_variance_review_analytics` and `20261124034104_owner_till_variance_invoker_wrapper` to isolated QA `aspijgoujajgyfgvdcav` only. The RPC returns only counts and absolute aggregate amount for shifts closed/awaiting approval with variance greater than EGP 1; it exposes no shift, cashier, or employee identifiers. Open shifts and smaller amounts are excluded.
- The public wrapper is `SECURITY INVOKER`; the private implementation checks active authenticated owner and branch. Readback: public execute authenticated true/anon false; internal direct authenticated execute false; pinned `search_path=pg_catalog`. Edge `owner-evidence-advisor` is version 13, JWT verification true. The authenticated security-definer advisor count is 23, and the new public RPC is not among those findings.
- PGlite replay passed **90 scenarios**; Deno assistant/statistics passed **30**; focused Flutter assistant/What-if passed **15**, analysis clean. A live owner-authenticated Staging result remains untested; no business rows were created on Staging. Production untouched.
- This is a manual review signal only; it does not determine fraud, misconduct, or who caused a variance.

## 2026-11-24 — owner marketing cohort review

- `owner-evidence-advisor` Staging version **14** is active on `aspijgoujajgyfgvdcav`, `verify_jwt=true`. It now appends only aggregate repeat/frequent completed-visit cohort counts to the owner's loyalty/coupon review; small populations remain suppressed. No customer list, eligibility decision, or send operation is exposed.
- A no-Authorization POST to the function returned HTTP **401**. Deno contract/statistics tests: **30 passed**; Flutter assistant/What-if tests: **16 passed**; targeted Flutter analysis clean.
- Authenticated owner data-read/rendering has not been exercised; no Staging business rows were changed for this feature. Production was not touched.

## Owner campaign audience preview — 2026-11-24

- Applied the aggregate-only campaign preview to isolated QA project `aspijgoujajgyfgvdcav` (hosted migration versions `20261124072218` and ACL hardening `20261124072332`). This is the QA project, not production.
- Read-only ACL evidence: public wrapper exists; anon execute false; authenticated execute true; direct authenticated execute on `private.owner_marketing_audience_preview(jsonb)` false. The private function is security definer and the public wrapper is security definer with a fixed `search_path=pg_catalog`; owner check lives inside the implementation. The result includes aggregate counts only and a `delivery_confirmed=false` flag.
- No Auth session was used, so the RPC has not been exercised as the real owner and no actual Staging audience counts were read. No campaigns, customer rows, push jobs, or other business data were created or changed. Notification dispatch was not invoked; production remained untouched.
- Local checks: owner campaign widget **9 passed**, PGlite database integration **94 passed**. These do not substitute for the authenticated Staging UI review.

## 2026-11-24 — SKU-level inventory replenishment review

- Applied migration `20261124042000_owner_inventory_replenishment_recommendations.sql`; hosted migration history records version `20261124051514` on Staging `aspijgoujajgyfgvdcav` only.
- The new RPC returns up to 12 branch-owned product names, current stock, 28-day recorded use, 14-day target stock and review units. It requires five movements across three days per product. It does not account for lead time, minimum order quantities, or incoming orders; it never creates a purchase order.
- ACL readback: public RPC is `SECURITY INVOKER`, authenticated execute true, anon false; the private owner-check implementation is not directly executable. Edge Function `owner-evidence-advisor` version **15** is active with `verify_jwt=true`; unauthenticated POST returned **401**.
- Security advisor counts remain 23 authenticated SECURITY DEFINER warnings, 292 private RLS INFO notices and one leaked-password-protection warning; no new public definer warning was added.
- Local tests: PGlite **91**, Deno **30**, Flutter assistant/What-if **16** passed; focused analysis and diff checks clean. No authenticated owner data query or Staging stock movement was performed; no business data was changed. Production untouched.

## Campaign outcome metrics and assistant summary — 2026-11-24

- Applied `20261124170000_owner_campaign_run_metrics.sql` (hosted version `20261124073821`) and `20261124172000_owner_campaign_branch_ai_metrics.sql` (`20261124075333`) to isolated QA `aspijgoujajgyfgvdcav` only.
- Owner campaign run history returns aggregates only: recipients, provider-accepted Push attempts, in-app placements/opens, and open rate. A branch-scoped fact is also available to the free owner assistant. It counts only runs explicitly targeted to the selected branch and returns no customer identity.
- Readback: anon cannot execute either public RPC; authenticated may execute guarded public wrappers; authenticated cannot execute private implementations or directly SELECT campaign run, recipient, delivery-attempt, or event tables. `marketing_campaign_runs` and `marketing_campaign_recipients` each have 0 rows.
- `owner-evidence-advisor` deployed to Staging version 20 with JWT verification enabled. No owner-authenticated request was made, so populated result values and rendered owner experience remain unverified. No campaign send/dispatch or business row write occurred; production untouched.
- Local verification: database integration **96 scenarios passed**, campaign/assistant Flutter suites **25 passed**, Deno assistant tests **26 passed**, focused Dart analysis and formatting clean.

## Customer coupon wallet display — 2026-11-24

- The customer offers screen now presents coupon description, validity window, minimum subtotal, discount cap and first-purchase restriction; it retains copy-code and clearly states that eligibility/discount are recalculated by the server on order submission.
- This consumes existing `get_public_customer_coupons` fields only. No Staging schema/data was changed; no authenticated customer session was used. Local customer coupon/offers tests passed **13** and Dart analysis passed. Hosted customer acceptance remains pending.

## Unified verified-account acceptance plan — 2026-11-24

- `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md` consolidates the required normal-auth QA identities and customer/POS/payment/loyalty/refund/shift/report/storage/marketing/device acceptance steps. It explicitly forbids autoconfirm, account duplication, credential reuse, real payments, sends and production access.
- Supabase's built-in Auth mailer is restricted to pre-authorized organization team addresses and is best-effort. Gmail SMTP was later configured by the owner for QA and confirmed to deliver the earlier messages; do not use the previous Brevo limitation as the current blocker.

## QA password recovery link scanner fix — 2026-11-24

- Auth logs showed the existing QA approver's recovery request returned 200, then `/verify` returned 403 `One-time token not found` about a minute later. This is consistent with an email link scanner consuming Supabase's single-use link before the person opens it.
- Deployed the updated standalone recovery page to the existing Cloudflare Pages QA project `sabiha-hub-qa-password-reset`; it uses only the QA publishable key and the dedicated Supabase QA URL. Production Sabiha Hub and its database were untouched.
- Updated only the `sabiha-hub-qa` recovery, invite and confirmation templates to link to the static page with a `TokenHash` fragment. The page strips the fragment immediately and waits for the user to tap Continue before navigating to `/auth/v1/verify`; no token verification runs on page load. Site URL and exact QA Redirect URL remain the dedicated recovery page root.
- The same QA employee account and existing permissions were preserved. A new reset request was submitted at 2026-11-24 09:29:50 UTC; Auth logs record `user_recovery_requested` with HTTP 200. This confirms Auth accepted the request, not final Gmail delivery. No password was entered or changed.
- Verification: `node --check tools/qa-password-recovery-site/recovery.js`, `node tools/test_qa_password_recovery.mjs`, and focused `git diff --check` passed. The live QA page displayed the safe Continue interstitial after loading a synthetic token fragment, which was removed from the address bar. The page declares a mobile viewport and uses a fluid 460px maximum width with 48px controls; a physical Gmail/iPhone session remains untested.
- User action: open the newest reset email, tap its link, then tap **متابعة آمنة / Continue securely** on the QA page before setting a password. Never send the password or PIN in chat.

## QA recovery verifier parameter correction — 2026-11-24

- The first interstitial deployment preserved the email token fragment, but constructed the Auth GET `/verify` URL with `token_hash`. Auth logs for the button tap showed `400 validation_failed` because this GET route expects the template's `TokenHash` value under the query parameter `token`.
- Updated `recovery.js` to send `token=<TokenHash>` (and `type` plus the fixed QA `redirect_to`) only after the deliberate Continue tap. Updated the synthetic test to assert `token` is present and `token_hash` is absent.
- Deployed the corrected assets to the same QA-only Pages project. A synthetic invalid token followed the interstitial and reached Supabase Auth, which responded with its expected invalid-token redirect (`303`); no `validation_failed` event was logged. This verifies request shape, not a live valid token.
- Sent a fresh recovery request for the same QA account at **2026-11-24 09:36:28 UTC**; Auth records `user_recovery_requested` with HTTP 200. This is after deployment and the synthetic route check. No password, account, role, or permissions were changed. Production remains untouched.
- User action: use only the newest reset email, open the link, tap **متابعة آمنة / Continue securely**, then set the password on the QA page. The old reset message should be ignored. Actual valid-token completion and physical Gmail-on-iPhone acceptance remain pending user confirmation.

## Owner loyalty/discount sales report — 2026-11-24

- Applied `20261124125600_owner_loyalty_discount_reporting` to QA project
  `aspijgoujajgyfgvdcav` only. Migration history now includes that version.
- The report's new private wrapper is `SECURITY DEFINER` with fixed
  `search_path=pg_catalog`; authenticated execution succeeds at ACL level, anon
  execution is denied, and the preserved inner reader's API execute privileges
  are revoked. Existing role/branch filtering remains inside that reader.
- Read-only state after migration: 0 business invoices, 0 payment events, 0
  cashier invoice postings, and 0 branches with mixed loyalty redemption enabled.
  No QA sale/point movement or user data was written; production was not touched.
- Security advisor snapshot remains project-wide: 293 private tables with RLS
  but no policies (informational; these tables have no direct API grants), 26
  authenticated SECURITY DEFINER warnings, and one leaked-password-protection
  warning. None was changed as part of this reporting increment.
- Limitation: no normal authenticated owner session to load a populated owner
  report or validate the full browser RPC round trip. QA confirms DDL, ACL, and
  empty state only; local PGlite fixtures confirm the calculation, not a hosted
  sale or loyalty redemption.

### Follow-up verification — public RPC binding and UI regressions

- Applied `20261124184400_owner_loyalty_discount_report_rpc_binding.sql` only to QA. Hosted migration history records `20261124130648_owner_loyalty_discount_report_rpc_binding`.
- Read-only ACL verification: `public.get_admin_console` is SECURITY INVOKER with fixed `search_path=pg_catalog`, authenticated execute true, anon false. The new private wrapper is fixed-search-path and authenticated-only; direct execution of the preserved underlying reader is revoked.
- Current QA counts: 0 business invoices, 0 business payment events, 0 cashier invoice postings, 0 loyalty transactions; four pre-existing QA simulation payment records remain unchanged. No business transaction was created for verification.
- Local verification: database integration 98/98; owner discount breakdown widget 2/2 (Arabic and English); export/PDF/XLSX 10 passed, 1 skipped; owner console 30/30 after updating its affected sales-summary goldens and stale subtab assertion; targeted Flutter analysis and diff check clean.
- No authenticated owner session was available, so hosted populated-report rendering/export remains unverified. No production access or writes were made.
## 2026-11-24 — campaign coupon attribution and owner AI evidence

- Added optional coupon linkage to owner-authored campaigns. A linked coupon must
  be active and belong to the campaign's one selected branch; broad or multi-
  branch audiences cannot claim a branch coupon. The campaign history UI shows
  aggregate eligible coupon orders and recorded discount after send, while
  explicitly disclaiming causality and payment collection.
- Applied `20261124184500_owner_campaign_coupon_attribution.sql` and
  `20261124184600_owner_ai_campaign_coupon_outcomes.sql` to isolated project
  `aspijgoujajgyfgvdcav` only. Readback confirmed the nullable campaign coupon
  field and validation trigger; public owner report/AI wrappers remain
  authenticated-only (anon execute denied), with private implementations not
  directly callable. No production project was accessed or changed.
- Hosted migration history contains two records with the same attribution
  migration name at versions `20261124132928` and `20261124133733`; the AI
  outcomes migration is recorded as `20261124133745`. DDL is idempotent and
  readback is consistent, but the duplicate history entries should be reconciled
  during a controlled migration-lineage review; no history rows were deleted or
  altered.
- Staging has no campaigns, runs or coupon redemptions for populated acceptance.
  No campaign was created or sent and no customer/sales data was written.
- Local verification: database integration **99 passed**; focused Flutter
  campaign and assistant tests **26 passed**; Deno assistant/contracts tests
  **37 passed**; targeted Flutter analysis clean; Deno format check clean after
  formatting the three touched files; `git diff --check` clean.
- Still unproven: owner-authenticated browser rendering against populated
  campaign/coupon data and actual delivery. SMTP/provider credentials remain a
  separate delivery blocker. Coupon discount values are recorded reductions,
  not collected revenue or proof that a campaign caused an order.

## 2026-11-24 — customer order and booking progress timeline

- Added customer-facing lifecycle progress inside shop-order and booking
  details for product, service and appointment stages, in Arabic and English.
  Cancellation renders as a terminal state; unknown order types/statuses produce
  no inferred progress. The timeline reads existing status and adds no schema or
  writes.
- Local verification: customer order presentation **5 passed**, linked invoice
  route **3 passed**, and responsive booking-history UI **9 passed**; Flutter
  analysis for the app entry point and affected presentation/tests clean;
  `git diff --check` clean.
- No Staging or production data was queried or written for this client-only
  presentation change. Authenticated visual review with a real customer account
  remains unverified; tests used local widget fixtures.


## Customer checkout and branch delivery settings — 2026-11-24

- Applied `customer_delivery_addresses` to isolated project `aspijgoujajgyfgvdcav`
  as hosted migration `20261124150137_customer_saved_delivery_addresses`. Before
  application, verified the actual hosted head was `20261124133745`; source version
  `20261124144020` was forward-ordered. The source was then aligned to the hosted
  migration version, with its original bytes preserved in `work/migration-source-archive/`.
  No earlier hosted migration record was changed.
- Readback: table exists with RLS and four customer-ownership policies; anon SELECT
  is denied; authenticated CRUD grants are subject to RLS; private trigger execution
  is denied to API roles; address table has zero rows. The security advisor returned
  no target finding for this table or trigger.
- Owner delivery UI now reads/writes enablement and minimum subtotal per branch.
  Delivery zones are listed and changed using the selected branch id. Customer
  product checkout remains server-priced and branch-scoped; service-wash items are
  rejected. Collection at delivery or pickup is available; online card collection
  is not active.
- Local verification: **101** PGlite integration scenarios, **18** focused Flutter
  tests, targeted analyzer and `git diff --check` passed. A mock owner-settings UI
  test did not complete, so visual interaction is not claimed. No real customer
  CRUD, sale, payment or production change occurred.

## Customer warranty review and delivered-product refund — 2026-11-24

- Before applying DDL, Staging head was `20261124150137_customer_saved_delivery_addresses`; prerequisite order-item, fulfillment, inventory ledger, branch authorization and cashier-payment objects were present. Applied the two additive migrations only to `aspijgoujajgyfgvdcav`: `customer_warranty_review_requests` as hosted `20261124155838`, and `product_fulfillment_cashier_refunds` as hosted `20261124161123`. No existing migration record was edited.
- Hosted readback: warranty request/event tables have RLS and one ownership/branch policy each; authenticated direct insert/update/delete grants are zero; anon cannot call the customer request RPC; the private refund-proof table is not readable by authenticated. Authenticated access is through guarded public RPCs. New workflow tables are empty (0 requests, 0 events, 0 refund proofs). No real QA order or payment was recorded.
- Security advisor returned no finding naming the new warranty or product-fulfillment refund objects. This does not clear unrelated pre-existing advisor findings.
- Local PGlite validates own completed-service/active-receipt checks, retry behavior, manager branch scope, private internal events, audit, direct refund denial, exact-once cash refund/restock and owner-report totals. This is not hosted authenticated acceptance.
- Customer/cashier/manager session testing remains pending. The refund adapter intentionally refuses electronic collection and cannot be treated as provider-confirmed; current product checkout offers pickup or cash-on-delivery. No production database, actual customer case, real payment, or deployment was changed.

## Inventory partial-receipt code checkpoint — 2026-11-25

- Locally prepared migration `20261125063228_inventory_partial_purchase_receipts.sql` adds immutable receipt lines, multiple receipts per purchase, a partially-received state, quantity-bound/idempotent receipt RPC, truthful partial purchase valuation and corrected inbound-stock recommendations. The cashier/inventory UI lets an authorized operator enter actual received quantities and view remaining amounts.
- PGlite migration/integration suite passed **111/111** and inventory purchasing widget tests **10/10**; targeted analyzer and diff checks passed. These are local isolated fixtures only.
- At this historical checkpoint the migration was still pending; it was later applied to QA as recorded above. No Staging purchase, receipt, stock movement, sale or payment was created or changed. Production remains untouched.
- Follow-on owner UI proof is local only: the AI panel now displays branch-bound SKU recommendation quantities through the guarded RPC, validates numeric fields, and drops a delayed response after a branch switch. The recommendation action cannot create a purchase order. Widget tests cover 20/20 owner-assistant cases and 11/11 purchasing cases. No hosted RPC was called and no hosted row was created.
- Inventory context now returns immutable per-receipt references with local receipt time, receiver name, items, quantities and unit costs. The purchase card renders this traceable history after a partial receipt and remainder cancellation. The local migration replay and database suite pass 111/111, and inventory UI tests pass 11/11; This historical note preceded the QA migration application recorded above.
- Acceptance queued: after normal owner/authorized inventory login, create one QA-only purchase fixture, receive fewer than ordered units, verify stock/FIFO and owner purchase report, retry same receipt, then receive or cancel the remaining units and verify history/report/replenishment. Do not use a real supplier invoice or treat purchase receipt as supplier payment.
# 2026-11-25 — partial purchase receipts applied to QA

- Confirmed the only target was `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`),
  active and healthy. Applied the partial receipt migration as hosted version
  `20261125073521` and the follow-up receipt-index migration as
  `20261125073723`. No production project was selected or modified.
- Hosted readback: immutable `business_inventory_receipt_lines` exists with RLS
  enabled; anonymous direct read is denied; the authenticated receipt workflow
  remains on its guarded RPC; receipt line/purchase/item and branch/time indexes
  exist. Both receipt tables still contain zero rows, and there are no QA
  purchase receipts or inventory movements from this application.
- ACL readback: the receipt-line table has exactly one authenticated branch-
  scoped SELECT policy; anon has no table SELECT and no receipt-RPC execute;
  authenticated SELECT is subject to that policy and the guarded receipt RPC
  is executable through the authenticated role.
- Advisor check: no receipt-table security finding and no unindexed-FK finding
  remains for the new tables. Performance advisor only notes that their indexes
  have not been used, expected in an empty QA receipt ledger. Unrelated
  pre-existing findings were not changed.
- Local migration-name comparison found three zero-byte placeholder files and
  three source names whose equivalent hosted migrations are recorded under
  alternate names/versions; live readback confirms the branch-approval helper,
  recoverable-PIN endpoint and staffing/replenishment RPC exist. The manager
  approval roster and issuance function both call the independent branch-level
  approval-capability check. No non-empty pending DDL was identified.
- No authenticated purchase, sale, payment, or supplier operation was run.
  The QA receipt-to-sale workflow remains in the consolidated acceptance list.
# Customer-store FIFO/COGS bridge — QA schema checkpoint, 2026-11-25

- Applied migration `20261125083721_customer_fulfillment_fifo_cogs` only to
  `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`). Readback confirms the event
  constraint, invoice trigger, FIFO sale/refund and owner-cost functions, and
  the partial invoice/item idempotency index. Direct insert access to inventory
  movements and direct COGS reads remain denied for anon/authenticated.
- QA has zero customer delivery sale movements, zero matching allocations and
  zero product-fulfillment invoices from this work. No business rows were
  written. Security/performance advisor comparison shows no new target finding;
  existing informational notices about private COGS tables without policies
  remain, while direct grants are closed. Production untouched.
- Local PGlite integration: **111/111** scenarios. Authenticated customer,
  cashier and owner delivery→invoice→COGS/refund acceptance remains pending; it
  is not inferred from migration readback.
## Loyalty offline-profile read consent and assistant/marketing follow-on — 2026-11-25

- Added migration `20261125101145_loyalty_offline_mixed_points_read_consent` to
  isolated QA `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`); hosted version is
  `20261125102415`. Both new consent/revocation tables are private with RLS and
  no direct application-role SELECT grants. The public RPC path is customer
  authenticated and resolves the existing trusted account/profile link before
  recording consent. Read consent is separate from the existing offline visit
  history consent and cannot authorize spending points or prove phone
  ownership. The two tables are empty; no customer or financial rows were
  created.
- Re-deployed `owner-evidence-advisor` to QA v25, retaining `verify_jwt=true`.
  A request without an Authorization header returned 401. This deployment
  includes additional Arabic/English question aliases only; no live owner
  evidence was read.
- Marketing dispatch was not deployed or invoked. Push/in-app gates and
  scheduler credentials were not configured or changed; no campaign was
  scheduled or sent. A local synthetic test now covers the provider's accepted
  2xx response when the optional provider message identifier is absent.
- Local checks: DB migration/integration **113/113**, Flutter loyalty points
  **14/14**, owner chat **14/14**, Deno assistant/statistics/dispatcher tests
  **43/43**, focused analyzer clean, diff check clean. No production project
  was selected or modified.
- Acceptance still needed in a normal QA customer session: verify a linked
  offline reception-profile wallet is hidden before explicit display consent,
  visible after consent, and hidden again after revocation. Test balance stays
  read-only. Separately, a cashier/customer/owner acceptance run must prove
  invoice-linked earn after completed service and confirmed payment, and any
  redemption only under approved branch policy and a distinct customer
  authorization. Do not use phone or verified email alone as account-link
  evidence. Redemption remains default-off; no tax or loyalty activation
  setting was changed.

## 2026-11-25 — local reward-review and booking recovery safeguards

- Owner refund-review reads and acknowledgements now discard stale responses
  across branch or owner changes. A review opened under one branch cannot be
  acknowledged after the selected branch changes. The server remains
  authoritative for owner and branch roles.
- Customer booking cancellation/reschedule now keeps one exact request UUID and
  payload in per-account local storage before sending. Uncertain results survive
  app restart and retry through the existing idempotent database receipt;
  modified retries are rejected, mismatched receipts do not clear recovery, and
  a failed recovery blocks starting a new change. No hosted migration or QA
  business-row write was made in this increment.
- Focused Flutter tests: **11/11**; focused analysis clean. The authenticated
  restart journey and owner branch switch still require normal QA sessions and
  are listed in the integrated acceptance plan. Loyalty redemption remains
  disabled; no reward, payment, campaign, or production data was changed.

## 2026-11-25 — cashier receipt concurrency follow-on

- A cash/card installment receipt is now accepted when its server-recorded
  `previously_collected` amount differs from the cashier screen's earlier
  balance because another valid collection committed first. The client validates
  the immutable request id, invoice, tender method, amount, collected/remaining
  arithmetic, settlement status, sale marker and cash change, then refreshes the
  authoritative invoice. This prevents a committed collection from being left
  in an unrecoverable pending state due only to a stale display balance.
- Focused evidence: checkout UI **25/25**, local database replay **113/113**,
  loyalty UI **28/28**, booking recovery/review tests **11/11**, analysis and
  whitespace checks clean. No Staging payment/sale was made. A normal cashier
  session is still required to accept this case on QA; never use a live card.

## 2026-11-25 — reward, booking recovery and cashier concurrency acceptance queue

- No hosted business operation was executed in this checkpoint. Local synthetic
  PGlite replay passed **113/113**; the latest targeted Flutter run passed
  booking/reward-review **11/11** and cashier checkout **25/25**. This does not
  establish authenticated Staging acceptance.
- The integrated acceptance plan now records the exact reward quote/branch rule,
  single-use booking hold, cancel/retry release, successful-payment consumption,
  refund-effect/owner-review, and two-cashier concurrent installment cases.
  Redemption remains disabled unless tax/policy/customer-assent conditions are
  already valid in QA; do not create financial fixtures by bypassing those gates.
- No Staging sale, payment, refund, booking change, reward movement, payroll row,
  or campaign was created. Production was not selected or modified.

## 2026-11-25 — backup/restore evidence scope

- Updated the local backup report to distinguish database restoration,
  encrypted object-archive checksums and Storage metadata matching from a
  successful readback through an independent Storage service. A full
  `complete_storage_restore_verified` result now requires that service readback.
- Local pure evidence tests passed **3/3**; Python compile and diff checks are
  clean. Docker is not installed in this workspace, so no restore drill ran and
  no QA or production backup was created or changed. The owner health panel keeps
  this check at “not checked” absent actual evidence.

## 2026-11-25 — transaction-level financial review and forecast verification

- Added local QA migration `20261125140026_owner_transaction_financial_review.sql`. It creates private, non-directly-granted finding and append-only decision tables; callable RPCs require an authenticated active owner, selected active branch access and a bounded period. No hosted migration was applied.
- Detectors cover unusual/repeated discounts and refunds, audited voids, shift close variances, explicit duplicate/denied-action audit events, catalog price changes, large/manual loyalty movements and mismatches between commission ledger and frozen commission amount. Thresholds and reasons are exposed in the case; every result is a review lead, never a fraud determination.
- Owner finance UI now displays bilingual transaction-level cases and records the review outcome plus a required note. The assistant reads branch-period counts only, not transaction identities or employee details, and links the owner back to Finance.
- Synthetic local evidence: database integration **114/114**; focused Flutter suites **35/35**; Deno owner-assistant suite **26/26**. The Deno forecast test supplies 12 synthetic weekly aggregates and verifies cash/till estimates and confirmed-profit gating; the suite also checks insufficient evidence does not produce fabricated forecast amounts.
- Exact idempotent full-cash, terminal-attestation, installment-payment and refund replays now create audit events without a second financial movement. Other permission denials appear only if their originating workflow has an explicit audit event; a failing database RPC rolls back writes made inside that same transaction. Void/price coverage is bounded by existing audit events. Transaction-level decisions are owner-only. Actual cash-flow forecasts need adequate complete real operating history and remain partial for till receipts/movements; bank and many expense/payroll disbursements are not covered.
- Required before hosted acceptance: inspect and apply this migration to isolated `sabiha-hub-qa` only, then log in with the authorized QA owner and verify the branch/date-filtered scan and one review decision. No production operation, real payment, or campaign send occurred.

## 2026-11-25 — hosted QA follow-up (supersedes the earlier hosted-status lines above)

- The two reviewed migrations are now applied to isolated project
  `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`): transaction review hosted version
  `20261125145647`, comprehensive cash-flow hosted version `20261125153335`.
  The private review, decision and balance-snapshot tables have RLS enabled and
  no direct table SELECT for `anon`, `authenticated` or `service_role`. Public
  RPCs deny `anon` and `service_role`; authenticated calls still enforce owner
  identity and selected-branch access in their private routines.
- QA `owner-evidence-advisor` is v26 with forecast grounding; the
  date-corrected `dispatch-document-expiry-alerts` is v1. Its no-auth probe
  returned 401 before database/FCM access. No alert was claimed or sent.
- This proves migration/deployment and ACL state, not an authenticated owner
  workflow. No owner review decision or balance snapshot was written, and no
  synthetic/live business transaction was created on hosted QA. No production
  project or data was touched.
- Local evidence after implementation: PGlite **115/115**, Deno suites **59/59**,
  cash-flow panel **4/4**, Python backup/scheduler **6/6**; focused Flutter
  analysis, Deno type-check, plist validation and `git diff --check` passed.
- Backup scheduling remains disabled and uninstalled. Docker is unavailable in
  this workspace; no backup or restore ran. The 7/30/90-day forecast is
  withheld when its history or an owner-entered QA cash/bank snapshot is
  insufficient, and shows unknown settlement/payroll/supplier timing as
  limitations rather than fabricated values.
- Post-migration security-advisor read still reports project-wide notices:
  RLS-enabled tables without policies, authenticated execution of existing
  `SECURITY DEFINER` RPCs, and Auth leaked-password protection disabled. The
  three new private tables were separately checked for RLS and lack of direct
  SELECT grants; the new public wrappers were checked to deny `anon` and
  `service_role` while allowing authenticated entry to owner-checked routines.
  The project-wide notices were not bulk-changed because they include legacy
  APIs and require function-by-function authorization review.

## 2026-11-25 — Supabase security warning triage and offline reception sync

- Re-read the isolated QA Security Advisor. It reports 300 `RLS enabled, no
  policy` informational findings, 28 public `SECURITY DEFINER` functions
  callable by `authenticated`, and one Auth warning for leaked-password
  protection. A read-only catalog/ACL check found that the 300 tables comprise
  290 private and 10 public tables; none has direct SELECT/INSERT/UPDATE/DELETE
  effective privileges among SELECT/INSERT/UPDATE/DELETE for `anon` or
  `authenticated`, and private tables also have no effective application
  `service_role` privileges. The no-policy items are
  intentionally RPC-only/private ledgers, not a reason to add broad policies.
- The 48 public definer routines were counted separately: zero are executable
  by `anon`; the 28 authenticated-callable routines were reviewed by call path
  for caller/role/branch checks or safe customer-scoped reads. Current catalog
  readback shows all 48 have a fixed `search_path`; zero are missing one. Do
  not revoke these wrappers wholesale: the cashier, owner, customer and staff
  workflows depend on authenticated wrappers with server-side authorization.
- Leaked-password protection remains disabled. It is an Auth project setting
  requiring an authorized QA owner to enable and verify in Supabase Auth
  settings; this turn did not change Auth settings. Keep the QA setting on the
  pre-release list, and do not change production.
- Emergency reception now has an ordered bulk-sync action for encrypted local
  reception drafts. It checks connectivity/authorization, replays frozen
  request IDs and payloads oldest-first, persists the dispatch fence before
  each network call, checks the server receipt, stops on the first uncertain
  result, and preserves conflicts for human review. This is a reception-draft
  recovery path only: it does not issue offline invoices, capture payments,
  consume loyalty or bypass capacity/tax/permission checks.
- Recruitment remains owner-reviewed: accepting a candidate only prepares an
  inactive employee with empty permissions; activation is separate. CVs are
  optional, private, limited to PDF/2 MiB, digest-addressed and quarantined.
  Header/trailer/hash validation is not malware scanning; uploaded files remain
  `quarantined_unscanned`, are never previewed or auto-processed, and owner
  downloads are short-lived. No free scanner is configured, so no file is
  described as clean.
- Local verification: emergency-reception screen plus recruitment Flutter
  suites **18/18**; recruitment CV Edge contract **5/5**; targeted analyzer for
  reception, recruitment and their focused tests clean; `git diff --check`
  clean. No QA business row, login identity, candidate file, payment,
  notification or production setting was changed.

## 2026-11-25 — owner queue health and recruitment audit bridge

- Added and applied `recruitment_owner_audit_bridge` as hosted migration
  `20261125162302`. The trigger mirrors owner review, employee preparation and
  activation transitions into the owner audit log, bound to the vacancy branch
  and linked employee where applicable. It intentionally does not copy contact
  details, application text, CV details or compensation; salary/commission stay
  in the private HR employment ledger. Hosted readback found one trigger,
  `search_path=pg_catalog`, no direct function execution for application roles,
  and zero recruitment-event/audit rows.
- Added owner-only `get_owner_sync_queue_health`, hosted migration
  `20261125162921`, and integrated it into the bilingual System Health screen.
  It reports state/counts and unresolved timestamps for customer-push,
  receipt-print, document-expiry and campaign queues. Push, print and campaign
  stale-send checks use a 15-minute observation threshold; documents have no
  attempt-start timestamp, so their queue is not labeled stale. Error text,
  provider codes, customer identities and document contents are never returned.
  Selected-branch filtering applies to push and print; document alerts and
  campaigns are explicitly global because those tables have no branch field.
- Login failures are displayed as **not checked**: managed Supabase Auth logs
  are not connected to this owner panel. We do not count front-end errors as
  proof of unauthorized access. Leaked-password protection remains disabled
  until an authorized QA owner changes the Auth setting.
- Hosted ACL readback: both new RPCs use a fixed search path, are callable by
  `authenticated`, and deny `anon` and `service_role`. No owner queue report was
  run, no trigger event was generated, and no Staging business rows were added.
  Production was not selected.
- Local evidence: PGlite/database integration **117/117**, owner System Health
  UI **7/7**, recruitment CV Edge contract **5/5**, and offline/recruitment
  Flutter suites **18/18**. Six-file analysis and `git diff --check` passed.

### Follow-up — retry-safe print queue counts

- A focused review found that joining print jobs to attempts could count one
  failed job more than once after printer retries. Changed the health query to
  count distinct job IDs while retaining the latest failed-attempt timestamp.
- Applied only to QA as migration `owner_sync_queue_health_print_count_fix`
  (hosted version `20261125163553`). Hosted readback confirms the function
  definition uses distinct job IDs, keeps `search_path=pg_catalog`, permits
  execution only through authenticated entry, and denies `anon` and
  `service_role`.
- Extended the local integration fixture with one failed job and two failed
  attempts. The owner summary now matches the distinct failed-job count and
  exposes neither customer identity nor printer/provider error text. Re-run:
  **117/117** database integration scenarios passed.
- No hosted queue fixture or owner-session read was created/performed; the
  hosted change was schema/function-only. Production remains untouched.

## 2026-11-25 — recurring expense series controls

- Added owner-authorized `stop_owner_expense_recurrence` and applied it only to
  the isolated QA project as migration `owner_recurring_expense_controls`
  (hosted version `20261125165649`). It voids only unpaid occurrences from a
  branch-local current/future date, refuses a series crossing an approved
  business day, requires a reason, preserves paid/history rows, and is
  idempotent by request ID. Each changed occurrence receives a private expense
  audit record. The owner commitment report automatically stops including
  voided obligations.
- Corrected recurring due dates to follow the expense-date offset on each
  occurrence. Newly materialized occurrences are now individually audited;
  no historical records were rewritten.
- QA readback confirms fixed `search_path`, authenticated-only entry, and no
  `anon`/`service_role` execution. No recurring expense was written on hosted
  QA; the real owner-session operation remains an acceptance step.
- Local synthetic DB integration **118/118** passed, including due-date
  offsets, occurrence audit, partial payment preservation, stop/retry identity,
  commitment-report reduction, and employee/anonymous denial. Owner finance UI
  tests **14/14** passed; targeted analyzer and `git diff --check` passed.
- No production migration, payment, notification, or external provider action
  occurred.

## 2026-11-25 — Itemized owner sales report

- Applied additive migration `owner_report_itemized_sales_mix` to isolated QA
  project `aspijgoujajgyfgvdcav`; hosted version is `20261125172005`.
- Read-only catalog verification: the private calculator is `SECURITY DEFINER`
  with `search_path=pg_catalog`; its public wrapper is `SECURITY INVOKER` with
  the same fixed path. `authenticated` may execute the wrapper; `anon` may not.
- Local synthetic evidence is 119/119 database scenarios and 40 passing,
  1 skipped targeted Flutter report/export tests. QA business data remains
  unchanged: no invoice, payment, refund, loyalty event or fixture was created.
- A normally authenticated QA owner must still view the report and exports,
  verify selected-branch totals, and compare an approved synthetic line/refund
  fixture. Do not use owner/service-role impersonation. Production untouched.

### Full-refund item visibility correction

- Applied `owner_itemized_full_refund_visibility` to QA as hosted version
  `20261125173207`. Readback confirms both report functions retain
  `search_path=pg_catalog`; the public wrapper is invoker, callable by
  `authenticated`, and denied to `anon`.
- Full invoice refunds now appear with returned quantities. Refund money stays
  invoice-level and is not fabricated as an item allocation. Local synthetic
  integration remains 119/119 and the focused Flutter report/export tests are
  40 passed, 1 skipped. No Staging business rows were added; production was
  untouched.

## 2026-11-25 — Customer account entry to reception claim

- Added the missing customer-account entry to the pre-existing consent-based
  reception receipt claim workflow. No schema or Staging deployment was
  required. Local tests confirm the screen is reachable and cannot submit
  without separate consent; a claim remains owner-reviewed and does not unlock
  visits or rewards by itself.
- No QA claim or identity link was created. Authenticated customer/owner
  read-after-write acceptance remains pending; production untouched.

## 2026-11-25 — Customer loyalty refresh and identity isolation

- Local app code now refreshes the canonical reward wallet when the existing
  cashier/customer loyalty hint arrives, alongside the offers view. Sign-out
  and account switch clear prior wallet data immediately; late prior-account
  reads and hints are ignored.
- Focused Flutter coverage: **16/16** across customer Realtime hints, wallet
  identity scope, offers scope and reward wallet rendering; targeted analysis
  and diff check clean.
- This was not an authenticated Staging sale. No QA reward, invoice, payment,
  or customer link was written. Confirm cashier earning → customer refresh →
  owner-visible ledger with an authorized QA customer/cashier session during
  acceptance. Production untouched.

## 2026-11-25 — Customer booking slot selection fence

- Local booking UI now discards an availability response if the signed-in
  customer, selected branch, service, or branch-local day changed while the
  slot request or picker was open. No schema change or Staging deployment was
  needed.
- The focused booking UI/change/clock/recovery suites passed **27/27**;
  targeted analysis and diff checks are clean. No QA booking was created.
  Authenticated branch contention and cashier/owner visibility remain
  acceptance checks.

## 2026-11-25 — Owner cash-variance review thresholds

- Applied additive migration `owner_cash_variance_thresholds` to the isolated
  `sabiha-hub-qa` project `aspijgoujajgyfgvdcav` only; hosted version
  `20261125181758`. Production was not selected.
- Readback confirms the settings ledger is private with RLS enabled and no
  direct `anon` or `authenticated` table reads. The authenticated role may call
  the public owner RPC wrappers; `anon` may not. The existing financial-review
  detector now reads the selected branch's latest thresholds. The table has
  zero rows, so existing defaults (EGP 50 review / EGP 200 high) remain active.
- Database tests were replayed locally using synthetic data (119/119). They
  cover employee denial, owner get/save, reason validation, per-branch defaults,
  immutable versioning, idempotent retries, changed-payload retry rejection,
  detector severity/evidence, and branch isolation. No business records or
  threshold settings were written to hosted QA.
- Owner-authenticated QA read/write and visual acceptance remain pending.
  Use the consolidated acceptance plan; do not seed actual cash values, launch
  a payment, or alter production policy.

## 2026-11-25 — Owner employee service evidence

- Applied additive migration `owner_employee_service_evidence` to isolated QA
  project `aspijgoujajgyfgvdcav`, hosted version `20261125183710` only.
- The report is limited to the active default branch and requires a current
  verified owner session. It shows assigned completed-service counts and review
  counts; average ratings are hidden below three reviews. It returns no customer
  IDs, contact details, or review text.
- Readback: public wrapper is `SECURITY DEFINER` with `search_path=pg_catalog`,
  `authenticated` execute only; anon is denied. The private implementation has
  no direct authenticated or anon execute grant. No QA business rows were
  written. A signed-in owner read remains pending; production was not selected.

## 2026-11-26 — Customer cart persistence

- The customer store cart now saves only product UUIDs and quantities in local
  preferences scoped to the authenticated customer ID. Current prices and
  availability still come from the catalog/server flow; addresses, coupons,
  customer details and order payloads are not saved in this cart record.
- Existing durable order recovery remains authoritative: a server open draft or
  succeeded order replaces the local basket, and confirmed completion clears
  the local copy. Guest cart handoff is limited to the account signing in.
- This change requires no database migration and was not deployed to hosted QA.
  Local evidence: cart-store tests **4/4**, checkout-recovery tests **14/14**,
  targeted analyzer clean. No QA or production business data was changed.
- Authenticated device restart/account-switch acceptance remains pending in the
  consolidated plan. Production was not modified.

## 2026-11-26 — Emergency reception foreground reconciliation

Local Flutter code now retries encrypted pending/uncertain reception drafts in
their original order when the staff app returns to the foreground after the
last connectivity check failed. Each replay performs a fresh authorized server
probe and reuses the exact immutable request UUID and payload. The change adds
no offline sale, invoice, payment, loyalty, or capacity mutation, and requires
no Staging migration. Widget tests passed **12/12** and targeted analysis is
clean. This did not write hosted QA data. An authorized QA staff session must
still verify offline capture → background → reconnect/foreground → one server
receipt/audit event; native cold-start and platform lifecycle acceptance also
remain pending. Production was untouched.

## 2026-11-26 — Customer phone-change retry integrity

The customer profile flow now retains the same request UUID for an uncertain
phone-change request while the same profile form remains open and the requested
number is unchanged. This uses the existing owner-review RPC and adds no phone
ownership inference. Recent password reauthentication and confirmed email are
still required; the actual phone remains unchanged until the owner reviews the
request. Local profile tests passed **5/5**, targeted analysis is clean, and no
QA phone-change request or production change was made. A normal authenticated
QA customer retry/readback remains in the consolidated acceptance plan.

## 2026-11-26 — Campaign creation retry integrity

The owner campaign editor now keeps the campaign UUID stable when a create
response is uncertain. The server-readable row is accepted as an exact retry
only when immutable fields match; changed content cannot reuse the unresolved
identity, and the retry path never updates the campaign. Local owner-campaign
tests passed **15/15** and targeted analysis is clean. No campaign was created
in Staging and no dispatcher/provider was invoked. The consolidated plan uses a
draft-only owner acceptance case; do not schedule or send a campaign during
that check. Production was not touched.

## 2026-11-26 — Customer phone-change status recovery

- Added the authenticated customer-only RPC `get_my_customer_phone_change_status()`
  and wired it into the customer account page. It returns only the latest
  request status, timestamps, and the last four digits of the proposed number.
  The RPC accepts no customer ID, enforces `auth.uid()` against
  `public.customers`, and never returns the full number, owner note, email or
  audit detail. The account screen can refresh the status without resubmitting
  a request.
- Applied migrations `20261126053545_customer_phone_change_status` and
  `20261126053941_customer_phone_change_status_invoker_wrapper` to isolated QA
  `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`). Readback: public wrapper exists and
  is `SECURITY INVOKER`; authenticated execute is allowed, anon execute is
  denied; private reader is definer-scoped, callable only by authenticated, and
  validates the caller's own customer identity. Advisor totals are unchanged:
  28 authenticated definer warnings, one Auth leaked-password warning, and
  301 private-table RLS informational entries.
- Local PGlite integration passed **121/121**, covering own pending status,
  another customer's null result, employee/anon denial, masked number and
  expired status. Customer status widgets passed **2/2**, profile tests **5/5**,
  and targeted analyzer passed. No QA phone-change request, customer record,
  loyalty movement, or other business row was written. Production was not
  accessed.
- Remaining acceptance requires the existing QA customer and owner sessions:
  create one unused synthetic request, verify pending status and unchanged
  phone/visits/loyalty, reject it from the owner screen, then verify rejected
  status and cross-account denial. Never approve synthetic number ownership.

## 2026-11-26 — Original customer booking installments and service materials

- Applied `customer_booking_installment_collection` and
  `customer_booking_installment_return_balance` to `sabiha-hub-qa`
  (`aspijgoujajgyfgvdcav`) only. The QA project was verified healthy and its
  migration history did not contain either migration before application.
- Read-only verification after apply: the cashier installment public RPC is
  `SECURITY DEFINER` with `search_path=pg_catalog`, executable by authenticated
  only; the private collector and booking resolver are not directly executable
  by authenticated or anon. RLS remains enabled on the payment-parts table.
  The new return-netting behavior is present. Payment-part and sale-event counts
  are both zero; no QA business operation was performed. Production was not
  queried or modified.
- Local evidence: database integration **127/127** and cashier booking UI
  **24/24**. These are local synthetic fixtures, not hosted execution. The QA
  schema now supports partial cash collection of the original booking invoice;
  authenticated cashier/customer/owner acceptance is still pending.
- Security advisor output contains existing protected authenticated
  `SECURITY DEFINER` RPC findings, including this guarded cashier endpoint, and
  the existing Auth leaked-password-protection notice. No permission was
  broadened to silence these advisories. Keep the wrapper's actor, branch,
  shift, booking-management, balance, and idempotency checks in place.

## 2026-11-26 — Booking card readiness (display only)

- Applied source migration `20261126160000_existing_booking_card_terminal_readiness`
  to `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) only (hosted migration version
  `20261126084428`). The authorized existing-booking
  queue now returns the owner-controlled `terminal_manual_enabled` boolean for
  the card button. The server installment RPC continues to independently
  require an approved terminal flag and a verified external receipt.
- Read-only QA verification: readiness `false`, authenticated collector
  executable, anon collector not executable, payment-part rows `0`, sale events
  `0`. No cash transaction, booking, invoice, shift closure or receipt was
  created on the hosted project. Production was not queried or changed.
- Full QA cashier acceptance is still not run: the open Chrome tab is Supabase
  project management, not the authenticated cashier app. Local synthetic DB
  test covers partial → final cash settlement → one sale → shift close and owner
  approval; the Flutter UI test covers receipt visibility and the disabled card
  state. Physical terminal testing remains deferred while QA activation is off.
- Add-on services, booking-invoice discount/PIN, loyalty redemption and worker
  commission remain implementation gaps on these legacy invoices. Their tax
  snapshot is not owner-reviewed, so do not alter the invoice total or accrue a
  payable commission until the reviewed tax quote and invoice-bound PIN/reward
  contracts are implemented.

## 2026-11-26 — Original booking invoice terms, discount PIN and service commission

- Applied forward-only migrations
  `20261126200000_customer_booking_invoice_reviewed_terms` and
  `20261126210000_customer_booking_service_commissions` to isolated QA
  `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) only. These freeze new app-booking
  invoice price/tax terms from existing owner-reviewed branch/service settings,
  add exact-hash customer acceptance when the reviewed quote changes, bind
  cashier/manager PIN discount approval to the original booking invoice, and
  connect actual completed service work to the canonical commission ledger.
- Read-only schema verification confirms the public RPCs deny `anon` and allow
  the authenticated wrapper, the internal approval/command/review-hold tables
  have RLS enabled with no direct policies, the invoice FK for commission rows
  targets canonical business orders, and the new approval/command/hold/commission
  ledgers have zero rows. No hosted business transaction was created.
- Unknown/unreviewed tax classifications remain unpriced and non-collectible;
  related commission stays in an owner-visible review hold. No rate, exemption,
  or tax class was assumed. No card provider, campaign, or production system was
  contacted.
- Local verification: synthetic database integration **131/131**; focused
  Flutter suites **55/55**; targeted analyzer clean. This is not authenticated
  Staging acceptance. Customer, cashier and owner sessions must still validate
  the complete booking flow using a synthetic QA booking and already configured
  reviewed branch/service tax records.

## 2026-11-26 — QA cashier booking permission acceptance attempt

- The user authenticated the existing QA cashier session as “عامل تجريبي ١”
  using the employee PIN. Opening “حجوزات اليوم” failed with the UI message
  “تعذر تحميل الحجوزات. تحقق من صلاحية الكاشير وإدارة الحجوزات لهذا الفرع.”
  This confirms the account lacks effective booking-management access for the
  paired terminal branch; it is not a PIN/login failure.
- No booking, invoice, cash payment, receipt, or shift-close record was created
  during this attempt. Production was not accessed.
- The owner must enable the explicit “إدارة الحجوزات والمهام” permission for
  the test employee and the terminal’s branch. The editor previously hid this
  switch for Employee role even though QA server policy supports the independent
  grant; the UI was fixed and tested on 2026-11-26. The owner can keep the
  employee role and enable only “الكاشير والبيع” plus “إدارة الحجوزات والمهام”.
  Keep unrelated financial, refund, staff-admin, and approval grants off. The
  refreshed owner/staff login is `http://127.0.0.1:8902/#/staff-login`; after
  owner sign-in, use “Employee accounts & permissions” to edit the test account.
- Resume acceptance only after the owner changes the grant and the user
  personally re-enters the cashier PIN. Then test a synthetic booking with a
  branch-priced service, separate partial/final cash tenders, receipt totals,
  cash reconciliation, and shift closure. These are still unverified on hosted
  QA; no card/payment provider path is enabled by this instruction.

## 2026-11-26 — Always-visible cashier PIN keypad on QA

- Applied migration `cashier_pin_entry_empty_state` to isolated QA
  `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`; migration version
  `20261126124926`) and deployed `cashier-pin` Edge Function version 10
  with JWT verification still enabled. Production was not accessed.
- Read-only database verification confirms the login RPC no longer checks the
  owner-facing `pin_required` policy flag; it retains the active paired
  terminal/branch and terminal cashier-profile checks, six-digit validation,
  per-terminal failed-attempt lockout, audit logging, and one-session issuance.
  Its fixed `pg_catalog` search path and service-role-only execute grant are
  intact; authenticated and anon direct execution are denied.
- Built the latest cashier kiosk with QA Firebase/Supabase defines and verified
  it embeds QA project `aspijgoujajgyfgvdcav` only. The usual QA cashier URL
  now serves the updated bundle. Visual/accessibility inspection shows the PIN
  heading, six-digit prompt and keypad. Unknown-PIN generic error and staying
  on the keypad pass in Flutter widget tests.
- Local verification: cashier PIN and employee-admin widgets **16/16**;
  synthetic PGlite migration/integration suite **127/127**. The synthetic
  no-active-cashier-PIN test confirms no PIN session is issued, the failure
  bucket increments, and no roster detail is returned. Owner-admin UI test
  confirms the missing-PIN warning is shown in employee settings.
- Hosted QA inventory has one branch and six active paired terminals; all six
  currently have an active cashier PIN. We did not disable an existing PIN or
  create a new paired device, because either could affect access to the shared
  QA cashier. Therefore the hosted no-active-PIN branch scenario has not been
  exercised. The active correct-PIN acceptance also needs the user to enter
  their PIN on the open QA keypad; no PIN was entered or exposed here.
- No hosted booking, payment, shift, or audit test transaction was created.
  Wrong-PIN behavior was verified only with synthetic local fixtures to avoid
  consuming the shared QA terminal's failed-attempt budget.

## 2026-11-26 — QA cashier terminal session recovery

- Read-only QA evidence: the `cashier_terminal_context` request from the open
  local cashier returned 401/permission denied. The authenticated execute
  grant on that guarded function is present; anon execution is denied. There
  were no owner terminal-revocation audit events in the last five days. QA has
  six active terminal rows and seven revoked rows; none of the six active rows
  currently has a live Auth session record. Without an authenticated device
  identity, these rows cannot be safely attributed to the open browser.
- The kiosk UI treated any context RPC failure, including network/time-out, as
  confirmed revocation. It now sends explicit auth/terminal-access failures to
  an owner-approved re-pair screen and offers retry for temporary connectivity
  failure. Re-pair still requires a one-use, ten-minute owner-issued code after
  fresh MFA. No code was generated or entered here.
- Re-pairing does not change other devices' permissions. If the old device
  still appears active, the owner must select and revoke only that device in
  Employee management before pairing it again. The PIN screen remains
  employee-PIN only; the server resolves an active cashier-authorized worker
  within the paired terminal's branch and applies that worker's permissions.
- Local validation: pairing error classification **6/6**, cashier PIN and
  employee-admin widgets **16/16**, targeted analyzer clean. Hosted re-pair and
  active-PIN acceptance still require owner MFA and the user's private PIN
  entry. No production change, live device pairing, or payment was made.

## 2026-11-26 — Cashier startup retry classification follow-up

- A follow-up review found the startup path still signed out and opened pairing
  for every RPC error, even though the active-session monitor already
  distinguished permission/session failures from temporary network failures.
  Startup now preserves the terminal session and presents Retry on temporary
  errors. It opens owner-approved re-pair only for authentication/terminal
  authorization failure or a malformed terminal context. Successful pairing
  loads the branch context and immediately constructs the locked PIN-only
  cashier session; it does not query an employee list or require an active PIN
  roster to render the keypad.
- Added a widget check that the temporary-failure screen offers Retry and does
  not display a pairing-code form. Local pairing/session tests now pass **7/7**;
  focused Dart analysis is clean. The QA web bundle is rebuilt separately;
  live pairing, employee PIN entry, and empty-active-PIN acceptance remain
  owner/account-dependent and were not simulated by changing shared QA users.
- No owner pairing code was issued or entered; no device row, other-device
  permission, account, payment, campaign, or production data was changed.

## 2026-11-26 — Original booking installment return and commission reversal

- Applied `original_booking_commission_and_installment_returns` to project
  `aspijgoujajgyfgvdcav` (`sabiha-hub-qa`) only. Migration history confirms the
  applied entry. No test invoice, payment, refund, or shift was written to QA.
- Readback: reversal ledger RLS `true`, policy count `0`, row count `0`, internal
  reconciliation execute for anon/authenticated `false`; the authenticated
  branch/self-scoped reversal reader is executable.
- Local PGlite integration passed **131/131**. It tests an isolated original
  booking invoice with partial cash collection and partial cash return; retry
  reuses the same refund result, commission reversal is recorded once and
  proportionally, and completed-service stock remains consumed.
- Not proven on QA: authenticated owner/cashier operation and owner report
  readback. Device/PIN entry remains in the unified acceptance queue. Adding an
  extra service with its own work/material/commission lifecycle and monetary
  points redemption on this same invoice remain coding work.

### Follow-up — booking queue cash return (2026-11-26)

- Applied `cashier_booking_return_balances` to QA only. Migration history lists
  it after `original_booking_commission_and_installment_returns`.
- Readback: anonymous queue RPC execute `false`; authenticated execute `true`;
  the deployed queue computes net collections after `collection_refund`, exposes
  only remaining cash refundable, and retains the disabled terminal flag. The
  commission-reversal ledger remains empty. This was schema/function readback
  only; no customer booking, shift, payment, or refund was created on hosted QA.
- Local PGlite **131/131**, focused cashier booking widget **29/29**, and targeted
  analyzer clean. Hosted operation still needs authenticated cashier/owner
  sessions, especially PIN/role confirmation and shift close.
- Add-on service execution/stock/commission on the original invoice and monetary
  loyalty redemption/restoration remain unimplemented software work.

## 2026-11-26 — Latest booking invoice code checkpoint (not deployed)

The local development tree now includes `20261127003000_booking_points_collection_and_cancellation.sql`.
It is **not present on Staging/QA** and has not been pushed or applied. The
changes add customer add-on quote read/acceptance on the existing booking
invoice, same-invoice loyalty consent/application, one-time final cash points
commit, and a narrow owner-only full cash return after every linked service is
completed. The generic refund path remains blocked for a settled original
booking. The refund proof table is RLS-enabled with no direct policies or table
grants. Card refunds remain disabled absent provider confirmation.

Local synthetic evidence only: PGlite **133/133**, booking UI **12/12**, focused
Flutter analysis clean, diff whitespace check clean. No Staging customer, order,
payment, refund, staff PIN, or shift was created. Before applying this migration
to isolated QA, review it and then run the grouped customer/employee/owner
acceptance in `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`. That run must verify the
original invoice is singular, each service order completes once, point lots and
commission reversals reconcile, and the refund proof cannot be reached directly.
Paid but canceled or unfinished service handling remains unresolved and should
stay blocked rather than use the completed-service refund route.

## 2026-11-27 — Multi-service cash returns and original-invoice closure

- Applied `20261127004000_customer_booking_service_returns.sql` to
  `sabiha-hub-qa` only (hosted migration `20261127025158`). It adds exact
  service-return proofs, quote/confirm RPCs, tax/refund reporting from frozen
  per-line allocations, point-lot restoration, exact service commission
  reversal, cancellation of an unfinished line, an append-only cash refund
  event, and final invoice closure only after all accepted service lines and
  the original cash sale value are fully returned. Direct writes are revoked;
  the return table is RLS-enabled and has no direct policies/grants.
- Local PGlite integration passed **133/133**. The test uses synthetic bookings
  and confirms a canceled add-on line and completed base line return separately,
  preserve the one original invoice/sale, restore the exact spent point lot,
  reverse only the earned service commission, close the invoice after the final
  refund, and allow the exact final retry without a second movement. No hosted
  booking, shift, collection, refund, or PIN was created.
- A Security Advisor warning introduced by the public return-history reader was
  removed in `20261127025538_service_return_reader_security_boundary`. The
  public reader now runs as `SECURITY INVOKER`; its permission-checked private
  function is the only definer boundary. QA readback: public definer `false`,
  private reader definer `true`, anon execute `false`, authenticated execute
  `true`, private table RLS `true`. The project has **34** other public
  authenticated definer warnings and the existing leaked-password-protection
  warning; these were not blanket-disabled.
- Card/mixed/provider refunds remain disabled. No provider was called, no
  payment was run, and no tax classification or official credit note was
  inferred. The remaining acceptance run needs an owner/manager and authorized
  cashier session to create synthetic QA records through normal screens,
  confirm PIN/branch/shift checks, review owner/payroll/shift totals, and inspect
  the receipt. UI entry points for per-service returns are still a coding item.

### QA readback — return history UI, customer privacy and approval scope (2026-11-27)

Migrations `20261127033000_service_return_customer_view_redaction`,
`20261127035000_service_return_manager_audit_permission_scope`, and
`20261127040000_service_return_history_approval_context` were applied to
`aspijgoujajgyfgvdcav` only (hosted versions `20261127034146`,
`20261127034514`, `20261127035521`). Catalog readback confirms the customer
history API is invoker-only, denies anon, remains executable to authenticated
users, and delegates to a private checked reader. Customer records expose
status, amount, exact tax and points. Reasons, actors, stock disposition,
commissions, required permissions and physical-clearance evidence are returned
only to the owner or a branch-scoped manager with the explicit return
permissions. No hosted transaction rows were generated for this verification.

Security Advisor after the migrations: 34 existing authenticated public
definer warnings, 317 informational private-schema RLS findings, and one
pre-existing leaked-password-protection warning. No new finding was introduced
by the public return-history wrapper. These warnings were not blanket-disabled.
Local tests prove the caller-specific output with synthetic fixtures; they do
not replace an authenticated QA customer/owner/manager session. Device printing
and cashier/shift acceptance remain pending.

Follow-up local regression: after returning just one service on a multi-service
invoice, the synthetic owner report exposes the refund immediately, the cash
shift nets that outflow once, and the original sale remains singular. PGlite
still has 133 scenarios; assertions were added to an existing scenario. No
authenticated hosted transaction or production change was made.


### QA readback — customer-store payment intent and invoice detail (2026-11-27)

Migration `20261127110000_customer_store_checkout_payment_summary` is installed
on isolated `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) as hosted migration
`20261127071324`. It extends only `private.get_checkout_retry`: a customer's
saved product-order preference is returned with a non-settled status; no
payment event or paid claim is created. Hosted catalog readback confirms the
private table keeps RLS, `anon` cannot execute the recovery function,
`authenticated` can use the existing wrapper, and the function retains a fixed
search path. Production was not modified.

Local evidence: PGlite **138/138** (including the actual customer-store
preference RPC, retry recovery, and cross-customer/private-table denial);
customer order-presentation tests **10/10**; focused Flutter analyzer clean. The
QA account has not performed a live checkout or invoice readback; those remain
acceptance-only. Card terminal preference is still unpaid until a cashier
records verified collection, and no provider or real payment was enabled.

### Local PDF font/Deno verification — 2026-11-27

No migration or Staging setting changed for this checkpoint. The source now
uses an embedded licensed Latin font and vector-only QR artwork for PDF output,
with a fallback for mixed Arabic/Latin shift labels. The prior Android/iOS
internal QA archives were retained unchanged and do not contain this PDF source
update; they will be rebuilt once coding is complete. Deno 2.9.8 was installed
in a temporary local directory and 89 mocked/synthetic edge tests passed. A
further 82 Flutter tests across assistant, HR/payroll, marketing, recruitment
and PDF export passed locally. No live provider, campaign, customer record,
payment, or production service was used. See
`docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md` for the outstanding physical
printer, mobile-device, APNs, signing and authenticated-session acceptance.

### Final review checkpoint — 2026-11-28

The isolated QA project `aspijgoujajgyfgvdcav` reports 437 applied migrations.
The nine latest local migrations after local checkpoint `20261127181158` were
applied to QA by migration name and read back as present; no local migration
after that checkpoint remains pending by name. QA security advisor currently
reports 28 authenticated security-definer function warnings (23 baseline plus
five customer-actor RPC wrappers), one leaked-password-protection warning, and
the previously observed RLS/performance advisories. The five wrappers use a
fixed `pg_catalog` search path, deny `anon`, require authenticated execution,
and enforce the customer actor guard; keep these reviewed as intentional
customer RPC boundaries. This checkpoint did not alter production, deliver
campaigns, or perform payments.

Fresh internal QA builds: web release, a distinct Cashier PIN kiosk web build,
Android debug APK, a distinct Android Cashier PIN kiosk APK, iOS simulator app,
and unsigned iOS device app were built without deployment or store submission.
The device app requires signing by the app owner's team before installation;
it is not an IPA/TestFlight release. Exact files and hashes are listed in
`outputs/internal-qa-2026-11-28-final/README.md`. Owner sign-in succeeded; the
remaining blocker for the real cashier PIN cycle is owner-authorized terminal
pairing after fresh MFA. A non-financial simulation smoke check confirmed a
10% discount calculation on synthetic items while VAT/ETA remains uncollected
for the unregistered QA establishment. It did not post a sale, receipt,
inventory movement or commission. See the unified acceptance plan.

Automated evidence: PGlite migration/integration tests 153/153; Deno tests
96/96; Flutter tests 1,150 passed, 13 skipped, 0 failed. The 13 skips depend
on live QA records or physical printing/document evidence. Targeted analyzer
(`lib test`) has no errors and three style/info lints. Unrestricted analyzer
output is not used because it includes archived checkpoint snapshots under
`work/checkpoints`, not current application sources.


## 2026-11-28 — cashier brand and language update

Standalone cashier pairing, retry, PIN and workspace views now use the approved
full Sabiha Hub logo on a light surface with contain/high-quality rendering. A
visible Arabic/English toggle is wired to the saved app locale. Pairing and
approval failures are localized and safe; the same PIN and current order draft
remain mounted when locale changes. The invoice uses the approved logo and
current document language.

Local evidence: cashier logo/language, pairing, PIN and active-order language
switch tests passed within the focused suite (94/94); focused analysis and
`git diff --check` are clean. QA-only standalone web and Android debug kiosk
artifacts are in
`outputs/internal-qa-2026-11-28-cashier-brand-language/`; checksums and local
installation/serving notes are in its README. A release web build was attempted
but Dart exited during optimization; the successful debug builds are not
release artifacts. Visual translation review, restart persistence, device
installation/pairing, actual thermal printing and QR scanning remain owner-led
acceptance. No sale, payment, deployment, public release or production change
occurred.


### Final cashier build and bilingual receipt QA — 2026-11-28

The optimized standalone kiosk Web Release build completed successfully to
`build/staging_cashier_web_qa_release_20261128`; it had previously been
interrupted while Dart optimization was still running, which explains the old
exit. The Android Release build also completed successfully. As no release
signing configuration is present, that APK is unsigned; a separately built
Android debug APK passed signature verification. Both web builds and both APKs
use QA-only defines. Web release/debug zips, APKs and checksums are in
`outputs/internal-qa-2026-11-28-cashier-brand-language/README.md`.

Generated Arabic and English 80 mm sample receipts from the production source
PDF builder using synthetic fixture data. `pdfinfo` confirms one page each;
raster review shows the full official logo, localized invoice fields, amounts
and QR below the total with no second page. The release web UI was observed
locally on the pairing screen, including the official logo and language toggle;
English layout appeared after toggling. No device was paired, no sale was
posted, no receipt was physically printed, and no production action occurred.

Acceptance still requires owner-approved QA pairing and a valid cashier PIN to
post the synthetic hosted cash cycle and close its shift; human translation
review, persistence after browser reload/Android restart, and physical 58/80 mm
print/QR acceptance remain in the unified plan.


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

## QA cashier authenticated walkthrough — 2026-11-28

The independent QA kiosk at `http://127.0.0.1:8768/` opened directly to the
cashier workspace, showing the QA branch and the signed-in test employee; this
visibly confirms that the device is paired and the current PIN session is
active. An empty branch shift was opened with EGP 0 starting cash. A QA-only
service (EGP 145) and synthetic test product (EGP 35) are in an open draft
(total EGP 180; displayed tax EGP 0 under the current QA classification).
No invoice, payment, stock movement, loyalty credit, or commission has posted.
The service invoice is gated on customer/vehicle binding in the UI. The owner or
authorized test customer must select the synthetic QA customer and vehicle
within the app, then the final cash collection must be owner-led. Current shift
remains open for reconciliation/close after settlement. No production or card
payment was touched.

Cashier follow-up: while opening the customer-registration route, the QA kiosk
auto-locked back to the six-digit PIN screen. No PIN was entered by the agent.
The previously opened zero-opening-cash shift and EGP 180 service/product draft
remain open without invoice or payment. A read-only QA search found no
QA-labelled customer with an attached vehicle; the one QA-labelled customer
record is the staff discount-approver identity with zero cars and was not used.
The service invoice still awaits a proper customer/car association through the
normal intake consent flow. The cashier cycle was paused at the auth timeout;
no production, card transaction, or campaign was touched.

## QA PIN-session recovery and branch-catalogue rejection — 2026-11-28

Read-only logs for the healthy sabiha-hub-qa project show repeated SQLSTATE
42501 Cashier PIN required failures from get_cashier_reviewed_context, not
network or branch-availability failures. No newer cashier-pin verification
request was present in that log window. The previous UI collapsed the exact
PIN-session rejection into catalogOffline, which incorrectly disabled the
payment route as if the branch catalogue were unreachable.

The cashier now separates only the server's explicit missing/expired PIN
session errors from true connectivity/catalogue errors. A clean persisted
draft's ID is retained by the kiosk across its idle lock and passed to the
screen reopened after normal PIN verification. Authorization and server-side
PIN checks remain unchanged; permission denials are not treated as a stale
session. Unsaved contents are not silently discarded or auto-locked.

Focused regression: cashier invoice and kiosk pairing tests pass (46 tests);
touched-file analyzer and git diff --check are clean. A fresh QA-only Web
Release artifact was built with staging guard validation and placed in the
local 8768 preview. The browser is intentionally at the six-digit PIN screen
for owner-entered authentication. The saved EGP 180 draft remains server-side.
No synthetic tax setting was converted into an owner/legal attestation, and no
invoice, payment, inventory, commission, or shift-close mutation was made.
After PIN recovery, the system must still confirm the saved draft and its
server tax/classification gate before the synthetic cash test can proceed.

## QA invoice PDF and link repair — 2026-11-29

The actual QA invoice `SH-INV-000001` was read-only reconciled again: one active
cash invoice for EGP 180.00 and exactly one sale payment event for EGP 180.00;
there is no print job. No payment, invoice snapshot, or production setting was
changed. The earlier “Invalid invoice code” came from treating an invoice
display number as a QR token; invoice-number entry now resolves through the
existing authorized search RPC, while phone search stays subject to the same
server invoice-read policy. Ambiguous phone results require an explicit row
selection.

PDF generation no longer depends on a configured public website or physical
printer. A QA web PDF uses the currently served QA origin; native QA PDFs use a
dedicated app invoice link handled by the in-app authorized resolver. Android
and iOS declare that app link. The invoice screen now separates view, PDF
download, print preview, print, and reprint. A4 omits redundant zero-value rows
so the actual EGP 180 invoice places its QR directly below the total on one
page. The web build at `build/staging_invoice_review_qa_20261129` opened the
actual invoice and displayed its real PDF preview with the full approved logo,
total, and QR on that page.

Focused Flutter invoice, UI, PDF-layout, and printer tests passed **43/43**;
touched-file analysis and `git diff --check` are clean; the QA-only Web Release
build and Android/iOS link-file syntax checks passed. The visible invoice was
opened by its real QA QR token without a QR-code error. Physical camera scanning
and paper output remain device acceptance items; the browser currently shows
the in-app PDF preview, independent of printer connection. No extra sale,
reprint job, payment, ETA submission, or production change was made.

## Company fleet contract terms — 2026-11-29

Verified target again as `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`),
`ACTIVE_HEALTHY`, EU Central. Applied local migration
`20261130080000_fleet_active_contracts_and_price_terms.sql` to that QA project
only; hosted migration history records
`20261129191746_fleet_active_contracts_and_price_terms`. Readback confirms
four internal tables are RLS-enabled and deny direct SELECT to both anon and
authenticated; public owner functions deny anon and remain invoker wrappers.
Their owner checks run in the private implementation. All four new
contract/command/event tables remain at **zero rows**: no synthetic company,
contract, rate, invoice, receivable or collection was written to hosted QA.

Local evidence is 10/10 bilingual contract-form UI tests, clean focused analyzer,
and 157/157 isolated PGlite integration scenarios. Owner can enter a branch,
service rates/discounts, effective dates, payment terms, credit limit, due days,
and period billing choice; activation freezes these values and lifecycle
changes are audited. Contract pricing is still fenced from POS: company/vehicle
cashier binding, atomic credit invoice posting, consolidated billing, AR
settlements, alerts, statements and report exports remain programming work.
See the contract-specific acceptance sequence in
`QA_INTEGRATED_ACCEPTANCE_PLAN.md`. No printer job was submitted; physical
printing remains deferred until tomorrow.

Full local Flutter regression on 2026-11-29 passed **1202 tests**, skipped
**13** tests that require explicitly supplied QA SQL/PDF/session fixtures, and
reported **0 failures**. These are local widget/unit tests; no hosted sale,
collection or printer operation was performed.

On 2026-11-30, `cashier_branch_scoped_fleet_options` was applied only to the
same verified QA project. Readback confirms the invoker wrapper exists, anon
execution is denied, authenticated execution is granted, and hosted company
contract/rate tables still contain zero rows. The PGlite suite passed **157/157**
with synthetic live-cashier access: branch company/vehicle/rates were visible
only through the protected option RPC. This API is discovery-only; POS invoice
pricing, fleet binding, and credit posting remain disabled.

Follow-up on 2026-11-30: the cashier draft-binding migration is now applied to
that same QA project. Readback confirms the binding/get wrappers are invoker
functions, anon execution is denied, authenticated execution is granted, and
all three cashier binding tables have RLS with direct SELECT denied to anon
and authenticated. The local bilingual selector now lists the authorized
branch's active company/contract/vehicle and effective service rates, then
binds the selected company and vehicle to the saved cashier draft using
expected draft/binding versions and immutable audit history. Local UI binding
tests passed **5/5** and PGlite remained **157/157**. The stale-binding refresh
guard is also applied and verified. Contract data loads only after an explicit
cashier action, so opening an ordinary draft adds no fleet RPCs. An uncertain
binding retry reuses its original request ID, and a later draft edit can bind
again at the next version. No hosted company or
invoice rows were seeded because the QA project currently has no active
contract fixtures; consequently no real QA POS binding, sale, credit, or
settlement was run. Contract price application, invoice issuance, and credit
remain disabled. The complete local Flutter regression subsequently passed **1207 tests**, skipped **13**, and had **0 failures**. Skips require isolated live QA/session/PDF fixtures and are not counted as passes.

## Customer email verification — 2026-12-02

For the verified QA Auth project `aspijgoujajgyfgvdcav` only, the email
provider remains enabled with email confirmation required, and the configured
email OTP length is six digits. The signup confirmation template is branded
and bilingual and sends `{{ .Token }}` for entry on Verify Email; the password
recovery template is separately branded and also uses its recovery OTP. The
staff invitation remains a distinct invitation-link message. No account was
manually activated and no production Auth configuration was changed.

The app's signup verification validation and local tests now require exactly
six numeric digits. Template-flow simulation and focused Flutter auth tests
passed. Live delivery, resend, and activation still require the recipient to
request/resubmit the code from Verify Email and enter it there; the code must
not be shared in chat.

Follow-up on 2026-12-02: QA Auth logs for the failed resend show `/resend`
returning HTTP 400 `validation_failed` with `Type provided requires an email
address`; the request had no email, so SMTP was never called and no resend
message was delivered. The current QA signup account was found exactly once in
`auth.users` and already has `email_confirmed_at`; it was not manually
activated. The Verify Email page now restores the pending address and expected
account ID from local preferences, persists a manually re-entered address, and
never stores a password or OTP. If the account was already confirmed, the
screen offers sign-in with the email prefilled. The rebuilt QA-only web bundle
was served locally on port 8771 and verified after reload; it was not uploaded.
No new account, resend request, password login, printer job, or production
change was made during this follow-up.

## Manager approval PIN issuance — 2026-12-07

- Traced the owner’s PIN setup attempt to two UI defects: the form closed before
  the server request completed, hiding the validation error; and the post-dialog
  handler then issued a second PIN, potentially rotating the saved verifier.
  Issuance now runs once while the dialog stays open; an error remains visible
  there, and a code is shown only after the server confirms persistence and
  returns the six-digit one-time value.
- QA Edge `cashier-pin` version 17 is active with JWT verification still on.
  Validation failures now include safe error codes and log only the validation
  category; PINs, request bodies, hashes and employee details are not logged.
- Read-only QA verification found no PIN row for the QA Manager operational
  worker after the failed attempt. No credential was issued or disclosed by
  this repair. The refreshed QA-only owner bundle is served on `127.0.0.1:8777`;
  its build contains the QA Supabase host only, with no production host or
  embedded service-key value.
- Focused Employee Admin tests: **21/21 passed**; focused Flutter analyzer,
  `deno check`, and `git diff --check` passed. The real QA owner must press the
  issue button and privately retain/copy the displayed one-time code. Actual PIN
  issuance and manager discount approval with correct/wrong PIN remain pending
  that owner handoff.
