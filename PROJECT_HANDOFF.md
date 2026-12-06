# Authoritative handoff checkpoint — 2026-11-28

## Cashier receipt preview correction — 2026-11-28

- Final-preview raster inspection caught that thermal receipts reported one
  PDF page while content/QR could still be clipped: the height estimator
  converted PDF points to millimeters in the wrong direction. Corrected that
  conversion and made Arabic field wrapping conservative for 58 mm/80 mm rolls.
- Ordinary Arabic QA fixture now renders as one content-sized page on 58 mm,
  80 mm and A4, with the QR directly below the final amount. A4 remains a
  distinct standard-paper layout; its ordinary sample fits one page and the
  500-line stress fixture paginates. Full raster previews, synthetic PDFs and
  dimensions are in `outputs/internal-qa-2026-11-28-receipt-layout-review/`.
- Direct print, reprint and saved PDF reuse `buildInvoicePdf`; system print
  dialogs accept the custom PDF layout. Focused printing/invoice tests passed
  **38/38**, targeted analyzer and `git diff --check` clean.
- This is local source/PDF QA, not proof of paper transport or QR scanning.
  Still required during final acceptance: print a short and long synthetic
  receipt on the actual 58 mm and 80 mm devices, inspect the last content edge,
  and scan the printed QR. No live QA sale or physical print was performed;
  no production resource was touched.

## Follow-up source audit — fulfillment capability mismatch — 2026-11-28

- The first branch-scoped courier directory fix did not fully match the
  project's rule that manager permissions are independent capabilities. The
  UI could open a fulfillment queue for a manager by role, but the database
  assignment trigger required `booking_management`; the result was a broken
  assignment path and broader role assumptions in the reader/RPC.
- Added `20261128030229_explicit_booking_management_fulfillment_scope.sql`:
  owner or explicitly authorized manager may manage that branch's queue and
  courier list; an employee or manager without the capability sees only orders
  already assigned to their own account and can perform courier-progress
  transitions. Assignment changes still validate active staff and same-branch
  employment. Raw staff-profile RLS remains owner-only.
- Added the product-order route to the approved employee dashboard, with
  wording and actions tied to the authenticated role/capability payload. Server
  checks remain authoritative when cached dashboard capabilities are stale.
- Local evidence: PGlite **150/150**, delivery + employee dashboard Flutter
  **16/16**, targeted analyzer clean, diff whitespace check clean. The change
  is not installed on QA or production. No real business operation was run.
- Manual QA for owner, manager with/without capability, assigned courier,
  cross-branch and customer/anonymous boundaries remains grouped in the final
  acceptance plan.

## Source-audit fixes — branch-limited assignment lists — 2026-11-28

- Fixed fulfillment manager courier selection: the queue previously queried
  the owner-only `staff_profiles` table directly. Added
  `fulfillment_assignment_staff(p_branch)`, a narrow RPC limited to an
  existing order branch, with active staff membership and server-side branch
  checks. The UI loads names per visible branch and remains usable if the
  optional directory request fails. The existing fulfillment update RPC still
  validates the chosen courier. Verification: PGlite **150/150**, fulfillment
  Flutter tests **8/8**, targeted analyzer and `git diff --check` clean.
  Migration `20261128023958_branch_scoped_fulfillment_assignment_directory.sql`
  is local only, not installed on QA.
- Also fixed the complaint/warranty manager assignment list described below.
  Both are bounded code-complete slices that still need grouped authenticated
  QA acceptance after the local migrations are reviewed and installed.

- Fixed a manager-facing partial UI path: complaints and warranties were
  readable within the manager's branch, but the assignment dropdown queried
  the owner-only `staff_profiles` table directly. Added a branch-scoped RPC
  returning only active employee/manager IDs and names for an existing case
  branch. The UI now loads the list separately per branch and keeps cases
  visible if assignment names are unavailable. Existing case mutations remain
  the server authorization boundary; no manager role grants direct directory
  read access.
- Verification at the time of that isolated fix: local integration **149/149**, `customer_care_test.dart`
  **4/4**, targeted analyzer and `git diff --check` clean. Migration
  `20261128103000_branch_scoped_complaint_assignment_directory.sql` is local
  only, not installed on QA. No customer/staff records, production data,
  campaigns or payment flows were touched.
- Estimated remaining: **0 h known code** for this bounded path, **0.5–1 h**
  authenticated QA manager/owner acceptance after review/install. It does not
  score the entire complaints/warranty or employee modules.

## Supplier returns + integrated local recovery implementation

- New local migration: `supabase/migrations/20261127194908_supplier_return_credit_note_fifo_reversal.sql`.
  It adds finance-scoped, branch-derived, append-only supplier return/credit
  notes tied to the original physical receipt lot. The RPC reduces exact
  remaining FIFO layer quantity and counted stock atomically, writes one
  `supplier_return` movement per product/request and an audit entry, and
  rejects over-return, stale/duplicate references and changed retries. Credit
  values are the pre-tax inventory-cost basis; it does not post a payment,
  cash refund, tax calculation, income or sold COGS reversal. Later supplier
  settlements are capped against the pre-tax remainder, while any supplier
  credit is surfaced separately as noncash.
- The bilingual inventory UI shows return history, receipt lots and a
  finance-write-only return action. The owner purchase report now includes
  supplier-credit-note counts/value and net received inventory movement before
  tax; supplier settlement and cash-flow contexts disclose notes without
  adding them to projected cash. No real supplier transaction was recorded.
- Integrated local backup/restore code is implemented for a **separate,
  disposable local Supabase stack** through `--integrated-restore-target-status`.
  Its private 0600 target file contains exactly `API_URL`, `SERVICE_ROLE_KEY`,
  `DB_CONTAINER`; it checks loopback, distinct key/container and actual
  container IDs, then refuses nonempty app/Auth/Storage rows before replacing
  selected `public`, `private`, `auth`, `storage` schemas. It verifies source
  DB metadata, uploads bytes without upsert, restores exact object IDs/owners/
  timestamps/MIME/custom metadata and validates hashes plus final DB/API
  parity. This covers selected app schemas and Storage, not host-global Supabase
  roles/extensions/container configuration.
- Verification: PGlite **148/148** synthetic DB scenarios; inventory
  purchasing Flutter **15/15** (included in the combined **34/34** purchasing,
  owner finance panel and owner report run); local backup/recovery unit tests
  **21/21**; `py_compile`, targeted `dart analyze` and `git diff --check` pass.
  No QA migration was applied. Docker is absent, so integrated
  restore has not been run; budget **0–2 h** post-drill code contingency and
  **1–2 h** acceptance. Supplier return code has no known remaining coding gap;
  isolated QA acceptance is about **1–2 h** after the local migration is
  applied to a disposable branch.
- Overall module percentages/project-wide hours are not recalculated: these
  are scoped changes and the remainder audit is still incomplete. See the
  canonical acceptance plan for the synthetic supplier-return workflow and
  one-stack restore checklist.
- No production changes, real supplier payments, campaign sends or deployment.

---

# Historical checkpoint — 2026-11-27

## Backup source metadata consistency — local code complete; integrated restore pending

- The local backup now refuses to publish when Storage API bucket/object
  listings disagree with the matching database snapshot on bucket settings,
  object paths, IDs, or available size/MIME/user-metadata fields. This sits in
  addition to the full source/restore database metadata digest and per-file
  byte hashes.
- Local verification: backup/restore **17/17**, Python compilation clean, and
  `git diff --check` clean. These use synthetic/mocked inventories. Docker is
  unavailable, so no actual stack restore was run.
- This does not claim exact object owner/ID reproduction by a second Storage
  service or a single runnable restore stack. Grouped Docker acceptance and the
  remaining integrated recovery implementation are recorded in the acceptance
  plan; QA and production remain untouched.

## New implementation checkpoint — supplier settlement reconciliation — 2026-11-27

- Added a branch-scoped, immutable owner/finance ledger for reconciling supplier
  payments already made outside Sabiha Hub. The entry is bound to a purchase;
  the amount is capped at physically received FIFO purchase-line value. It
  requires the existing explicit finance write permission, an audit reason,
  exact-request idempotency, rejects duplicate non-cash external references,
  and requires a unique reference for bank transfers and cheques.
  The UI clearly states it does not move money and requires confirmation that
  the external settlement has already occurred. Tax is not inferred.
- Owner cash-flow now shows confirmed supplier outflow over the last 84 days and
  the still-unpaid value of physically received inventory separately. Unknown
  supplier payment dates are disclosed and are not guessed into projected
  liquidity; a purchase remains an inventory asset, not an operating expense.
- Local evidence: synthetic PGlite **147/147**, focused Flutter purchasing and
  cash-flow UI **17/17**, targeted analysis clean. QA was not changed and no
  payment or settlement was made.
- Purchasing remains incomplete: return-to-supplier / credit-note stock and
  FIFO cost reversal are still a code gap. Provisional work estimate: **4–8 h
  coding + 1–2 h synthetic acceptance** after reviewing its return contract.
- Backup remains partial at exact Storage owner/custom-metadata parity and the
  integrated runnable restore. Local Docker is unavailable; the blocker is in
  `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`. Do not target hosted QA or production.

## New implementation checkpoint — Walk-in and VIP vehicle inspection — 2026-11-27

- Added the missing connection from existing Walk-in/VIP reception and live
  service work to the vehicle inspection record for the original order. It
  uses the existing photo/signature and approval lifecycle; it creates no
  duplicate booking or invoice.
- The isolated QA migration is hosted as `20261127165114`. Readback shows the
  typed inspection columns and before/start/after/completion guards in place;
  QA still has zero business orders and zero Walk-in inspection records. No
  authenticated business operation or physical capture was performed.
- Evidence: local PGlite/database integration **144/144**, focused Flutter
  inspection/service-work suite **20/20**, analyzer and `git diff --check`
  clean. This proves the synthetic local contract, not live UI acceptance.
- New coding remainder for this bounded slice: **0 h**. Grouped authenticated
  QA and device acceptance: approximately **1–2 h**, plus the separately
  listed printer checks. Whole-module percentages and the aggregate coding
  estimate remain unscored where the status file says they were not re-audited.
- Production, real payments, campaign dispatch, mobile release and external
  providers were untouched. See the unified acceptance plan for the required
  owner/employee and physical-device steps.

## New stage — owner service-delay and complaint patterns — 2026-11-27

- Added the owner-only equal-period service trends (actual booked starts and
  complaint rates per completed service), sample threshold/suppression, and
  non-personal operational recommendations. The free assistant now presents
  these in Arabic/English. It performs no financial, price, payroll, discount,
  permission or campaign action; unsupported high-impact requests remain
  unavailable.
- Rechecked the current quality override and Walk-in implementation and
  integration coverage; no additional code change was needed. The override
  keeps inspection and step status failed, excludes safety steps, and requires
  the separate branch permission; typed Walk-in uses the same checklist
  snapshot path.
- QA migration hosted as `20261127160450`; owner assistant Edge Function
  deployed as version 28 with JWT verification enabled. ACL readback passed;
  no data rows or live owner actions were created. Advisor counts stayed at
  322 private RLS informational findings, 23 authenticated public definer
  warnings and 1 Auth password-protection warning, with no new finding for
  the function.
- Local evidence: PGlite **143/143**, full Deno **96/96**, focused Flutter
  **26/26**, focused analyzer clean. QA owner rendering still needs normal
  login and adequate comparable data; no claims of a populated chart.
- New code remaining: **0 h** for this bounded slice. Estimated acceptance:
  **1–3 h** if an approved fixture or sufficient existing QA records are
  available. Whole-module percentages and total project hours remain
  not re-estimated; use `docs/IMPLEMENTATION_STATUS.md` for the current
  classification and `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md` for grouped
  tests.

## Previous implementation update — quality overrides and Walk-in linkage — 2026-11-27

- The service-quality override is now complete as a bounded, auditable path: an active owner or branch-scoped manager with explicit `service_quality_override` may record a reasoned override for failed non-safety steps only. It binds one current-crew inspection to the exact branch, service, template and step IDs; actor name/role and server time are appended to the private override ledger and audit log. The inspection and step remain failed, and safety failures continue to block service completion. Typed Walk-in service snapshots use the same service-specific template contract as booked work.
- The QA-only migration `20261127140000_service_quality_manager_override` is hosted on isolated `sabiha-hub-qa` as `20261127135825`. Readback confirms private RLS tables have no direct role grants and public quality RPCs remain authenticated invokers. No owner/manager/worker business transaction was run; no production resource changed.
- Verification: local PGlite database integration **141/141** synthetic scenarios; focused service-quality and employee-admin Flutter suites **29/29**; targeted analyzer clean; `git diff --check` clean. The UI suite includes the override visibility/reason flow, immutable failed-state display and explicit manager permission control. Tests do not substitute for hosted owner/manager/worker acceptance.
- Supabase Security Advisor after this private ledger: **322** private RLS/no-policy informational findings, **23** authenticated public `SECURITY DEFINER` notices and **1** leaked-password-protection notice. The new ledger has no direct grants; no blanket policies/grants were added.
- Remaining for this feature slice: **0 h coding**; grouped owner/manager/worker QA acceptance about **2–3 h**. Typed Walk-in, audit identity/reason, idempotent retry, non-safety failure preservation and safety completion block are in the same acceptance set. Physical photo/signature/printer checks remain separate.
- At this checkpoint the owner-assistant review workflow was noted as a gap. The follow-up below adds a reasoned, audited deferral to its persisted workflow; edit-in-place and any business-action executor remain unavailable.
- No live campaign, real payment, production change, paid provider or official release occurred. See `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md` for the grouped quality acceptance.

### Follow-up code checkpoint — quality period comparison and evidence deferral — 2026-11-27

- Quality analytics now compare service and checklist-step pass rates across equal contiguous windows. A matched service or step is shown only when both windows have at least five checks. The UI labels changes as descriptive, not a forecast, causal result, or employee score; no employee/customer identity is exposed.
- The owner evidence-review queue now supports reasoned terminal deferral. It is guarded by the existing live-owner role check, request idempotency and expected version. Deferred evidence stays immutable; continuing requires a new proposal captured from current server evidence. It does not execute business actions.
- QA migrations: `20261127142457_owner_service_quality_period_comparison` is hosted as `20261127143409`. `20261127143623_owner_evidence_task_deferral` appears as two hosted history entries `20261127143912` and `20261127143941`; preserve both entries and do not remove history ad hoc. Schema readback shows zero evidence task rows and no invalid states; current QA quality table also has zero checks/templates, so live trend rendering remains unproven.
- Verification: local PGlite/database suite **142/142**, focused owner-evidence/quality-pattern/service-quality/employee-admin Flutter suites **38/38**, targeted analyzer, `node --check` and `git diff --check` clean. QA Security Advisor remains at 322 private RLS/no-policy INFO, 23 authenticated public SECURITY DEFINER warnings and 1 leaked-password warning; no new finding was introduced.
- Remaining for these bounded code slices: **0 h code**; approximately **3–4 h** grouped authenticated QA acceptance for owner/manager/worker quality snapshots/override, two-period trend samples and owner evidence deferral. No hosted owner login or QA business entry was created. Whole-project percentages/hours were not rescored; see `docs/IMPLEMENTATION_STATUS.md`.
- Next verified gap: the quality system still lacks recurring-delay/complaint-specific trend analysis and corrective-action recommendations; the evidence suggestion flow still lacks an edit-in-place feature and any action executor (none should run without separate permissioned design). Do not call these completed by the current pass-rate comparison/deferral work.

## Offline-profile loyalty — code implemented locally; migration applied to isolated QA

- Added local migration `20261127101117_offline_loyalty_signed_redemption_approval.sql`.
  The existing post-collection earning path requires completed service and a
  confirmed full collection; its idempotent service-order ledger was not
  rebuilt or re-enabled on any branch.
- No-app redemption now requires the customer to review the exact points,
  discount and original-invoice total, explicitly accept and electronically
  sign. The cashier records an independent source invoice from that same
  offline wallet plus a vehicle/identity check and a non-sensitive note. The
  UI explicitly says that phone or signature alone does not prove wallet
  ownership.
- A different active manager must approve by PIN with explicit owner-granted
  `loyalty_redemption_approval` permission and current branch access. The
  Manager role alone grants nothing, the cashier cannot self-approve, PIN
  failures are throttled/audited, and manager authority is rechecked when the
  invoice is issued. Approval cannot be edited and is consumed once by that
  exact invoice. Former cashier-verbal approval is blocked for offline wallets.
- The existing later account claim still requires owner-reviewed continuity
  plus separate points-read consent. No SMS or phone-only account link was
  added. The migration is applied to isolated QA as hosted version
  `20261127110626`; readback confirms closed RLS tables, no direct role grants,
  zero consent/approval rows, authenticated consent wrapper and service-role-
  only approval wrapper. No branch policy, account, wallet, payment or
  production resource was changed. Security Advisor now has 320 private RLS/no-
  policy informational findings (318 before; these two tables are intentionally
  closed), 23 authenticated public definer warnings and one leaked-password
  warning.
- Local evidence: PGlite/database **140/140**, full Flutter suite **1121 passed,
  13 skipped**, focused consent/owner-policy/permission Flutter tests **31/31**,
  focused analyzer clean, cashier-pin Edge type-check clean, ClamAV bridge
  tests **4/4** with mocked scanner behavior. Two stale UI tests were updated
  to cover the signed-manager route and isolate public shop navigation.
  Hosted business-transaction acceptance remains pending. Remaining estimate
  for this slice: **0 h code + 2–4 h** owner-led isolated-QA acceptance.
  Whole-project estimates are not derived from this one slice.

## Recruitment CV malware scanning — code complete; external scanner setup pending

- Added opt-in owner-triggered scanning for private recruitment PDFs. The Edge
  function verifies the owner JWT, CV path/hash/size/PDF framing, sends bytes
  only after an explicit confirmation to a pinned HTTPS scanner, and writes an
  append-only/idempotent ClamAV result through a service-only RPC. Infected
  files cannot be downloaded; missing/outdated scanner configuration never
  marks a file clean.
- Added an optional free self-hosted ClamAV bridge. It binds to loopback, feeds
  bytes to `clamscan` via stdin, checks database freshness, and does not log or
  persist applicant content. The developer environment has no ClamAV/Docker;
  scanner secrets remain unset.
- QA-only migration `20261127092732_recruitment_cv_malware_scan` is installed
  as hosted version `20261127094516`; `recruitment-cv` QA Edge version **4** is
  deployed. QA contains zero CV rows and zero scan events. No file was
  transmitted and no production resource changed.
- Checks at that historical CV checkpoint: database integration **139/139**, recruitment UI **10/10**, Edge and
  bridge contracts **13/13**, full Deno suite **97/97**, targeted Flutter
  analysis clean. All are local
  synthetic/mocked checks; actual authenticated owner scan is not yet proven.
- CV scanner code remaining: **0 h**. Owner-controlled scanner/TLS setup is
  estimated at **2–6 h**; grouped synthetic QA acceptance at **1–2 h**. The
  previous broad project-hour band is retired as a current estimate because
  there has not been a fresh line-item audit of every original requirement.
  Current unit evidence and outstanding acceptance steps are in
  `docs/IMPLEMENTATION_STATUS.md` and `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`.
- The no-app loyalty coding estimate in this earlier CV note is superseded by
  the current local implementation above. Keep redemption disabled per branch
  until the new migration and owner-led QA acceptance are complete.
- Next: if the owner elects to enable CV scanning, approve a ClamAV HTTPS
  endpoint/token, install the self-hosted scanner/TLS proxy, and set the three
  QA-only secrets. Otherwise keep scans disabled and use the existing private,
  unscanned quarantine behavior. Do not send real applicant files for first
  acceptance.

## Owner AI/finance branch authorization — 2026-11-27

The transaction-review decision path now requires an authenticated current
owner and an active accessible branch, matching the existing case-list gate.
QA-only migration `20261127084330_owner_financial_review_active_branch_decision`
is installed on `aspijgoujajgyfgvdcav`; function readback confirms fixed
`search_path=pg_catalog`, authenticated execution only, and denial to `anon`
and `service_role`. Local migration replay passed **138/138** database
scenarios; owner finance/cash-flow/What-if, HR/payroll, and recruitment Flutter
selection passed **41/41**. The branch-disabled rejection leaves no audit row;
reactivation permits exactly one decision in synthetic local coverage.

No authenticated owner decision, populated-data forecast review, business-row
write, production change, real payment, campaign send, or release occurred.
The final acceptance plan now includes the branch-state check. Marketing
campaign persistence/provider settings remain acceptance items there; no
marketing review or dispatch was repeated. Programming and operational
acceptance estimates remain unchanged because this security-boundary fix does
not complete a full module.

## Internal customer mobile QA builds — 2026-11-27

Prepared QA-only Android and iOS artifacts under
`outputs/internal-qa-2026-11-27/` using the isolated QA defines. The Android
debug APK is ready for authorized device installation. The iOS Simulator build
launched successfully on the available iPhone 16 / iOS 18.6 simulator; the
separate arm64 iPhoneOS bundle was built unsigned and needs the organization's
Apple signing identity/profile before physical iPhone installation. No app
store/TestFlight upload, production edit, real payment, or live campaign
occurred. Customer/booking/loyalty/offers/invoice/receipt automated selection
passed **160/160** locally; marketing/inbox, assistant, HR/payroll, inspection,
printing, and branch-localization Flutter selection passed **101/101**.
Checksums and install notes are in the output
folder and QA acceptance plan. Whole customer-app percentage remains
unscored; 76% is still only the invoice/return-display subscore. Broad
engineering/integration (9–89 h) and acceptance (43–99 h) estimates remain
provisional pending full module audit and authenticated/device acceptance.
The latest Deno Edge contract suite was run from its temporary local install
and passed **89/89** with mocked HTTP and synthetic fixtures; no live provider,
campaign dispatch, or hosted customer record was contacted.

## Newest implementation — one-time cashier PIN rotation and scoped function hardening

Reviewed the exposed QA cashier PIN recovery RPC against the approved one-time
PIN handling rule. The old path could decrypt a current worker PIN after an
owner setting and fresh MFA. QA migrations `20261127061646` and
`20261127062117` retire that path, keep only the salted verifier on rotation,
and clear legacy encrypted copies without changing active PIN hashes or
sessions. The owner UI and `cashier-pin` Edge function no longer offer reveal;
PIN issue/reset requires fresh owner TOTP MFA, returns the generated value
once, and does not use SMS. Both Edge handlers now accept only the `totp` AMR
method, not generic `otp` (which may represent email/SMS one-time codes). QA
Edge `cashier-pin` version **12** is active with JWT verification enabled. The
paired-terminal owner action Edge function is QA version **5**; its existing
`verify_jwt=false` pairing entry remains protected by one-use pairing code
validation plus in-body Auth/owner checks.

Hosted QA readback: reveal RPC is SECURITY INVOKER, execution denied to both
authenticated and anon, its body is reset-only, encrypted copies **0**, active
PIN records **2**. Security Advisor authenticated public SECURITY DEFINER
warnings are now **23** (24 before this targeted change). No PIN was issued,
reset, or used to log in; the existing active PIN records and hashes were
preserved. Local PGlite **138/138**, employee-admin Flutter **15/15**, focused
analysis clean, and `git diff --check` clean. No authenticated owner/cashier QA
session, production edit, payment, or campaign operation occurred.

Additional individual warning review: `get_public_customer_coupons()` is a
fixed-search-path definer because the coupon table is RLS-protected with an
owner-only policy. Its output is limited to active, current, public coupon
fields and filters customer-targeted coupons against `auth.uid()`. Changing it
to invoker or granting broad table access would break customer visibility or
weaken isolation; it remains one of the 23 findings to monitor, not a bulk
revocation candidate.

Two transaction/account findings were also read from hosted definitions:
booking-discount approval binds the cashier PIN session, branch, original
invoice terms and independent manager PIN; marketing-open matches the target
recipient to `auth.uid()` and writes the open event once. Both have fixed
`pg_catalog` search paths and no unsafe path was established, so no change was
made.

## Previous implementation — scoped Supabase function hardening

Two migrations were applied only to isolated QA `sabiha-hub-qa`
(`aspijgoujajgyfgvdcav`), as hosted versions `20261127054215` and
`20261127055147`. Production was untouched. The public shift-total RPC and nine
thin cashier/owner/HR delegators now run as invokers, while their existing
fixed-search-path private helpers keep explicit branch, owner, finance or
self-access checks. Public access remains authenticated-only; anon is denied.
No general RLS policy was added.

Verification: PGlite migration/integration **138/138**; hosted QA readback
confirms ten public wrappers are invokers/authenticated-only. Security Advisor
authenticated public SECURITY DEFINER warnings fell **34 → 24**. Remaining:
23 sensitive functions still require individual review, 317 private-schema RLS
INFO findings, and the QA leaked-password-protection setting remains disabled.
A read-only ACL aggregate found no direct anon/authenticated read/write grants
on the 307 private RLS/no-policy tables. No live owner/cashier Auth JWT test was
performed. Module percentages and the canonical **9–89 h** programming plus
**43–99 h** acceptance estimate stay unchanged because this does not finish a
business module.

Next: run the grouped authenticated QA acceptance with existing owner/cashier
accounts; have the QA owner review leaked-password protection; continue
one-by-one review of the remaining 23 function warnings, changing only a
verified unsafe path. Do not change production or create blanket policies.

## Newest implementation — branch-scoped service and offer administration

Owner service/offer management now loads and saves against the selected branch
instead of always using the default branch. Its guarded migration
`20261127050000_owner_branch_scoped_service_promotions.sql` is installed only
on isolated `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) as hosted version
`20261127050653`. QA readback confirms authenticated invoker wrappers, no anon
execution and private owner-checked implementations. No business rows were
written, and production was not changed. The UI source is local only; do not
claim an authenticated owner-screen acceptance until the approved QA owner
session reviews branch switching and saving.

Synthetic evidence: database integration **135/135**, owner offer UI **6/6**,
owner coupon UI **4/4**, owner campaign UI **16/16**, focused analyzer clean,
and `git diff --check` clean.
The broad project estimate remains **9–89 h** programming/integration plus
**43–99 h** authenticated/device/provider acceptance (**52–188 h** combined);
these bounded changes did not justify reducing it. Whole-module scores for
marketing, notifications, AI, HR/payroll, printing/inspection and multi-branch
remain unscored in this checkpoint rather than inferred from one subflow.

Marketing/multi-branch follow-up: a branch-targeted campaign can now link only
an offer from that same branch. The owner picker filters offers to the selected
branch and the database trigger rechecks on insert/update. Global audience
semantics are preserved. Migration
`20261127051000_owner_campaign_offer_branch_guard.sql` is installed only on QA
as hosted version `20261127051813`; the trigger has no direct API execute grant.
A read-only consistency check found no existing branch-targeted mismatches; the
pre-existing non-branch campaign with an offer was preserved. No campaign or
notification was sent. UI source remains local until owner preview acceptance.

Completed the per-service booking return interface in cashier, invoice, owner,
manager and customer views. The cashier action is driven by server permission,
shows service-level financial/loyalty/commission/inventory details, requires a
reason, performs a quote-before-confirm sequence, and requires physical
clearance for active work. Owner/customer invoice views display the separate
return history while preserving the original invoice snapshot. Card refunds and
official tax-credit documents remain disabled/unclaimed.

Applied `20261127031000_cashier_service_return_workflow.sql` to isolated QA
`sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) as migration `20261127032251` only.
Readback confirms invoker public read wrappers, no anon execution and a private
permission gate that is not directly executable. No business rows, payments,
PINs or shifts were created; production was not touched.

Verification: local PGlite **133/133**; focused cashier return/invoice tests
**33/33**; invoice page **6/6**; customer invoice display **4/4**; offline
history **18/18**; invoice auth replay **4/4**; targeted analyzer clean. These
are synthetic/local checks, not authenticated hosted acceptance or printer
output.

The customer return-history details and the intermediate partial-return report
reconciliation are now covered by the latest checkpoint in
`docs/IMPLEMENTATION_STATUS.md`; older statements that this UI is not wired are
historical and superseded. Owner coupon branch selection remains local-only;
the separate service/offer branch RPC is on QA, while the UI stays local pending
authenticated visual review.

Current shared planning baseline: scoped readiness is POS **87%**, booking
integration **92%**, customer invoice/return display **76%**, loyalty **77%**,
and booking commissions **82%**. Project-wide remaining work is estimated at
**9–89 h** programming/integration plus **43–99 h** authenticated, device and
provider acceptance (**52–188 h** combined). These broad ranges are approximate;
they are not launch-readiness scores. Other modules have not been re-estimated
in this checkpoint because the older per-module figures conflict with later
work and are not supported by one consistent current audit. Do not treat those
dated figures as current. QA transaction/role acceptance and physical printing
remain pending; no production changes or real payments occurred.

# Latest continuation — original booking invoice tax terms, PIN discount, and commission — 2026-11-26

Implemented original booking invoice terms rather than creating a cashier draft:
new app-booking invoices freeze branch/service catalog prices and only an
owner-reviewed tax configuration. Unreviewed or changed terms fail closed;
customers must accept an exact changed quote through their authenticated
account. Cashier discount approvals bind to the original `BOOKING-*` invoice,
branch, cashier, manager, amount/mode, reason and quote hash, are single-use,
and write an audit record. Existing cash installments still settle that same
invoice.

The canonical booking invoice now contributes a service commission based on
the reviewed pre-discount, before-tax quote and configured worker/service rate;
earning occurs only after authorized service completion. Unknown tax basis is
held for owner review, not estimated. Owner payouts, payroll line items, and
employee completed-service activity include the canonical commission while
avoiding the legacy invoice-total duplicate.

Applied only to isolated QA `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`):
`20261126200000_customer_booking_invoice_reviewed_terms` and
`20261126210000_customer_booking_service_commissions`. Compact readback confirms
authenticated-only wrapper grants, no anon execution, private approval/command/
hold tables under RLS with no direct policies, the commission FK to canonical
orders, and zero operational rows in the new ledgers. No production database,
real payment, or live QA sale was used.

Local evidence: PGlite integration **131/131**, focused Flutter tests **55/55**,
targeted analysis clean. Estimated programming readiness: POS 82%, booking
workflow 82%, customer app 70%, employee/payroll integration 72%. Engineering/
integration estimate **13–97 h** and authenticated/device acceptance **43–99 h**
(about **56–196 h** total); this only updates the affected slices.

Still unimplemented: adding a new service line to the same booked invoice while
coordinating work/material/commission lifecycle; monetary loyalty redemption on
that invoice and its partial-return/cancellation reversal. Do not claim these as
acceptance-only. Do not change or infer tax configuration to unblock them. See
`docs/IMPLEMENTATION_STATUS.md` and `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`.

## Latest continuation — QA refund-proof RLS hardening (2026-11-26)

Reviewed every access path to `private.product_fulfillment_refund_proofs`.
Only the branch/permission-checked canonical refund RPC writes the proof, and
two fixed-path definer triggers consume it inside the same transaction. Direct
table ACLs were already revoked from API roles. Added migration
`20261126110000_product_fulfillment_refund_proof_rls.sql` and applied it only
to isolated QA as hosted version `20261126073523`. RLS is enabled without
FORCE and with zero policies; anon, authenticated and service_role have no
direct table read/write rights. QA readback confirms the checked RPC/triggers
remain intact and there are zero proof rows. Production was not accessed.

Local PGlite full migration replay/integration passed **125/125**, including
direct authenticated read/write denial and the existing permitted product
cash refund, restock, audit and exact retry still working. Security Advisor no
longer reports this table as disabled-RLS; it adds one expected INFO
policy-free-RLS finding (301→302). The separate 27 authenticated definer
warnings and one Auth leaked-password-protection warning remain. No authenticated
QA refund was executed; that needs an existing cashier session and an eligible
QA order/shift.

The cashier still reuses the customer booking's original booking/order/invoice
for queue/start/cash-only settlement; the remaining add-on service, discount
approval, loyalty, partial/mixed/card tender, inventory, commission and loyalty
posting/reversal integration is **not implemented by this RLS fix**. Keep POS
77% / booking 76% and estimates at 31–111 engineering/integration hours plus
43–99 acceptance hours (74–210 combined) until those changes are implemented
and tested. The next development focus is a separately reviewed atomic
existing-invoice adoption path; tax classifications must remain fail-closed.

## Latest checkpoint — owner profit assessment security boundary — 2026-11-26

- Hardened the owner profit assessment endpoint: the public RPC now runs as
  `SECURITY INVOKER`, then calls a private fixed-search-path definer gate that
  requires a live owner session before reaching the existing aggregation.
  Authenticated cannot call the aggregation directly; `anon` cannot call the
  public endpoint or the gate. A manager's independent financial-report grant
  does not grant owner-only profit access.
- Applied migration
  `20261126061201_owner_finance_profit_assessment_invoker_wrapper.sql` only to
  active QA `aspijgoujajgyfgvdcav`, recorded as hosted version `20261126061325`.
  QA ACL/function readback passed. Security Advisor authenticated definer
  warnings decreased **28→27**; the remaining Auth warning and 301 informational
  private-table findings are unchanged and require individual review.
- Local synthetic PGlite integration **121/121**. Owner success and non-owner,
  customer, and anonymous denial are covered. Existing profile/function checks
  also verify private aggregator denial. Hosted owner/non-owner screen
  acceptance remains pending. No hosted financial rows, production changes,
  payments, or campaigns.
- Finance/reporting code estimate: **77%→78%**. Current planning estimate is
  **77–212 h** (**34–113 h engineering/integration; 43–99 h acceptance**),
  reducing 1–2 engineering hours for this change only.

## Prior checkpoint — stopped recurring-expense coverage — 2026-11-26

- Fixed a false blocker in `owner_finance_profit_assessment()`: future audited
  `void` rows from an intentionally stopped recurring-expense series now count
  as existing occurrences; an occurrence never created still blocks complete
  coverage.
- Added the forward-only source migration
  `supabase/migrations/20261126055427_owner_recurring_expense_voided_occurrence_coverage.sql`.
  Isolated QA `aspijgoujajgyfgvdcav` recorded it as hosted migration
  `20261126055601_owner_recurring_expense_voided_occurrence_coverage`. Readback
  verified the new predicate, retained definer mode and `pg_catalog` search path,
  authenticated owner-gated public access, anon denial, and no direct
  authenticated access to the private function. Production was not selected.
- Post-migration Security Advisor totals did not change: 28 authenticated
  definer warnings, one Auth leaked-password-protection warning and 301 private
  RLS/no-policy informational findings. No blanket ACL/RLS change was made.
- Synthetic PGlite database integration passed **121/121**, including the
  stopped-series/paid-history case, idempotent retry and role-denial assertions.
  No QA business rows were created or changed. Authenticated owner-screen
  verification remains in `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`.
- Owner finance assessment code estimate: **76%→77%**. Remaining estimate:
  **78–214 h total** (**35–115 h engineering/integration; 43–99 h acceptance**),
  reflecting only 1–2 engineering hours for this bounded fix. No real payment,
  production change, or campaign send occurred.

# Latest checkpoint — selected-branch owner evidence — 2026-11-26

- Replaced the default-only employee service evidence panel with selected-active
  branch scope shared by the owner report and free assistant. Both report RPCs
  validate returned branch/scope metadata; a branch change clears old data and
  drops stale responses. Employee visibility follows `staff_branch_access`.
- Added `20261126033908_owner_employee_evidence_branch_scope.sql` and
  `20261126035200_owner_employee_evidence_invoker_wrapper.sql`. Both are
  installed only on isolated QA `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) as
  hosted versions `20261126035112` and `20261126035339`. QA readback confirms
  authenticated-only public access, anon denial, no direct authenticated access
  to the private aggregate, and a guarded owner-only private boundary. The
  legacy default-branch API response retains its `active_default_branch` scope
  value while its public wrapper now uses `SECURITY INVOKER`.
- Local evidence: PGlite migration/integration **121/121**; owner evidence UI
  **5/5**; free owner assistant **24/24**; targeted `dart analyze` clean. Tests
  use synthetic fixtures and verify branch assignment exclusion plus staff and
  anon denial. No hosted business rows were created. A normal authenticated QA
  owner branch-switch check is still pending.
- QA Security Advisor: authenticated exposed `SECURITY DEFINER` warnings
  decreased **29→28**; the two employee-evidence RPCs are absent. The remaining
  28 definer warnings require individual review; Auth leaked-password protection
  remains disabled; 301 informational private-table RLS/no-policy findings need
  schema-exposure/grant classification. No broad privilege changes were made.
- Software estimate for this slice: owner reporting **76%→77%**, multi-branch
  **76%→78%**; all other unit percentages unchanged. Latest project planning
  range moves **88–225 h→84–223 h**: **41–124 h** software/data integration and
  **43–99 h** acceptance. This removes 2–4 engineering hours only; acceptance
  effort is unchanged.
- Immediate next step on return: use the existing authenticated QA owner and
  employee sessions to check branch-to-branch owner evidence visibility. Do not
  seed branch records through privileged SQL. Continue next with a separate
  unfinished code gap; do not repeat cart persistence or customer lifecycle
  analysis. Production, sales, real payments and campaign sends were untouched.

## Latest new module slice — owner customer lifecycle analytics — 2026-11-26

- Added branch-scoped recency segments to the free owner assistant using latest
  completed bookings as of the selected end date. Counts are aggregate only;
  no identities are returned. All buckets are withheld if the total sample is
  under 20 or any nonzero bucket is below 20, preventing subtraction-based
  disclosure. Recency is not marketing consent and does not dispatch campaigns.
- Hosted QA only: migration `20261126032355_owner_customer_lifecycle_segments`
  is present, and `owner-evidence-advisor` v27 is active with JWT verification.
  Direct access to the private helper is denied to anon/authenticated/service
  role; the exposed owner RPC is authenticated-only and checks owner/branch.
  Production was not touched; no business rows, sale, payment or campaign were
  created.
- Local evidence: PGlite DB/migration integration **120/120**, Deno owner
  assistant **28/28**, Flutter owner-assistant **24/24**, targeted analyzer and
  Deno type check passed. This is not authenticated
  owner-screen acceptance. The existing QA owner must verify Arabic/English,
  branch scope and suppression on available sample sizes; employee denial must
  also be confirmed. See `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`.
- Planning update for the delivered work only: **86–223 h** total remain
  (**43–124 h** software/data integration, **43–99 h** operational acceptance).
  AI moves to **68%**, marketing analytics support to **65%**; other module
  completion values are unchanged.

## Latest cashier/multi-branch safeguard — 2026-11-25

- Cashier shift reload now clears prior branch shift rows while the new branch
  is loading. The response is staged and discarded if a newer refresh, branch
  selection, or actor supersedes it. The screen filters each row against the
  selected branch before rendering actions.
- Local verification: branch isolation plus shift close/format tests **7/7**;
  targeted analysis and diff check pass. No Supabase requests were made to a
  hosted project, and no shift/payment was created or closed.
- Keep POS **76% / 17–31 h**, bookings **75% / 4–11 h**, and multi-branch
  isolation **76% / 8–19 h** unchanged; combined estimate remains **110–252 h**.
  Next acceptance needs authenticated QA cashier/owner sessions to switch
  branches, verify the displayed shift actions and close reconciliation, then
  compare owner reports. Do not seed records with privileged SQL.

## Latest local-only employee/payroll safeguard — 2026-11-25

- Payroll, completed-work, and branch-shift reads now discard stale responses
  when a newer request, employee/branch selection, or actor identity supersedes
  them. Switching the owner-selected employee/branch clears the previous
  employee/branch snapshot immediately.
- Employee compensation, attendance hours, and ratings show unavailable when
  their source values are malformed or non-finite; they are not presented as
  confirmed zero amounts or scores.
- Local evidence: `test/hr_payroll_test.dart` **11/11** and
  `test/employee_dashboard_test.dart` **8/8**; targeted analysis and diff check
  pass. No hosted QA records were created or changed. Do not count this as
  authenticated payroll/commission acceptance.
- Next operational acceptance stays in the unified plan: owner and employee
  sessions with synthetic payroll/attendance data, reconcile one payroll and
  commission across branches, then verify cross-branch denial. No new account
  or seeded privileged data is needed for this code change.

## Customer product checkout durable restart recovery — 2026-11-25

- Completed the durable recovery gap for the legacy customer product shop. The
  device stores only the request UUID; the exact frozen RPC/payload and status
  are held in the customer-owned private server retry record. On restart and
  reauthentication, the app restores an unresolved draft or shows a committed
  order summary. It locks cart/coupon/note/payment-preference edits while
  unresolved and requires acknowledgement of a saved summary before a new
  order. The summary does not assert payment collection or receipt issuance.
- Customer ownership is preserved across account changes: personal visible
  state is cleared, the original account alone can resume its request, and a
  prior account's result is never shown to another customer. Guest cart contents
  survive first sign-in. The newer fulfillment checkout continues to use its
  separate durable recovery path.
- Customer cancellation in the delivery/order tracker now requires an explicit
  confirmation and clarifies that cancelling fulfillment does not itself
  refund a payment. The existing server transition, account ownership and
  refund authorization rules were not changed.
- Added migration
  `supabase/migrations/20261125093554_customer_store_durable_checkout_recovery.sql`.
  Applied only to isolated QA project `aspijgoujajgyfgvdcav` as hosted version
  `20261125093554_customer_store_durable_checkout_recovery`. Focused QA readback
  confirmed the retry record and order/payment tables are empty and that the
  private recovery boundary remains in place. No real checkout, payment,
  production change, or deployment occurred.
- Verification: local DB integration/migration replay **112/112**; Flutter
  checkout uncertainty tests **14/14**; customer order/receipt/loyalty/offer
  regression suites **14/14**; delivery/cancellation UI suite **7/7**;
  targeted Dart analyzer and `git diff --check` clean. This is schema/code
  proof, not authenticated customer workflow
  acceptance.
- Current estimate is **110–252 h** total (**67–153 h** implementation
  and integration preparation, **43–99 h** acceptance). The customer-app code
  estimate moves from **63% to 64%** and its remaining engineering estimate
  from **21–47 h to 20–46 h** for this completed slice; the authenticated
  purchase/loyalty journey remains incomplete. QA acceptance still needs a normal synthetic
  customer session, approved lost-response/restart exercise, and account-switch
  isolation check. Do not create business data through privileged SQL.

## Owner loyalty and staffing review — local code checkpoint — 2026-11-25

- Loyalty runtime controls now restore their switches to the server's actual
  persisted branch state after a rejected activation; they cannot look enabled
  when the server retained the old disabled state.
- The free owner assistant now exposes the guarded staffing recommendation for
  its selected branch and date range: configured service demand vs scheduled
  future shifts or recorded attendance. It displays shortage/surplus windows
  and branch-local timestamps, labels gap signs, and says sampling is at booking
  starts only. It rejects periods over the RPC limit, validates the response,
  discards stale branch/identity/date results, and remains read-only.
- Local proof: loyalty policy tests **14/14**, owner assistant tests **22/22**,
  campaign tests **14/14**, targeted analyzer and `git diff --check` passed.
  Campaign preview rejects malformed aggregate counts and drops a response if
  the owner changes the audience while the read is in flight. No database
  or QA business rows changed, no campaign was sent, and production was not
  touched.
- At that prior checkpoint, the reconciled estimate was **111–253 h** (**68–154 h** software/data
  integration preparation plus **43–99 h** acceptance). The repeated
  **116–258 h** checkpoint was a +5 h-per-boundary copy error in its software
  subtotal, with no corresponding scope change; the consolidated estimate
  includes a **4–9 h** cross-unit integration allowance above the unit-row sum.
- Acceptance still needed: authenticated owner QA rendering with populated
  bookings/shifts, plus owner review of loyalty prerequisites and normal
  customer/cashier flow. Keep the prior planning estimate until a larger
  implementation stage is completed; code tests do not establish Staging or
  device acceptance.

## Customer store delivery-to-inventory bridge — 2026-11-25

- Migration `20261125083721_customer_fulfillment_fifo_cogs.sql` connects
  customer product delivery to the branch inventory ledger and FIFO COGS. The
  order's stock is already reserved at checkout, so delivery does not decrement
  it again. The owner cost report includes delivered customer orders; restocking
  refunds reverse their exact FIFO allocations.
- Proof: PGlite integration **111/111** (delivery, idempotency, owner COGS
  reconciliation and refund reversal); inventory UI **11/11**; targeted Dart
  analysis/format and `git diff --check` clean. Customer offers now tolerate an
  unavailable legacy points read without suppressing the screen or fabricating
  a zero balance (**3/3** parser cases). QA-only DDL was applied as hosted
  version `20261125083721`; readback confirms trigger, FIFO/report definitions,
  unique index and closed direct-access grants. No test sale/payment or QA
  business row was created; production untouched. No authenticated customer/
  cashier order acceptance is claimed.
- Next coding priority: loyalty in the customer product-purchase journey, then
  marketing/owner assistant gaps. Keep QA authorization/device checks separate.

## Customer order integrity checkpoint — 2026-11-25

- Customer product-order amount summaries now reject non-finite/overflowing
  monetary values, fractional units and amounts outside exact cent precision.
  The display still explicitly treats server coupon/checkout calculation as the
  authority; no client-side quote is used to authorize a purchase.
- Focused customer-order, shift, LAN-print and payroll-export suites passed
  **23/23**; targeted analysis and `git diff --check` passed. No schema or
  business records changed, and QA/production were not written.
- No completion percentage changed: code-level rendering safeguards do not
  establish authenticated checkout, loyalty, cross-module or device acceptance.

## POS and print safety checkpoint — 2026-11-25

- Counted cash vs expected till cash is compared at cent precision; fractional
  binary-float noise no longer creates a variance reason prompt. Values outside
  exact minor-unit arithmetic fail closed.
- LAN bridge input rejects every ASCII control character in document names and
  printer identifiers. Long document names are truncated by Unicode code point
  without splitting emoji or other surrogate pairs. Uncertain submissions are
  still never retried automatically.
- Local evidence: focused Flutter tests **16/16**, analyzer clean, and diff
  whitespace check clean. No schema or business data changed; QA sale, refund,
  payroll, shift, and physical printer acceptance remain pending. Production was
  not touched.

## Latest checkpoint — QA migrations and cashier/payroll/printing controls — 2026-11-25

- Applied the partial purchase receipt migration to isolated QA `sabiha-hub-qa`
  (`aspijgoujajgyfgvdcav`) as hosted version `20261125073521`, plus covering
  indexes as `20261125073723`. RLS/ACL readback confirms anon is denied, the
  authenticated receipt route remains guarded and branch-scoped, and both new
  receipt tables remain empty. No purchases, stock movements, sales or payments
  were written. Advisor check shows no receipt-table security finding or
  unindexed foreign key; unused-index notices are expected for empty tables.
- Migration-name comparison found only empty placeholder files or source/hosted
  name aliases with the expected objects present; no non-empty pending DDL was
  identified. Existing migration history was preserved. Production untouched.
- New local controls: cashier shift close validates a finite counted cash amount,
  limits precision to cents and requires a short explanation for any variance;
  payroll displays no missing payout-ledger values as zero or inferred balance;
  payroll now exports an Excel workbook with summary, branch allocation and
  commission sheets while suppressing owner audit reasons in employee exports;
  LAN print rejects blank/control-character job names before sending.
- Evidence: database/PGlite integration **111/111**; focused cashier/shift,
  payroll PDF/XLSX and printer suites **48/48**; analysis and
  `git diff --check` passed. Live cashier/owner/authenticated
  receipt acceptance and physical printer output are still pending; no QA sale,
  payment or shift closure was performed.
- Changed this increment: `lib/cashier_shifts.dart`, `lib/hr_payroll.dart`,
  `lib/hr_payroll_export.dart`, `lib/lan_printer_bridge.dart`, the focused
  cashier/payroll/printing tests, `docs/IMPLEMENTATION_STATUS.md`,
  `docs/STAGING.md`, and the integrated QA acceptance plan. Continue with the
  next code gap in the active unit list; do not repeat receipt-history work. Keep tax review and user/device
  acceptance separate. Production and release remain unchanged.

## Latest continuation — recruitment CV endpoint on QA — 2026-11-25

- Implemented path had not been deployed; the isolated QA project now runs
  `recruitment-cv` version 1. Its `verify_jwt=false` config is intentional:
  applicant upload requires the one-time 256-bit capability hash, while the
  download route validates an authenticated owner session in the handler. A
  config comment preserves this rationale against accidental hardening that
  would break the supported applicant upload.
- QA proof: endpoint active and `verify_jwt=false`; private quarantine bucket,
  2 MiB PDF limit, no storage object policies for the bucket, zero objects;
  missing-capability upload rejected **403** and owner download without a
  session rejected **401**. No applicant or CV was created. Local Deno contract
  tests **5/5** passed. Successful upload/retrieval with a synthetic applicant
  and normal owner session remains acceptance work; virus scanning is not
  implemented and all uploaded PDFs are labeled unscanned.
- Modified: `supabase/config.toml`, `docs/IMPLEMENTATION_STATUS.md`,
  `docs/STAGING.md`, `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`, and this file.
  No database migration was applied. Production was not accessed.
- The module estimates are unchanged; a QA deploy and negative authorization
  probes do not establish end-to-end recruitment acceptance or justify a broad
  percentage/effort reduction.

## Latest checkpoint — branch-scoped payroll commitment evidence — 2026-11-25

- Owner assistant now separates dated, unpaid expense records from approved
  payroll snapshots. The payroll figure is computed from branch-attributed base,
  commission and adjustments less owner-recorded payouts for that branch. It
  does not assign a due date, expose employee identities, or imply the payout
  was independently verified. Payroll with no branch allocation is excluded.
- Files: new migration
  `supabase/migrations/20261125061018_owner_payroll_cash_commitment_context.sql`;
  owner evidence Edge handler/templates/tests; Flutter assistant metric label,
  validation and UI test; database integration scenario; this handoff and
  `docs/IMPLEMENTATION_STATUS.md`, `docs/STAGING.md`.
- QA only: migration `20261125061018` applied; `owner-evidence-advisor` is v24
  with JWT enabled. Read-only checks found 0 QA payroll snapshots and 0 payout
  rows. The unauthenticated Edge check returned 401. An owner-authenticated
  output using populated QA payroll has not been proven; do that with the
  authorized owner account and approved QA payroll data. Production was not
  accessed and no business rows were written.
- Local proof: PGlite integration **111/111**, owner-assistant Flutter **18/18**,
  Deno assistant tests **26/26**, focused analysis and formatting passed.
  Broad module coverage remains AI **65%** and HR/payroll **69%**; these
  percentages measure implementation evidence, not live acceptance. Updated
  planning estimate at that checkpoint was recorded as **116–258 h**; this was
  later reconciled to the current **111–253 h** range. The earlier +5 h was not
  driven by new scope; see the current estimate-reconciliation note above.
- Next: continue from remaining source gaps in `docs/IMPLEMENTATION_STATUS.md`;
  keep the consolidated acceptance list separate, especially owner-authenticated
  payroll rendering, provider/device operations, tax review and physical print.

## Latest checkpoint — AI arithmetic and payroll gateway contract — 2026-11-25

- What-if returns unavailable when finite assumptions overflow during
  calculation. The payroll branch-allocation gateway now has no runtime throw
  default; each implementation must provide the audited operation.
- Proof: What-if tests **2/2**; HR/payroll and payroll PDF tests **12/12**;
  targeted analysis and whitespace check pass. No database or business data was
  changed. AI remains **65%** and HR/payroll **69%** pending hosted owner/data
  acceptance.
- The project estimate remains **117–259 hours**. Indicative split: **74–160 h**
  software and integration preparation; **43–99 h** authenticated/provider/device
  acceptance. These are planning ranges, not dates.

## Latest checkpoint — marketing queue failures and safe retry — 2026-11-25

- Campaign dispatch now has a guarded owner-only retry path for a failed,
  one-time run only when every recipient and device attempt is recorded as a
  transient provider rejection. Partial acceptance, any in-app delivery,
  unknown/network outcomes, permanent errors, or an already retried run block
  rescheduling. A private audit row binds the retry to its source run and
  acting owner; the campaign must remain at least five minutes in the future.
- The owner UI exposes “Schedule safe retry” only for a failed campaign and
  keeps “Send now” disabled. The public RPC is `SECURITY INVOKER`; its
  non-exposed private helper performs the live owner check. QA ACL readback:
  anon cannot execute the RPC, authenticated can reach the owner-checked
  wrapper, and retry audit rows are not readable by app roles.
- Owner run history now displays aggregate device-attempt outcomes: explicitly
  transient rejections, uncertain/network outcomes, unregistered devices and
  other provider failures. It does not return raw provider messages, device
  tokens, recipient identities or message IDs. The owner metrics wrapper was
  changed to `SECURITY INVOKER`; owner checks remain in the private helper.
- The free owner assistant now includes these selected-branch attempt
  aggregates and explains the limits: attempts are not recipients or proof of
  delivery, and uncertain outcomes are not retried automatically. QA migration
  `20261125045333_owner_ai_campaign_failure_metrics` adds them to the existing
  owner-checked RPC. Forecast calculations now fail closed on malformed weekly
  counts or invalid source-volume thresholds; What-if returns unavailable if
  arithmetic overflows. QA `owner-evidence-advisor` is version 23 with JWT
  verification enabled. No notification dispatcher or provider was called.
- QA project `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) has hosted migrations
  `20261125042641_marketing_safe_failed_retry` and
  `20261125042842_marketing_retry_invoker_wrapper`, plus
  `20261125043727_owner_campaign_failure_aggregates` and
  `20261125043832_owner_campaign_metrics_invoker_wrapper`. Readback found one
  existing campaign, zero runs, zero delivery attempts and zero retry audit
  rows; this work created no campaign or delivery and called no provider. The
  marketing dispatcher Edge Function is not deployed to QA, so hosted
  dispatch/retry cannot be exercised without an owner-approved QA failure
  fixture and sender setup. Production was not touched.
- Verification: local database integration **110/110**, campaign Flutter UI
  tests **12/12**, owner-assistant Flutter tests **18/18**, statistics tests
  **5/5**, What-if tests **2/2**, Edge contract tests **26/26**, focused Dart
  analysis and whitespace checks passed. The UI
  test verifies that device-failure categories appear in Arabic and English. The QA
  advisor no longer flags campaign-detail metrics or retry wrappers; it still
  reports the pre-existing authenticated `get_owner_campaign_performance_for_branch`
  SECURITY DEFINER RPC, which checks active owner and branch inside its private
  body. The private audit table's remaining INFO reflects the intentional
  no-policy/no-grant access boundary. Authenticated QA owner acceptance and
  provider configuration are still pending. Marketing remains estimated
  **64% / 10–23 hours**; no credit was taken for live provider acceptance.

## Latest checkpoint — marketing immediate-send guard — 2026-11-25

- Removed the owner UI action that queued a campaign for immediate dispatch and
  enforced the existing five-minute scheduling minimum in the database trigger,
  after branch-local schedule normalization. Direct writes cannot set a campaign
  to `scheduled` inside the five-minute window. Future scheduled campaigns keep
  their prior workflow.
- QA-only migration `20261125040449_marketing_minimum_schedule_guard` is hosted
  on `sabiha-hub-qa`. Readback confirmed the trigger exists, its function is not
  SECURITY DEFINER and cannot be directly executed by anon/authenticated; there
  were no currently due or near-term scheduled rows. No campaign or recipient
  rows were written; production and notification providers were untouched.
- Proof: local database suite **109/109**, campaign UI tests **11/11**, focused
  Flutter analysis and `git diff --check` clean. Staging authenticated authoring
  acceptance and actual approved notification delivery remain pending.

## Latest checkpoint — customer offers account isolation — 2026-11-25

- Customer offers, coupons, legacy loyalty points and service-visit balances
  now use identity- and request-scoped reads. On an account switch, prior
  customer values clear before reloading; a late response from an earlier
  account or earlier refresh is ignored. Public offers still load for visitors.
- Legacy points refresh through the existing customer-private Realtime
  protocol: an insert emits only `{"kind":"mixed_points_changed"}` to that
  customer's private topic; clients re-read their authorized balance. The raw
  points ledger remains unpublished and whole-table reads remain denied.
- Local proof: response-scope test **1/1**, points hint tests **3/3**, database
  integration **108/108**, focused Flutter analysis clean. Staging
  `sabiha-hub-qa` has hosted migration `20261125034856`; readback confirms the
  security-definer trigger, unpublished ledger and denied whole-table reads.
  No points row, order, payment or production data was changed.
- Still needed: accept the switch using two authenticated QA customer
  identities and observe a points event in a signed-in customer session; no
  QA points transaction was inserted for this verification. See the consolidated
  acceptance plan. Customer-app estimate remains 62% and 22–48 engineering/QA
  hours.

## Latest checkpoint — customer delivery tracking and refresh — 2026-11-25

- Customer order history and the dedicated delivery tracking screen refresh
  after changes to a fulfillment row; both ignore Realtime payload data and
  reload through RLS-scoped queries. The tracking screen's prior 20-second
  refresh remains as a fallback. Tracking status, method, amounts and actions
  are bilingual in Arabic and English.
- Added the idempotent migration
  `supabase/migrations/20261125025940_customer_fulfillment_realtime_history.sql`.
  Applied only to QA `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) as hosted version
  `20261125030222`; readback confirms publication membership, authenticated
  SELECT grant, RLS and the customer ownership policy remain enabled. No
  order/payment data was written.
- Local proof: **107/107** PGlite integration scenarios, **6/6** customer
  order presentation tests, **18/18** delivery checkout/scope tests, **5/5**
  tracking/label tests, focused analysis and diff checks passed. Hosted websocket
  delivery still needs a signed-in customer and an existing QA order status
  change; do not create another order for this check.
- Next task: continue from the incomplete units in `IMPLEMENTATION_STATUS.md`;
  group the authenticated customer Realtime acceptance with the owner/manager
  QA checks. No production deployment or payment was performed.

## Latest checkpoint — customer delivery order total reconciliation — 2026-11-25

- Customer order history now reads its own fulfillment row and displays pickup
  or delivery mode, zone and fee. Final total includes delivery fee once and is
  shown only when it matches the persisted fulfillment total to the cent.
- Local proof: customer order presentation **6/6**, PGlite integration
  **107/107** including own-row/foreign-row isolation, analysis and diff check
  clean. No QA order or payment was created for the total reconciliation; the
  separate Realtime publication migration is recorded in the newer checkpoint
  above. No production change.
- Next live check: the signed-in QA customer opens the existing order details
  for a previously created QA delivery order, verifies fee + coupon + saved
  total and stops before creating another order. No business data was written
  for that check.

## Latest checkpoint — branch-isolated payroll in owner finance reports — 2026-11-25

- Fixed a real reporting defect: `get_owner_finance_dashboard` previously
  summed each employee's entire approved payroll snapshot in every branch where
  that employee had access. It now uses the recorded branch base allocation,
  service-branch commissions, and signed net adjustment allocation. Unassigned
  amounts remain explicit; no monthly proration or guessed subtype allocation
  is shown. Branch-specific payroll periods crossing the requested report
  window are flagged only for branches actually associated with that payroll.
- Separated branch-paid payroll cash from the employee-wide remaining payroll
  liability in the screen and exports. A liability across all branches is no
  longer labeled as the selected branch's remaining cost; payout rows identify
  which totals are branch-paid and which remain organization-wide.
- Closed another access gap in the branch-report audit: a Manager role alone
  no longer exposes invoice, payment, till and financial-summary data from the
  admin console. The manager keeps the existing branch-scoped operational
  console; finance fields require the independent `financial_reports` grant.
  The grant still cannot cross a manager's current branch access.
- Updated the owner screen, PDF and Excel finance exports to show allocated
  base pay, branch commissions, net adjustments, allocated cost and unallocated
  cost separately. Branch report output no longer repeats the full net payroll
  snapshot or claims that unassigned bonuses/advances/deductions belong to the
  selected branch. Payout ledger entries remain separately labeled.
- Added migration
  `supabase/migrations/20261125021147_owner_finance_dashboard_branch_payroll.sql`.
  Applied to QA project `aspijgoujajgyfgvdcav` only as hosted version
  `20261125022300`. Hosted readback confirms the dashboard calls the new scoped
  summary, the private helper is not directly executable by `anon` or
  `authenticated`, and the authenticated report wrapper remains callable. The
  migration changed function definitions only; no business rows were written.
- Added `supabase/migrations/20261125023514_admin_console_manager_finance_report_permission.sql`;
  applied QA-only as hosted version `20261125023646`. Readback confirms the
  explicit permission guard, the public endpoint remains an invoker wrapper,
  anon is denied, and the old unguarded private implementation is no longer
  executable by authenticated clients.
- This closes the role-implies-finance gap found in the branch audit: Manager
  keeps its branch-scoped operational console, while invoice, payment, till and
  summary data require an independent `financial_reports` capability. Local DB
  tests cover both missing-grant denial and an explicitly granted manager
  limited to its assigned branch. Hosted readback did not use a signed-in
  Manager session; add that verification to the consolidated QA acceptance.
- Local evidence: PGlite **107/107**, including a two-branch reconciliation
  (55+7−6 and 45+13−4 equals one 110 payroll snapshot), no cross-branch period
  blocker, denial of a manager's access to the other branch report, and empty
  financial fields for a manager lacking the explicit financial permission. Owner
  finance dashboard, PDF and Excel tests **13/13**; targeted analyzer clean.
- Coverage: owner dashboard/reporting **76%**; multi-branch isolation **76%**;
  HR/payroll remains **69%**. Also connected the existing branch-aware
  product-delivery checkout (saved addresses, delivery-zone quote and pickup)
  from the main customer storefront, where it had no customer-facing entry.
  Customer-app coverage moves from **60% to 61%** for discoverability only;
  its remaining authenticated purchase/loyalty journeys are still unproven.
  Remaining whole-project engineering and integrated-QA estimate: **about
  117–259 hours**. Live owner/manager report acceptance still needs normal QA
  sessions and populated QA payroll data.
- Next: continue the broader report path audit, then customer ordering,
  marketing/notifications and AI work. Group the live branch report and customer
  delivery navigation checks with the existing QA owner/customer acceptance
  runbook. No production change, payment, campaign send, payout or release
  occurred.

### Queue retry-count correction — 2026-11-25

Fixed an actual owner health-count bug: retries had the potential to inflate
the failed print-job count. The SQL now counts distinct jobs while still
tracking the latest failed attempt. Applied to QA only (`20261125163553`) and
verified by hosted definition/ACL readback: fixed search path, authenticated
entry only, no `anon` or `service_role`. Local DB integration passes **117/117**
including a single failed job with two failed attempts; the owner summary
returns one job and omits error contents. No live queue row or owner-session
query was created on QA. Production remains unchanged. See `docs/STAGING.md`,
`docs/IMPLEMENTATION_STATUS.md`, and `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`.

### Recurring expense controls — 2026-11-25

Closed a concrete gap in recurring expenses: added a branch-local, owner-gated,
reasoned/idempotent stop for future unpaid occurrences; paid/history entries
remain unchanged, closed days fail the whole command, and the finance
commitment report stops counting voided occurrences. Repeating due dates now
track the occurrence date, and generated rows receive audit entries. QA-only
migration `20261125165649` is applied and the function/grants were read back.
Local synthetic DB integration **118/118**, finance UI tests **14/14**, targeted
analysis and diff check pass. No hosted expense row, real payment, production
change or release was made. QA owner acceptance remains pending. Current
planning estimate: **99–242 h** (**56–143** engineering/integration,
**43–99** acceptance). Continue from the recurring-series QA acceptance plan,
then review pending booking and customer-app acceptance without rebuilding
their existing code paths.

## Latest checkpoint — salary cost allocation by actual branch attendance — 2026-11-24

- The owner selected actual recorded attendance time as the default payroll
  allocation basis. Approved salary base is split across branches in proportion
  to closed punches carrying that branch. Service commission stays with its
  completed service branch. Old or incomplete punches without a branch and any
  remaining amount are shown as unallocated; profit is not confirmed while
  payroll allocation is incomplete.
- Added `supabase/migrations/20261124185900_branch_allocated_payroll_costs.sql`
  and `supabase/migrations/20261124192635_branch_payroll_unallocated_sign_guard.sql`.
  Added `supabase/migrations/20261124193253_payroll_allocation_audit_actor_index.sql`
  `supabase/migrations/20261124194447_owner_payroll_branch_allocation_components.sql`,
  and `supabase/migrations/20261124200441_owner_payroll_allocation_basis_label.sql`.
  Applied to QA only as hosted versions `20261124192407`, `20261124192834`,
  `20261124193306`, `20261124194903`, and `20261124200548`.
  Owner overrides separately specify base salary and signed net adjustments,
  require a reason, append immutably, and are request-id idempotent. Base cannot
  exceed approved salary; adjustments must keep the approved sign and magnitude.
  Every nonzero branch allocation requires owner finance-write access to that
  active branch. The audit event records actor, payroll, components, reason and
  time. Private audit data has no authenticated direct read grant.
- HR supports selecting the branch at clock-in, seeing branch attendance,
  viewing computed/overridden payroll allocation, and owner-only allocation
  edits. The employee read omits the owner's reason/actor, and employee PDF
  exports omit the owner audit reason. Payroll PDFs split branch base salary,
  net adjustments, and both unallocated balances. Owner finance/PDF reports
  distinguish allocated from unallocated payroll cost. A widget test caught and
  fixed premature disposal of allocation-dialog input controllers during close
  animation.
- Evidence: PGlite **107/107**; HR/payroll export/owner finance PDF/dashboard
  tests **23/23** (including component allocation and ensuring employee PDFs do
  not include owner audit details); targeted analysis and `git diff --check` clean. Hosted readback
  confirms all five hosted migration versions, the branch column and allocation readers,
  sign guard, corrected basis label, and RPC/private-table privilege boundaries;
  QA health advisor is clear. QA readback still shows 0 branch attendance,
  payroll, or override rows. No QA sales record was written,
  so populated live owner/employee acceptance is still needed. No production
  change, real payment, payout or release occurred.
- Next: inspect a populated payroll period with the normal QA owner login and
  accept the branch P&L/override audit display. With a QA employee login, record
  attendance against each authorized branch and confirm the branch remains on
  clock-out. Continue the legacy financial-report branch-isolation audit. The
  allocation-basis choice is resolved; do not ask the owner to choose again.
- Coverage estimate: HR/payroll **69%**, multi-branch **73%**. Remaining
  project-wide engineering/integrated QA estimate: **123–265 hours**, excluding
  legal/tax decisions, provider credentials, devices, signing and launch approval.

## Latest checkpoint — payroll payout reconciliation — 2026-11-24

- Connected recorded payroll payout totals to the HR screen and PDF export.
  The read returns paid and remaining values from the existing append-only
  owner payout ledger; it does not initiate or represent a bank transfer.
- Added `supabase/migrations/20261124182833_hr_payroll_screen_payout_reconciliation.sql`;
  applied to QA as hosted migration `20261124184555`. Production untouched.
- Verification: local PGlite **106/106**, payout state assertions 0/150 → 70/80
  → 150/0, PDF export test passed, targeted Dart analysis clean, and hosted SQL
  readback confirms values plus existing wrapper ACL. The full-page widget test
  hung during mount and was removed; do not claim visual widget acceptance.
- Next: perform populated payroll screen/report acceptance with a normal owner QA
  session. Then continue HR attendance/commission reconciliation and multi-branch
  legacy-path audit. The owner has since approved actual branch attendance as
  the payroll split basis; see the latest checkpoint above.
- No QA payout rows, money movement, sale/payment, production change or release.
  At that checkpoint HR/payroll was 65%, multi-branch isolation 70%, and the
  overall estimate was 131–273 engineering/integrated-QA hours; the later
  attendance-based allocation checkpoint above supersedes those estimates.

## Latest checkpoint — employee service-history branch guard — 2026-11-24

- Fixed `hr_completed_service_activity` so each workline is filtered through the
  current `private.can_access_branch(w.branch_id)` check in addition to the
  existing self-only employee / owner-selected-staff rules. Revoking an employee
  branch grant now removes that branch's service and commission detail from the
  reader immediately; re-granting restores the authorized read. No historical
  activity or payroll rows are modified.
- Added the forward-only migration
  `supabase/migrations/20261124181547_hr_completed_activity_branch_access_guard.sql`.
  Applied to QA project `aspijgoujajgyfgvdcav`; hosted migration version is
  `20261124181908`. Readback confirms the branch predicate is present, `anon`
  cannot execute the public RPC, authenticated can execute the public wrapper,
  and authenticated cannot execute the private helper.
- Local database integration: **106/106** scenarios passed, including read
  while branch access is granted and denial-by-empty-result after revocation.
  Targeted Dart analysis and `git diff --check` passed. Hosted access was checked
  by schema/ACL readback only; no real employee session was used to read or
  change records. No QA payroll, sale, payment, or production data was written.
- The broad HR/payroll and multi-branch coverage estimates remain **65%** and
  **70%** because this security fix does not close the remaining payout,
  attendance reconciliation, or legacy-report isolation work. No production
  change or release occurred.

## Latest checkpoint — owner AI forecast variability — 2026-11-24

- Added three owner-facing evidence measures to the existing free assistant:
  median absolute historical deviation from trend for four-week revenue,
  recorded collections and shift-till projections. AR/EN labels explicitly say
  these are historical variability measures, not prediction intervals. Values
  remain branch-scoped, evidence-backed and hidden when the current data gate
  fails.
- Changed `supabase/functions/owner-evidence-advisor/statistics.ts`,
  `handler.ts`, `free_assistant.ts`,
  `lib/free_owner_assistant.dart`, and their focused statistics, assistant and
  widget tests. No database migration, external provider, payment, or production
  change occurred; the QA-only Edge deployment is recorded below.
- Verification: **17/17** focused Flutter tests; **30/30** Edge assistant and
  estimator tests executed with the local Node TypeScript runtime; direct
  estimator/template check passed. `dart analyze` and `git diff --check` passed.
  Deno is not installed, so Deno's own runner/formatter did not run.
- The assistant forecast tile now shows each estimate alongside its historical
  deviation. It does not turn that deviation into a confidence range or profit
  guarantee. `IMPLEMENTATION_STATUS.md` records AI at **65%**, with overall
  remaining engineering/integrated-QA estimate **131–273 hours**. The AI change
  did not revise HR or multi-branch estimates; their separate HR security update
  is recorded in the adjacent checkpoint.
- QA Web build passed with the QA configuration. The Edge function was deployed
  to isolated QA as version **21** with JWT verification; an anonymous request
  returned **401**. An authenticated owner forecast has not yet been exercised.
- Next: validate the forecast using a normal owner QA session, then continue with
  a remaining HR/payroll or multi-branch isolation gap. No production change.

## Latest checkpoint — owner notification live refresh — 2026-11-24

- Implemented a private, per-recipient Realtime wake-up path for saved owner,
  employee and cashier notifications. Broadcast payloads contain only the fixed
  `admin_notification_changed` hint; notification text and read state are still
  retrieved through the existing role/branch-authorized RPC. Auth changes
  unsubscribe the old identity, read failures can be retried, and the existing
  periodic refresh is retained as fallback.
- QA-only migration `20261124174630_admin_notification_realtime_hints.sql` was
  applied to `aspijgoujajgyfgvdcav`. Readback confirmed private-topic policies,
  the trigger and function ACLs. No event or message was written to hosted QA;
  production was not accessed or modified.
- Local verification: **105** PGlite integration scenarios, **36** focused
  notification/admin-console Flutter tests, targeted analyzer, `git diff
  --check`, and QA-configured Web build passed. No deployment or payment.
- `docs/IMPLEMENTATION_STATUS.md` now reflects notifications at **64%** and the
  overall remaining engineering/integrated-QA estimate at **132–274 hours**;
  unrelated module estimates remain unchanged.
- Next: with normal authenticated QA owner/manager sessions, create one
  explicitly QA-only notification event and verify only configured recipients
  see a refresh. The current change did not create a business event. Combine
  that acceptance with the pending authenticated customer order-history
  websocket check when QA accounts are available; no authentication or role
  bypass is allowed. Continue next with an incomplete, independent module
  (remaining HR/payroll or multi-branch audit) without repeating customer order
  history.

## Latest checkpoint — employee and owner workspace separation — 2026-11-24

### Employee dashboard language and sign-out — 2026-11-24

- Header now reads `لوحة الموظف` / `Employee Dashboard`, with no implicit back button. The header shows `English` in Arabic and `العربية` in English. The existing persisted global language controller changes all dashboard labels and root RTL/LTR direction and saves the preference.
- Staff logout now uses local-device sign-out, clears the route stack, and opens `/staff-login`. QA visual flow confirmed logout reaches the staff login form; directly opening `/staff-home` afterward also shows the login form, with no dashboard content or session. No credentials were entered.
- Built QA web at `build/staging_web`, Android debug APK at `build/app/outputs/flutter-apk/app-debug.apk`, and unsigned iOS debug app at `build/ios/iphoneos/Runner.app`. None was uploaded, published, or installed on a device.
- Verification: **23** focused dashboard/language/employee-admin tests passed; targeted Dart analysis clean. Live QA toggling to English and Arabic followed by reload restored each selected language. Production untouched.
- The user is signed out of the new QA browser origin after the logout test. They must sign in normally again there before further live employee checks. The wide project modules remain tracked separately in implementation status.

### Employee dashboard design and QA visual acceptance — 2026-11-24

- Refined `EmployeeDashboardView`: approved Sabiha Hub logo in the greeting card, tighter gold/navy metric cards, 2-column phone / 3-column tablet and desktop performance grid, centered max-width content, and two-column work/pay/attendance layout on wide screens. Attendance state, live clock action and scheduled/current shift are explicit; AR/EN remains supported.
- QA build refreshed locally at `build/staging_web` (QA project only, no upload/deploy). The authenticated QA Discount Approver session visually showed the new employee-only dashboard with its own stats/pay/attendance and explicit cashier + discount-approval controls. Opening Cashier reached only the PIN screen; no PIN was entered and no sale was started.
- Focused Flutter suite: dashboard/employee-admin/service-work **23/23** including 390px and 1440px layouts; PGlite suite **97/97**; targeted analyzer and diff checks clean.
- Remaining live checks: owner permission editor and a manager account need their normal authenticated sessions; QA currently has no active manager. All employee payload reads remain self-scoped. Production untouched.

- Non-owner staff now enter a separate bilingual employee portal from `StaffDashboardScreen`; the owner console remains available only to role `owner`. The employee page contains self work counts, assigned tasks, commissions, own payroll/adjustments/payout totals, attendance/shifts, ratings, profile, notifications and logout. Cashier and discount-approval actions are shown only from fresh, server-returned explicit permissions.
- Added independent `booking_management` permission; manager role alone no longer grants branch-wide booking/staff visibility or service transitions. Server readers and service-work guards scope ordinary staff to their own assignments and managers to branch operations only when this permission is true. Data and approval permissions remain independent.
- QA migrations applied only to project `aspijgoujajgyfgvdcav`: `staff_employee_dashboard_permissions` and corrective `staff_dashboard_auth_without_cashier_session`. The correction deliberately lets the email/password staff account load its self-dashboard without a cashier PIN session; checkout and service-action RPCs retain their existing live-session guards. Public wrapper is authenticated-only, private helper is not anon-executable, and the payload is self-scoped.
- Verification: combined employee-admin, employee-dashboard and service-work Flutter run **22 passed** (including Arabic/English and permission combinations); `dart analyze lib/main.dart lib/employee_dashboard.dart lib/employee_admin.dart` clean; PGlite replay/integration **97 passed**; QA migration ACL/definition readback passed. No production changes, sales, payments or employee records were created.
- Limitation: QA has six active employee profiles and one owner, but no active `manager` profile. Current browser session is `QA Discount Approver` (`employee`, cashier and discount-approval grants); the browser still displayed the previous cached dashboard bundle after rebuild, so live visual acceptance of the new employee screen is not yet confirmed. A hosted role-reader SQL test also correctly refused simulated access because there was no live invoice session; no bypass was attempted and test fixtures rolled back. For visual acceptance, use a fresh QA browser origin/build and sign in normally; this uses origin-scoped auth and does not copy the existing session.
- Next: complete fresh-origin employee visual/RPC check with the signed-in QA employee, then obtain a normal QA owner and manager session for the remaining role checks. Review existing advisory findings before any broader policy changes. Production remains untouched.

## Latest checkpoint — customer order receipt handoff — 2026-11-24

- Customer shop-order details now localize status text (Arabic/English), list purchased lines, and show a coupon-aware subtotal/discount/total. Totals are withheld when item prices or coupon arithmetic are missing or inconsistent.
- Shop orders with an issued invoice now show **View receipt**. The route opens only the matching order’s invoice from the authenticated invoice-list RPC; the RPC now includes `order_id` while retaining the live-session and `can_read_invoice` checks. No access rule was widened.
- Added migration `20261124173000_customer_order_invoice_link.sql` to QA Staging project `aspijgoujajgyfgvdcav`. Readback confirmed the private function still requires a live verified session, filters via `can_read_invoice`, exposes `order_id`, denies anon execution, and allows authenticated execution. The migration is DDL-only; it wrote no sale, payment, customer, or invoice rows.
- Verification: 96 PGlite migration/integration scenarios passed, including Alice seeing her QR receipt/order link and Bob not seeing Alice’s invoice; 29 focused customer Flutter tests passed; targeted `dart analyze` clean; `git diff --check` clean. These do not prove a signed-in hosted customer journey; no QA customer session was used.
- Next: continue the next customer-app gap, then marketing/employee/printing tasks. Existing constraints remain: verified QA identities for live acceptance, actual printer/device checks, tax classification approval, and normal owner login. Production, live payments, SMS, external campaigns, and release publishing remain untouched.

## Latest checkpoint — campaign outcomes and owner AI — 2026-11-24

- Completed owner campaign run metrics: recipients, provider-accepted Push attempts, in-app placements/opens and in-app open rate. Campaign-to-sale/coupon attribution remains unavailable and is labeled so; provider acceptance is not proof of device delivery.
- Customer offers now show coupon description, validity dates, minimum/cap/first-purchase terms and explain that the server rechecks eligibility at checkout; copy-code remains. This uses existing API fields and was verified locally in AR/EN.
- Added one consolidated account-unblock and end-to-end QA plan at `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`. It preserves verified email, MFA, role separation and server PIN checks, and groups customer, POS, refunds, loyalty, shifts, reports, storage, marketing and device acceptance. Supabase's built-in mail limitations are documented; no new provider/service was configured.
- Connected a branch-scoped aggregate campaign summary to the free owner assistant. No customer identities are returned.
- Applied the two campaign-metrics migrations to isolated Staging `aspijgoujajgyfgvdcav` (hosted versions `20261124073821`, `20261124075333`) and deployed `owner-evidence-advisor` version 20 with JWT verification. ACL checks deny anon, private-helper execution, and direct authenticated reads of campaign run/recipient/delivery/event tables. Staging run and recipient tables are empty; no campaign was sent.
- Local verification: database integration **96 passed**; campaign/assistant Flutter tests **25 passed**; customer coupon/offers tests **13 passed**; Deno assistant tests **26 passed**; targeted analyzer/format checks clean. No owner session, production mutation, real payment, release, SMS, or new paid service was used.
- Next: continue the customer app's remaining functional gaps; unblock hosted acceptance using the consolidated plan when a normal QA owner session and deliverable verified email path are available; later verify device push and printer behavior only with actual configured providers/devices. Broad coverage estimates and remaining scope are tracked in `docs/IMPLEMENTATION_STATUS.md`.

<!-- CURRENT_RESUME_INDEX -->
## آخر حالة — LOCAL95 / QA51: أساس قيمة النقطة الصريح ونواة الدمج

- الاستكمال مصرح به. تمت مطابقة السجلات المالية بعد اختبار iPhone دون اختلاف، واكتمل التحليل المعلق بنجاح. لا تكرر native POS أو H01 أو PDF/QR أو WebSocket المقبولة ما لم يتغير كود مرتبط بها.
- قاعدة التطبيق المحلية عند95 إضافة، وQA عند51 إضافة. M48/M49 تحفظان تثبيت مسودة مؤقتًا مع نسختها والعميل والسيارة والبنود والأسعار والضريبة والخصومات، وتكشفان تقادمها. **التثبيت ليس موافقة مالية أو حجز نقاط أو صرفًا**. لا تعرض محفظة بناءً على الهاتف.
- M50 يحفظ شروط برنامج نقاط مستقبلي مستقل بوحدته reward_points_v1: قيمة النقطة وحدود الاستبدال والخصم والخدمات/المنتجات المؤهلة ومعدل كل خدمة وقنوات الاستخدام وقواعد الجمع والإلغاء والاسترداد. مالك فقط، نسخ غير قابلة للتعديل وnonce وتدقيق. لا تُحوَّل أرصدة legacy أو الزيارات الحالية، ولا يفعّل الحفظ الاكتساب أو الصرف.
- لوحة OwnerPointsPolicyPanel متصلة بشاشة الولاء الحالية. نجحت8 اختبارات واجهة AR/EN على390/1024/1440، وفقد استجابة الحفظ وتبديل الحساب، واختبارات صلاحيات وتزامن و19 حالة إعداد مرفوضة. المتصفح الفعلي AR390/EN1440 عدّل قيمة مستقبلية وحفظها؛ الفواتير والمدفوعات والمخزون والأرصدة بقيت ثابتة. **الاستبدال داخل الفاتورة المختلطة لم يكتمل**.
- تحذير تشغيل مهم: قد يستمر SQL في الخادم بعد مهلة أداة Docker. حدث ذلك في M50؛ أول قراءة لم تر الجداول ثم ظهرت بعد اكتمال المعاملة الأصلية. منع فحص الوجود أي إعادة تنفيذ، وطوبقت أجسام الدوال بالمصدر. لا تُعد أي DDL عند timeout قبل التأكد من المعاملة النشطة وحالتها النهائية.
- fixtures الجديدة مغلقة ومحتفظ بها؛ خدمة8150 مغلقة بعد backup. لا تعِد seed/حفظ المتصفح أو scripts ذات journals موجودة. البوابات العامة كلها false، ولا إنتاج أو نشر أو Paymob/ETA أو أموال حقيقية.
- نسخ الاختبار النظيفة91 للويب وAndroid ومحاكيiPhone محفوظة معSHA؛ هي قبل واجهة النقاط الجديدة. لا تستخدم build/unit_test_assets أو حزم اختبارات QA للتوزيع. Android runtime ما زال غير معتمد بسبب ANR السابق؛ الطابعات الفعلية للمراجعة النهائية.
- أساس قيمة النقطة أصبح اختيارًا صريحًا مطلوبًا في M51 (تخفيض المستحق الشامل أو خصم قبل الضريبة)، دون افتراض قيمة للإصدارات القديمة. نجحت10 اختبارات واجهة ومتصفح فعلي AR390/EN1440 وحفظ كلا الاختيارين. التالي هو حساب الخصم وتوزيعه، ثم الموافقة والحجز الذري والتحصيل والاسترداد داخل الفاتورة المختلطة؛ لا يزال هذا الربط المالي غير مكتمل. لا تعدّل المصادر95 المطبقة.
<!-- END_CURRENT_RESUME_INDEX -->

# نقطة الاستكمال المعتمدة — اختبارات المكافآت وحماية المستندات

**الحالة الحالية:** كل العمل محلي. قاعدة التطبيق المحلية الأصلية الآن عند57 إضافة ناجحة بعد نسخة DB+Storage مشفرة وتطبيق ذري للإضافات الثماني المقبولة. حُفظت قيم الأعمدة الأصلية في189 جدول public/private/Auth. إصدار المكافآت العام والاحتساب وقراءة المحفظة ما زالت false؛ لا إنتاج/نشر/مدفوعات حقيقية. واجهة قراءة إيصالات المالك موصولة بالتطبيق الفعلي؛ أضيفت مسودات عقود الشركات محليًا كما في أحدث سجل أدناه. الأقسام التاريخية التالية لا تصف حالة التطبيق الأحدث ما لم تنص على ذلك.


## أحدث نقطة استكمال — مسودات عقود الشركات (2026-11-15)

- الإضافتان `20261115083320_fleet_contract_drafts.sql` و`20261115084549_fleet_contract_draft_owner_readers.sql` مطبقتان في نسخة QA المعزولة فقط؛ التطبيق المحلي الأصلي ما زال52 إضافة. لا إنتاج/أسعار شركات فعالة/فوترة/مديونيات/ETA. لا تعدّل مصادر الإضافات المطبقة.
- واجهة Flutter حقيقية `fleet_contract_drafts.dart` موصولة في مصدر شاشة الشركات بالـparty UUID المحدد؛ مالك فقط. إنشاء ومعاينة وتعديل وأرشفة مسودات بخدمات فعلية وأسعار يدخلها المالك، شروط عربية/إنجليزية، دورية ونية دفع وتاريخ؛ الضرائب غير مضبوطة ولا تفرض14%. سجل إصدارات ثابت قبل/بعد مع السبب وصاحب القرار. UUID/hash فقط في التخزين المحلي لاستعادة الأوامر المجهولة، بلا بيانات الشركة/أسعارها في Preferences.
- نجحت7 اختبارات widgets جديدة وحالتا توصيل عربية/إنجليزية. نجحت4 رحلات Chrome/HTTP حقيقية AR/EN ×390/1440: إنشاء ← تعديل ← سجل إصدارات ← أرشفة. حالات الاختبار تستخدم QA Auth session bootstrap وليست اختبار تسجيل دخول جديد. `qa-contract-browser-*-proof.json`. استؤنفت AR1440 من الأرشفة فقط بعد إصلاح توقيت focus في أداة الاختبار؛ لم تتكرر الإنشاءات الناجحة. جميع العقود الجديدة والشركة الأم أُرشفت بواجهات الخادم، دون حذف؛ `fleet-contract-browser-cleanup-proof.json`.
- نجحت3 سباقات فعلية باتصالين مع مشاهدة pg_blocking_pids: تعارض expected-version، الإغلاق قبل save المتأخر، save قبل الإغلاق. لا إصدار مزدوج، الصفوف القديمة محفوظة. `fleet-contract-concurrency-proof.json`. محاولة harness الأولى محفوظة وأُرشفت عينتها؛ لا تعِد تشغيل سكربت الإنشاء بحالة جديدة دون سبب.
- مراجعة SQL والقراء والصلاحيات/static مقبولة. مراجعة الإضافة الأولى احتفظت بإثبات المصفوفة الوظيفية قبل إصلاح static harness، ثم تحققت من تغيير cast صريح فقط دون إعادة المصفوفة الناجحة؛ راجع `fleet-contract-drafts-review-proof.json` للتحديد الدقيق. مستشار PostgreSQL المحلي فقط أعاد صفر WARN/ERROR؛ ليس اعتماد أمان Supabase شاملًا.
- نسخة QA مشفرة بعد الاختبارات والتنظيف: `work/backups/typed-reward-qa-clone/qa-clone-20261115T094047Z-3fc3d1.enc`، تشمل الإضافات العشر المراجعة وjournals الخاصة. أول تشغيل backup استخدم Python بلا cryptography فتوقف قبل إنشاء النسخة؛ نجح بالبيئة الموجودة python-site312، لا تثبيت خدمة/اشتراك.
- التالي: إنهاء فحص HTTP لصلاحيات APIs الجديدة (قيد التشغيل)، ثم تطبيق الإضافتين ذريًا في التطبيق **المحلي فقط** بعد التحقق من نسخة52 المشفرة وبصمات المصادر وكل الصفوف السابقة؛ ثم بناء المسار الرئيسي وتوثيق نطاق قبوله. البناء المخدوم حاليًا8080 يسبق توصيل العقود؛ نجاح QA لا يعني نشر المسار في البناء الرئيسي بعد.
- مسودات العقود لا تعني اكتمال عقود الشركات النشطة أو التسعير أو الفوترة المجمعة أو المستحقات. هذه وظائف تالية، مع بقاء Paymob/ETA/الصرف العام معطلة. الرواتب المقفلة مؤجلة طبيعيًا إلى16Nov00:00UTC؛ لا تغيير الساعة أو تاريخ الفواتير ولا إعادة الاختبارات المفتوحة الناجحة.

## المنجز والمختبر — لا تعِد الناجح بلا تغيير مؤثر

- حزمة الإصدار الخاصة A30833/B31335: المراجعة/static والمصفوفتان restore/offset وforfeit/freeze المقبولتان سابقًا لم تُعادا. الأصول الستة المطبقة في النسخة الآن: A30833،B31335،53547،54335،55241،65431؛ كلها محفوظة بالمصادر. لا تعديل للملفات القديمة المطبقة.
- **7 سباقات جديدة باتصالين حقيقيين** مع مشاهدة `pg_blocking_pids`: إعادة نفس الإصدار، سحب الموافقة أولًا، الإصدار قبل السحب، الإغلاق أولًا، طلبان مختلفان على آخر رصيد، استرداد المصدر قبل الإصدار، والإصدار قبل استرداد المصدر. كل النتائج والتنظيف نجحت، ولا إصدار/نقاط/خصومات مكررة. الأدلة: `private-typed-issuer-races-proof.json`،`private-typed-issuer-two-races-proof.json`،`private-typed-issuer-refund-after-issue-proof.json`.
- الاستردادان أنشآ عن قصد صف استرداد واحدًا لكل مصدر QA جديد فقط، وغيّرا status فاتورته التجريبية وحدها؛ لا يُدّعى صفر تغيير مالي في هذين الاختبارين. كل الصفوف الأخرى محفوظة. الاتجاه الثاني حفظ المكافأة الصادرة بصفر مستحق بلا مطالبة نقدية بأثر رجعي، وسجل review واحدًا ثم أُلغيت زيارة QA الجديدة وفق restore_visits وأُغلقت المراجعة.
- **انتهاء صلاحية طبيعي لخمس دقائق** نجح: رفض الإصدار والـretry المتأخر، دون تغيير الساعة/التواريخ أو إنشاء فاتورة/دفعة/رصيد. التنظيف كامل؛ `typed-reward-natural-expiry-proof.json`.
- عمولات موظفي QA بنسبة15%/25% على الإجمالي120EGP أعطت9/15EGP وcommission_share=NULL الصحيح. نسبة25% إعداد تجريبي بواسطة HR API للمالك في النسخة فقط. تغيير النسب إلى31%/37% داخل rollback لم يغيّر السطرين المجمدين أو الفاتورة. اعتماد اليوم المفتوح رفض تحديدًا، وكل HR/requests/rows عادت كما كانت؛ `typed-reward-payroll-targeted-proof.json`.
- **8 ملفات PDF فعلية من JSON الخادم**: ستة صادرة AR/EN ×A4/58/80، واثنان ملغيان AR58/EN A4. صدّرتها مكتبة Flutter الفعلية، ورُسمت وفُحصت بصريًا (شعار كامل/RTL/مبالغ/عدم قص)، وفُكت QR الثمانية وطابقت token الخادم الأصلي. `typed-reward-pdf-qr-proof.json` و`typed-reward-cancelled-pdf-qr-proof.json`. الملفات الخاصة في `work/artifacts/typed-reward-pdf/`؛ لا ETA أو طباعة جهاز فعلية أو رحلة QR متصفح جديدة معتمدة بهذا الدليل.
- **إصلاح جلسات المستندات والطباعة:** ثبت نقص فحص الجلسة في مسار QR القديم، ثم عولج تدريجيًا بـ53547 و54335 و55241 في النسخة فقط. نجح رفض الجلسات المفقودة/التالفة/غير الموجودة/التابعة لغير الحساب/المنتهية/المحذوفة وحساب محظور، مع سماح الجلسات الحقيقية. كل100 مستند للمالك و69 للعميل حافظت على بياناتها وinvoice_number؛ لا توسيع لملكية/فروع/صلاحيات.
- جدول الفواتير كان يمنع أصلًا قراءة document_snapshot/full row عبر ACL الأعمدة؛ لم تُضف صلاحيات لأجل الاختبار. ثبتت مسارات قديمة لقائمة المستندات وإعداد/طلب الطباعة بجلسة غير موجودة، فأُغلقت. السياسات الجديدة restrictive على جداول آثار الفاتورة/الطباعة، وتمنع الجلسة غير الصالحة من قراءة الطابور أو تعديل الطابعة أو request/claim/finish. نجحت معاملات **READ ONLY فعلية**؛ helper الجلسة للـRLS لا يأخذ row locks. لا طابعة فعلية أو اتصال جهاز.
- أدلة الإصلاح: `typed-reward-document-session-review-proof.json`،`all-invoice-document-session-review-proof.json`،`invoice-artifact-boundary-review-proof.json` وملفات `*-clone-apply-proof.json` المقابلة. كل صفوف الأعمال وAuth تطابقت قبل/بعد probes (hash169422c8eb9e146e85bc80166652ffe6)، وACL الجداول والأعمدة كما كانت؛ static بلا ملاحظات. ليست هذه شهادة أمان شاملة لكل النظام.
- **واجهة تبديل الموافقة المالية**:6 اختبارات جديدة +حالة قديمة متأثرة واحدة فقط نجحت والتحليل نظيف؛ `financial-consent-rotation-source-proof.json`. لا تبديل إلا بعد سحب مؤكد حديثًا من الخادم، ثم مقترح مختلف ومعاينة وموافقة جديدة غير محددة مسبقًا. تاريخ UUID محفوظ. CAS مسلسَل داخل app isolate فقط؛ تفرد المقترح وملكيته بالخادم مرجع التزامن. **أصبح موصولًا بالملف الشخصي في أحدث تقدم أدناه؛ لا اعتماد متصفح/HTTP جديد بعد.**

- **حماية صلاحيات الموظفين 65431:** ثبت أن جلسة مالك غير موجودة كانت تسمح بتغيير صلاحية الكاشير؛ أُصلحت في نسخة QA فقط. الهوية غير الفارغة بلا جلسة صالحة تُرفض بـ42501 ولا تتحول إلى عميل عبر NULL. نجحت حالات المالك والمدير وموظفين والعميل، وتجاهل صلاحيات user_metadata؛ الكاشير المصرح له قرأ الفاتورة وحجز طباعتها داخل فرعه، والموظف دون صلاحية الكاشير والكاشير خارج الفرع رُفضا. OID/ACL والسياسات كما كانت، وكل الصفوف تطابقت بعد rollback. الأدلة: `staff-role-session-before-proof.json`،`staff-role-session-review-proof.json`،`staff-role-session-clone-apply-proof.json`.
- فحص مستشار الأمان للنسخة المحلية في وضع PostgreSQL المخصص أعاد صفر WARN/ERROR؛ `typed-reward-clone-security-advisors-proof.json`. ليس فحص مشروع Supabase شاملًا، ولا دليلًا على زوال ملاحظات INFO القديمة؛ 103 جداول خاصة محمية افتراضيًا ما زالت ضمن النطاق الموثق.

## أحدث تقدم — توصيل شاشة موافقات مكافآت العميل

- أضيف `CustomerFinancialConsentLink` في الملف الشخصي بجانب مسارات السجل والاسترجاع، مع شاشة مستقلة متجاوبة تستخدم نفس `OfflineRewardFinancialConsentPanel` والـgateway الموجودين، واكتشاف المقترح الحالي من الخادم دون تمرير هوية/سعر من المسار. لا زر إصدار ولا تفعيل صرف ولا تغيير قاعدة بيانات.
- نجحت أربعة اختبارات تكامل widgets جديدة: AR/EN ×390/1440، فتح الشاشة واكتشاف المقترح الخاص دون معرّف، حالة عدم توفر مقترح، عدم إرسال قبول تلقائي، والرجوع؛ التحليل للملفات الجديدة وmain نظيف. تعثّر محدد زر الرجوع العربي في أداة الاختبار أولًا، وأصلح المحدد وأعيدت الحالتان العربيتان فقط؛ الإنجليزي الناجح والاختبارات القديمة لم تتكرر.
- الدليل `customer-financial-consent-route-proof.json`. هذا قبول ربط widgets ببوابة اختبار معزولة، وليس اختبار HTTP/متصفح حقيقي أو اعتماد إصدار المكافآت. بوابة الخادم الحالية دون تعديل. التصميم الأزرق محفوظ؛ الرواتب المقفلة مؤجلة لموعدها.
- التالي: اختبار الشاشة عبر HTTP الحقيقي للبيئة المحلية ومسار استعادة الموافقة، ثم إعداد ربط issuer الخاص مع بقاء الصرف العام معطلًا، ثم بقية التكاملات حسب السجل. لا يُدّعى اكتمال المشروع.

## أحدث تحقق متصفح وHTTP — شاشة الموافقات

- بناء Flutter Web الجديد نجح؛ `customer-financial-route-web-build-proof.json` يحفظ بصمات المصدر والبناء. اختبر Chrome الفعلي واجهة الكمبيوتر EN1440 والموبايل AR390، تسجيل الدخول الحقيقي ثم الملف الشخصي وشاشة الموافقات. اللقطات الفعلية في `work/artifacts/customer-financial-consent/` وفُحصت بصريًا بلا قص.
- الحساب المعزول الموجود في API الحالي **غير مرتبط بسجل استقبال**؛ رُفض اكتشاف المقترح بـHTTP403/42501 كما يشترط الخادم، والشاشة عرضت خطأ آمنًا دون كشف مقترح/أسعار/checkbox أو إرسال موافقة تلقائية. كل صفوف الأعمال والعدادات تطابقت قبل/بعد، ولا طلب خارجي غير مصرح أو render errors. `customer-financial-browser-proof.json`:all_passed=true خاص بهذا النطاق المحدود فقط.
- صُحح توقع harness من unavailable200 إلى الرفض الفعلي الصحيح، ثم محدد الرسالة لأن Flutter يدمجها في aria-label؛ لا تغيير للكود أو الصلاحيات لإجبار النجاح. المحاولات محفوظة ولا تعتبر قبولًا ماليًا.
- **القبول والسحب واستعادة إيصال حقيقي عبر HTTP/المتصفح ما زالت غير مختبرة**. fixture المرتبطة موجودة في QA clone غير المخدومة بـAPI؛ الخطوة التالية إنشاء endpoint محلي مستقل يشير لهذه النسخة فقط، مع ضوابط loopback والجلسات وعدم إعادة توجيه API التطبيق أو تغيير gates، ثم اختبار مقترح منفصل صالح وإعادة المحاولة والسحب. لا تكتفِ بنجاح رفض الحساب غير المرتبط أو اختبارات widgets/SQL السابقة لاعتماد هذه الرحلة.
- الرواتب المقفلة باقية لموعدها؛ لا إنتاج/نشر/صرف عام. لا يُعاد اختبار مساري الرفض المقبولين إلا لتغيير مؤثر.

## أحدث تقدم تكامل HTTP مستقل لنسخة QA

- أُنشئت خدمة PostgREST مستقلة على127.0.0.1:54391 للنسخة QA فقط، دون تغيير Kong/Auth/API الأصلي. `public` فقط لأن النسخة لا تحتوي graphql_public؛ تم استخدام مفتاح HS من JWK المحلي للتوكن التجريبي المرتبط بجلسة Auth الموجودة فعليًا في النسخة، لا أسرار في تقارير المصدر ولا اتصال إنتاج.
- **نجح HTTP الفعلي**: preview → accept → exact retry بلا تكرار → receipt consent_recorded → revoke → restart receipt revoked. الدليل `reward-qa-http-consent-proof.json`:all_passed=true،cleanup_complete=true. لا إصدار/فاتورة صرف/تشغيل عام. هذه رحلة HTTP ولا تدّعي قبول أزرار الموافقة والسحب في المتصفح.
- مصدر QA جديد حقيقي عبر cash/work/reconciler كان ضروريًا لنفاد أرصدة fixtures السابقة. محفوظ في `reward-qa-http-fixture.private.json` و`reward-qa-http-source-state.private.json`؛120EGP وعملياته **اختبار معزول فقط**، لا إنتاج. لم تُحقن نقاط يدويًا. scheduler وCHECK وearning=false استُعيدت قبل COMMIT. المصدر الجديد محفوظ للاستكمال، وكل holds/preparations المؤقتة أُغلقت وحُررت ولم تعد محجوزة.
- المحاولة الأولى رفضت نقص الرصيد؛ التالية فشلت توقيع JWT بسبب تفسير إعداد JWK كسر نصي؛ التالية اصطدمت بمخطط GraphQL غير الموجود. كلها موثقة/مغلقة، لا تُحذف journals أو تتكرر. بعد إصلاح إعداد الاختبار نجحت الرحلة.
- خدمتا QA التجريبيتان موقوفتان الآن ومحفوظتان بلا حذف بيانات؛ لا تغيير خدمة التطبيق. لإكمال المتصفح الإيجابي: حساب fixture يختلف عن حساب browser الحالي؛ جهّز host اختبار Flutter محلي مع جلسة fixture الحقيقية وendpoint QA فقط دون تبديل هوية المستخدم في API الأصلي أو إعادة توجيهه. استخدم مقترحًا جديدًا بموافقة غير محددة مسبقًا؛ لا تعِد رحلة HTTP المقبولة بلا سبب. يجب إعادة تشغيل الحاوية v2 الموجودة بعد مراجعة config، لا تشغيل start script الذي يرفض حاوية موجودة.
- نسخة مشفرة جديدة: `work/backups/typed-reward-qa-clone/qa-clone-20261115T073935Z-40407a.enc` تشمل DB وjournals الجديدة؛ encryption roundtrip صحيح دون restore drill مكرر. الرواتب المقفلة تنتظر موعدها كما سبق، والصرف/earning ما زالا false.

## أحدث قبول — أزرار الموافقة والسحب في متصفح QA المرتبط

- **نجح المكوّن Flutter الحقيقي** `OfflineRewardFinancialConsentPanel` في Chrome: EN1440 وAR390، checkbox غير محدد وزر التسجيل معطل أولًا، اختيار صريح ثم قبول200، تحديث الصفحة واستعادة الإيصال من الخادم، ضغط السحب200، تحديث الصفحة واستعادة revoked دون checkbox أو حق إعادة الموافقة القديمة. طلب قبول واحد وسحب واحد لكل مقترح، بلا أخطاء عرض/طلبات محظورة، مع لقطات فعلية في `work/artifacts/customer-financial-consent/{en,ar}-positive-revoked.png`.
- الأدلة `qa-consent-browser-{en,ar}-proof.json` و`qa-consent-browser-combined-proof.json`. هذا **host قبول محلي منفصل** (`tools/qa_financial_consent_entry.dart`) يشغّل المكوّن المعتمد نفسه، وليس إعادة اختبار تسجيل حساب/دخول: استُخدمت جلسة fixture QA موجودة في Auth مع token محلي قصير العمر. لا أسرار داخل Dart أو build. /qa-session ملفخاص مؤقت0600 من خادم loopback8092؛ لا query/token logs. يُمنع نشر هذا host.
- PostgREST المباشر54391 لا يملك prefix Kong؛ استخدم harness تحويل URL `/rest/v1/rpc` إلى `/rpc` مع **HTTP فعلي واستجابة الخادم الأصلية**، لا mock بيانات مالية. الخطأ404 قبل محول المسار محفوظ في `qa-consent-browser-en-prefix-before-proof.json`؛ لم يُغيّر API الأصلي أو صلاحياته.
- الحجز والمقترح EN ثم AR مستقلان من المصدر الحقيقي نفسه بعد تحرير السابق. كل preparations أغلقت وكل holds حُررت دون إصدار مكافأة/فاتورة/دفع أو احتساب جديد. حالات state محفوظة0600. لم تتكرر اختبارات HTTP أو التزامن أو PDF السابقة. إصلاح import مكافئ بعد build لتنظيف lint لا يغير المكوّن؛ hash قبل/بعد موثق، Dart analyze للـhost نظيف.
- خدمة QA REST وhost8092 **متوقفان بأمان** بعد الاختبار. earning/public_spending=false، لا تعديل الأصل أو الإنتاج ولا نشر. نسخة مشفرة جديدة `work/backups/typed-reward-qa-clone/qa-clone-20261115T074605Z-208165.enc` تشمل journals واللقطات وDB؛ encryption roundtrip ناجح دون restore drill مكرر.
- **التالي غير مكتمل:** ربط issuer HTTP/UI للمالك، ثم رحلة مستقلة آمنة لعميل بدون تطبيق، واستكمال الشركات/العقود/التسعير/المديونية وAI/security حسب السجل. لا تعتمد host الاختبار بديلًا عن رحلة إصدار متاحة للمستخدم. الرواتب المقفلة باقية لموعدها الطبيعي. لا يُعاد اختبار الأزرار المقبول دون تغيير مؤثر.

## أحدث تقدم — جرد المشروع، كتابة الشركات، وتعريب إعدادات المركز

- المتطلب المؤكد: **العربية افتراضية** للتطبيق والموقع والإدارة، مع إنجليزية كاملة وRTL/LTR وحفظ الاختيار. تحقق source أن main يستخدم Locale(ar) وapp_language fallback ar وحفظ SharedPreferences. هذا حفظ محلي للجهاز، ولا يدّعي إعداد حساب متزامن بين الأجهزة.
- أُعدت `docs/PROJECT_COMPLETION_MATRIX_20261115.md`:30 مجموعة متطلبات مع ملفات فعلية وبصماتها وكتالوج القاعدة المحلية162 جدولًا و560 دالة وأدلة موجودة. `project-completion-inventory-proof.json`؛ لا اختبار قديم أعيد، ولا ادعاء اكتمال بسبب وجود ملف. **ready_for_final_review=false**. الفجوات الأهم issuer للمالك/بدون تطبيق، عقود/أسعار/فوترة ومديونية الشركات، ETA adapter الرسمي، الطوارئ المتزامنة، بقية مراقبة/موافقات AI والجودة والأجهزة.
- **اكتمل قبول كتابة كتالوج الشركات والسيارات:** Flutter الموجود +HTTP QA حقيقي EN1440 وAR390؛ إنشاء شركة، تعديلها، إنشاء سيارة، تعديلها، أرشفة السيارة، أرشفة الشركة. ست عمليات لكل لغة، إصدارات1/2/3 محفوظة، company/vehicle archived=true في DB. `qa-fleet-crud-combined-proof.json` وproof اللغتين. اختبار EN استكمل الأرشفة الأخيرة فقط بعد تعثر scroll؛ لم تُكرر الخمس الناجحة. مشكلة fill في harness عولجت بكتابة لوحة مفاتيح فعلية. لا تعديل كود كتالوج لإجبار النجاح، ولا مسح QA؛ لا يُساوى الكتالوج بعقود/حسابات شركات.
- **أُصلحت شاشة قديمة فعلًا:** `lib/branch_settings.dart` كانت عربية ثابتة وبعض الحقول إنجليزية فقط. الآن عناوين/حقول/حوارات/أيام/رسائل/صلاحيات مترجمة، النصوص المتغيرة حسب Locale وExpanded لوصف صلاحية الموظف يمنع التداخل. لا تغيير queries/saves/permissions أو تصميم عام. errors مخزنة كمفتاح وتترجم عند العرض لتبديل اللغة.
- نجحت4 اختبارات widgets جديدة AR/EN ×390/1440، والتحليل نظيف؛ ثم4 حالات Chrome فعلية على QA باللغتين والمقاسين. صفوف public/private/Auth قبل/بعد متطابقة، لا HTTP كتابة مسموح، ولا overflow. `branch-settings-localization-source-proof.json` و`qa-branch-localization-browser-proof.json`. screenshots الحقول masked للخصوصية في `work/artifacts/branch-localization/`؛ ليست مساحات مفقودة في التصميم.
- failed fixtures محفوظة: response.request غير موجودة في MockClient سببت توقف أول read؛ عُولجت مع UTF8 وإدارة Auth timers خارج fake async والتخلص بعد إلغاء mount. أُزيلت كل شيفرة التشخيص المؤقتة واستُعيدت المصدر، ولا تُعتبر هذه إخفاقات إنتاج أو تختزل الاختبارات لتجاهلها.
- host قبول جديد `tools/qa_fleet_catalogue_entry.dart` و`tools/qa_branch_settings_entry.dart` يستخدم جلسة مالك QA قصيرة، لا تسجيل دخول جديد أو secret داخل Dart. prefix adapter يحول rest/v1 إلى PostgREST مباشر؛ HTTP فعلي. لا تُنشر هذه targets. البناء الأصلي8080 السابق لم يُستبدل بهذا host؛ تغيّر ترجمة branch source فقط في تطبيق المستخدم.
- نسخة مشفرة بعد عمليات الشركات `work/backups/typed-reward-qa-clone/qa-clone-20261115T075703Z-fb0d84.enc` تشمل journals DB والمصدر السابق؛ قراءات الترجمة لم تغير DB لذا لم تُكرر نسخة DB بلا سبب. source/Git checkpoint التالي يشمل إصلاح اللغة والجرد وأدلة الاختبارات.
- التالي: **لا تعِد المقبول**. أكمل issuer HTTP/UI للمالك مع الصرف العام معطلًا، ثم المسار المستقل بدون تطبيق، ثم العقود/الحسابات والضرائب التجريبية وبقية المتطلبات حسب مصفوفة الاعتماد. تدقيق ترجمة بقية legacy screens ما زال مفتوحًا؛ لا تعتبر أي شاشة كاملة إذا كانت لغة واحدة فقط. الرواتب المقفلة باقية لموعد16 نوفمبر00UTC، والأجهزة/Paymob/ETA والنشر غير معتمدة.

## أحدث إصلاح مراجعة بصرية — المساحات الفوشيا في اللقطات

- **ليست لون Flutter أو خطأ تنسيق:** `test_qa_branch_browser.py` كان يستخدم Playwright screenshot(mask=[textbox]) لإخفاء البيانات. توثيق Playwright المثبت يحدد اللون الافتراضي #FF00FF الذي يغطي كامل bounding box للحقل. لذلك ظهرت مساحات فوشيا كبيرة في الصورة فقط، لا في التطبيق أو build.
- أُضيف mask_color='#C5CBD5' صراحة لأداة تصوير هذه الشاشة ونسختها الموجودة بالمشروع، دون تعديل branch_settings أو theme أو بقية الشاشات. المساحات الفضية في الصور الجديدة تعني حجب بيانات للخصوصية وليست تصميمًا أو حقولًا فارغة في المنتج. النسخة النهائية لا تحتوي overlay تشخيصيًا من التطبيق؛ masks تنشئها أداة الاختبار على الصورة وحدها.
- أربع لقطات Chrome محدثة AR/EN ×390/1440: `work/artifacts/branch-localization/{ar,en}-{390,1440}-privacy-silver.png`. نجح تحقق النصوص وقراءات HTTP والصلاحية كما هو؛ لا business writes، وكل صفوف public/private/Auth تطابقت. عدد البكسلات #FF00FF =0 في الصور الأربع، و#C5CBD5 موجودة مكان الحجب. `qa-branch-privacy-silver-browser-proof.json`.
- لا إعادة لاختبارات CRUD/المكافآت/رواتب/PDF؛ إعادة فحص هذه الحالات الأربع مبررة بتصحيح لقطة الشاشة فقط. لا تغيير إنتاج أو نشر أو بوابات صرف. أحدث مصدر/أدلة تحفظ في نقطة الاستعادة التالية، وتظل بقية أولويات الاستكمال السابقة كما هي.

## أحدث تكامل وظيفي — API وشاشة إيصالات المكافآت للمالك

- أضيفت81334 API للمالك: context/read، وتحضير/إصدار **محجوبان ببوابة الصرف false**. لا إعداد تفعيل أو مسار جديد لتجاوزCHECK؛ كل mutation يرفض55000. المالك الحالي المؤكد فقط، وغير المالك/الجلسة التالفة/المفقودة مرفوض. SQL/static وrollback/ACL والبيانات الأصلية نجحت؛ `owner-reward-issuer-api-review-proof.json`.
- أضيفت81758 قائمة إيصالات المالك فقط بصفحات25 وحتى50 كحد أقصى وcursor مزدوج؛ دون هواتف/ملفات/تفاصيل تخصيص/token في القائمة. فحوص cursor والحدود والإسقاط والصلاحيات/static نجحت مستقلة دون تكرار81334؛ `owner-reward-receipt-list-review-proof.json`. الإضافتان مطبقتان بالنسخة QA أيضًا.
- بعد نسخة **DB+Storage محلية مشفرة** قبل التطبيق، طُبقت A/B وحراس53547/54335/55241/65431 والإضافتان الجديدتان ذريًا على قاعدة التطبيق المحلية الأصلية فقط:52 مصدرًا ناجحًا. حُفظت كل **الأعمدة القديمة في189 جدول public/private/Auth** داخل نفس المعاملة قبلCOMMIT؛ أعمدةNULL الجديدة لا تُحسب تغييرًا لقيم قديمة. لا حذف/إعادة إنشاء/تغيير إنتاج أو ختم CLI history. `owner-reward-original-local-apply-proof.json`؛ledger محفوظ. سجلprint الأول ذكر162 وهي public/private فقط؛ القيمة الصحيحة الشاملة189 في proof وتم تصحيح نص الأداة للمستقبل.
- `OwnerRewardIssuerScreen` موصولة داخل CRM للمالك فيmain دون تغيير الأقسام العشرة؛ AR/EN، تاريخ محلي واضح، رقم فاتورة قصير فعلي ومبالغ الخادم الأصل/الخصم/المستحق، وفتح `InvoiceDocumentsScreen` بنفس token الفعلي. القراءة فقط ولا زر تفعيل/تحصيل/إصدار. تحجب الرد المتأخر بعد تغيير الجلسة أو النطاق، وتتحقق من0EGP وتغطية المطابقة بدل اختراع حالة دفع.
- **7اختبارات Flutter جديدة +اختبار pagination واحد** نجحت، والتحليل نظيف. gateway في الواجهة يقبل3قراءات فقط، لا mutation؛ اختبارات AR/EN ×390/1440، فاتورة، capabilities مجهولة، مبلغ غير موثق ورد بعدunmount. `owner-reward-issuer-ui-source-proof.json`.
- بناءmainالفعلي نجح، ومسار المالك من تسجيل الدخول الحقيقي وCRM ثم context/list HTTP200 نجح EN1440 وAR390. **القائمة فارغة فعلًا في قاعدة التطبيق** ولم تُصنع فواتير بها. صفوف الأعمال والعدادات وAuth users باستثناء بيانات تسجيل الدخول تطابقت. `owner-reward-main-browser-{en,ar}-proof.json` وbuild proof. لا يثبت ذلك فتح فاتورة مكافأة فعلية عبر المتصفح؛ fixture المصروفة ما زالت فيQAclone فقط.
- **30فحص HTTP جديد للأدوار** علىAPI الجديد نجحت +رفضanon؛ المالك يقرأ،5أدوار أخرى42501، prepare/place للمالك55000. لا أمر/فاتورة/دفعة/مكافأة جديدة؛ `owner-reward-api-http-roles-proof.json`. مستشار أمان PostgreSQL المحلي المخصص بلاWARN/ERROR؛ ليس تدقيق مشروع شاملًا.
- **الصرف العام غير مفعّل، وearning/wallet/history gates باقيةfalse**. الاكتمال هنا لواجهة قراءة الإيصالات وحراسةAPI، وليس لإنشاء مكافأة منواجهة المالك أو صرف عميل بدون تطبيق. Payrollالمقفلة تنتظر16نوفمبر00UTC؛ لا تستخدم clock/backdate. التالي: مسار المتصفح للفاتورة الفعلية فيQA، ثم استكمال إعداد عقود الشركات المرتبطة بالكتالوج دون تفعيل تسعير/فوترة/ETA، ثم بقية المخزون المعتمد. لا تعِد المقبول.

## المعلّق والخطوة التالية الدقيقة

1. **اعتماد راتب كامل لهذه المكافأة في فترة مقفلة لم يُنفذ بعد**: الفاتورة/العمل مكتملان بتاريخ UTC الحقيقي15 نوفمبر2026، وأول إغلاق طبيعي16 نوفمبر00:00UTC. لا backdate أو تغيير ساعة/عقد قديم لتمرير الحالة. احتُفظ بالـQA invoice وموظفيه وعقوده وغياب دفعته كما هي. `typed-reward-closed-day-preflight.json`:eligible=false،test_executed=false.
2. عند الاستئناف بعد الإغلاق: شغّل `work/runtime/python-site312/bin/python work/runtime/review_typed_reward_closed_day.py --check`، وإذا أصبح eligible=true فشغّل نفس الملف بـ`--execute`. هذا **فرع جديد فقط**: اعتماد حقيقي داخل rollback، replay/منع overlap وثبات snapshot بعد تغيير النسبة. لا تشغّل runner اليوم المفتوح القديم أو السباقات/PDF الناجحة. المصدر قابل للتنفيذ لكن فرعه المغلق غير مقبول قبل نتيجته الفعلية.
3. بعده: مراجعة ربط issuer HTTP/UI مع موافقة مالية مستقلة وآمنة لعميل بدون تطبيق، وإدارة تفعيل المالك مع بقاء gates مقفلة حتى الاعتماد. واجهة الموافقة المالية موصولة بالملف الشخصي الآن؛ قبول HTTP/متصفح جديد ما زال معلقًا. ثم بقية العقود/التسعير/فواتير/مديونية الشركات والأساطيل وETA وبقية AI المجاني والأمن وفق المخزون المعتمد؛ لا إعادة بناء ما اكتمل.
4. ما زال فحص الأجهزة/رحلة تشغيل iOS وAndroid والطباعة المادية والتكامل النهائي الكامل مطلوبًا. Paymob الحقيقي وETA والتسجيل/الختم/حساب التاجر خدمات خارجية وموافقة المستخدم؛ لا تفترض14% أو حساب تاجر من حساب شخصي.

## حفظ النسخة والبيئة

- نسخة QA: يُقرأ اسمها من `work/runtime/typed-reward-clone-state.private.json`، ولا API/تطبيق/cron يشير إليها. كل إعداد earning/اعتماد scheduler أثناء صنع مصدر الزيارة التجريبي استُعيد قبلCOMMIT: الدالة الأصلية حرفيًا وCHECK وgates=false. الـcash/work/credits خرجت من المسار الفعلي، لا ledger injection. التشغيل اليدوي في النسخة لا يثبت تشغيل cron.
- فشل تجهيز سابق بسبب extensions/ملكية النسخة وبسبب missing ACK عولج دون بيانات متبقية من المحاولات الفاشلة. أُصلح bootstrap للمستقبل: database owner ومالك إنشاء A/B يطابقان postgres الأصلي. لا يُعاد تشغيله على journal موجود.
- مراجعة المصدر اكتشفت سقوط invoice_number من نسخة list قديمة فصُحح **قبل** تشغيله. اختبار ACL فرّق لاحقًا بين count(*) المسموح وقراءة document_snapshot المحمية. المحاولات الفاشلة محفوظة؛ لا مسح لفشل أو اعتباره نجاحًا.
- أحدث نسخة مشفرة تشمل DB النسخة وfixtures والمستندات/render ومصادر الترحيلات الستة: `work/backups/typed-reward-qa-clone/qa-clone-20261115T071914Z-6a39ba.enc`. فُحص التشفير والمطابقة، **لم يُكرر restore drill**. المفتاح منفصل0600؛ النسخ الأقدم محفوظة. هذا ليس نسخ Storage binaries جديدًا؛ لم تُغير Storage وتبقى نسخة DB+Storage الأصلية محفوظة.
- نقطة source/Git الجديدة تُقرأ من `work/runtime/current-platform-checkpoint.txt` بعد الحفظ. تشمل التعديلات غير الملتزم بها و.git/patches في الفرعين؛ لا commit/push/merge/reset/stash أو أسرار مرفوعة. ملفات private/local خارج evidence archive وتوجد مراجعها في النسخة المشفرة.
- آخر فحص الأصل:44 ملفات SQL مطبقة كما كانت، وإصدار المكافأة/حراس الجلسة الجديدة غير موجودة بقاعدة التطبيق الأصلية؛ `typed-reward-primary-preservation-proof.json`.
- معاينة8080 للبناء المقبول السابق تعمل محليًا؛ لم تُعد بناء الويب في هذه الدفعة. Edge وخادم8501 لم يُشغلا مجددًا. لا اختبار/بناء/متصفح نشط وقت الحفظ، ولا leases/حالات اختبار جديدة غير محسومة؛ الزيارة المكتملة المحتفظ بها مقصودة لليوم المقفل.

السجل أدناه تاريخي؛ هذه النقطة هي المرجع الأحدث.

---

# استئناف العمل — فحص إصدار المكافآت المعدّل

- عاد الاتصال واستؤنف العمل المحلي فقط. لا إنتاج أو نشر أو مدفوعات حقيقية.
- فحص النسخة المعدلة A30833/B31335 نجح: `work/runtime/private-typed-issuer-static-resume-proof.json`. لا تشخيصات جديدة؛ بقي تشخيصا المشغل القديم مطابقين حرفيًا لخط الأساس.
- نُفذت لأول مرة مصفوفتا الإصدار الفعلي داخل ROLLBACK: restore_visits/offset_future_visits وforfeit_visits/freeze_for_owner_review. كلاهما نجح، بما فيه العامل المتأخر؛ `work/runtime/private-typed-issuer-actual-resume-proof.json`.
- جميع الصفوف السابقة العامة والخاصة وAuth مطابقة قبل/بعد؛ كل عروض وفواتير Auth القديمة وأجسام الدوال ضمن golden بقيت ثابتة. لم تُكرر اختبارات الواجهات أو السباقات المقبولة.
- جُهز مصدر اختبارات المتبقي دون تشغيل أو ادعاء قبول: `private-typed-reward-remaining-tests-source-manifest.json`. أداة التزامن **خطة فقط وترفض --execute**، وليست harness مكتملًا. مساعدات SQL تتطلب قاعدة QA منسوخة وموظفين مؤهلين بنسب مختلفة وحالة رواتب مقفلة فعلية دون تغيير الساعة. اختبار المستند يحتاج JSON صادرًا فعلًا من الخادم؛ التحليل الجديد له نجح، ولم يُشغّل اختبارًا متجاوزًا بسبب غياب fixture ولم يُحسب ذلك نجاحًا. لا ملفات PDF جديدة معتمدة بعد.
- الحزمة لا تزال غير مطبقة؛ الصرف العام والبوابات السابقة مقفلة. التالي: تغطية التزامن والعمولات المجمدة/الفترة المقفلة والمستندات، ثم تطبيق محلي مدروس بنسخة احتياطية. لا ادعاء اكتمال الصرف أو اعتماد الأجهزة.
- واجهة الشركات: أُصلحت مشاكل التحميل/تاريخ الإصدارات/الأرقام العربية والفارسية. نجحت11 حالة جديدة (8 أولًا ثم3 أُصلحت آليات assertions/scroll فيها فقط)، والتحليل خالٍ من المشاكل. `fleet-catalogue-ui-source-proof.json`. لم تُعد اختبارات الموافقة المالية11 المقبولة.
- وُصلت واجهة الشركات داخل CRM للمالك فقط، دون تغيير ترتيب الأقسام العشرة. بناء الويب الجديد نجح؛ `companies-fleets-web-build-source.json` يثبت المصادر وJS. المعاينة المحلية8080 تعمل الآن.
- actual HTTP context/list: المالك200، العميل/الموظف/المدير403، الزائر401، جميع10 فحوص نجحت دون تعديلات أعمال؛ `fleet-http-permissions-proof.json`. تسجيل الدخول يحدّث بيانات Auth المعتادة فقط. نجح التحقق الفعلي الجديد AR390/EN1440 لفتح المسار وقراءة السياق/القائمة وتصفية المؤرشف دون تغيير أعمال؛ `companies-fleets-browser-ar-proof.json` و`companies-fleets-browser-en-proof.json`. صُورت الشاشتان فعليًا مع إخفاء الأسماء والمدخلات. فشل المحاولة الأولى في تحميل محرك Flutter بسبب حارس الأداة محفوظ، ثم استُخدمت نسخة المحرك المرفقة محليًا فقط. لا تكرار لرحلات قديمة ناجحة. السجل يظل غير موثق قانونيًا ولا يدّعي فوترة/ETA/عقود/مديونية.

---

# نقطة الاستكمال العاجلة قبل انقطاع الاتصال — 15 نوفمبر 2026

**الأولوية الحالية: الحفظ والتوقف عن بدء عمليات جديدة بطلب المستخدم.** جميع المهام الفرعية ثُبتت؛ لا اختبار/بناء/متصفح نشط وقت الحفظ. لا إنتاج، لا نشر/دمج/push/commit/reset/stash، لا خدمات مدفوعة أو Paymob/ETA حقيقي. فرعا المشروعين ما زالا `codex/admin-accounting-console` وتغييرات Git غير الملتزم بها محفوظة كما هي. السجل الأقدم أدناه تاريخي؛ هذا القسم هو المرجع الأحدث.

## المكتمل والمقبول — لا تعِد الناجح بلا تغيير مؤثر

- وحدة العمل والطابور والسعة والفواتير/QR/PDF والرواتب المقبولة سابقًا محفوظة؛ لم تُعد اختباراتها الشاملة.
- الإشعارات الخاصة الحية: backend WebSocket وصلاحياته + شارة المالك + محتوى العميل نجحت. `private-inbox-live-combined-acceptance.json`؛ ظهور إشعار العميل1537ms دون تحديث يدوي. Realtime المحلي يعمل، لا SMS/Push.
- طلبات استرجاع الزيارات: طلب آمن، انتظار المطابقة، بحث المالك المقيد، اقتراح بإثبات QA مستقل، موافقتان صريحتان، المراجعة النهائية القائمة، إشعار الربط ثم إلغاؤه. الإنجليزية1440 رحلة واحدة كاملة؛ العربية390 قبول واجهات الاقتراح/الموافقة ثم استكمال المراجعة النهائية في حالة ثانية دون إعادة المقبول. `recovery-proposal-combined-ui-acceptance.json`. لا تعتبر العربية رحلة متصلة في حالة واحدة، ولا تعتبر إثبات QA تحققًا ميدانيًا لعميل حقيقي.
- أربعة سباقات قبول/إغلاق حقيقية نجحت، والتنظيف تام: `recovery-proposal-concurrency-proof.json`. كل الصفوف السابقة/العدادات/أعداد الفواتير والمدفوعات والأرصدة محفوظة، ولا روابط QA نشطة. Auth في اختبارات المتصفح ثابت عدا بيانات الدخول الطبيعية؛ اختبارات SQL/التطبيق تحققت من البصمات الكاملة.
- 44 ملف إضافة ناجح طُبق محليًا، وكل بصماتها مطابقة؛ `reward-schema-local-applied.json` يتضمن أيضًا محاولة تاريخية فاشلة لا تُحسب ضمن44. لا تعديل لملفات مطبقة. سجل CLI الرسمي لم يُختم تلقائيًا.
- الموافقة المالية المستقلة `23736` والتحقق الداخلي في المعاملة نفسها `25939` مطبقان؛ SQL/static وfixtures حقيقية محلية داخل rollback للزيارة والدفع والعمل والموافقة والسحب والاسترداد/إلغاء الرابط نجحت. ليست إصدارًا أو صرفًا عامًا. earning/wallet/history/public spending ما زالت مقفلة.
- طبقة بيانات الشركات والسيارات `32036` مطبقة محليًا، صاحب صلاحية حقيقية هو المالك فقط. الإنشاء/التعديل/الأرشفة/إعادة التفعيل والإصدارات والتعارضات اختُبرت؛ كل الدوال والمشغلات فُحصت. سبعة سباقات اتصالين نجحت والتنظيف بالأرشفة مكتمل: `fleet-catalogue-concurrency-proof.json`. لا فوترة شركات/مديونية/عقود/ETA أو تحقق قانوني بعد.

## الجاري المحفوظ — لا يُعتبر مكتملًا أو معتمدًا

1. **حزمة إصدار مكافأة الزيارة الخاصة، غير مطبقة:**
   - `20261115030833_private_typed_reward_consumption_kernel.sql` SHA `a7be79e1a868961278b1d1b59c9d99e1b12372b617ec11824fe84ba1d15b46ef`.
   - `20261115031335_private_typed_reward_invoice_issuer.sql` SHA `33df3e35e35383c185cc5bc95be865cfa182cb0d29ce5fc7359d29af581697d7`.
   - مصدر فعلي لتغطية0EGP مع خصم كامل، عمولة على الإجمالي الأصلي، عمل حقيقي، حجز→استهلاك، إلغاء/استرداد/ديون، دون دفعة نقدية وهمية. `private-typed-reward-issuer-bundle-source-manifest.json` و`docs/PRIVATE_TYPED_REWARD_ISSUER_BUNDLE_SOURCE.md`.
   - المراجعة الأولى: DDL/guard rollback و**كل6 عروض Auth وكل4 فواتير تغطية قديمة** تطابقت قبل/بعد؛ كل الصفوف السابقة محفوظة. `private-typed-issuer-review-proof.json` يحتفظ أيضًا بتشخيصات static، لذلك `all_passed:false` صحيح ولا يُغيّر إلى نجاح.
   - عولجت في المصدر فقط4 تشخيصات دوال مشتركة بين جداول باستعمال استخراج JSON مصبوب وآمن، وتحذير متغير غير مستخدم مع إبقاء فحص المالك. **لم يُعد فحص النسخة المعدلة بعد.** بقي تشخيصان معروفان للمشغل المالي القديم متعدد الجداول؛ قارنهما بخط الأساس وصنفهما فقط بعد تغطية runtime فعلية، لا تُضعف الفحص أو تعِد كتابة نقدي سليم لأجل linter.
   - أُصلح في المصدر خطر تسوية زيارة قديمة كزيارة لاحقة عند تأخر العامل: المصدر الآن وقت اكتمال العمل/الفترة الفعلية وتأكيد الدفع مقابل وقت الاسترداد، مع fixture لعامل متأخر. **اختبار الحزمة الفعلي بقاعدتي restore/offset وforfeit/freeze لم ينفذ بعد.**
   - الخطوة التالية: مراجعة/static المعدل، ثم matrix rollback ومعاينة3 أعمدة NULL الجديدة مع إسقاطها من مقارنة الصفوف القديمة، ثم التزامن/العمولات/المستندات قبل أي تفعيل. لا تكرر المنتج أو producer غير محسوم؛ راجع journals أولًا.
2. **واجهة الموافقة المالية المنفصلة:** `lib/offline_reward_financial_consent.dart` SHA `8404016de2324ce157b343a359344c1674e5d2bbd2885f4a079fbca4b2c30a75`. 11 اختبارًا جديدًا نجحت والتحليل نظيف؛ `offline-financial-consent-ui-source-proof.json`. **غير مستوردة أو موصلة أو موجودة في البناء المعروض.** استبدال المقترح بعد مرجع سابق ما زال ناقصًا؛ issued/already_issued عرض mock فقط لتعاقد مصدر غير مطبق، لا قبول backend. لا تدّعِ جاهزية التشغيل.
3. **واجهة الشركات مسودة غير موصلة وغير مختبرة:** `lib/companies_fleets_catalogue.dart` SHA `9280d43296c540d1674e137b612dff241418fb3dcd4f245ffa83c3a013ad5652`. لا ملف اختبارات لها بعد. آخر تحليل exit1 بسبب10 ملاحظات أقواس (`fleet-catalogue-analyze-source.log`). قبل الاختبار: نقل loaded=true/reset اختيار الشركة من acknowledge إلى loadParties الناجح، وتحديث loaded لصفحة السيارات؛ history يستخدم snapshotView ليعرض الإصدار/الأرشفة بدل termsView؛ توحيد تحويل أرقام السنة العربية/الفارسية مع validation؛ ثم إزالة ملاحظات الأقواس واختبارات جديدة. لم يتغير main أو أي مسار قائم من أجلها.

## البناء والقيود والباقي

- آخر بناء حقيقي مقبول للويب `recovery-proposal-web-build-source.json`؛ SHA JavaScript `bbe3c21f8d6811753de98fd882241df4e13fddb267505c1e3516cbe41d8b918a`. يتضمن استرجاع الزيارات/الإشعارات فقط من الإضافات الجديدة، وليس واجهتي الموافقة المالية والشركات غير الموصلتين. لا تُعد بناءه لمجرد الاستئناف.
- أخطاء أدوات سابقة محفوظة: guard قراءة فرعية مبكرة، تطبيع لوحة QA، عدم استقرار محدد Back، وassertion أسبقية JSON. عولجت دون تغيير تصميم المنتج؛ راجع نطاقات القبول بدل إعادة الرحلات المقبولة.
- الباقي: إصدار المكافأة والتحقق والمستندات والتزامن والتوصيل العام، موافقة آمنة للعميل بدون تطبيق (لا يكفي هاتف أو checkbox كاشير)، إدارة تفعيل البوابات مع سياسة المالك، بقية AI المجاني/الأمن والاستقرار، عقود/أسعار/فواتير/تحصيلات الشركات والأساطيل، تجهيز ETA الرسمي، والتحقق الأصلي للأجهزة. لا APIs AI مدفوعة. لا نسبة اكتمال شاملة موثوقة أو إعلان جاهزية.
- iOS/Android غير معتمدين تشغيليًا؛ Xcode/التوقيع ومتطلبات الأجهزة خارجية. حساب تاجر Paymob وETA/التسجيل الضريبي والتوقيع/الختم غير مفعلة، وتحتاج بيانات وموافقة المستخدم قبل التشغيل الحقيقي. لا تفترض14% أو حساب تاجر من حساب بنكي شخصي.

## الحفظ والاستئناف

- نسخة DB+Storage مشفرة للحفظ العاجل: `work/backups/disconnect-save-20261115/sabiha-local-20261115T035851Z-207c63.enc` (يُستبدل بالاسم المتحقق أدناه)، 28 كائن Storage. المفتاح منفصل `work/runtime/keys/backup-key.local.bin` بصلاحيات خاصة. فُحص التشفير؛ لا ادعاء إعادة اختبار استعادة شاملة لهذه اللقطة.
- نقطة المصدر/Git النهائية ستُسجل في `work/runtime/current-platform-checkpoint.txt` بعد تحديث هذا الملف؛ تشمل tracked/untracked و`.git` وpatches دون تغيير حالة Git. ملفات الأسرار/env/الحسابات تبقى محلية خاصة ولا تُرفع إلى Git.
- عند العودة: اقرأ هذا القسم، افحص المؤشر والـmanifest وبصمات الملفات، وراجع حقيقة العمليات والجداول قبل الاستكمال. لا تعِد سباقات/fixtures ناجحة ولا تستأنف producer بلا مراجعة نتيجته/nonce. كل fixtures المطبقة حاليًا أُغلقت، ولا اختبار فعلي معلّق وقت الحفظ.
- أُوقفت خوادم المعاينة8080/8501 وخدمة Edge المحلية بإشارة إنهاء آمنة، وتُحقق من انتهاء العمليات الثلاث. بقيت قاعدة Supabase/Docker وStorage محفوظة؛ لم يُنفذ stop/reset أو حذف للمنظومة. راجع `work/runtime/disconnect-save-runtime.json` لآخر حالة وطرق الاستئناف.

---

## أحدث قبول واجهات فعلي — 15 نوفمبر 2026

- نجحت رحلة Flutter الإنجليزية1440 كاملة في **حالة واحدة**: طلب العميل، بحث المالك المقيد، اقتراح بأدلة QA مستقلة، موافقتان صريحتان من العميل، الموافقة النهائية القائمة، إشعار الربط، ثم إلغاء الرابط وإشعاره ومنع القراءة غير المصرح بها. دليل `recovery-proposal-browser-en-proof.json` ALLPASS، بما فيه link_current الحقيقي قبل/بعد الإلغاء.
- العربية390: اقتراح المالك وموافقتا العميل نجحا فعلًا في المحاولة الأولى، ثم استُكملت واجهة الموافقة النهائية/الإلغاء والإشعارات في حالة جديدة ذات إعداد RPC مضبوط، دون تكرار الواجهات المقبولة. `recovery-proposal-ar-accepted-scopes.json` + `recovery-proposal-browser-ar-remaining-proof.json` ALLPASS للنطاق المتبقي؛ ليست رحلة عربية متصلة في حالة واحدة. السبب كان تعثر محدد الرجوع في أداة الاختبار، لا خطأ منتج مثبت؛ سجله محفوظ.
- `recovery-proposal-combined-ui-acceptance.json` يجمع نطاقات الأدلة بوضوح. جميع حالات QA أُغلقت؛ الصفوف السابقة والعدادات وأعداد الفواتير/المدفوعات/الأرصدة/ملفات العملاء ثابتة، ولا تغييرات Auth سوى بيانات تسجيل الدخول الطبيعية. لا حسابات أو ملفات عملاء جديدة في هذه الرحلة. الهوية المستقلة محاكاة QA معزولة، وليست تحققًا ميدانيًا لعميل حقيقي.
- لا فتح للتاريخ/المحفظة/الصرف بهذه الرحلة؛ عرض السجلات القديمة وPDF/QR له قبول سابق منفصل، والربط لا يمنح الصرف تلقائيًا. iOS/Android غير معتمدين، ولا ادعاء اكتمال المشروع.
- الجاري بالتوازي مصدر فقط: حزمة الإصدار الفعلي لفاتورة مكافأة الزيارة مع الإلغاء والاسترداد والعمولة الأصلية؛ واجهة موافقة مالية مستقلة غير موصلة بعد؛ سجل الشركات والأساطيل الخلفي دون فوترة أو ETA. جميع البوابات التشغيلية الجديدة مقفلة، ولا إنتاج أو نشر أو API مدفوع.

## الحالة الأحدث — الموافقة المالية واختبار Flutter الجاري، 15 نوفمبر 2026

- `23736` للموافقة المالية المستقلة و`25939` لقفل التحقق الداخلي من موافقة العميل الحقيقي طُبقا محليًا، مع تطابق كل الصفوف السابقة بما فيها Auth. 43 إضافة ناجحة محفوظة؛ إصدار الفاتورة بالمكافأة والصرف العام **غير مكتملين ومعطلان**. لا يعتبر التحقق الداخلي تفويضًا صالحًا خارج معاملته.
- SQL/static وstandalone وfixtures الزيارة/الدفع/العمل/الموافقة/الاسترداد/الإلغاء داخل rollback نجحت للمكونين. أول fixture مالي أخطأ في أسبقية عامل JSON في assertion؛ صُحح الاختبار فقط وأُبقي دليل الفشل؛ كود الترحيل لم يتغير. أدلة `linked-offline-financial-*-proof.json` و`offline-issuer-consent-lock-*-proof.json`.
- فحص الأمان بعد إضافة42: لا WARN/ERROR؛ 105 ملاحظات INFO عن RLS بلا سياسات مقصودة للمنع الافتراضي/الأساس القديم. ليست إثباتًا لأمان كل النظام ولا سببًا لإضافة صلاحيات واسعة.
- بناء ويب مجمع واحد نجح، وبصمات Dart/dependencies ثابتة: `recovery-proposal-web-build-source.json`. جميع الواجهات الجديدة موجودة في Flutter؛ لا تعديل للتصميم العام أو الشعار.
- اختبار المتصفح العربي لأداة تحقيق المالك نفذ البحث والتفاصيل ومنع العميل فعليًا بنجاح، لكن النتيجة الإجمالية بقيت فشلًا لأن حارس أداة الاختبار منع قراءة فرعية مبكرة قبل معالجة رد الإرسال. أُغلقت حالة الاختبار مع حفظ الصفوف والعدادات؛ صُحح الحارس ليتحقق من nonce الإرسال وملكية الحالة على الخادم، دون تغيير المنتج أو إعادة بناء. لم يُحوّل سجل الفشل إلى نجاح.
- التالي: رحلة Flutter فعلية جديدة بالعربية390 والإنجليزية1440 للاقتراح ← موافقتَي العميل ← مراجعة المالك المستقلة القائمة ← إشعار الربط ← إلغاء الرابط، بعد مراجعة حراسة أداة الاختبار. لا تُفتح قراءة التاريخ أو المحفظة/الصرف في هذه الرحلة. ثم متابعة حزمة إصدار المكافأة والفاتورة والسياسات/الاستردادات التي لا تزال مصدرًا قيد التطوير.
- آخر نسخة مشفرة قبل رحلة الواجهات: `work/backups/before-proposal-flutter-journeys-20261115/sabiha-local-20261115T030144Z-474b53.enc`، 28 كائن Storage؛ المفتاح منفصل. لا إنتاج أو نشر أو أموال حقيقية أو API مدفوع. iOS/Android غير معتمدين.

## قبول التزامن الفعلي — 15 نوفمبر 2026

- `recovery-proposal-concurrency-proof.json` ALLPASS لأربع سباقات باتصالين حقيقيين: القبول مقابل إغلاق العميل وإغلاق المالك، في ترتيبي الالتزام. لا ربط أو مدفوعات/فواتير/أرصدة جديدة، ولا حساب Auth جديد أو تعديل هاتف/حصص. سُجل طلب تحقق واحد فقط لكل حالة رابحة، وأُغلقت الحالات الأربع من المسارات الفعلية؛ الفرع المعزول مخفي، ولا روابط أو أحداث معلقة.
- البصمات الكاملة للصفوف القديمة بما فيها Auth/HR والعدادات المالية ثابتة. لا تعاد السباقات الأربع دون تغيير مؤثر. اختبار تزامن تغيير بيانات الاتصال/إلغاء الربط ليس ضمن هذا القبول وما زال مطلوبًا لاحقًا.
- نسخة ما قبل الاختبار: `work/backups/before-recovery-proposal-races-20261115/sabiha-local-20261115T024318Z-9b2d1d.enc`، 28 كائن Storage؛ المفتاح منفصل.
- واجهة اقتراح المالك: 9 اختبارات جديدة ناجحة وتحليل نظيف. بناء Flutter Web المجمع جارٍ، ثم اختبار المتصفح للواجهات الجديدة فقط. إعداد الموافقة المالية المستقلة للعميل المرتبط مصدر فقط، لم يُطبق أو يُختبر بعد.

## الأحدث — تجهيز اقتراح المالك وموافقة العميل، 15 نوفمبر 2026

- طُبقت إضافتا `21959` (اقتراح مقيد بالأدلة وموافقة العميل) و`22019` (شاهد تجهيز حجز المكافأة الخاص) محليًا فقط، بعد نسخة مشفرة `work/backups/before-recovery-proposal-witness-20261115/sabiha-local-20261115T023355Z-558f4f.enc` تضم 28 كائن Storage. تطابقت البصمات الكاملة لكل الجداول السابقة بما فيها Auth؛ 41 ملف إضافة ناجح، وسجل محاولة قديمة فاشلة محفوظ لا يُحسب ضمنها.
- `recovery-proposal-acceptance-review-proof.json`: SQL/static واختبارات rollback ناجحة؛ تم الاحتفاظ بالمراجعة الأولى ذات تحذير المتغير غير المستخدم، ثم تقوية التحقق من نتيجة الجسر والربط الداخلي الفعلي قبل إعلان قبول طلب المراجعة. **قبول طلب المراجعة ليس موافقة على ربط السجل**؛ موافقة المالك القانونية الداخلية الحالية مطلوبة ولا مسار تجاوز جديد.
- `offline-consumption-actual-review-proof.json`: اختبار جديد لشاهد الحجز باستخدام زيارة فعلية ودفع وعمل واسترداد ضمن rollback ناجح. إعداد اختبار PostgreSQL الخاص استعمل رفع CHECK مؤقتًا داخل المعاملة كما في اختبارات المكوّن السابقة؛ أُعيدت كل القيود والصفوف، ولا تفعيل تشغيلي. هذا ليس إصدار فاتورة تغطية أو صرف مكافأة.
- واجهة Flutter لموافقة العميل: 6 اختبارات controller جديدة و5 اختبارات widget جديدة نجحت، مع 3 اختبارات تأثر مباشرة لتوصيل الشاشة القائمة فقط. حُفظت tuple UUID قبل الإرسال، ولا تخزين هاتف/إثبات/شروط محليًا. تغير الحساب أو الطلب يمسح العرض، والمحاولة غير المحسومة تُستعاد أو تُغلق بالمرجع نفسه. توصيل الشاشة تم في المصدر؛ **لم يُبنَ الويب الجديد أو تُختبر رحلة الاقتراح بالمتصفح بعد**.
- واجهة تحقيق المالك: 6 اختبارات جديدة ناجحة وتحليل نظيف. الجاري: إعداد/استعادة/إغلاق اقتراح المالك من واجهته، واختبارات تزامن القبول والإغلاق. لا تعاد رحلات الإشعارات الحية المقبولة أو الطابور/الفواتير القديمة بلا تأثير جديد.
- بوابات الولاء العام/القراءة/الاستبدال ما زالت مقفلة. إصدار التغطية، معالجة ديون/استرداد المكافآت المتقدم، الربط الكامل واختباره فعليًا، بقية AI والأمان والشركات/الأساطيل وETA والاعتماد الأصلي للأجهزة ما زالت غير مكتملة. لا إنتاج أو نشر أو خدمة مدفوعة.

## آخر حالة مؤكدة — 15 نوفمبر 2026: الإشعارات الحية واختبار العميل

- اجتاز اختبار Flutter الفعلي المتبقي لمركز إشعارات العميل: إعادة الاشتراك الخاص ثم قرار المالك وإظهار رسالة الرفض دون تحديث يدوي خلال 1537ms؛ القراءة المصرح بها خلال 214ms. الدليل `live-inbox-ui-customer-remaining-proof.json` ALLPASS والتنظيف كامل، جميع الصفوف السابقة والعدادات محفوظة. لا تعاد هذه الرحلة بلا تغيير مؤثر.
- اختبار شارة المالك الحية مقبول سابقًا (489ms)، ومزامنة سياق الطلب الجديد مقبولة بصريًا؛ فشل محدد النص الآلي السابق موثق ولا يُحوّل إلى نجاح. `live-inbox-ui-accepted-scopes.json` يحفظ فصل الأدلة.
- خدمة Realtime المحلية الناقصة أُضيفت وحدها بالصورة الرسمية المثبتة، دون إعادة تشغيل قاعدة البيانات/الخدمات الأخرى أو تغيير سجلاتها. اختبار WebSocket الحقيقي نجح للصلاحيات والعزل وإعادة المحاولة. لا SMS/Push أو خدمة مدفوعة. الإشارة لا تمنح صلاحية؛ المحتوى يُقرأ مجددًا من الخادم.
- نسخة DB+Storage مشفرة بعد النجاح: `work/backups/after-private-inbox-live-accepted-20261115/sabiha-local-20261115T021757Z-6d4872.enc`، تضم 28 كائنًا. فحص تشفير؛ لم تُكرر استعادة شاملة. المفتاح منفصل.
- مخطط التحقيق المقيد بطلب العميل `20261115012957` اجتاز SQL/static واختبار rollback، وطُبق محليًا بعد النسخة مع تطابق البصمة الكاملة لكل الجداول القديمة بما فيها Auth (`owner-case-investigation-local-apply-proof.json`). عدد الإضافات المحلية المحفوظة 39. الجاري: واجهة المالك للبحث المحدود، ثم مقترح ربط بأدلة مستقلة عبر مسار الموافقة القائم. تطابق الهاتف ليس إثباتًا ولا ينقل حقوقًا.
- العمل محلي فقط؛ لا إنتاج أو نشر أو تحصيل حقيقي. الولاء العام/الاستبدال غير مفعلين؛ الربط الكامل بلا إيصال، صرف المكافأة، الشركات والأساطيل/ETA وبقية النواقص ما زالت غير مكتملة. iOS وAndroid غير معتمدين تشغيليًا.

## نقطة الاستكمال المحفوظة — 15 نوفمبر 2026

- نقطة مصدر/Git أحدث: `work/checkpoints/recovery-core-browser-accepted-context-sync-tested-20261115T010454Z`؛ تحفظ الكود الحالي والتغييرات غير الملتزم بها دون commit/push/reset. نسخة DB+Storage مشفرة بعد رحلتي الطلب: `work/backups/after-recovery-request-journeys-20261115/sabiha-local-20261115T010250Z-87f789.enc`، 28 كائنًا؛ المفتاح منفصل.
- لم يُطبّق Realtime بعد. نجح الفحص الثابت وفحص المشغلات، ثم توقف اختبار التراجع عند افتراض أداة الاختبار أن payload يحوي kind فقط. النسخة المثبتة من خدمة Supabase تضيف معرف نقل عشوائيًا id تلقائيًا؛ المصدر التطبيقي لا يرسل أي معرف سجل أو بيانات شخصية. يجري تصحيح الاختبار لتفريق بيانات النقل عن بيانات العمل، دون تعديل خدمة Supabase المدارة. المعاملة الفاشلة تراجعت كاملة.
- جميع اختبارات الطلب العربية والإنجليزية المقبولة محفوظة ولن تعاد بسبب هذا الاختبار المستقل. إصلاح مزامنة سياق الإثبات اجتاز اختباره الجديد والتحليل الموجه، وينتظر البناء التالي فقط.

## ملاحظات التحقق البصري الأخيرة — 15 نوفمبر 2026

- تأكد عرض شاشة صحة النظام فعليًا: استجابة مالك حقيقية200 ولقطة Flutter واضحة فُحصت بصريًا، تعرض وقت الخادم والمصدر وحدود الدليل والتشغيل المرصود، مع تسعة مجالات «لم يتم التحقق». لا تغييرات بيانات أو أخطاء عرض. دليل `owner-system-health-real-ui-visual-acceptance.json`. فشل محدد النص الآلي محفوظ كما هو ولا يُسجَّل نجاحًا آليًا؛ القبول هنا فحص بصري مباشر مع استجابة حقيقية، دون تكرار النداء أو البناء.
- كشفت مراجعة لقطة الطلب الجديد مشكلة عرض فعلية محدودة: اللوحة العليا تعرض الطلب الجديد المنتظر، بينما لوحة الإثبات قد تحتفظ بحالة الطلب القديم المنتهي حتى التحديث. زر الإثبات يعيد التحقق من الخادم قبل أي إجراء، فلا يوجد تجاوز صلاحيات. أُصلحت مزامنة اللوحتين بإشعار حالة من لوحة الطلب ثم قراءة جديدة، ونجح اختبار موجه واحد؛ الإصلاح محفوظ ولم يدخل بناء المتصفح بعد، وسيُضم إلى بناء Realtime التالي؛ لا تغيّر SQL أو قواعد الربط ولا تُعد الرحلة الناجحة كلها.
- مصدر إشارات Realtime الخاصة جاهز للمراجعة فقط (`005449`)، ولم يُطبّق. ستُضم مزامنة الواجهة معه في البناء التالي عند اكتمال اختبار المكونات، دون تعديل التصميم أو نشر الإنتاج.

## آخر نتيجة تشغيل فعلية — 15 نوفمبر 2026، رحلة طلب الاسترجاع

- بُني Flutter Web محليًا مرة واحدة بنجاح بعد توصيل المسارات؛ تطابقت بصمات جميع ملفات Dart والاعتماديات قبل/بعد البناء. النسخة الجديدة تخدم الآن 8080 و8501. دليل `visit-recovery-web-build-source.json`.
- نجحت الرحلة الفعلية على Chrome: العربية390 والإنجليزية1440، بدءًا من دخول العميل والمالك ثم طلب جديد بموافقة صريحة، الاستلام والإشعار، طلب معلومات إضافية من المالك، تحديث العميل والإشعار، الرفض وتحديث الحالة والإشعار. أدلة `visit-recovery-browser-ar-attempt2-proof.json` و`visit-recovery-browser-en-attempt2-proof.json`، مع لقطات Flutter فعلية في `outputs/recovery-requests/`. أُغلقت الحالات الجديدة فقط، ولم تتغير الصفوف السابقة أو أرقام المستندات أو Auth عدا وقت تسجيل الدخول الطبيعي.
- عولجت أخطاء أداة الفحص فقط (توقيع callback، اختلاف Sign in/Sign In، واستدعاء قراءة الرد داخل callback)، دون تغيير المنتج أو إعادة بناء أو إعادة المسار العربي الناجح. المحاولات والأدلة السابقة محفوظة.
- إصلاح خصوصية ضروري في شاشتي إثبات الربط القديمتين: تغير الجلسة يمسح بيانات العميل/المالك ويرفض الردود المتأخرة، مع حفظ UUID للاستكمال. نجح اختباران جديدان واختبارا توافق قديمان متأثران بالتغيير فقط. التحليل الموجه للملفات السبعة والمسارات نظيف.
- شاشة صحة النظام: SQL والفحص الثابت والصلاحيات ناجحة، و6 اختبارات Flutter ناجحة. نداء الخادم الفعلي200 صحيح؛ تأكيد العرض في المتصفح ما زال قيد التشخيص (محددات النص/الانتظار في أداة الفحص). لا تُعتمد رحلة هذه الشاشة بعد. لا إعادة لمسار الطلب الناجح.
- لم تختبر واجهة الإثبات اليدوي→موافقة المالك→عرض السجل القديم معًا في المتصفح بعد؛ الجسر اختُبر بأربع حالات تزامن فعلية، والوسيط بـ9 اختبارات مكونات فقط. هذا هو نقص التكامل التالي قبل اعتبار استرجاع الزيارات مكتملاً.
- الإشعارات محفوظة وآمنة في المركز، لكن التنبيه الحي/الشارة في لوحة المالك غير مكتمل؛ مصدر Realtime خاص بإشارات عامة بلا بيانات شخصية قيد الإعداد فقط. لا API مدفوع أو Push/SMS.
- لم تُفعّل بوابات الولاء العامة/المحفظة أو Paymob/ETA، ولم يحدث نشر أو تعديل إنتاج. Native iOS/Android غير معتمدين بهذه الاختبارات.

## أحدث حالة الخادم — 15 نوفمبر 2026

- عولج عائق حقيقي في إعادة الطلب بعد الرفض/إلغاء الربط: `003249` يضيف سياق موافقة جديدًا فقط للحالات المنتهية، مع إبقاء الحالة القديمة وموافقتها وسجلها كما هي. الحساب الحالي يُتحقق منه على الخادم؛ تغير البصمة القديمة لا يمنح الوصول إلى السجل. اختبار SQL الموجّه نجح وتراجع بالكامل؛ واجهة الطلب الجديد واختبارها الإضافي جاريان.
- `003039` فحص صحة عامل الزيارات للمالك فقط: أدلة تشغيل حقيقية من المجدول والطابور لكل من الحجوزات والزيارات المباشرة، وأعداد وأكواد أخطاء آمنة؛ المجالات غير المفحوصة تظهر «لم يتم التحقق». اجتاز SQL/static واختبارات الصلاحيات والعزل دون أي تعديل صفوف. هذا رصد تنفيذ، وليس ضمانًا لصحة الأرباح أو النظام بالكامل.
- طُبقت الإضافتان محليًا فقط في معاملة واحدة؛ بصمات كل الجداول القديمة وAuth متطابقة. دليل `worker-health-terminal-context-local-apply-proof.json`. آخر نسخة مشفرة: `work/backups/before-terminal-recovery-and-worker-health-20261115/sabiha-local-20261115T003450Z-bb26cf.enc`، 28 كائنًا، المفتاح منفصل.
- توصيل واجهات Flutter ما زال جاريًا؛ لا بناء ويب جديد ولا اعتماد للمتصفح لهذه الإضافات حتى تنتهي اختبارات المكونات. النسخة المحلية المعروضة حاليًا هي البناء السابق المقبول لتحليل AI المجاني، وليست الواجهات الجديدة. لا إنتاج أو نشر أو تفعيل مالي.

## نقطة التنفيذ الحالية — 15 نوفمبر 2026، واجهات الاسترجاع

- واجهة العميل الجديدة اجتازت 8 اختبارات مركزة، وواجهة مراجعة المالك اجتازت 10 اختبارات ثم اختبارًا جديدًا واحدًا لإعادة حدث تسجيل الدخول الأولي، دون تكرار العشرة. التحليل الموجّه نظيف.
- تم توصيل مسارات الملف الشخصي والإشعارات ومراجعة المالك في `main.dart` محليًا. مسار الإثبات الوسيط `visit_recovery_evidence.dart` ما زال جاريًا لدى المهمة المستقلة؛ لذلك لا يُعتبر هذا الربط جاهزًا للبناء أو المتصفح بعد، ولا تُعتمد لقطات من بناء الويب السابق للواجهات الجديدة.
- مركز الإشعارات يحتفظ بإمكانية الوصول إلى الطلبات والمواعيد، ولا يستبدلها أو يحذف وظائفها. بياناته تُجدّد كل 20 ثانية فقط أثناء ظهور الشاشة؛ لا ندّعي وصول إشعار فوري أثناء غلقها. تحسين التنبيه داخل اللوحة يحتاج اختبار التكامل التالي.
- التالي: إنهاء وسيط الإثبات واختباره، تحليل الملفات المرتبطة، بناء ويب محلي واحد، ثم رحلة فعلية للعميل والمالك بالعربية/الموبايل والإنجليزية/الكمبيوتر. حسابا QA المعزولان جاهزان، وكل طلباتهما السابقة مغلقة؛ بيانات الاعتماد في ملف runtime خاص0600 لا يدخل نقاط الاستعادة المصدرية.
- مهمة مستقلة تحضّر فقط مصدر فحص صحة عامل الخلفية للمالك (أدلة حقيقية محدودة، بلا API مدفوع أو تعديل تشغيل العامل). هذا الجزء غير مطبق وغير مختبر بعد.

## تحديث إضافي — 15 نوفمبر 2026، طلبات الاسترجاع والإشعارات

- اختبار جسر الاسترجاع الحقيقي على اتصالين نجح في أربعة ترتيبات للموافقة/الربط والإلغاء/إعادة الطلب؛ إشعار واحد لكل حدث، لا روابط اختبار نشطة، وأرقام المستندات والسجلات القديمة وAuth السابق محفوظة. دليل `recovery-bridge-concurrency-proof.json`. أُنشئ حسابا عميل QA محليان معزولان عبر Auth Admin ثم تسجيل دخول فعلي؛ لا هوية قديمة أو حصص طلبات عُدلت. أُخفي فرع الاختبار، واحتُفظ بالسجلات والتدقيق.
- تصحيح وحيد لأداة إعداد الاختبار: لم نفترض أن trigger ينسخ إيميل Auth إلى عمود customers.email. أثبتنا تراجع المعاملة الفاشلة بالكامل قبل إعادة إعدادها بالحسابين الجديدين نفسيهما؛ لم يتكرر إنشاء الحسابات أو تتغير بياناتها.
- إضافة `001715` لسجل استعادة نتيجة الإرسال وإغلاق nonce المجهول طُبقت محليًا بعد نسخة احتياطية وفحص SQL/static/trigger ناجح. البصمات الكاملة لكل الجداول القديمة ثابتة. اختبار اتصالين فعلي لإغلاق الطلب قبل الإرسال والعكس نجح، وأُغلق الطلب المعزول بقرار مالك موثق. أدلة `visit-recovery-restart-*-proof.json`.
- نسخة مشفرة أحدث: `work/backups/before-recovery-restart-fence-20261115/sabiha-local-20261115T002443Z-55a77b.enc`، 28 كائن Storage؛ المفتاح منفصل.
- `app_inbox.dart`: خمسة اختبارات سلوك/خصوصية، واختبارا عرض عربي390 وإنجليزي1440 نجحوا. لا SMS أو Push أو اشتراك مدفوع؛ قراءة خادم محدودة وتجديد أثناء ظهور الشاشة، ومسح البيانات عند تغير الحساب أو فشل الصلاحيات. لم يتم اختبار رحلة المتصفح الفعلية لهذه الواجهة بعد.
- واجهتا طلب العميل ومراجعة المالك تُختبران حاليًا؛ توصيل المسارات ومرفقات الإثبات القائم ثم بناء ويب محلي واحد واختبار رحلة الاسترجاع الفعلية هو التالي. لا نعيد اختبارات الطابور أو الفواتير/PDF السابقة دون تغيير مؤثر.

## تحديث الاستكمال — 15 نوفمبر 2026، بعد اختبارات حجز المكافأة والربط الآمن

- نجح اختبار تزامن حجز المكافأة على اتصالين حقيقيين: نفس الطلب يعيد حجزًا واحدًا، والطلب المختلف لا يحجز الرصيد نفسه مرتين. أُغلقت بيانات الاختبار المعزولة بالاسترداد الفعلي وتسوية الوردية؛ لا حجوزات رصيد معلقة، والسجلات السابقة محفوظة. دليل `offline-reservation-concurrency-proof.json` مع سجل fixture خاص غير مخصص للأرشفة العامة.
- نجح تجميع أحداث الولاء المستحقة لنفس الزيارة واختباره على اتصالين: الحدث المتأخر لا يُفقد، والتراجع لا يفقد الأحداث، ولا أحداث اختبار معلقة. دليل `loyalty-coalescing-concurrency-proof.json`؛ لا تعاد هذه الاختبارات دون تغيير ذي صلة.
- نجحت مراجعة SQL والفحص الثابت والمشغلات واختبارات التراجع لجسر طلبات استرجاع الزيارات `232751`: موافقة ورفض وطلب معلومات وإلغاء ربط وإعادة المحاولة والهوية المتغيرة وعدم تسريب السجل. طُبّق محليًا فقط، مع تطابق بصمات كل الجداول القديمة بما فيها Auth قبل/بعد. دليل `visit-recovery-canonical-bridge-local-apply-proof.json`.
- لا يمنح تطابق الهاتف أي حق، ولا ينشئ هذا الجسر سجلًا أو ربطًا جديدًا من تلقاء نفسه؛ يعيد استخدام مراجعة الأدلة والربط القانوني الداخلي الحاليين. الطلبات والإشعارات ذرية.
- آخر نسخة قاعدة بيانات وStorage مشفرة: `work/backups/before-recovery-canonical-bridge-20261115/sabiha-local-20261115T001335Z-fb74d1.enc`، تضم 28 كائنًا، وفُحص التشفير دون إعادة اختبار استعادة شاملة. مفتاحها منفصل.
- الجاري: واجهة العميل لطلب الاسترجاع ومتابعة حالته بالعربية والإنجليزية؛ إعداد اختبار التزامن الفعلي للربط ومراجعة المالك. هذه الأجزاء ليست معتمدة بعد. ثم توصيل مركز الإشعارات ومراجعة المالك وبقية تكامل الولاء.
- جميع بوابات اكتساب الولاء الجديد/قراءة المحفظة/الاستبدال العام ما زالت معطلة؛ لا إنتاج ولا نشر ولا مدفوعات حقيقية. نجاح المكونات الخاصة لا يعني اكتمال نظام الولاء أو التطبيق أو اعتماد iOS/Android.

# نقطة الاستكمال الحالية — Sabiha Hub — 15 نوفمبر 2026

**العمل جارٍ محليًا فقط** على `codex/admin-accounting-console`. لا نشر/دمج/تغيير إنتاج/Paymob أوETA حقيقي/AI مدفوع. المصدر وحالة Git محفوظان دون commit أو reset أو stash أو حذف. السجل التاريخي أدناه محفوظ؛ هذا القسم هو الأحدث.

## ما اكتمل في الاستئناف الحالي

- تشغيل الخدمة والطابور والسعة والفواتير: دمج Flutter وRPC المقيدة نجح سابقًا AR390/EN1440 والتزامن الفعلي، بلا فتح SELECT/UPDATE لجدول الأوامر. لا تعِد الاختبارات المقبولة.
- التاريخ المرتبط: `offline-history-browser-proof-attempt3.json` ALLPASS للقراءة وPDF/QR العربي/الإنجليزي ثم الإلغاء ومنع الوصول. لا يعني موافقة على wallet/spend؛ gate التاريخعادfalse.
- محرك ولاء الزيارات المباشرة المشترك: same canonical ledger/worker، لا Auth لعميل بدون تطبيق ولا محرك نقاط موازٍ. احتساب بعد خدمة مكتملة وتحصل نقدي موثوق، مرة واحدة؛ الاسترداد يعكس مرة واحدة حتى عند الإيقاف. `offline-loyalty-kernel-concurrency-proof.json` ALLPASS والتنظيفكامل: ثلاثفواتيرQA معزولة، sales/refundsمتعادلة، ورديةمقفلةصفر، فرعمخفي، لا موارد/أحداثمعلقة، كل الصفوفالقديمة/Auth ثابتة وINV+3/BKGثابت. الفشل الأول والتنظيف اللاحق محفوظان؛ لا تكرر السباقات.
- عولجت مشكلة إعادة محاولة مصدر مسترد بالكامل قبل أولearn عند الإيقاف بترحيل224438 إضافي، لا تعديل ملف مطبق. baseline المفقود من أداة الاختبار استُعيد من **نسخة ماقبل الاختبار** في قاعدةجديدة `qa_offline_baseline_3b8c8379621e` غيرمتصلةبالتطبيق، مع checksumللـ28كائنًافي الأرشيف؛ ليس تحقق خدمة Storage مستعادة.
- إعدادات قنوات الولاء للمالك: API223354 بإصدارات وتدقيق وsessionحقيقية، لا تفعيل أو صرف. wallet READ222304 بموافقة مالية مستقلة وlive reviewed link؛ اختبارات الخصوصية والاسترداد قبلالعكس ناجحة. **earning/read/spend مقفلة**؛ لا رصيدصرف كاذب أو نقلحقوق.
- مرشحو الرصيد223347 +حجز/تحرير داخلي225604 مطبقان محليًا. SQL/static/trigger واحتسابفعليثمreserve/release/replay/refundاختُبرت. عرض **كل عروضالمكافأة وفواتيرالتغطيةالقديمة** طابق goldenقبل/بعد بلاعينةفارغة. conditionaltypedownershipأضاف18عمودًاخاصًا؛ قيمالصفوفالقديمة/Authبقيتثابتةبإسقاطالأعمدةالجديدةالموثقة. لا public spend/consumption/issuer/debt بعد؛ **اختبارالاتصالين للحجزالمؤقت لم ينفّذ بعد**.
- Inbox222258: قوالبAR/EN وجلساتحقيقية وصلاحيات وتدقيققراءةمستقلة/إعادةطلبآمنة؛ لا SMS/Push أو public event creator.
- طلبالاسترجاع225006 +مراجعةالمالك225809 مطبقان. طلبواحدمفتوح، بياناتهويةمنالحسابفقط، نصوصالمستخدموموافقةخادمثابتة، رسالتاالعميل/المالكذريتان. more_info/reject للمالك فقطبأوامردائمةوتدقيق؛ mappedcasesمحجوبةحتىالجسر. SQL/static/triggerناجحة وكلالصفوفالقديمةثابتة؛ **لاcasesأوإشعاراتتجريبيةدائمة**. الربطبقرارcanonical، واجهةالعميل/المالكوالاختباراتالفعليةمازالتقيدالتطوير.
- AI مجاني: أغلقت **المساراتالثلاثة** المدفوعة (مساعدالمالك/سؤالالمستند/تحليلالمستند)، دون providerkeys أو تنزيل/تمريرملف أو استخلاصمزيف. 9+6اختباراتقفلأولية،13موضوع/عقدمساعد،5استخلاصمغلق+2عقدمتأثر،7widget+1defaultsummary جديدةنجحت دونإعادةالأخرى.
- **المساعدالمجاني موصول فعليًا بFlutter** داخلشاشةالأدلةالحالية. بناءواحد51ثانية `free-owner-assistant-web-build-source.json` JS23b526a68069d20316abd041854270fec0177e06bd96c0021be4207193d5a207. EN1440summary+profitوAR390summaryثمprofit-onlyنجحت فعليًا؛ لا تغييراتعمل/عدادات. الأدلة `free-owner-assistant-browser-en-proof.json` و`free-owner-assistant-browser-ar-summary-accepted.json` و`free-owner-assistant-browser-ar-profit-proof.json`. الصورالفعلية في `outputs/free-owner-assistant`. فشلتاARIA/scrollواختيارpopupكانتا أداةفحص فقط؛ أصلحتبدونتغييرالمنتجأوإعادةsummaryالعربيبعدقبوله.
- تسعةموضوعاتمحددةفقط منSupabase: لا محادثةعامة/توقعات/ربحمختلق/إجراءآلي. الأدلةالمالية225330تتطلبsessionالمالكالحقيقيةالحالية، معثباتالتجميعالأصلي. بياناتالصور QA محليةوليستتقريرإنتاج.

## المهمة الحالية والخطوة التالية

1. راجع ثم نفّذ **أدوات QA الجديدة فقط**: `tools/offline_reward_reservation_fixture.py` (prepare/cleanup) و`tools/offline_reward_reservation_concurrency.py`. مصدرمحفوظ+syntaxفقط؛ لمينفذالمُنتِجبعد. يستخرجsetupالسابقالناجحويعدّهلفرعQAجديدوفاتورةواحدةوسعرDBحقيقيومكافأةاختبارthreshold1. journalقبلالإرسال، ملكيةحقيقيةلـowner_session_id، لا Auth/HRجديدين؛ gateيرجعfalse+CHECKقبلCOMMIT. بعداختبارالحجزحَرّرholds، ثمrefund/reversal/close/hide/oldhash/INV+1/BKGثابت. لا تعِدمنتجالتزامنالقديمالمقبول.
2. جسرطلباتالاسترجاع إلىcanonicalclaimsالموثوقةقيدكتابةمصدرجديد بواسطةمهمةpayment_owner_ui. لا موافقةبالهاتف/الإيميل وحدهما، ولا ربطأونقلمكافآتبدونالدليلومراجعةالمالك. 225006نهائيbe2a083... و225809نهائيa0a4b107... لا تعدلهما. unknownreceiptNULLprofile يبقىطلبًا غيرقابلللربطحتىتحققحقيقي؛ لا تسريببياناتقديمة.
3. source-only لتحسينworker عبرتجميعأحداث **نفسorderالمرئيةوالمستحقةفقط** قيدمهمةpaymob_edge؛ لا cron/queueجديد أوتغييراتماليةمزامنة. لا تطبقهقبلتحققskiplocked/عدمفقدالأحداثالجديدة/poison.
4. بعدالحجزالمؤقت: الموافقةالماليةالمستقلةوالديون/الإلغاءوissuer/العمولاتقبلالخصم، ثم UI/القبولالحقيقي؛ لاصرفعندمجردمعرفةالهاتف، لابريدأوكلمةسرفيالكاشير. بعده بقيةAI/الأمان والشركات/الأساطيل/ETAالممكنةمحليًا. nativeغيرمعتمد؛ لا تعِدالمحاكياتالمسببةلضغطVMدونسبب. Paymob/ETA/live والنشرمعلقةعلىبياناتواعتمادوموافقةخارجية.

## حفظ وتشغيل

- `work/runtime/current-platform-checkpoint.txt` يحدد أحدثsource+Gitcheckpoint. المصدرانوالتغييراتغيرالملتزمبها محفوظةبأرشيفاتخاصة، لا تعِدإنشاءالمشروع.
- أحدثنسخةDBقبلتطبيق225604/225809: `work/backups/before-typed-offline-reservations-20261115/sabiha-local-20261114T232458Z-81a165.enc`،28كائنًا؛ المفتاح0600منفصل ولايُعرض. أنشئنسخةحديثةقبلإنتاجfixtureالماليالتالي. لا تستعدفوققاعدةقائمة.
- `reward-schema-local-applied.json` هوledgerالتطبيقالمحليوالـSHA؛ لمتُختمmigrationhistory. ملفاتSQLالمطبقةimmutable؛ أيإصلاحبترحيلCLIجديد.
- البيئة127.0.0.1 فقط: API54321،DB54322؛ Flutter8080/8501 وEdge المحليsession76481. لا builds/testsطويلةجاريةعندكتابةهذاالملخص. المهامالفرعية source-only، الأسماءقديمة ولا تعنيإعادةاختباراتالرواتب.
- الاختباراتمتجهةللعناصرالجديدة. قبولالكود/الويب لايعنيجاهزيةالمشروعأوiOS/Android. النواقصمعلنة؛ لاتبنِنتيجةاكتمالمنعددالاختبارات.

---

# PROJECT_HANDOFF — Sabiha Hub

الحالة: **استؤنف بطلب المستخدم، 14 نوفمبر 2026**. المرجع الأحدث هو سجل الاستئناف أدناه؛ أقسام التوقف السابقة محفوظة للتاريخ. جميع الملفات محفوظة على القرص؛ لم يحدث نشر أو دمج أو تعديل لبيانات الإنتاج.

## نقطة الاستعادة

- Flutter: `/Users/user/development/sabiha_hub`
- فرع التطوير الحالي: `codex/admin-accounting-console`؛ التغييرات الحالية باقية غير ملتزم بها، دون stash/reset/حذف.
- نسخة المصدرين وحالة Git والأدلة: `/Users/user/Documents/Codex/2026-11-12/v/work/checkpoints/pause-20261114T135007Z`. راجع `manifest.json` للتحقق من بصمات الأرشيفات. نسخ Git والملفات خاصة ولا تُرفع إلى مستودع عام.
- نسخة قاعدة البيانات والتخزين المحلية المشفرة بعد آخر ترحيل مطبق: `/Users/user/Documents/Codex/2026-11-12/v/work/backups/pause-20261114/sabiha-local-20261114T134926Z-c9546a.enc`، تشمل 28 كائن تخزين. فُحص التشفير؛ لم يكرر اختبار استعادة كامل لهذه النسخة. المفتاح منفصل محليًا بصلاحية 0600؛ لا تعرضه.
- لا تستعد فوق مشروع أو قاعدة قائمة. فك الأرشيف في مجلد جديد للمراجعة أولًا. قرص البيئة المحلية محفوظ أيضًا.

## ما اكتمل واختُبر قبل التوقف

- أرقام حجز وفاتورة مختصرة ومتسلسلة مع UUID داخلي، منع التكرار والتزامن، بحث بالأرقام/الهاتف، تواريخ وحالات مترجمة، PDF عربي/إنجليزي A4 و58/80 وQR. رحلة عميل فعلية سابقة ناجحة في Flutter بالعربية390 والإنجليزية1440؛ الأدلة محفوظة ولم تُكرر دون داعٍ.
- سياسة دفع مستقبلية للمالك بإصدارات ثابتة وتدقيق؛ مساواة الكاش والبطاقة، الرسوم الإضافية ممنوعة على الخادم. تجهيز Paymob Sandbox والتحقق من HMAC وإعادة الإشعارات؛ اختبارات المنطق والطلبات السلبية المحلية ناجحة، دون اتصال تاجر أو أموال حقيقية.
- تعديل/إلغاء الحجز المقيد، استعادة طلب المتجر بعد انقطاع الرد وإعادة التشغيل، واختبار اتصالين حقيقيين لمنع تكرار الطلب والمخزون؛ اختبارات SQL عادت ببصمات السجلات العامة والخاصة إلى الأصل.
- HR: حضور ورواتب وعمولات قبل الخصم وسلف ومكافآت وإجازات واعتماد ثابت؛ التوظيف وCV خاص وإعادة محاولة الرفع؛ اختبارات موجهة ناجحة. التفاصيل والحدود في تقرير المتابعة.
- دخول المالك و6 حالات شاشات فعلية عبر RPC نجحت؛ اللقطات في `/Users/user/Documents/Codex/2026-11-12/v/outputs/owner-current-20261114`. بياناتها QA محلية وليست أرقام إنتاج.
- تحسين مسافة تنبيه سياسة الدفع على الموبايل: اختبار العربية390 ناجح. تحسين تواريخ تحليل الأعمال: حالتا AR/EN ناجحتان قبل إضافة لوحة AI الاختيارية التالية.
- طابور استقبال VIP من شاشة الفحص الحالية: ترحيل `20261114133129_wash_reception_priority_queue.sql` **مطبق محليًا فقط**. صلاحيات المالك/مدير الفرع، الموظف يرى المسند إليه، أولوية VIP ثم الوصول، تكرار الطلب ومراجعة الإصدار والتدقيق. SQL ناجح وبصمة كل الجداول قبل/بعد متطابقة؛ 2 اختباري منطق و4 حالات واجهة EN1440/AR390 ناجحة بعد إصلاح بيئة الاختبار. لا تغيير لحالات الدفع أو الغسيل.

## آخر عمل جارٍ — لا تعتبره مكتملًا

### 1. دورة زيارات الولاء الجديدة

- `supabase/migrations/20261114133029_canonical_loyalty_visit_earning.sql`: **مسودة محفوظة، غير مطبقة وغير مختبرة في SQL**. تحتوي دفتر زيارات ثابتًا، عكس الاسترداد، أحداثًا دائمة مستقلة، عامل معالجة واحد لكل معاملة، تفعيلًا صريحًا للحجوزات المستقبلية، وصلاحيات المالك وملخص العميل لنفسه.
- الجدولة معطلة افتراضيًا ولا توجد تفعيلات مزروعة. لم تُنشأ بعد: ترحيل تسجيل cron، اختبار SQL، أداة تزامن فعلية. لا تطبق المسودة قبل مراجعتها وإكمال هذه الاختبارات.
- `lib/loyalty_visit_lifecycle.dart` محفوظ: لوحة تحقق/تفعيل للمالك وبطاقة زيارات مستقلة عن النقاط القديمة. اختباراتها الموجهة **6/6 ناجحة**: منع التفعيل دون رصد المعالج، المنع عند رفض الصلاحية، هوية إعادة الطلب، وعدم تحويل البيانات المفقودة إلى صفر.
- رُبطت المكونات في `lib/loyalty_policy.dart` و`lib/main.dart`؛ **الربط الكامل والتحليل والبناء بعد هذه الإضافات لم يختبر بعد**. يتوقع RPCs المسودة: `get_loyalty_visit_lifecycle`, `activate_loyalty_visits`, `get_my_canonical_service_visits`. فشل قراءة ملخص الزيارات يعرض «غير متاح» ويحافظ على العروض والنقاط القديمة.
- الاستبدال غير مفعّل، ولا يوجد خلط مع دفتر النقاط القديم أو تعديل لفواتير قائمة.

### 2. مساعد AI اختياري للمالك

- ملفات `supabase/functions/owner-evidence-advisor/handler.ts` و`index.ts` واختبارات `supabase/functions/tests/owner_evidence_advisor_test.ts` محفوظة.
- يعتمد بيانات مجمعة معتمدة دون بيانات شخصية، ويختار أولويات إجراءات نوعية محددة مع مراجع أدلة؛ لا يعرض أرقامًا أو أرباحًا أو ادعاءات حرة من النموذج. الخدمة معطلة دون إعداد صريح، ولا استدعاءات فعلية لمزود AI أثناء العمل.
- ترحيل `20261114134031_owner_evidence_ai_budget.sql` واختبار `supabase/tests/owner_evidence_ai_budget.sql`: **غير مطبقين وغير مختبرين محليًا**؛ حد ذري3 محاولات للمالك/يوم.
- تعديل `lib/owner_business_insights.dart` و`test/owner_business_insights_test.dart` و`supabase/config.toml` محفوظ.
- اختبارات Edge بمزود محاكى: **9 ناجحة**. اختبارات الواجهة: **4 ناجحة وواحد فشل**: `Optional AI stays disabled when server reports no configuration`، عند السطر151 في ملف الاختبار. اقرأ `/Users/user/Documents/Codex/2026-11-12/v/work/runtime/owner-evidence-advisor-ui-tests.log` أولًا؛ لا تفترض أنه عطل إنتاج أو تعِد بناء الشاشة قبل التشخيص.

## الاختبارات والبناء غير المكتملة

- لا تحليل شامل ولا بناء Web/Android بعد إضافات الولاء وVIP ومساعد AI الأخيرة. آخر تحليل شامل وبناء Web وAndroid Debug ناجحة **قبل هذه الإضافات**. لا تنسب APK المحفوظ إلى المصدر الحالي.
- APK السابق ثُبّت على محاكي Android لكن المحاكي تعثر عند البداية؛ واجهة Flutter ورحلة Android الحالية **غير معتمدتين**. المحاكي متوقف.
- iOS غير معتمد؛ أدوات Xcode الحالية غير متوافقة مع متطلبات Firebase، ويلزم بناء وتشغيل فعلي بعد إصلاح الأدوات.
- لقطات المالك المحفوظة تسبق إصلاح المسافة/التواريخ والإضافات الأخيرة؛ يلزم إعادة اللقطات المتأثرة بعد بناء ناجح فقط.

## الخدمات عند التوقف

- لا عمليات بناء أو اختبارات أو محاكيات متروكة عمدًا. أُوقف خادم Web المحلي8080.
- تأكد الإيقاف النظيف لبيئة `sabiha-local` بعد حفظ النسخة المشفرة، وأُغلقت المنافذ8080 و54321 ولا توجد عمليات بناء/اختبار/محاكي متبقية. أُوقفت أيضًا عمليتا Gradle/Kotlin الخاملتان الخاصتان بالبناء؛ راجع `/Users/user/Documents/Codex/2026-11-12/v/work/runtime/pause-local-stack-stop.log` و`pause-shutdown-verification.json` للتأكيد النهائي. قرصها وبياناتها محفوظة، ولم تُحذف الحاويات أو الأقراص.
- تعطلت البيئة سابقًا مع المحاكي ثم استعيدت. لا تعطل إعدادات الأمان أو تعِد إنشاء البيانات بسبب تحذير شبكة. إعدادها6جيبيبايت/4نوى؛ Gradle3جيبيبايت وعاملان. تجنب تشغيل المحاكي والبناء الثقيل بالتوازي.

## أول خطوات الاستئناف

1. اقرأ هذا الملف وحالة Git والأدلة أولًا، ولا تعِد الاختبارات الناجحة دون اختلاف مؤثر.
2. شغّل البيئة المحلية وحدها وتحقق من الاتصال؛ لا تغيّر Supabase الإنتاج.
3. أصلح الاختبار الواحد لمساعد AI، وراجع ترحيل ميزانية الطلبات ثم اختبره بالتراجع والبصمات.
4. راجع مسودة الولاء وأكمل جدولة المعالج واختبارات SQL والتزامن والانعكاس عند الاسترداد؛ لا تدّعِ الاحتساب التلقائي قبل تشغيل مجدول حقيقي ناجح.
5. اختبر ربط المالك والعميل، ثم تحليل Flutter والبناء واللقطات المتأثرة. تابع المتبقي في `docs/PAYMENTS_HR_CONTINUATION_2026-11-14.md`.

## متطلبات خارجية وباقي النظام

Paymob Sandbox ومفاتيح التاجر، خدمات الإشعارات ومزود AI، التوقيع وحسابات المتاجر وأدوات iOS وجهاز Android مستقر، قواعد الأجور القانونية والجداول والتكاليف الفعلية وتسويات البوابة، واستبدال الولاء. لا موافقة على تحصيل حقيقي أو رسوم بطاقات أو نشر ضمن هذه الجلسة. راجع `docs/HOSTED_READINESS_REVIEW_2026-11-14.md` قبل أي خطة نشر؛ مخطط الإنتاج أقدم من المحلي.

## سجل الاستئناف — 14 نوفمبر 2026

- استعيدت البيئة المحلية دون إعادة إنشاء أو حذف بيانات. نسخة مشفرة قبل تغييرات المرحلة: `work/backups/resume-before-loyalty-20261114/sabiha-local-20261114T142906Z-420af7.enc` داخل مساحة المهمة؛ تضم28 كائن تخزين، ولم يُكرر اختبار الاستعادة الكامل.
- أصلح اختبار AI المتعثر: إظهار عنوان التوسيع كاملًا قبل الضغط، وتنفيذ طلب SDK ذي JSON isolate داخل الزمن الحقيقي للاختبار. نجحت الحالة وحدها؛ لا تغيير لتصميم الواجهة. الدليل `resume-ai-ui-fixed.log`.
- طُبق ترحيل ميزانية AI محليًا فقط ونجح اختبار المنع والصلاحيات والحد اليومي، ببصمات متطابقة قبل/بعد التراجع؛ `owner_evidence_ai_budget-stage-proof.json`.
- اختبار HTTP فعلي محلي لخدمة AI: الزائر401، العميل403، الموظف403، المالك200 مع الخدمة غير مهيأة. لا تغير للحصة ولا اتصال بمزود خارجي؛ الشبكة قُيدت إلىlocalhost. الدليل `resume-ai-advisor-http-proof.json`.
- كشف التحليل تعارض اسم زر التفعيل مع دورة حياة State.activate؛ أُعيدت تسمية المعالج الخاص، ونجح اختبار التفعيل وإعادة طلبه وحده. أُصلحت ملاحظات الأقواس، والتحليل الكامل بلا ملاحظات: `resume-integrated-analyze.log`.
- بناء الويب ومراجعة دورة الولاء واختباراتها الجديدة قيد التنفيذ؛ لا تدّعِ نجاحها قبل إضافة النتائج اللاحقة. لا نشر أو تعديل للإنتاج.

## إضافات المستخدم اللاحقة — تُنفذ دون إلغاء العمل الجاري

- طلب نظام العروض المصورة والولاء المرن وتجميع الخصومات وتحليلاتها مسجل بالتفصيل في `docs/ADVANCED_OFFERS_LOYALTY_PLAN.md`. الأولوية بعد المسار الجاري؛ لا إعادة بناء للمكتمل.
- طلب Walk-in في الكاشير: بحث هاتف دقيق بصلاحيات محدودة، سيارات ورصيد ومكافآت، زيارة مباشرة مرتبطة بفاتورة دون حجز مسبق، واستبدال ذري مع موافقة عميل مستقلة عن معرفة الهاتف. دعم زيارات/غسيل مجاني ونقاط، المعاينة والإلغاء والاسترداد والتزامن وسجل التدقيق وAR/EN. إعدادات المالك تتحكم بالقنوات (حجز/Walk-in/كلاهما)، الخدمات والحدود والتجميع وصلاحيات الكاشير والتقارير. تُنفذ في مرحلة الكاشير بعد إنهاء اختبارات المسار الجاري؛ لا تعطيل أو إلغاء له.
- لا طلب مراجعة بعد كل قسم؛ تستمر المراحل الآمنة تلقائيًا وتجمع ملاحظات المراجعة النهائية. لا يعني ذلك تفويض النشر أو تعديل الإنتاج أو المدفوعات الحقيقية.
- التصميم الأمني المقترح لموافقة العميل في Walk-in: تأكيد من حسابه الموثق مرتبط بطلب محدد (عميل/سيارة/خدمة/قيمة/كاشير/فرع/مدة)، ذو استخدام واحد. OTP على قناة موثقة يتطلب تكاملًا خارجيًا؛ لا بديل غير آمن بمعرفة الهاتف أو موافقة الكاشير وحده. لم تُنفذ هذه الإضافة بعد.

## آخر نقطة تحقق فعلية بعد استئناف العمل

- اكتمل اختبار الاحتساب وعكس الاسترداد والتزامن والمعالج المجدول محليًا؛ الأدلة في `work/runtime/resume-loyalty-concurrency-proof.json` و`resume-loyalty-lock-timeout-proof.json` داخل مساحة المهمة. نجحت8 حالات متصفح احتساب/عميل/VIP AR390/EN1440.
- اكتمل محرر القواعد:6 اختبارات Flutter +SQL بالتراجع والبصمات +اختبار فعلي من Flutter بحفظ إصدارين،6 لقطات AR390/EN1440؛ `owner-redemption-rules-browser-proof.json`. فشلت محاولتان سابقتان بسبب محددات نص ثابتة في طبقة canvas؛ أصلح الاختبار فقط، وأرشفت أدلة المحاولات. لا فشل واجهة أو وصول متبقٍّ في هذه المرحلة.
- جميع إعدادات الاختبار مخفية والسياسات معطلة بعد الاختبار. لم تتغير السجلات السابقة، ولم تنشأ حجوزات أو فواتير أو مدفوعات من اختبار محرر القواعد.
- نجح Web لمحرر القواعد، وتحليله الموجه بلا ملاحظات. آخر APK ناجح يسبق إضافة هذا المحرر؛ التشغيل الحالي على Android/iOS ما زال غير معتمد. لا تعِد الاختبارات الناجحة دون تغيير مؤثر.
- المتبقي الجاري: الاستبدال الفعلي قبل إصدار الفاتورة، تخصيص الزيارات والديون/المراجعة وفق القواعد، وربط العميل والمستندات. **غير مطبق ولا مختبر بعد** في ملفات:
  - `20261114150906_reward_visit_lots_quotes_and_rules_binding.sql`
  - `20261114150907_atomic_reward_service_booking.sql`
  - `20261114151246_reward_invoice_truthful_documents_and_legacy_guard.sql`
  هذه مسودات تطوير في مجلد الترحيلات؛ لا تنفذ `migration up` جماعيًا أو تستوردها إلى الإنتاج. التطبيق المحلي يتم ملفًا محددًا بعد مراجعته واكتماله فقط.
- ترحيلات الاستئناف المطبقة محليًا: ميزانيةAI134031، محركالزيارات133029، تسجيلالمعالج143011، مهلةالقفل144646، قواعدالمالك145141. لا تكرّر ملفات CREATE لهذه الجداول دون فحص وجودها؛ لا سجل نشر جديد للإنتاج.
- مرجع الأدلة المجمع: `work/runtime/resume-verification-ledger.json`. المرجع التفصيلي: `docs/PAYMENTS_HR_CONTINUATION_2026-11-14.md`. الاستبدال ليس مفعّلًا بمجرد حفظ القواعد، ولا تُعد المسودات القادمة منجزة.

### تحقق مستندات المكافأة — عرض فقط قبل ربط قاعدة البيانات

نجحت6 اختبارات جديدة لعرض فاتورة المكافأة والبطاقات والدفع؛ طُبعت6 ملفات PDF AR/EN بأحجامA4/58/80، وفُكّت6 رموزQR وفُحصت نماذجها بصريًا. الأدلة `reward-invoice-presentation-tests.log` و`reward-pdf-render-proof.json`، والملفات في `outputs/reward-invoice-qa`. هذه مستندات اختبار للعرض وليست دليلًا على اكتمال إنشاء الحجز/الفاتورة الحقيقي؛ ترحيلات التنفيذ المالي الثلاث ما زالت غير مطبقة.

نسخة مشفرة قبل تطبيق المسار المالي الجديد: `work/backups/before-reward-checkout-20261114/sabiha-local-20261114T153128Z-645702.enc` (28كائن تخزين، التشفير مفحوص، لا إعادة لاختبار الاستعادة الكامل).

إضافة ضرورية للمسار الجاري: محاولة حجز محفوظة على الخادم تحمل الحمولة الدقيقة ونوع العملية، ومعرّف UUID فقط محليًا. عند غموض الرد تُقفل الحقول وتغيير الوضع في الحجز العادي والمكافأة؛ لا يكفي غياب نتيجة بحث لإعلان الفشل. إغلاق المحاولة يحتاج حالة منع دائمة يتحقق منها الخادم، حتى لا ينشئ طلب متأخر حجزًا بعد فتح النموذج من جديد. يجري تنفيذ هذا العقد؛ لا يُدّعى نجاحه قبل اختباره.

## العملاء بدون تطبيق — إضافة المستخدم، محفوظة دون تعطيل العمل الجاري

- المرحلة المناسبة: أساس هوية العملاء ثم Walk-in والكاشير والولاء، بعد تثبيت مسار حجز المكافأة الجاري. لا إعادة بناء للمكتمل.
- ملف عميل مستقل عن Supabase Auth: الاسم والهاتف الموحد والسيارات والموافقة، مع بحث كاشير محدود الصلاحيات ومنع التكرار والتزامن. لا إنشاء حسابات Auth وهمية ولا تغيير UUID أو مفاتيح العلاقات الحالية.
- الزيارة والفاتورة والدفتر مرتبطان بملف العميل؛ الاحتساب فقط بعد اكتمال الخدمة وتأكيد الدفع. الاستبدال يحتاج إثبات ملكية وموافقة مرتبطة بالعملية؛ الهاتف وحده ليس تفويضًا.
- الربط اللاحق بالتطبيق يحتاج تحقق هاتف موثوقًا ودليلًا حديثًا من الخادم ومسار تعارض/مراجعة، مع حماية تغيير الرقم وإعادة تدويره. لا دمج تلقائي لأشخاص مختلفين ولا كشف سجل عبر البحث بالهاتف. مزود OTP خارجي لم يُجهز بعد؛ يمنع الربط والاستبدال غير الآمن عند غيابه.
- إعدادات المالك تشمل أهلية Walk-in ومعدلات الخدمات والمراجعة وتقارير العملاء المرتبطين وغير المرتبطين وتحليلات العودة؛ الاختبارات المطلوبة تشمل الرحلة الكاملة والتزامن والإلغاء والاسترداد وتغيير الهاتف والصلاحيات ببيانات معزولة فقط.
- حالة الإضافة: مراجعة البنية وخطة توافق جارية؛ لم تُنفذ أو تُختبر بعد. لا نشر ولا تغيير إنتاج.

## تصحيح أحدث لحالة مسار الاستبدال الجاري

العبارات السابقة عن عدم تطبيق مسودات الاستبدال تاريخية. طُبقت محليًا فقط A/B/C (150906،150907،151246) وتصحيحات155346/155548/155954 حسب `reward-schema-local-applied.json`. نجح اختبارSQL بالتراجع والبصمات `canonical_reward_checkout-stage-proof.json` والتزامن الفعلي `reward-checkout-concurrency-proof.json` (إعادة الطلب، الاسترداد في اتجاهي السباق، منع الإنشاء المتأخر، حفظ السابق). نجحت20 حالة Flutter للربط و6 لحقيقة الفاتورة و6 ملفاتPDF/QR. اختبار Flutter الفعلي للحجز والتنزيل لم يكتمل بعد؛ يجري بناء Web الحالي وتجهيز الاختبار. يجري تصحيح مركز لقواعد أجيال الزيارات لمنع الشروط القديمة من استهلاك زيارات مرتبطة بشروط أحدث؛ لا تكرار للاختبارات غير المتأثرة. جميع السياسات التجريبية معطلة/مخفية بعد الاختبارات السابقة.

### تحقق لاحق — حماية أجيال الزيارات وحفظ الحالة

- طُبق محليًا فقط `20261114161505_preserve_reward_rule_cohort_order.sql`. نجح الاختبار المركز `reward_rule_cohorts.sql` مع تطابق بصمات كامل قبل/بعد؛ الشروط القديمة لا تستهلك زيارات أحدث، والتجميع الجديد يحفظ انتهاء الزيارة الأصلي وموافقة العميل.
- نجح بناء Web الحالي70.9ثانية مع تطابق بصمات المصدر أثناء البناء؛ `reward-checkout-web-build.log` و`reward-checkout-web-build-source.json`. اختبار المتصفح الفعلي جاهز لكنه ينتظر إصلاح خصوصية معرّفات استهداف العروض؛ لا يُحسب ناجحًا بعد.
- حفظ السجلات السابقة في94جدولًا مؤكد؛ `reward-schema-old-rows-preservation-proof.json`. عدادات المستندات تغيّرت بما يوافق الاختبارات المسجلة؛ لا تدّعِ ثباتها.
- أحدث نسخة DB/Storage مشفرة: `work/backups/reward-checkout-core-verified-20261114/sabiha-local-20261114T161940Z-e77307.enc` (28كائنًا، فحص تشفير دون تكرار اختبار استعادة كامل). أحدث نقطة مصدر/Git في `work/runtime/current-platform-checkpoint.txt`.
- ملاحظة توافق العملاء بدون تطبيق: `customers.id` مرتبط إلزاميًا بـAuth، والبريد والهاتف فريدان، والسيارات مرتبطة بهذا الملف. لذلك لا إدخال زائر في هذا الجدول بحساب وهمي ولا حذف قيدAuth؛ تجري مراجعة سجل هوية إضافي وربط موثق يحافظ على UUID والعلاقات الحالية.

### توضيح المستخدم النهائي — التسجيل بدون تطبيق، دون إيميل للكاشير

الكاشير يُدخل الاسم والهاتف والسيارة والموافقة فقط؛ ممنوع إدخال أو عرض بريد العميل أو كلمة السر أو إنشاءAuth نيابة عنه. يبقى تسجيل التطبيق الحالي بالإيميل وكلمة السر والهاتف وتأكيد البريد. اكتشاف تطابق الهاتف لا يكشف السجل ولا يربطه تلقائيًا. الربط مجاني دونSMS مدفوع: يجري تصميم رمز مطالبة عشوائي سري في إيصال التسجيل (بصمة فقط على الخادم) وموافقة عميل ومراجعة مالك موثقة؛ تأكيد الإيميل أو معرفة الهاتف وحدهما لا ينقلان النقاط أو الفواتير. تغيير/إعادة تخصيص الرقم والتعارض وفقد الرمز تحتاج مراجعة آمنة، ولا تعديلUUID أو علاقات سابقة.

نجح إصلاح خصوصية شروط العروض المستهدفة `20261114162047_whitelist_customer_reward_terms_copies.sql` محليًا واختبار `reward_targeted_terms_privacy-stage-proof.json` بالتراجع والبصمات؛ البصمة الخاصة والموافقة ثابتتان. فحص الدوال المعدلة والتحذيرات الأمنية بلا أخطاء: `reward-cohort-privacy-static-proof.json` و`reward-checkout-security-advisors.log`.

محاولة متصفح المكافآت الأولى توقفت قبل أي حجز/فاتورة/دفع:409عند فتح وردية مالك بسبب وردية سابقة مفتوحة. التنظيف ناجح والسجلات السابقة والعدادات ثابتة. لا تُعد هذه رحلة واجهة ناجحة. الدليل `customer-reward-checkout-browser-proof.json`. يجري إعداد محاولة مصححة بحساب مدير اختبار ذي صلاحية تحصيل، مع فحص قبل الكتابة ودون إغلاق الورديات السابقة أو تغييرصلاحياتها.

### حالة اختبار المتصفح — تحديث دون ادعاء اعتماد

المحاولتان2و3 وصلتا إلى إعداد زيارتين مؤهلتين ثم توقفتا قبل الحجز من الواجهة بسبب أداة الاختبار: اسم التنقل مكرر في طبقة الوصول، ثم اتضح أن مساعد التمرير يرفض شريط التنقل الثابت أسفل الشاشة. ليست أخطاء حجز مثبتة. حُفظت أدلة كل محاولة، ونظفتا بالكامل: رد التحصيل، صفر صافي زيارات، الوردية الجديدة مغلقة ومعتمدة، السياسة معطلة والعرض مخفي. لم تُلمس ورديات المالك السابقة. لا تكرر الاختبارات المالية حتى نجاح فحص تنقل قراءة فقط AR390/EN1440؛ يجري تصحيح مساعد المتصفح أولًا. لا تعتبر رحلة المكافأة الفعلية مكتملة بعد.

### حفظ إضافي بعد اعتماد أساس التسجيل محليًا

نسخةDB/Storageمشفرّة: `work/backups/offline-intake-foundation-verified-20261114/sabiha-local-20261114T165002Z-ebc00e.enc` (28كائنًا؛ سلامة التشفير مفحوصة، لا ادعاء إعادة استعادة كاملة). يجري إعداد اختبار متصفح الكاشير دون تصوير/تسجيل الرمز السري، وعقد المطالبة المجاني التالي مصدر فقط. لا نشر ولا تعديل إنتاج.

### رحلة مكافأة الزيارة — قبول فعلي مجمع

اجتازت AR390العادي ثم المكافأة في محاولات موثقة منفصلة؛ لم تُكرّر بعد نجاحها. اجتازت EN1440العادي والمكافأة والفاتورة الفعالة وPDF/QR والمحفظة في المحاولة الأخيرة، بتأكيدIDsوالسعر137.45قبل إرسال الطلب. استُخدمت حالةPDFالعربية القائمة الملغاة وفُكQRدون فتح الرابط. جميع أدلة المحاولات الفاشلة لأدوات الاختبار مؤرشفة بأسبابها؛ لا تعرضها كنجاحات. التنظيف الأخير كامل، كل السجلات السابقة متطابقة، زيادةBKG/INVثلاثة فقط مطابقة للمحاولة الأخيرة، لا مدفوعات حقيقية. الويب المستخدم يسبق شاشة التسجيل الجديدة؛ يجري الآن بناء واحد حديث لهذه الشاشة.

## أحدث مرحلة هوية العملاء — مطبق محليًا واختبارات محددة

- طبقت `20261114165702_offline_customer_claim_review_records.sql` و`20261114165824_offline_registration_close_fence.sql` محليًا فقط؛ المصدران الأساسيان لم يُعدَّلا. لا تاريخ/نقاط/فاتورة مكشوفة عبر الربط بعد.
- طلب المطالبة المجاني: تأكيد البريد الفعلي فيAuth، رمز إيصال وموافقة، حدود محاولات محفوظة دون rollbackللفشل المتوقع، مراجعة مالك واستثناء موثق عند فقد الرمز، فحص تغيّر الحساب/مجموعة الهواتف والمهلة، سجل ربط منفصل قابل للإلغاء مع حفظ الحقوق والمعرّفات. لاSMSولا إيميل للكاشير. نجحSQLالمركز `offline_customer_claims-stage-proof.json` ببصمات متطابقة قبل/بعد؛ لم يختبرHTTP أو واجهة المطالبة/المالك بعد.
- إغلاق محاولة التسجيل غير المحسومة: قفلUUIDالمشترك وحالة منع دائمة؛ نجاح الحفظ أولًا يعيد الإيصال الفعلي دون إعادة الرمز. نجحSQLبالتراجع `offline_registration_close_fence-stage-proof.json` والتزامن الفعلي بالاتجاهين `offline-registration-close-concurrency-proof.json`؛ حفظ السابق بلا Authأو معاملات مالية. زر الإغلاق فيFlutter قيد التخطيط ولم يُنفذ بعد.
- أول تسجيل حقيقي منFlutter AR390 حفظ ملفًا خاصًا وسيارة وهاتفًا وإيصالًا وطلبًا وتدقيقًا (+1لكل منها)، دونAuthأو حركة مالية. توقف تحقق العرض في نافذة محمية قبل اعتماد ظهور الرمز؛ لم يُحفظ الرمز أو نص الشاشة أو أي لقطة بعد الإرسال. الدليل `offline-registration-browser-proof.json` (ليس نجاحًا كاملًا). السجل السابق ثابت، العدادات ثابتة، المتبقي تشخيص استعادة قراءة فقط للمحاولة القائمة ثم اختبار أجزاء العرض الناقصة.
- الويب الحالي ناجح بالمصدر الجديد `offline-intake-web-build.log` و`offline-intake-web-build-source.json` ببصمات مصدر ثابتة؛ يشمل شاشة التسجيل ومدخل الكاشير، ويستثني أيUIمستقبلية للمطالبة/الإغلاق.

### نجاحات لاحقة دون إعادة اختبارات المكتمل

- `offline-claims-http-concurrency-proof.json` all_passed:true: طلباتHTTPفعلية حفظت محاولات الفشل وحدودالحساب/الإيصال، ومنعت اعتماد العميل/المدير، وجلستان مرصودتان أنشأتا رابطًا واحدًا فقط ثم أُلغي رابطQA. السابق وهويةAuthثابتان؛ لاAuthجديد أو تحصيل أو إنتاج. هذه مرحلة ربط موثق منفصل، لا تعني إظهار التاريخ أو النقاط.
- نجحت استعادة تسجيلARالقائم منFlutter بقراءة فقط: `offline-registration-readonly-recovery-proof-attempt2.json`، لا رمز معاد، والموافقة على غياب الرمز ثم إنهاء تمسحUUIDالمحلي فقط. لا صفوف جديدة أو تغيّر سابق. سبب تعثر الأداة عولج بتحميلUUIDقبلFlutter والاعتماد على عناصر تفاعل فعلية؛ لا تغيير واجهة لهذا السبب.
- أضيفت واجهة الإغلاق الصريح للمحاولة غير المحسومة ومرجع الإيصال الصحيح `enrollment_receipt_id` منفصلًا عن مرجع استعادة الموظف. نجحت8اختبارات جديدة+حالةغيابقديمة محددة وتحليل3ملفات؛ `offline-registration-close-ui-tests.log` و`offline-registration-close-absence-regression.log` و`offline-registration-close-ui-analyze.log`. لا إعادة لبقية الحالات القديمة. هذا المصدر يحتاج بناءWebجديد قبل فحصه الفعلي.
- الجاري: وحدتاFlutterللمطالبة ومراجعةالمالك، مع محاولات أوامر مالك محفوظة علىالخادم وإغلاق ذري عندالانقطاع، وإضافةlink_idلقائمة المالك. لا تعد هذه المحولات أو واجهات المطالبة مكتملة بعد. تُجهّز أيضًا خطةWalk-inTypedمتوافقة معAuthوالملف المستقل دون حجز أوAuthوهمي.

## إضافة المستخدم — ETA والشركات والأساطيل (لا توقف العمل الجاري)

أُضيفت المتطلبات كاملة إلى `docs/ETA_COMPANIES_FLEETS_PLAN.md` مع مراجعETAالرسمية التي روجعت14نوفمبر2026، وتسلسل الأطراف/المركبات/العقود/الديون/التجميع/الضرائب/المحولات/لوحةالمالك. لاPDFأوQRداخلي بوصفه مستندETAمعتمدًا، ولا14%افتراضية، ولا إرسال أو تغييرإنتاج. التجميع الدوري ليس إذنًا بتأخير مستند ضريبي أو تكرار المبيعات. التسجيل والشهادات والتوقيع وبياناتERP/POSوالتصنيفات والتوقيت الفعلي وموافقةالإنتاج ما زالت متطلبات خارجية. هذا تخطيط موثق فقط، لا ادعاء تنفيذ أو قبول. تُنهى مهام التسجيل/الربط/Walk-inالجارية أولًا ثم تنفذ الإضافة حسب الاعتماديات دون إعادة المكتمل.

## نقطة متابعة دقيقة — قبل تطبيق Walk-in المالي

- أوامر مراجعة المالك مطبقة محليًا `20261114171803_offline_claim_owner_command_recovery.sql`؛ تحليل الدوال0أخطاء، SQLبالتراجعPASS، والتزامن الفعلي5حالاتPASS `offline-claim-owner-command-concurrency-proof.json`. استخدمother_customerبحصة مشروعة، دون إعادةتعيين حدود أوAuthجديد. حصةother_customerأصبحت3طلبات/الساعة وقتالاختبار، وcustomer7؛ يجب فحص الوقت الفعلي قبل رحلتيUIالجديدتين.
- وحدتاالمطالبة والمراجعة موجودتان في `lib/offline_customer_claim.dart` وربطتا ببطاقة واحدة في حساب العميل وإجراءمالك فيقسمSecurity. نجحت10اختبارات+إعادةحالةARضيقةبعدتعديلالتفافالنص وتحليل main/module/test بلا ملاحظات. الويبالمجمّع ناجح51.7ثانية، مصدرثابت `offline-claim-ui-web-build-source.json`. لا اعتمادفعلي لرحلةالربط منالواجهة بعد.
- أولمحاولةUIمجمعة حفظت ملفاستقبالARواحدًا دونبريد/Auth، ثم توقفت قبلأيطلبمطالبة بسبب قراءةقيمSelectableTextمنDOM. لم تُحفظأسرار/بصماتها أوصوربعدالإرسال. التنظيف حسمUUIDالاستقبال، لاLinks/Claims، السابقوالعدادات/Authثابتون. يجري تشخيصقراءةفقط لمرجعإيصالقائم عبرShadowDOM/حقولالوصول، دونتسجيلعميلجديد أوخفضالحصة.
- توافقالموقعالقديم للعمولات مكتملبالمصدر: `sabiha_hub_app.py` يمنعكتابةtyped/unknowninvoiceأوإجماليعمولةغيرمعلوم، ويصونالسلف. نجحت6اختباراتجديدة+3قديمـةمرتبطة. الأدلة `website-typed-commissions-proof.json` و`website-typed-commissions-tests.log`؛ نسخةموقعكاملةقبلالتعديل في `work/checkpoints/website-before-typed-commissions-20261114T172921Z` بمساحةالمهمة. لم تُنفذطلباتAPI/DBحقيقية للموقع.
- Walk-inالمالي مصدر فقط **غيرمطبق**: `20261114172315_offline_walk_in_service_and_frozen_commissions.sql` و`supabase/tests/offline_walk_in_services.sql`. آخرSHAمُعلن98614f8d... بعدإصلاح اكتشاف/إقرار تنفيذالمالك وحالةالتحصيل/الإلغاءالحية. مراجعةمستقلةنهائيةللتصحيحين مطلوبة؛ dry-runالأولقبلالتصحيحين تراجعكاملًا ولميعتمدالمخطط، ولهإشارتاStaticمعروفتانلشكلNEW/OLDباختلافجدولTrigger.
- أُخذخطأساسقبلWalk-in في `work/runtime/before-walkin-schema-existing-rows.json` معأداةتحقق `verify_walkin_schema_preservation.py`؛ يقارنكلالقيمالسابقة، بمافيهreward_snapshotالقائم، ويستثنيعمودcommission_modelالجديدفقط، ويتحققأنالفواتيرالسابقةتظلlegacy_scalar. لا تُعد baselineالأصلي للمرحلةالسابقة أوتكتبفوقه.
- يمنعتطبيقDDLأوكتابةصفوفأثناءاختبارالمتصفحذيالبصمات. بعدانتهاءالتشخيص: إصلاحالوصولالضروريإنثبت، ثمUIالحالاتالناقصةفقط، و/أوإطلاقفحصWalk-inبالتنسيقبينالعمليات. لاعملمكتملمعادولاProd.
- إضافةETAوالشركات موثقة في `docs/ETA_COMPANIES_FLEETS_PLAN.md` ومراجعالمواصفاتالرسمية؛ لمتنفذ/تُختبرولا إرسالETA. لااعتبارPDF/QRداخليقبولًا رسميًا ولا ضريبة14%افتراضية.

## قبول الجزء المالي الأول للزيارة المباشرة — محلي فقط

- طُبق المصدر98614f8d...للترحيل172315مرةواحدة محليًا بعدنسخةمشفرّة `work/backups/before-walkin-financial-20261114/sabiha-local-20261114T180408Z-e1798b.enc`. لمترسلETAأوProd.
- نجح `offline_walk_in_services-stage-proof.json` بالتراجعوالبصمات. أولمحاولةfixtureتوقفتقبلالتنفيذبسبب120and؛ أُرشفتوأُصلحتالمسافةفيالاختبارفقط، SHAالحاليeab038... . المصدرالمطبقلميتغير.
- `walkin-schema-old-rows-preservation-proof.json`: حُفظتقيم116جدولًا سابقة، بمافيهfrozenreward_snapshot؛ كلinvoiceقديمcommission_model=legacy_scalar، عداداتالمستنداتثابتةقبلالتجاربالحية. static-reviewedلايحتويأخطاءغيرمحلولة، ولهإشارتاNEW/OLDمعروفتانلشكلالجدول أثبتاختبارالدوالالفعليةمساريهما. الفحصالأمنيwarn/errorبلاملاحظات.
- `walkin-financial-concurrency-proof.json` all_passed:true: طلبانمتزامنان→order/invoiceواحد، close/placeبالاتجاهين، cancel/saleبالاتجاهين، getبعدالتحصيلبالحالةالحالية. لاbookings/Authجديد/loyaltyawards/مدفوعاتحقيقية.
- محاولاتsetupالسابقةمحفوظة: موظفQAمرتبطبحجزفامتنعالتعديل، membershipمديرمكررة، ثمPreferrepresentationغيرملائملاختيارأعمدةcatalogالمقيدة. الصلاحياتلمتُضعف؛ استخدمreturn=minimalمعالحفاظعلىالمنع. انتهتكلهابتنظيفالصفوفالجديدةفقطوصفرمستنداتمالية.
- الاختبارالناجحأعاداستخدامفقطعقديQAالمملوكينلمحاولةsetupالأولى للموظفother_employeeوالمديرmanager، ببرهانrows/values/hash، دونأيUPDATEإضافي؛ ends_on=today، وقديبقيانمؤهلينحتىآخراليوم. كلخدمات/فروعQAمخفية، الأموالالمحليةردت، الورديةمقفلةومعتمدةصفر، outbox0؛ لاتصفالعقودبأنهاانتهتقبلآخراليوم. الزيادةالمسموحةINVفقط، BKGبقيثابتًا.
- الجزءيصدرorder/item/invoiceواستقبالreceivedفقطوعمولاتلكلموظفبمعدلاتمجمدة؛ بدء/إكمالالغسيلمازالserver-fencedحتىمحولالسعةالمشتركة. الزيارات/النقاط/استبدالWalk-in/سجلعميلمرتبط/ETAغيرمفعلةبعد.
- وحدةFlutter `lib/offline_walk_in.dart` غيرموصولةولاتدخلbuildالمعروضحتىالآن؛10اختباراتmockوتحليلها ناجحة. ترحيلcontext181431واختبارprivacyمصدرغيرمطبق. تُطبقبعدانتهاءاختبارواجهةالربطالجاريوبتنسيقبلقطةالبصمات.
- A11yالإيصالصححكنصSemanticsساكنيحملالقيمةالفعلية، بعدتبيّنأنstandaloneTextFieldلايملكعميلTextInputفيFlutterWeb. نجحت5حالاتمصدر وفحصknown-referenceبالمتصفحفعليًا `offline-static-known-reference-proof.json` دونكتابة؛ buildالحالي `offline-static-reference-web-build-source.json` JSdfa16d2c... . لابناءأوprobeمكررالحين.
- أُطلقاختبارUIالمجمعAR390/EN1440للتسجيل→المطالبة→المالك→الإلغاءبعدالقبولأعلاه. لاDDLأوكتاباتموازيةحتىينتهي؛ تُحفظالرموزفيRAMفقط، معfencesللمحاولاتغيرالمحسومةوقيامالمالكبإلغاءروابطQAفقط.


لقطة الملخص السابق محفوظة في `docs/handoff_history/current-status-before-20261114T183421Z.md`.


## قبول الربط الفعلي وسياق Walk-in — 14 نوفمبر 2026، 18:42 UTC

- `offline-claim-browser-proof-static-resolved.json`: AR390 وEN1440 فعليان ناجحان: تسجيل الكاشير ← طلب إثبات العميل ← أمر موافقة مالك محفوظ ← حالة العميل ← إلغاء مالك محفوظ. محاولتا مطالبة فقط، والرابطان QA ملغيان. لم تحفظ الأسرار ولم تتغير السجلات السابقة أو Auth أو عدادات المستندات أو المال. أصلح محدد الاختبار لزر حسابي المكرر في accessibility فقط؛ لم يغير التصميم. لا إعادة لهذه الحالات.
- لا يزال `history_wallet_rewards_unavailable=true`: نجاح إثبات الربط ليس عرضًا للتاريخ أو رصيد الولاء بعد.
- نسخة DB/Storage مشفرة: `work/backups/offline-ui-and-walkin-financial-verified-20261114/sabiha-local-20261114T183936Z-9a8bed.enc`، 28كائنًا، تحقق سلامة التشفير؛ لم يكرر تمرين استعادة كامل. مصدر/Git: `work/checkpoints/offline-ui-financial-verified-20261114T183959Z` وبصمة أرشيف محفوظة.
- سياق `20261114181431_offline_walk_in_authorized_context.sql` طُبق محليًا فقط SHA e18900cf...؛ لا رواتب/نسب/بريد/هاتف/تاريخ في خيارات الموظفين. المالك/مدير الفرع خيارات حقيقية؛ الموظف إيصالُه فقط بلا قائمة موظفين أو خدمات.
- فشل أول fixture بسبب أسبقية عامل JSON، قبل أي حفظ؛ حفظ المصدر الفاشل ثم أصلح أقواس الاختبار فقط. اختبار الصلاحيات/الخصوصية rollback ناجح، بصمة قبل/بعد ac110c0741f99c2b6efb90673d627632.
- الفحص الساكن كشف STABLE مع clock_timestamp؛ أضيف ترحيل CLI مستقل184047 يجعل الوظيفة VOLATILE دون تحرير المصدر المطبق. أعيد الاختبار المتأثر فقط ونجح، والفحص الساكن الآن بلا نتائج (`offline-walkin-context-static-fixed-proof.json`).
- وحدة Walk-in لم توصل بعد؛ اكتشف تمرير role المفقود لمستعرض الفاتورة في المصدر غير المستخدم، إصلاح واختبار موجه جاريان. خطة السعة/العمل مصدر فقط؛ ETA/الشركات تخطيط موثق، لا إرسال أو اعتماد أو إنتاج.

### متابعة المصدر بعد قبول السياق

- `offline-walkin-context-security-advisors.log`: فحص الأمان المحلي بلا تحذيرات أو أخطاء.
- خطة القراءة المقيدة `docs/OFFLINE_TRUSTED_HISTORY_READER_PLAN.md` محفوظة؛ لا قارئ أو RLS موسع أو رصيد ضيف منفذ. يلزم مراجعة ترتيب الأقفال والموافقة قبل تفعيل هذه القراءة.
- مصدر السعة `20261114183930_shared_service_resource_occupancy_foundation.sql` جارٍ إعداده مع fixture؛ غير مطبق وغير مقبول بعد. يظل بدء الغسيل للزيارات الجديدة مقفلاً.
- إصلاح role في وحدة Walk-in غير المستوردة جارٍ اختباره بحالة واحدة جديدة فقط. لا توصيل حتى حسم تسليم UUID التسجيل بين الإقرار ومغادرة الشاشة دون فقده عند إعادة التشغيل ودون إبقاء الرمز السري. مسودة الربط خارج ملفات التطبيق المعتمدة حاليًا.

- محول السعة183930 اكتمل كمصدر فقط: SHA6981ceb75fb43cc72a17dd1ab7e5a5c17d68d6168acf35f6ea8c5fc2c5d5f9c3، وfixture `shared_service_resource_occupancy.sql` SHA431cd9d952818643cb3ca4702616c2be0b79db41a0387573958884286f0d01ad. لا تطبيق ولا اختبارات SQL أو تزامن بعد. يحافظ على منطقة زمن الفرع الفعلية، ويستخدم قمة التداخل لا مجموع كل الفترات؛ هذه دلالة مقصودة موثقة وتحتاج قبول الاختبارات. لا API بدء/عمل أو إشارة جاهزية مفعلة.

### قبول إصلاح مستعرض الفاتورة ونقطة المتابعة

- إصلاح تمرير `role: widget.role` داخل `lib/offline_walk_in.dart` غير الموصول بعد؛ الحالة الجديدة الوحيدة `staff invoice route preserves role and omits customer payment flow` ناجحة. نفّذ mock طلب القائمة وحل الفاتورة، وتحقق employee وغياب دفع العميل وظهور طباعة الموظف. التحليل للملفين المتأثرين بلا أخطاء. احتفظت محاولات الاختبار الفاشلة (تهيئة SDK ثم عنصر كسول خارج الشاشة)، دون إعادة10حالات سابقة. لا بناء/نشر أو DB لهذه الخطوة.
- نسخة DB/Storage الأحدث بعد سياق184047: `work/backups/offline-context-verified-20261114/sabiha-local-20261114T184930Z-ed3369.enc`، 28كائنًا، التشفير سليم دون إعادة تمرين استعادة كامل.
- التالي: مراجعة مسودة تسليم UUID بين التسجيل وWalk-in، وتطبيق ربط صغير مع اختبارات إعادة التشغيل/الإقرار أولًا؛ بعدها بناء وواجهة فعلية. محول السعة183930 مصدر غير مطبق؛ تاريخ العميل المرتبط/ولاء الضيف/ETA والشركات ليست مكتملة. لا طلب موافقة بعد كل قسم، وموانع الإنتاج قائمة.


## استئناف المستخدم — أساس السعة المشتركة

- استؤنف التطوير من الحالة المحفوظة، دون إعادة رحلة الربط AR/EN أو اختبار دور الموظف الناجح.
- قبل تطبيق183930 أُصلحت مفاتيح يوم القفل لتستخدم منطقة الفرع الفعلية، كما تستخدم نوافذ الحجز، بدل فرض القاهرة على فرع قد يملك إعدادًا مختلفًا. احتفظ المصدر السابق في `work/runtime/capacity-source-before-review.sql`. SHA النهائي82f3d5ca452811cd3b0dd8b0d70b14f41636fc53cb66df8c26c2de1bcd7a694a.
- `capacity-foundation-dryrun-proof.json`: إنشاء DDL وfixture معًا داخل معاملة رجعت بالكامل؛ خروج0 وبصمة كل السجلات العامة والخاصة ac110c0741f99c2b6efb90673d627632 قبل/بعد. اختُبر التداخل المعروف، قمة الفترات المنفصلة، التأخير الفعلي، عدم ازدواج الحجز/الأمر/الامتداد، حجب الفحص الإلزامي، وثبات الأدلة. بيانات أوقات الامتداد في fixture حسابية معزولة، ليست ادعاء بدء غسيل فعلي.
- طُبق183930 محليًا مرة واحدة بعد نجاح dryrun، مع إثباتSHA في سجل الترحيلات المحلي؛ لم يحرر بعد التطبيق. لم يعد نفسfixture دون تغيير.
- `capacity-foundation-static-proof.json` بلا نتائج، و`capacity-foundation-security-advisors.log` بلا تحذيرات/أخطاء. أساس السعة لا يفعّل وحده بدء/إكمال الزيارة المباشرة أو النقاط أو قائمة العمل. التزامن الفعلي بين مصادر العمل لم يختبر بعد.
- الجاري بالتوازي دون كتاباتDB: وكيل الواجهة يطبق التسليم الدائم الآمن UUID بين التسجيل وWalk-in واختباراته الجديدة؛ وكيل العمل يعد محول الانتقالات الحقيقي؛ وكيل القراءة يعد وصول العميل المقيد للسجل والفاتورة مع موافقة محددة وجلسة فعلية، دون توسيع RLS أو اختلاق نقاط. تطبيق الترحيلات واختباراتDB متسلسلة لدى الجذر فقط.
- راجعت مراجع Supabase الرسمية للجلسات (https://supabase.com/docs/guides/auth/sessions) والتغييرات الحديثة؛ لا ترقية SDK أو إعداد إنتاج. يتحقق القارئ المقترح من session_id وسجل الجلسة وnot_after، ولا يدعي أن وجود الصف وحده يطبق كل حدود عدم النشاط المؤجلة.

### قارئ السجل المرتبط — أساس محلي معطل حتى القبول

- المصدر185540 SHAe87e427c16a91c936108b0f92b86c56c8d2e45244e22a1bdd5182160378d2377 فُحص ساكنًا داخل DDL متراجع بلا نتائج (`offline-history-static-dryrun-proof.json`).
- `offline-history-fixture-dryrun-proof.json`: DDL واختبارات الجلسة/الموافقة والخصوصية والتاريخ والفاتورة والهوية والإلغاء كلها رجعت، خروج0 وبصمة c46ef5e6b061adcab8f8b967bc94b4e8 قبل/بعد. لم تعَد الحالات القديمة. جلسات SQL الاختبارية معزولة وتراجعت؛ لا حسابات Auth جديدة.
- نسخة قبل التغيير: `work/backups/before-trusted-history-20261114/sabiha-local-20261114T190235Z-eee8f2.enc` تشمل28كائن تخزين، تشفير سليم دون إعادة تمرين استعادة.
- طُبق185540 محليًا مرة واحدة؛ `private.offline_history_runtime.enabled=false`، لا زر تفعيل للعميل. APIs: get_my_offline_history_context، accept_my_offline_history_scope، get_my_offline_visit_history، get_my_offline_invoice_document. لا توسيع can_read_invoice/RLS ولا تغيير UUID/ملكية السيارات أو مكافآت/نقاط ضيف.
- القراءة تتطلب الجلسة الحقيقية والبريد المؤكد وإثبات الرابط والموافقة الثابتة الخاصة بالتاريخ؛ الإلغاء أو تغير الهوية يحجب الطلبات الجديدة. QR الحالي منفصل ومسار قراءة QR لهذه القناة غير منفذ بعد.
- المطلوب التالي: HTTP وتزامن حقيقي للقارئ ثم محول Flutter/PDF؛ لم تنفذ هذه الاختبارات بعد. سكربت `tools/offline_walk_in_browser.py` مسودة محمية لا تسمح --execute، ستكتمل محدداته بعد توصيل الواجهة؛ يعيد استخدام إيصالات QA المعروفة بدل تكرار إنشاء العملاء/الأسرار.

### قبول HTTP/تزامن قارئ التاريخ، وتوصيل مصدر الزيارة

- `offline-history-http-concurrency-proof.json` ALLPASS: طلبا مطالبة فقط، واحد لكل حساب اختبار موجود؛ فاتورتا زيارة QA قبل/بعد الربط، وموافقات محددة للتاريخ، HTTP فعلي ورفض الفاتورة الأجنبية والجلسة المحذوفة بتسجيل خروج محلي، والتزامن في ترتيبَي القراءة/الإلغاء مع انتظار حقيقي وحد20.01ثانية. لا إعادة لهذه الحالات على نفس المصدر.
- كل الروابط QA ملغاة والفواتير غير المدفوعة void، gateعادfalse وoutbox0 دون تفريغ أي وظائف. لم تتغير سجلات Auth أو العقود QA المستعارة أو السجلات السابقة؛ فقط تخصيصاINV جديدان، وبقيBKG ثابتًا. لا مدفوعات أو نقاط أو حسابات جديدة.
- مصدر تسليم التسجيل→Walk-in موصول الآن داخلcashier/registration/module، لكنه لم يُبنَ أو يُختبر في المتصفح بعد. 11حالة جديدة نجحت، ثم راجع الجذر مسار clear-failure→Done والتخلي الصريح عن سياق قديم؛ أضيف إصلاح وحالتان جديدتان فقط ونجحتا. لم تُعد11الحالات. التحليل المتأثر سليم. الإثباتان `walk-in-handoff-source-proof.json` و`walk-in-handoff-discard-source-proof.json`، ونسخ ما قبل التعديل مشار إليها فيهما.
- أضيف مسار واحد فقط في main.dart لسجل الاستقبال السابق من صفحة الحساب؛ نسخةقبلالتعديل `work/runtime/main-before-offline-history-tile.dart`، والفرق `offline-history-profile-route.patch`. فحصه ينتظر تجميد ملفاتHistory/Invoices الجديدة.
- وكيل التاريخ يعمل في offline_history.dart وinvoices.dart وترحيل191243: قارئ token مقيد، fallback للعميل عند42501فقط، لا توسيعRLS، وتحقق جديد قبلPDF ومسح البيانات عند تغير الجلسة. مصدر غير مقبول بعد، لا تطبيق أو بناء منه.
- ترحيل العمل185821 ما زال غير مطبق، والجذر طلب منع active-status INSERT من عملاء موثقين حتى لا يتجاوزوا admission، ومراجعة استمرار صلاحيات الإدارة الحالية. لا تدّعِ بدء/إكمال الغسيل أو اكتساب ولاء ضيف بعد.
- `tools/offline_walk_in_browser.py` انتقل لمراجعة وكيل الواجهة قبل التنفيذ: يعيد استخدام إيصالات QA المعروفة بدل إنشاء أسرار/مطالبات جديدة، ويختبر H ثم C بعدreload وفاتورة received واحدة لكل لغة. لا تشغيل حتى بناء واحد مشترك بعد تجميد المصادر. التنفيذ لاحقًا حصريDB لتبقى البصمات موثوقة.


## إضافة المستخدم — طلب استرجاع الزيارات السابقة (بعد الجاري، لا يوقفه)

- أكمل الزيارة المباشرة والطابور والسعة والفواتير والولاء واختباراتها الحالية أولًا. لا توقف أي عملية أو تعِد نجاحًا بلا تغيير. ثم طوّر آلية الربط الحالية إلى طلب خدمة مراجعة، دون محرك ربط/نقل نقاط مكرر.
- زر الملف الشخصي «استرجاع زياراتي السابقة» / «Recover my previous visits» بعد بريد مؤكد وحساب حقيقي؛ يربط الطلب بحساب العميل وهاتفه المسجل كسياق غير موثق، لا دليل ملكية. ينشأ طلب مفتوح واحد فقط ذريًا، وحالته «بانتظار مطابقة المعلومات». لا كشف سجلات أو مرشحين للعميل قبل التحقق. لا يجوز إظهار نجاح الطلب إلا بعد حفظه فعليًا بالخادم، مع حالة غير محسومة واستعادة نفس المرجع عند انقطاع الرد.
- الرسالة العربية بعد قبول الطلب: «تم استلام طلبك بنجاح. طلبك قيد المراجعة، وفي انتظار مطابقة معلوماتك مع سجلات زياراتك السابقة». والنص «سيصلك إشعار داخل التطبيق عند الانتهاء من مراجعة طلبك». إشعار العميل: «طلب استرجاع زياراتك السابقة في انتظار مطابقة معلوماتك». توفير ترجمة EN كاملة وثابتة ومترابطة بنسخة النص.
- قسم مالك «طلبات استرجاع الزيارات السابقة»: تنبيه داخل اللوحة عند حفظ الطلب، بيانات الطلب ومرشحو السجل للمالك فقط، مراجعة أدلة مستقلة؛ قرارات موافقة بعد تحقق / طلب معلومات إضافية / رفض بسبب محفوظ. سجل تدقيق ثابت به هوية المراجع والوقت والسبب وإصدار الأدلة، وصلاحيات/RLS فعلية.
- موافقة: «تمت الموافقة على طلبك وربط زياراتك السابقة بحسابك بنجاح». معلومات إضافية: «نحتاج إلى بعض المعلومات الإضافية لاستكمال مطابقة بياناتك. يُرجى مراجعة طلبك داخل التطبيق». رفض: «تعذر الموافقة على طلب استرجاع زياراتك السابقة. يمكنك مراجعة حالة الطلب والتواصل مع إدارة المغسلة». لا رسالة ربط ناجح قبل معاملة ربط ناجحة فعلية؛ لا وعد بإظهار نقاط/مكافآت غير منفذة أو مستحقة.
- الإشعارات لهذه الإضافة حصريًا مركز الإشعارات داخل التطبيق/اللوحة، دون SMS/Push أو رسائل مدفوعة. حفظ الإشعار مع انتقال الحالة ذريًا وبمنع التكرار، وتحديث فوري مصرح/استعادة قائمة الإشعارات عند العودة؛ لا أي إرسال خارجي.
- تطابق الهاتف/الاسم أو البريد المؤكد وحده غير كافٍ. إعادة استخدام أدلة الإيصال والمراجعة وربط الخادم الحالي مع معالجة نقص الأدلة بأمان؛ لا نقل ملكية سجل أو نقاط أو فك استهلاك إيصال قديم. سجل واحد لا يرتبط بحسابين، والإلغاء يمنع القراءات/QR/PDF المستقبلية. تبقى UUID وعلاقات الكاشير بلا Auth وهمي أو بريد.
- اختبارات جديدة لاحقًا: إنشاء/استعادة/منع تكرار طلب مفتوح وتزامن؛ معلومات إضافية ورد العميل؛ رفض وموافقة موثقة؛ إشعارات كلا الطرفين مرة واحدة؛ مرشحو السجلات للمالك فقط؛ كشف السجل والسيارات والفواتير/QR/PDF والمحفظة المستحقة بعد الصلاحية الفعلية؛ عدم إعادة نقاط أو مكافآت بالربط أو إعادة المحاولة؛ AR/EN والأجهزة.
- لا تنفيذ فوري لهذه الإضافة على حساب الجاري. Paymob وETA والإنتاج والنشر تبقى معلقة إلى متطلباتها وموافقة المستخدم.


## أمر المستخدم الموحد — Sabiha AI والأمان، 15 نوفمبر 2026

- المرجع الكامل محفوظ دون اختصار في `work/requirements/SABIHA_AI_SECURITY_APPROVED_20261115.txt`؛ لا يوقف الاختبارات الحالية. ترتيب التنفيذ: الجاري للزيارة والطابور والسعة والفاتورة والولاء، ثم طلب استرجاع الزيارات ومراجعة المالك وإشعارات داخلية، ثم النواقص الضرورية للأمر الموحد.
- AI دون API مدفوع أو اشتراك/فوترة: إحصاء وحسابات حتمية وقوالب AR/EN، شات مالك باستعلامات محددة بلا SQL حر، تحليل دوري وتقارير EGP/PDF، تنبؤات موثوقيتها معلنة ومحاكاة لا تغير التشغيل، اقتراحات لا تنفذ إلا بموافقة مالك مع إعادة تحقق وتدقيق ومنع تكرار. لا تشغيل نماذج أو استضافة إضافية بتكلفة دون الموافقة.
- راجع الموجود وصنّف كل بند بالأدلة قبل تطوير الناقص: المراقب المالي، السيولة/الزحمة/المخزون، التسويق والجودة والمستندات، الرقابة المالية وسجل الموظفين، طوارئ اتصال محدودة آمنة، النسخ والاستعادة، قوائم الجودة، حالة النظام (يعمل/متعطل/لم يفحص بناءً على قياس حقيقي). لا تمنح نقاطًا أو فواتير نهائية/استردادات دون التحقق ولا تأكيد دفع إلكتروني من العميل.
- أعِد استخدام المحركات الحالية؛ عمولات قبل الخصم وحسابات فعلية، فصل الإيراد/التحصيل/الربح، مصادر وفترات وقيود نقص البيانات واضحة، بيانات وصلاحيات وملفات خاصة، لا اتهامات أو جزاءات آلية. تحسينات اختيارية لا تؤخر المراجعة النهائية.
- اختبار EN1440 الجديد وصل إلى H واستعادته بنجاح ثم فشل `explicit-service-workers` قبل إنشاء فاتورة؛ حفظ `walkin-browser-en1440-proof.json` وstate7aecace62a. تنظيف الاختبار لم يكتمل (RuntimeError)، لا إعادة للنجاح أو افتراض تنظيف؛ التحقيق الجاري قبل أي كاتب DB آخر. السجلات السابقة/Auth/العقود والعدادات ثابتة، outbox0.
- لا إنتاج/نشر/Paymob/ETA/خدمات مدفوعة؛ الاعتماد النهائي والأجهزة لم يكتمل.


### تقدم محفوظ بعد الأمر الموحد — 14 نوفمبر 2026، 20:23 UTC

- سبب فشل EN الفعلي محسوم: Cairo22:15 بعد إغلاق الفرع22:00؛ إعداد الخدمة يشترط المدة كاملة داخل ساعات العمل. لم تُغيّر ساعات الفرع أو العقود لتجاوز المنع. لا فاتورة/دفعة/نقاط جديدة. `walkin-en-hours-readonly-diagnosis.json` يوثق السبب.
- اكتمل تنظيف المحاولة لاحقًا: المالك أقر tombstone المغلق الخاص به، وخُفيت الخدمة QA المحددة فقط؛ لا أمر معلق للمدير. `walkin-browser-en1440-cleanup-resolution.json`؛ إثبات الفشل الأصلي محفوظ دون تحرير.
- أصلح مصدر أداة الاختبار فقط: فحص ساعات العمل قبل إعداد أي بيانات، خطأ إعداد آمن، إغلاق/إقرار بهوية الطرف الصحيح. syntax ناجح، لا إعادة اختبار متصفح. `walkin-browser-hours-cleanup-source-proof.json` و`docs/WALKIN_BROWSER_RESUME_PLAN.md`؛ استئناف EN القادم من H الموثق بعد تحقق جديد، لا إعادة الخطوات الناجحة ولا فتح C المغلق.
- نقطة استعادة مصدر/Git للمشروعين +مسودات/متطلبات: `work/checkpoints/ai-requirements-current-work-20261114T201838Z`، SHA manifests محفوظة. DB/Storage مشفر بعد التنظيف: `work/backups/current-ai-requirements-20261114/sabiha-local-20261114T201915Z-c8f037.enc`،28كائنًا؛ تحقق تشفير، دون إعادة تمرين استعادة.
- نسخ وحدة العمل الجديدة من المسودة إلى `lib/service_work.dart` واختبارها فقط؛ لم تُستورد في main ولم يُعد بناء الويب. 11حالة جديدة نجحت: UUID ثابت/رد ضائع/استعادة/سياق قديم/إغلاق وإقرار/اكتشاف أوامر أخرى، وAR390/EN1440 بلاoverflow مع خطوة جودة صريحة. تحليل الملفين بلا أخطاء. `service-work-focused-source-proof.json` والسجلات. لا إعادة لحالات قديمة.
- `scoped-work-context-dryrun-proof.json`: kernel185821 + followup194453 + fixture الجديد داخل معاملة rollback واحدة، خروج0. اختبر تعيين حجز حقيقي/خصوصية الموظف والفرع/سياق stale وسياج snapshot/ترتيب العمل الفعلي. الترحيلان لم يطبقا؛ لا تشغيل فعلي أو ولاء ضيف أو اعتماد جهاز.
- التالي: مراجعة static والتكامل مع مسارات staff الحالية ثم اختبارات تزامن العمل الفعلية؛ عرض فاتورة AR السابقة read-only، واستئناف EN عند وجود أهلية فعلية دون تعديل إعدادات تشغيل حقيقية؛ ثم history PDF/QR وبعدها محول الولاء وطلبات الاسترجاع والإشعارات. مخزون AI/security قيد حصر الأدلة، ليس إعلان اكتمال. Paymob/ETA/الإنتاج معلقة.


## متابعة تنفيذ وحدة العمل — 15 نوفمبر 2026 (توقيت الإمارات)

- المستخدم أكد الاستمرار المحلي المستقل أثناء غيابه؛ لا خدمات مدفوعة أو إنتاج أو نشر/Paymob/ETA. المتطلبات الخارجية تعلق وتوثق دون إيقاف العمل المستقل.
- حفظت `before-service-work-integration-20261114T202422Z` قبل main/module. تم توصيل StaffOperations للشاشة الدائمة عند بدء الخدمة/الجودة/الإكمال، وطابور خدمات في نفس شريط أدوات العمليات، وتفاصيل من بطاقة الخدمة الحالية؛ لا تغيير ترتيب الأقسام أو التصميم الأزرق. product fulfillment والاعتماد والحجز غير المقترن يحتفظ بمساره. لا رجوع إلى تحديث مباشر عند فشل/رفض السياق.
- خمس حالات تكامل جديدة نجحت عبر جولتين: قرار routing ورفض AR/EN من الجولة الأولى، ثم allowed AR/EN بعد تهيئة SharedPreferences في الاختبار فقط؛ لا إعادة للثلاث الناجحة أو11حالة سابقة. تحقق عدم PATCH/إعداد/تنفيذ تلقائي عند فتح المسار. التحليل المتأثر نظيف. `service-work-integration-proof.json`.
- قبل تطبيق194453 كشف static تعريف STABLE مع clock_timestamp/occupancy؛ أصلح المصدر غير المطبق إلى VOLATILE لقارئ السياق والطابور ومصفوفة blockers صريحة. النسخة السابقة محفوظة. SHA النهائي6c2ddc6349be6c9457f3fb519d98de6727c34765dc21a58ded9be38bcd452035. kernel185821 بقي9572... دون تحرير.
- `scoped-work-static-fixed-proof.json`: لا نتائج nontrigger؛ DDL+fixture المتأثر rollback، بصمة acf9823d939a3f99778eab3787e5b0a2 ثابتة. نتائج triggers الخام القديمة محفوظة مع تصنيف الفروع غير القابلة للوصول في `shared-work-trigger-review-classification.json`، لا ادعاء raw zero.
- طُبق kernel185821+followup194453 ذريًا في قاعدة LOCAL فقط، وسجلهما سجل الترحيلات المحلي؛ `shared-work-security-advisors.log` بلا نتائج. لم توسع صلاحية القراءة/المال أو تفعّل ولاء ضيف.
- بناء ويب جديد واحد جارٍ لإدماج الوحدة؛ يجمع renderer محليًا (`--no-web-resources-cdn`) لتجنب اعتماد اختبارات التشغيل على CDN. لا اعتماد متصفح/تزامن أو أجهزة قبل نتائج فعلية. مصدر اختبار التزامن لدى الوكيل، دون كتابة DB موازية.
- `docs/AI_SECURITY_REQUIREMENTS_INVENTORY.md` محفوظ: أدلة الموجود مقابل الجزئي والناقص والخارجي؛ شات AI المجاني والتوقعات ومركز الموافقات/حالة النظام ليست مكتملة. تكاملا AI المدفوعان القديمان لا يجوز تفعيلهما. التخطيط للاسترجاع يعيد استخدام claim/link الحالي، لا نظام نقل نقاط ثانٍ.


### الفاتورة الفعلية وإصلاح إعادة حدث الجلسة — 15 نوفمبر 2026

- `service-work-integrated-web-build-source.json`: بناء ناجح50.18ثانية للمصادر الثابتة، JS586571...؛ ليس اعتماد أجهزة أو رحلة تشغيل كاملة.
- فشل الفاتورة AR استمر بعد list_invoice_documents200 دون resolve؛ تشخيص مصدر SDK كشف ReplaySubject يعيد signedIn للمشترك الجديد. كان listener يزيد epoch ثم يلغي نتيجة load بلا بديل. هذا خلل فعلي، لا إعادة producer أو تغيير أرقام/مال.
- أصلح أول حدث معاد فقط إذا تطابق accessToken ومعرّف المستخدم مع الجلسة الملتقطة؛ الأحداث التالية وتسجيل الخروج/تغير المستخدم تبقى invalidation. نفس النمط أصاب OfflineHistory فأعيد استخدام دالة المطابقة فيه. لا تخزين tokens أو بيانات جديدة.
- أربع حالات جديدة حقيقية عبر SDK signIn/ReplaySubject: تحميل فاتورة وتاريخ ناجح رغم replay، ومسح عند الخروج بعد التحميل، وحجب نتيجتين قديمتين عند خروج أثناء التحميل. اختبارات HTTP mocks صححت metadata.request المطلوبة من Postgrest؛ المحاولات الفاشلة محفوظة ولا تُحسب نجاحًا. `auth-replay-fixed-http-metadata.log` + `auth-replay-fixed-security-valid-http.log`؛ التحليل clean. لا إعادة18حالة سابقة أو إعادة توليد PDFقديم.
- `invoice-history-auth-replay-fix-proof.json`: كود إنشاء PDF ورابط QR مطابق بايتًا لما قبل الإصلاح. بناء جديد مبرر `service-work-auth-replay-web-build-source.json` ناجح وثابت المصادر.
- `walkin-existing-ar-invoice-auth-fixed-proof.json` ALLPASS: Flutter AR390 حقيقي، استعادة أمر QA السابق ثم فتح SH-INV-000051 بمبلغه137.45، حالته الحالية cancelled/void صحيحة، generic staff resolver200 ولا دفع عميل. كل بيانات الأعمال والعدادات/Auth/عقود العمال ثابتة. لا إعادة إنشاء زيارة/فاتورة أو اختبار QR/PDF فعلي جديد؛ لقطة حقيقية محفوظة بمجلد outputs/walkin-reception-current. اكتملت فجوة العرض السابقة.
- اختبار التزامن الأول فشل قبل قبول الحالة بسبب pid123and في استعلام مراقبة الأقفال بأداة الاختبار. تنظيفه ناجح بالكامل، لا spans مفتوحة أو تغيير مال/نقاط/HR/سجلات سابقة؛ إثبات `service-work-concurrency-proof.json` محفوظ. أُصلحت الأداة مع نسخة المصدر الفاشل، وجولة2 للحالات غير المقبولة جارية. لا إعادة لحالة ناجحة.
- خطة الاسترجاع الدقيقة `docs/OFFLINE_VISIT_RECOVERY_REQUEST_PLAN.md` محفوظة: إعادة استخدام الربط الموثق الحالي، الطلب بدون إيصال لا يمنح دليل ملكية ولا موافقة آلية، وإشعارات ذرية AR/EN دون push/SMS؛ تنفيذها بعد الجاري والولاء.


### قبول التزامن وحالة اختبار الواجهة الفعلي

- `service-work-concurrency-proof-attempt2.json` ALLPASS: جلسات فعلية وانتظار أقفال مثبت، نفس UUID يبدأ مرة واحدة، الحجز→الزيارة والزيارة→الحجز على آخر سعة، رفض40001 لتغير التكليف، صلاحيات HTTP، إكمال الحجز+أمر الجودة ذريًا وإعادة آمنة. تنظيف ناجح، لا spans مفتوحة أو outbox معلق. كل السجلات السابقة/Auth/HR/مال/نقاط/مستندات ثابتة وعدّادات QA دقيقة. لا تعاد هذه الحالات.
- أُعدت زيارتان received/unpaid لاختبار Flutter فقط على فرعين QA غير افتراضيين، دون تغيير الفرع الحقيقي أو ساعاته أو عقود HR. فحص آخر بدء يحسب30دقيقة خدمة+10دقائق هامش قبل23:59 لفرع QA الجديد، لا يتجاوز ساعات أي خدمة فعلية. ملف الحالة الجامع `work/runtime/service-work-ui-root-state.json`، والحالتان/fixtures باسم `service-work-ui-ar/en-*`.
- أول محاولة AR للواجهة فشلت قبل أي RPC تشغيل بسبب الوصول للبطاقة في قائمة طويلة؛ لا UUID عمل أو تغيير حالة. `service-work-browser-ar-proof.json` يثبت المال/المستندات/HR/Auth ثابتة؛ المصدر جارٍ تحسين تحديد العنصر/التمرير فقط، لا تغيير تصميم أو إعادة إنتاج الفواتير.
- يجب تنظيف هاتين الزيارتين عند إتمام/تعذر الاختبار: `tools/service_work_ui_fixtures.py --runtime /Users/user/Documents/Codex/2026-11-12/v/work/runtime --action cleanup` من مشروعFlutter باستخدام Pythonالبيئة المحفوظة. الأداة تقرأ UUIDالمتصفح المحفوظ وتقفل/تقر الأمر بهويته ثم تسلك الجودة/الإكمال الحقيقي للزيارة النشطة، أو تلغي received غيرالمدفوعة؛ لا forced status ولا حذف/مدفوعات. لا تدعِ اكتمال التنظيف قبل إثبات root-cleanup.

### إغلاق اختبارات عقود الشركات وتطبيقها محليًا

- اكتمل HTTP:34 فحصًا جديدًا للأدوار عبر الست APIs، مع رفض غير المالك والمجهول وحفظ جميع الصفوف؛ `fleet-contract-http-roles-proof.json`. لم تتكرر كتابة المالك المقبولة في المتصفح.
- أُخذت نقطة source+Git قبل التطبيق `fleet-contract-qa-accepted-before-local-apply-20261115T094225Z`، واستُخدمت النسخة الكاملة المشفرة DB+Storage بعد52 كنقطة ما قبل DDL. طُبقت الإضافتان ذريًا في قاعدة التطبيق المحلية الأصلية فأصبحت54، دون CLI migration stamps؛193 جدولًا بالقيم السابقة محفوظة، والبوابات المعطلة باقية؛ `fleet-contract-original-local-apply-proof.json`. هذا يحدّث حالة «QA فقط» التاريخية أعلاه.
- التحليل المستهدف للملفات الجديدة والاختبارات نظيف بعد إحاطة حلقة test بأقواس فقط؛ لم تتكرر الاختبارات الوظيفية المقبولة لهذا التغيير الشكلي.
- بناء Flutter Web الرئيسي بعد التوصيل نجح (fleet-contract-main-web-build-proof.json)؛ راجع `fleet-contract-main-web-build-proof.json` وlog قبل إعادة البناء. لا تدّعِ قبول مسار كتابة جديد في قاعدة التطبيق الأصلية؛ رحلة الكتابة الكاملة اختُبرت في QA مستقل فقط. المتبقي الأولوي: العقود النشطة وتسعير الخدمات للشركات بأثر مستقبلي آمن ثم الفواتير/المستحقات، وissuer إنشاء المالك/صرف بلا تطبيق، ونواقص الأمان والجودة وAI حسب المصفوفة. الرواتب المقفلة باقية لموعدها، ولا نشر أو إنتاج أو تحصيل حقيقي.

- حُفظت نسخة DB+Storage مشفرة بعد54 في `work/backups/post-fleet-contract-primary/`؛ `post-fleet-contract-primary-backup-proof.json`. فحص المسار الرئيسي للقراءة فقط جارٍ على شركة QA أصلية مؤرشفة دون إضافة بيانات؛ أول preflight أخطأ اسم عمود الاختبار وصُحح إلى terms، بلا تعديل منتج أو بيانات. راجع proof/log قبل أي إعادة.

- فحص رابط العقود في البناء الرئيسي: صُححت افتراضات harness فقط (تفعيل المؤرشف يتطلب زر البحث، وListTile زر باسم مركب)؛ الأدلة الجزئية محفوظة في `fleet-contract-main-browser-ar-before-*-proof.json`. لا تعديل واجهة أو بيانات، ولا إعادة عمليات كتابة. المحاولة الحالية في log/proof الأساسي؛ لا تعتبرها ناجحة حتى all_passed=true مع حفظ الصفوف.

### قبول رابط العقود في التطبيق الرئيسي — محفوظ

- نجح تسجيل الدخول الفعلي للمالك ثم CRM ← الشركات ← سجل QA مؤرشف موجود ← مسودات العقود في AR390 وEN1440 على البناء الرئيسي بعد54، مع HTTP200 ورفض تمكين إدارة مسودات الشركة المؤرشفة. لا كتابة أعمال ولا تغير عدادات المستندات أو صفوف public/private، وAuth users ثابتون عدا معلومات تسجيل الدخول. `fleet-contract-main-browser-ar-proof.json` و`fleet-contract-main-browser-en-proof.json`.
- `fleet-contract-combined-acceptance-proof.json` يجمع البصمات والنطاق المقبول:9 widgets،4 رحلات كتابة QA،3 سباقات،34 فحص HTTP،مسارا قراءة رئيسيان،بناء Web وتحليل نظيف. ليس اعتماد العقود النشطة أو الفواتير المجمعة أو Android/iOS أو ETA. لا تعِد هذه الاختبارات دون تغيير مؤثر.
- الخطوة التالية: إضافة تفعيل نسخ العقود وتسعير الشركات بأثر مستقبلي آمن وربطه بزيارات السيارات قبل الفوترة/المستحقات؛ لا تفترض أن payment_method=credit في مسودة أنشأ مديونية. بقية issuer إنشاء المالك/صرف بلا تطبيق والأمان والجودة وAI تبقى حسب المصفوفة. الرواتب المقفلة إلى موعدها الطبيعي، والصرف العام والإنتاج والنشر والمدفوعات الفعلية معطلة.

### عمل جارٍ — قائمة فحص الجودة الإلزامية (بعد عقود الشركات)

- نقطة ما قبل التعديل source+Git: before-quality-checklist-integration؛ DB+Storage عند54 محفوظة في post-fleet-contract-primary. لا إنتاج/نشر/صرف عام.
- إضافة `20261115095229_service_quality_checklists.sql` مطبقة في QA فقط. سياسة مالك بإصدارات ثابتة وبنود AR/EN، snapshot عند بدء الخدمة الحقيقي فقط، فحوص ثابتة وصلاحيات جلسة حية/فرع/طاقم. لا backfill أو ضرائب أو مال. نجحت رحلة rollback حقيقية عبر work APIs: بدء/جودة/رفض غياب الدليل/فشل/نجاح/إكمال الحجز والخدمة، exact retry ورفض العميل؛ ثم حالات مستقلة لثبات سياسة زيارة جارية بعد تعطيلها، منع الموظف من السياسة وstale version وتغيير الطاقم وإعادة الفحص. الأدلة service-quality-review-proof وservice-quality-supplemental-proof. مصفوفة الأولى لم تتكرر لتعديل coalesce فقط؛ supplemental يثبت بصمة المصدر السابق مع هذه الإضافة الوحيدة.
- أضيفت واجهتا Flutter للفحص وسياسة المالك ووصلتا في مصدر service_work/main؛ لم يبنَ المسار الرئيسي بعد ولم تطبق الجودة في قاعدة التطبيق الأصلية54. 10 widgets جديدة نجحت AR/EN ×390/1440 وإعادة نفس payload بعد رد ضائع ورفض سياق طلب آخر ونتيجة قديمة؛ لا تعِد الناجح.
- أثناء مراجعة إضافية ثبت أن شرط وجود أي فحص ناجح قد يسمح بنجاح قديم بعد فحص فاشل أحدث؛ صُممت إضافة جديدة `20261115100207_service_quality_latest_inspection_gate.sql` بدل تحرير المصدر المطبق. تعتمد تسلسل فحص خادميًا تحت قفل الطلب وأحدث نتيجة للطاقم الحالي. اختبارها جارٍ؛ راجع service-quality-latest-review-proof/log قبل إعادة. الأساسي وحده لا يعتمد نهائيًا ولا يطبق في الأصل دون الإضافة التصحيحية.
- التالي: إنهاء حالات latest ثم تزامن وHTTP/متصفح الجودة، مراجعة الأمان وتطبيق الإضافتين معًا محليًا بعد القبول، وحفظ checkpoint؛ ثم مهمة مستقلة من AI/الأمان/بقية الرحلات، لا الاكتفاء بالشركات. الإعدادات لا تفعّل شروطًا تلقائيًا ولا تغير زيارات قديمة. لا اعتماد طباعة/موبايل native أو إنتاج من هذه الأدلة.

### تشخيص حفظ البيانات في اختبار الجودة — محسوم دون إعادة السباقات

- نجح السباقان الفعليان ونُظفت الخدمة عبر فحص ناجح وإكمال canonical وتعطيل فرع/خدمة QA المحددين. فشل assert حفظ «كل صف قديم» لأن الحجز الجديد خصص رقم BKG واحدًا بالطريقة الحقيقية؛ INV لم يتغير. ليس تعديل بيانات عملاء أو فواتير قديمة.
- استُعيدت نسخة QA المشفرة السابقة إلى قاعدة forensic جديدة غير مخدومة بأي API، **لضرورة تشخيص فشل الحفظ فقط**؛ ليست إعادة تمرين الاستعادة الناجح بلا سبب. المقارنة أظهرت جدولًا قديمًا واحدًا مختلفًا: private.document_number_counters. ثبت BKG+1 وINV+0، وأن display_number للحجز الجديد يطابق الرقم الوحيد المخصص؛ كل الصفوف القديمة الأخرى ثابتة. الدليل المقبول `service-quality-concurrency-accepted-proof.json` يحفظ هذه الاستثناءات، والإثبات الفاشل الأصلي لم يُحذف أو يُحرر. لا تعِد السباقين.
- نجحت latest gate: الفشل الأحدث يمنع نجاحًا قديمًا، الإصلاح والفحص الأحدث يسمحان، والـretry المتأخر لنتيجة فاشلة لا يعيد ترتيب الفحوص. مصدرا الجودة الآن ثابتان في QA؛ الأصل ما زال54. static للـtriggers مع علاقة business_orders صريحًا صفر findings، والتحليل المستهدف نظيف.
- إضافة المستخدم الجديدة: بعد الجاري، راجع نظام الطباعة الموجود وأكمل النواقص فقط لدعم محولات USB/Bluetooth/Wi-Fi/LAN/طابعات النظام وفق المنصة والطابعة، A4/58/80، اختيار/افتراضي/اختبار/إعادة طباعة بصلاحيات، AR/EN والشعار/QR. المتصفح لا يفترض طباعة مباشرة دون وسيط. لا اعتماد اتصال/موديل قبل اختبار فعلي؛ الاختبار المادي في المراجعة النهائية عند توفر طابعة. لا خدمات سحابية مدفوعة ولا إعادة بناء الفواتير.

- تقدم واجهات الجودة:12 حالة widgets جديدة ناجحة، ومنها حل تعارض نسخة سياسة المالك بقرار صريح دون overwrite أو إعادة حفظ آلية. صُحح ترتيب checkbox ليكون غير محدد→ناجح→يحتاج معالجة حسب النص؛ أعيدت الحالة المتأثرة فقط مع assert للـpayload الحقيقي. بناء QA أول بدأ قبل هذا الإصلاح؛ بناء مجمد جديد مبرر جارٍ في `qa-quality-web-build-proof.json`. فحص HTTP الجديد24 حالة ناجحة بلا تغيير صفوف؛ `service-quality-http-roles-proof.json`. مصدر متصفح جديد في quality_check مجهز محليًا بفرع QA غير افتراضي وخدمة QA معلنة داخل النسخة فقط؛ يحتاج تنظيف canonical بعد المتصفح، وحالته في service-quality-browser-state.private.json.

- واجهة المتصفح AR390 حفظت نسخة سياسة المالك فعلًا (لا تكررها)، ثم كشفت تفاعل checkbox غير موثوق؛ حارس أداة الاختبار منع إرسال payload الفحص غير المطابق. شُخصت aria/DOM وطمس المتطلبات دون تعديل الخادم: استبدل التحكم الثلاثي بخيارين صريحين idempotent ناجح/يحتاج معالجة. 4 حالات جودة widgets متأثرة تعاد فقط لهذا التغيير، وبناء QA جديد مبرر جارٍ؛ لا تعاد حالات المالك الناجحة. استئناف AR390 من policy_saved باستخدام `test_qa_quality_browser.py ar 390 --resume` بعد نجاح البناء المجمد. بقية الحالات EN1440/AR1440/EN390 لم تبدأ. أضفنا12 فحص HTTP جديدًا لجلسات مفقودة/خاطئة/مملوكة لغير الموظف؛ كلها رفضت42501 دون تغيير صفوف، ولا إعادة24 حالة الصلاحيات المقبولة.

### قبول الجودة في QA — لا تعِد الحالات الناجحة

- نجحت4 رحلات Chrome/HTTP فعلية AR/EN×390/1440 بواجهتي Flutter الحقيقتين: حفظ سياسة المالك المستقبلية ثم رؤية checklist البداية الأصلية دون تغيير ثم اختيار نتيجة ناجحة وتسجيلها ورؤية السجل الفعلي. AR390 استؤنف بعد حفظ السياسة؛ لم يتكرر الحفظ. الـhost يستخدم جلسة QA حقيقية مخزنة ويحوّل prefix /rest/v1/rpc إلى PostgREST المباشر فقط؛ ليس اختبار تسجيل دخول جديد. `qa-quality-browser-*-proof.json`.
- فشل checkbox كان تفاعل متصفح حقيقي؛ استبدل بخيارين صريحين يعيّنان boolean ثابتًا. أعيدت4 حالات إدخال الجودة المتأثرة فقط ونجحت، بعد تصحيح assert أداة الاختبار الذي ظل يبحث عن Checkbox محذوف. حالات المالك/السياق غير المتأثرة لم تُعد. إجمالي12 حالة widgets مميزة مقبولة، والتحليل المستهدف نظيف قبل آخر التغيير ويتحقق مجددًا الآن.
- اكتمل تنظيف مصدر المتصفح بالفحص المقبول ثم إكمال العمل والحجز الحقيقي وتعطيل سياسة/خدمة/فرع QA المحددين. لا span مفتوح ولا فاتورة/دفع، BKG+1 فقط لهذا المصدر؛ سائر الصفوف القديمة محفوظة. `service-quality-browser-cleanup-proof.json`. سباقا الجودة محفوظان في service-quality-concurrency-accepted-proof.json ولا يعادان. 24HTTP للأدوار +12للجلسات غير الصحيحة مقبولة. مستشار PostgreSQL المحلي وstatic trigger صفر WARN/ERROR/findings ضمن النطاق، ليس شهادة أمان شاملة.
- الجودة ما زالت QA فقط؛ قاعدة التطبيق الأصلية54. التالي تطبيق الإضافتين95229/100207 ذريًا محليًا بعد checkpoint/النسخة المشفرة54 وبصمات المصادر، ثم بناء التطبيق الرئيسي وفحص رابط السياسة قراءة فقط. بعدها الطباعة المرنة وفق الإضافة الجديدة، ثم بقية AI/الأمان/الرحلات. السياسات الفعلية في الأصل لن تُفعّل تلقائيًا، ولا إنتاج/Paymob/ETA/صرف عام.

### تطبيق الجودة محليًا بعد القبول

- أُخذ checkpoint `quality-checklist-qa-accepted-before-local-apply-20261115T102535Z` ونسخة QA مشفرة `qa-clone-20261115T102534Z-e2d62d.enc` تشمل مصدري الجودة وjournals الجديدة. طُبقت95229+100207 ذريًا في **التطبيق المحلي الأصلي فقط** فأصبح56، مع حفظ الأعمدة السابقة في196 جدول public/private/Auth والبوابات المالية المعطلة. `service-quality-original-local-apply-proof.json`. لا تفعيل سياسة في الفرع الأصلي ولا تغيير زيارات سابقة.
- بناء main بعد الجودة جارٍ في `service-quality-main-web-build-proof.json`، وbackup DB+Storage بعد56 جارٍ في post-service-quality-primary-backup-proof.json؛ تحقق النتائج قبل أي إعادة. خطة فحص main الجديدة: تسجيل دخول مالك حقيقي ثم Settings ← سياسة الجودة، قراءة default branch version0/disabled/empty دون أي save. العربية390 والإنجليزية1440 غير مقبولتين بعد؛ لا تنسب قبولهما لنجاح hostQA.
- بقيت طابعة حقيقية/طرق الاتصال/اعتماد native خارج القبول. بعد فحص main وحفظ نقطة جديدة، ابدأ **مراجعة الموجود في الطباعة** وتنفيذ النواقص فقط كما طلب المستخدم، ثم بقية المصفوفة. لا إعادة PDF/QR الناجح أو عمل الشركات المقبول دون تغيير مؤثر، ولا إنتاج/نشر/خدمة مدفوعة.

### أحدث نقطة مقبولة — الجودة المحلية56 ثم الطباعة المرنة

- نجح بناء main بعد الجودة، ونجح تسجيل دخول المالك الحقيقي ثم Settings ← سياسة الجودة في AR390 وEN1440 بقراءة نسخة0 معطلة وخالية فعلًا، دون حفظ/تفعيل سياسة أو تغيير صفوف public/private أو عدادات المستندات؛ Auth ثابت عدا بيانات الدخول. `service-quality-main-browser-ar/en-proof.json`. النسخة DB+Storage المشفرة بعد56 مكتملة في post-service-quality-primary؛ لا تمرين استعادة مكرر.
- `service-quality-combined-acceptance-proof.json` يجمع الأدلة الموثقة:12 widgets مميزة،4 رحلات كتابة QA،مسارا قراءة main،36HTTP صلاحيات/جلسات،سباقان فعليان،static وWeb build. لا يُعتبر تكامل الجودة بالصور/كل رحلات الأجهزة أو النظام كله منجزًا بهذا الدليل. واجهة الجودة من factory الخدمة موصولة بالمصدر؛ رحلة host QA فتحت المكوّن مباشرة، فلا تنسب لها اختبار زر الخدمة نفسه على جهاز فعلي.
- **المهمة الحالية التالية:** مراجعة الموجود في طباعة الفواتير ثم إضافة محولات/إعدادات الطباعة المرنة الناقصة فقط وفق طلب المستخدم؛ الحفاظ على PDF/QR والمبالغ السابقة. لا اختبار مادي أو تأكيد USB/Bluetooth/Wi-Fi/LAN/موديل قبل التحقق على الطابعة المتاحة بالمراجعة النهائية، ولا خدمات سحابية مدفوعة. بعد ذلك بقية AI/الأمان والرحلات بحسب المصفوفة، والرواتب المقفلة في موعدها. لا تكرار اختبارات الجودة والعقود المقبولة دون تغيير مؤثر.

### العمل الجاري — الطباعة المرنة دون إعادة بناء الفواتير

- راجعت الموجود: A4/58/80 وPDF/QR وطابور jobs/leases ومحاولات/reprint وحراس الجلسة وbridge CUPS محلي موجودة. الملف `buildInvoicePdf` لم يتغير بايتًا؛ البصمة قبل التعديل في invoice-print-pdf-preservation-before.json. لا إعادة PDF/QR الناجح أو تعديلات مالية/إنتاج.
- أضيف `lib/invoice_printing.dart`: واجهة adapter موحدة ومحول تعريفات النظام runtime capabilities؛ USB/Bluetooth/Wi-Fi/LAN metadata لاتصال عبر تعريف مثبت فقط، بلا raw socket/USB/Bluetooth عام. direct يحتاج canList/direct وخيار المستخدم ومطابقة OS URL/اسم فريد ومتوافر؛ لا fallback أو resend عند إقرار spool غائب. نتيجة submitted تخص OS ولا تثبت الورق أو القص.14 اختبار محول جديد نجحت؛ تشديد UUID وحد10MB أضيفا بعدها ويحتاجان حالتي تحقق تكميليتين، لا إعادة14 حالة بلا داعٍ.
- أضيف `printer_device_settings.dart`: اختيار ملف/ورق/اتصال من ملفات حقيقية مصرح بها، افتراضي محلي scoped للمستخدم/الفرع في قيمة preferences ذرية واحدة UUID+direct فقط، تأكيد صريح لصفحة اختبار مستقلة NOT AN INVOICE/QR اختبار داخلي، وعدم الطباعة عند فتح الشاشة أو حفظ الاختيار.9 اختبارات widgets/تخزين جديدة نجحت AR/EN×390/1440، وإلغاء اختبار دون إرسال، ومنع حفظ نتيجة قديمة بعد تغيير الحساب. أضيفت حقول owner transport وترجمة شاشة الملفات، وزر settings للكاشير/المالك؛ المصدر موصول لكن لم يبنَ أو يقبل بمتصفح حقيقي بعد.
- طباعة الفاتورة اليدوية تختار ملفًا حقيقيًا قبل إنشاء job ثم تستخدم claim الورق/transport المعتمدين ونفس PDF. auto print يستخدم نفس المحول، ويبقى مرتبطًا بملف الطابعة المثبت في job ولا يغير default العام؛ يصلح اختيار لغة prefs بدل العربية الثابتة. أضيف تحقق جلسة/actor قبل dispatch، وحالة إرسال غير مؤكدة لا تدعو لإعادة تلقائية. هذان التكاملان يحتاجان اختبارات مسار جديدة قبل الاعتماد؛ لا تعتبرهما منجزين لمجرد التحليل.
- bridge الموقع يحافظ على CUPS allowlist وqueue outbound دون inbound listener؛ أصبح يقبل metadata الأنواع الخمسة عبر تعريف النظام نفسه ويرفض raw/unknown. حالتان Python جديدتان نجحتا، دون إعادة اختبار مولد invoice PDF القديم أو إرسال فعلي. rollback صلاحيات profiles للأنواع الخمسة نجح: المالك يضبط، غير المالك cashier-authorized manager يقرأ ولا يعدل، العميل لا يرى، وكل الصفوف ثابتة. اختبار employee cashier صريح تكميلي مخطط دون إعادة السابق.
- لا طابعة فعلية أو طريقة اتصال أو SDK vendor معتمدة بعد، ولا خدمات سحابية مدفوعة. التالي: إكمال supplementary validation/employee cashier، فحص صفحة الاختبار الجديدة فقط، اختبارات تكامل dispatch/UI، بناء main ومتصفح قراءة/إعدادات آمن، وتوثيق دعم المنصات الفعلي والبوابات الخارجية؛ ثم بقية المشروع/AI/الأمان. لا ترسل إلى طابعة حقيقية آليًا قبل مراجعة المستخدم النهائية.

### أحدث تقدم طباعة — تكامل فعلي QA مع جهاز مُحاكى فقط

- نجحت16 حالة محول (14 أساسية +2 تكميليتين فقط بعد تشديد UUID وحد10MB) و9 حالات إعدادات/تخزين و3 حالات dispatch جديدة (تأكيد المستخدم ثم driver موحد محاكى، وإعادة التحقق من صلاحية الكاشير قبل إرسال صفحة الاختبار). لا إرسال لطابعة حقيقية. Owner profile metadata/cashier permissions راجعت في rollback؛ الموظف employee مع cashier=true يقرأ ولا يغير العام، وكل الصفوف/الصلاحيات عادت كما كانت؛ printer-employee-cashier-scope-proof.json.
- أُضيفت مراجعة queue فعلية تبين أن طلبًا جديدًا بعد failed/unknown قد يفقد علامة reprint. `20261115110920_print_uncertain_attempt_reprint_guard.sql` مطبق في QA فقط، يحافظ على session guard وOID/ACL ويضيف attempt_count>0 في request وclaim. اختبر request بعد uncertain، ثم حالة إضافية مستقلة queued-before-first-attempt تثبت claim يعيد الفحص ولا يعتمد علامة request السابقة؛ print-reprint-guard-review-proof.json وprint-prequeued-claim-review-proof.json. لا فاتورة/مال/طباعة فعلية أو تغيير صف قديم؛ الأصل56.
- مصدر متصفح الطباعة في printer-browser-fixture-state.private.json: ملف طابعة QA جديد غير افتراضي وauto_print=false على فرع الفاتورة المحفوظة، **مُحاكى لا جهاز فعلي**؛ يلزم تعطيله بعد اختبارات المتصفح. AR390 أكمل owner/cashier-device preferences scoped، وفتح/cancel إعداد المالك، ثم actual invoice request→claim→PDF الحالي→QA adapter simulated→finishHTTP204 مع job submitted. فشل assert harness لأنه افترض200 بدل204؛ صُحح دون إعادة الطلب المكتمل. state profiles_done لكن journal+server يثبتان submitted؛ resume يكتشفه ولا يولّد job آخر. لا تُنسب هذه النتيجة إلى طباعة مادية.
- أثناء قراءة قدرة الطباعة رصد browser محاولةSDKتحميل PDF.js منunpkg. شُخص GET-only بلا إعادة مسار الفاتورة. ثُبتت تبعية plugin المثبتة بالضبط pdfjs-dist6.2.108 محليًا في web/pdfjs مع LICENSE وmanifest/sha256 والتحقق من npm SHA512 integrity، بلا npm install scripts. index.html يستخدم dartPdfJsBaseUrl محليًا. `printer-pdfjs-vendor-integrity-proof.json`. بناء QA جديد مجمد جارٍ في qa-printing-web-build-proof.json؛ لا تستخدم البناء القديم لاختبار زوال اعتماد CDN.
- صفحة اختبار الطابعة الجديدة مستقلة NOT AN INVOICE وبالشعار الأصلي وQR داخلي، فقط3 PDF A4/58/80 جديدة لا إعادة توليد invoice PDFs المقبولة. أصلح em dash glyph، ثم رصد العرض قلب QR داخل RTL؛ استبدل المقطع بعبارة عربية كاملة، وتوليدها الأخير جارٍ في printer-diagnostic-rtl-caption-fixed-tests.log. لا تعتمد visual proof قبل إعادة رسم النسخة الأخيرة وفكQR وفحصها. مصدر buildInvoicePdf الأصلي ظل مطابقًا بايتًا، لا تعديل حسابات/QR/ضرائب/قديم.
- التالي بعد نجاح build: استكمال AR390 diagnostic فقط للتحقق window.pdfjsLib.version=6.2.108 محليًا، ثم resume بدون jobجديد؛ تشغيل EN1440/AR1440/EN390 وهي غير مختبرة بعد. بعد ذلك cleanup exact QA printer/jobs، backup/checkpoint، تطبيق guard محليًا وmain build/route read. ثم متابعة بقية المشروع/AI/الأمان، والطباعة المادية وSDK models تبقى للمراجعة النهائية وفق توفر الجهاز، دون اعتماد زائف أو نشر/إنتاج/خدمة مدفوعة.

### قبول الطباعة البرمجي في QA — قبل تطبيق الأصل

- الأربع حالات AR/EN×390/1440 نجحت. AR390 استؤنف بتشخيص قراءة SDK وتأكيد/إلغاء test بعد الإصلاح فقط، ثم تحقق job السابق submitted/HTTP204 دون طباعة/طلب جديد. الحالات الثلاث الأخرى شغّلت المسار الجديد كاملًا. `qa-printing-browser-*-proof.json`. كل إقرار جهاز للفاتورة **مُحاكى داخل target QA فقط**، لا OS أو ورق حقيقي. صفحة اختبار الطابعة لم تُرسل فعليًا؛ spy منع window.print. المتصفح cashier هو manager مصرح؛ employee-cashier الصريح ثُبت مستقلًا بrollback RLS، ولا يُدّعى تسجيل دخول employee-cashier جديد.
- `printer-browser-cleanup-proof.json`: تعطيل ملف الطابعة QA المحدد فقط،4 jobs منتهية بإقرار مُحاكى محفوظة، كل الصفوف القديمة وفاتورة المصدر ثابتة؛ لا فاتورة/دفع/حذف جديد. `printer-flexible-qa-acceptance-proof.json` يجمع16 router +9 settings/storage +3 dispatch widgets +3 PDF diagnostics +4 browser وأدلة الصلاحيات/queue. Physical/native printing/models كلها غير معتمدة.
- PDF.js6.2.108 محلي فعليًا، window.pdfjsLib.version تحقق دون unpkg؛ LICENSE وnpm-integrity/sha محفوظة. صفحات الاختبار الثلاث الأخيرة رُسمت وفُحصت بصريًا وفُكت QR، مع RTL عربي صحيح وشعار كامل وعدم قص؛ ليست بديلًا لتجربة الورق/القص. مولّد invoice PDF/QR/حساباته مطابق بايتًا، فلا تعد الاختبارات الثمانية السابقة.
- نسخة QA مشفرة بعد التنظيف: `qa-clone-20261115T114259Z-4e21c5.enc` تشمل13 مصدرًا مراجعًا وjournals، ونسخة الأصل DB+Storage قبلguard في `work/backups/pre-print-reprint-primary/`. مستشار PostgreSQL المحلي صفر WARN/ERROR ضمن النطاق، ليس فحص hosted/شامل. الأصل ما زال56؛ next هو checkpoint ثم تطبيق guard110920 ذريًا محليًا فقط ثم main build/read-route. docs/PRINTING_CAPABILITIES_AND_ACCEPTANCE.md مرجع الدعم وحدوده، ولا طابعة فعلية/SDK raw/خدمة سحابية مدفوعة معتمدة أو مفعّلة.

### أحدث قبول — الطباعة المحلية57 والمهمة التالية

- طبّق guard110920 ذريًا في التطبيق المحلي الأصلي بعد `flexible-printing-qa-accepted-before-local-apply-20261115T114727Z` وbackup56 الكامل. حُفظت الأعمدة القديمة في199 جدول public/private/Auth، والبوابات المالية المعطلة كما كانت. `print-reprint-original-local-apply-proof.json`. لا إنتاج/نشر/تفعيل أموال.
- نجح بناء main مع الملفات المحلية PDF.js، ثم actual login → Settings → Printing on this device: AR390 بحساب owner وEN1440 بحساب manager مصرح للكاشير. قراءات فعلية وحمل PDF.js6.2.108 محليًا، لا print job أو ورق أو تغيير public/private/counters؛ Auth users ثابتة عدا بيانات الدخول. فشل AR الأول كان locator نص Dropdown المدمج فقط، وصُحح إلى role button؛ لا تغيير منتج أو بيانات. `flexible-printing-main-browser-ar/en-proof.json`. cashier employee العادي مثبت بـRLS rollback مستقل، لا يُدّعى login جديد له.
- `printer-flexible-qa-acceptance-proof.json` يحدد software scope والأدلة والمصدر. كل الطابعات/طرق الاتصال/القص وnative printing تبقى **غير معتمدة ماديًا** حتى الاختبار النهائي على الطابعة المتاحة. لا خدمات مدفوعة، لا SDK raw عام مفترض، لا إعادة مولد الفواتير/الحسابات/QR أو تغيير فاتورة قديمة. التوثيق المرجعي PRINTING_CAPABILITIES_AND_ACCEPTANCE.md.
- backup DB+Storage بعد57 جارٍ في post-flexible-printing-primary-backup-proof.json؛ تحقق نتيجته قبل إعادة. بعد checkpoint التالي انتقل إلى فجوة مستقلة من المسارات الأساسية/AI/الأمان حسب الأدلة، لا تكتفِ بالطباعة أو الشركات، ولا تعِد حالات الجودة والطباعة الناجحة. فحص المصدر التالي مقترح: رحلة المتجر/السلة C04 التي تملك كودًا قائمًا دون قبول Flutter كامل موثق، ثم A02 المقترحات/الشات وS02. الرواتب المقفلة مؤجلة طبيعيًا إلى16Nov00:00UTC، ولا تفعيل للصرف العام أو Paymob/ETA/نشر.

### نقطة البدء التالية — C04 المتجر الفعلي، لا المكوّن المهجور

- backup57 DB+Storage مكتمل: post-flexible-printing-primary-backup-proof.json؛ جميع نتائج الطباعة محفوظة. لا إعادة PDF/QR أو widgets/متصفح الطباعة الناجح دون تغيير مؤثر.
- راجع route الفعلي: CustomerHome/Customer shell يفتح `FulfillmentShopScreen` في `lib/delivery_support.dart`. `CustomerShopScreen` القديم في main غير مرجعي في هذا المسار، **لا تصلحه أو تعِد بناءه بوصفه المتجر الحالي**. الفعلي لديه DurableCheckoutRecovery وUUID محلي فقط وpayload خاص في الخادم، مع اختبارات uncertainty قديمة؛ لا تكررها كلها.
- فحص المصدر الحالي كشف callbacks للتفضيلات تستخدم auth.currentUser لحظة كل read/write/clear، وShop لا يربط كل النتائج بجيل حساب ثابت. افحص/اختبر منع حفظ أو عرض رد قديم بعد signOut/account switch، مع تجاهل أول Auth replay الصحيح مثل الإصلاح المقبول للفواتير. لا تغيّر شكل السلة المعتمد.
- فحص كود قاعدة QA الحالية: get_checkout_retry / prepare_checkout_retry تتحقق auth.uid وملكية الطلب، لكن لا تستدعي live-session guard مباشرة؛ get قد يعيد payload قديمًا إذا JWT بقي صالحًا بعد إبطال الجلسة. هذا **اشتباه يحتاج probe rollback صريح** قبل أي ادعاء استغلال أو تطبيق إصلاح. place_product_fulfillment قد يرفض لاحقًا عبر guards أخرى، فلا تدّعِ إمكانية إصدار مالي غير مصرح به دون اختبار. تعقب acknowledge/reject أيضًا؛ quote قد يكون عامًا فلا تشدد public pricing دون فهم عقده.
- مهام C04 التالية المصرح بها: إثبات الحدود الجديدة بأدلة معزولة ثم session guards المحددة إن لزم، ربط callbacks بمستخدم/جيل ثابت، وحالات UI جديدة فقط. استكمال رسائل AR/EN وname_en/description_en للمتجر الفعلي عند التعديل، دون إعادة بناء legacy أو تحوير الأسعار. ثم رحلة Flutter آمنة للمتجر عند عدم وجود دليل سابق يغطيها، وبعدها بقية A02/S02/الوظائف حسب المصفوفة. لا إنتاج أو نشر أو مدفوعات/صرف عام.

### C04 — حماية استعادة المتجر قيد القبول

- تأكد في QA بعملية rollback معزولة أن get_checkout_retry كان يعيد payload الخاص لحساب صحيح مع session_id غير موجود. لم نختبر أو ندّعِ إصدارًا ماليًا غير مصرح به؛ checkout-revoked-session-before-proof.json، جميع الصفوف ثابتة.
- أُعد مصدر جديد عبر CLI: 20261115121042_checkout_recovery_live_session_guard.sql يضيف live-session guard قبل وظائف recovery الأربع وplace_product_fulfillment الخاصة، ويحافظ بقية المنطق. اختُبر داخل outer rollback: جلسة صحيحة تستعيد +5 endpoints ترفض الجلسة الملغاة42501، دون تغيير صفوف؛ checkout-session-guard-review-proof.json. **لم يطبّق في QA أو الأصل بعد**؛ الأصل57. خطأ فصل SQL في أول محاولة كان قبل أي commit وصُحح في المصدر غير المطبق، ثم نجح الفحص.
- Flutter FulfillmentShopScreen مربوط الآن بحساب/token ثابت للواجهة، preferences key ثابت، وكل RPC/تفضيلات تتحقق من النطاق قبل/بعد الانتظار. logout/account switch يمسح البيانات المرئية ويمنع نتيجة متأخرة/إنشاء طلب للحساب الآخر، مع إبقاء UUID القديم للعودة الآمنة. لا تغيير التصميم أو الأسعار.
- نجح اختباران جديدان: رد متأخر بعد logout، ورد متأخر بعد دخول حساب آخر لا يستبدل UUID الحساب الجديد. نجح اختبار الاستعادة السابق المتأثر مباشرة؛ لم تُعد بقية اختبارات uncertainty. التحليل للملف والاختبار نظيف. checkout-account-scope-proof.json/logs. **لم يختبر هذا التعديل في متصفح حقيقي أو native بعد**.
- التالي: checkpoint ثم تطبيق guard في QA فقط مع OID/ACL/row preservation والتحقق، وتغطية ownership/جلسات مفقودة/رفض prepare وack عبر HTTP، ثم بناء QA/رحلة المتجر المعزولة عند الحاجة. لا تطبيق أصل قبل القبول؛ لا إنتاج أو نشر أو تفعيل صرف عام/Paymob/ETA. تستمر بقية المصفوفة بعد قبول C04، والرواتب لموعدها.

- تحديث C04 اللاحق: guard121042 مطبق **في QA فقط**، جميع الصفوف وOID/ACL للوظائف الخمس محفوظة؛ checkout-session-guard-clone-apply-proof.json. نجح HTTP فعلي جديد15 رفضًا لجلسات مفقودة/مشوهة/غير موجودة +قراءة صحيحة200، مع ثبات جميع الصفوف؛ checkout-session-http-proof.json. لم نكرر مصفوفة الحجز/الفواتير السابقة. الأصل ما زال57، ولا قبول متصفح/native للمتجر بعد. قبل تطبيق الأصل أكمل ownership/وظائف checkout الصحيحة وبناء الواجهة الفعلية. نسخة QA التالية تضم14 مصدرًا مراجعًا؛ لا تكرر backup إذا سجل النجاح موجود.

### C04 قبول جديد محلي58 — ثم A02 مقترحات المراجعة

- اكتمل مسار QA داخل rollback بجلسة حقيقية: quote بأسعار الكتالوج الفعلية → prepare → place → replay لنفس order_id → recover → acknowledge/replay → رفض draft آخر؛ و3 محاولات عميل آخر رُفضت. كل الصفوف عادت كما كانت؛ sequence gaps ممكنة في QA فقط. checkout-valid-session-journey-proof.json.
- نجحت4 رحلات Chrome فعلية AR/EN×390/1440 للمتجر الموجود: تحميل المنتجات المصرح بها → اختيار كمية → quote من الخادم → زر التأكيد والسعر. **لم يضغط التأكيد في المتصفح**؛ لا تدّعِ قبول رحلة شراء كاملة أو native. الجلسة bootstrap QA، ليست اختبار دخول جديد. أول تعثر كان فتح host قبل اكتمال build، ثم locator النص المركب؛ أصلح harness فقط وحُفظت المحاولات، لا طلبات مالية. checkout-browser-*-proof.json ولقطات work/artifacts/checkout.
- تُرجمت النصوص الثابتة المتبقية ضمن شاشة المتجر الفعلية (العنوان/الأخطاء/طرق الاستلام)، واسم المنتج الإنجليزي يأتي name_en مع fallback للسجل الفعلي. أضيفت tooltips AR/EN للكمية دون تغيير التخطيط أو السعر/الألوان. لا إصلاح للمكوّن القديم غير المستخدم.
- طُبق guard121042 ذريًا **محليًا فقط** بعد backup57 والدليل: الأصل58، جميع صفوف public/private/Auth والبوابات المعطلة محفوظة. checkout-session-original-local-apply-proof.json. لم يُبنَ main بهذه التغييرات بعد؛ hostQA يغطي المكوّن مباشرة، وليس جميع مسارات التطبيق.
- الجاري A02: مصدر جديد غير مطبق 20261115122256_owner_evidence_review_tasks.sql. يحفظ مقترحات مراجعة من كتالوج5 أعمال يدوية بأدلة aggregate يلتقطها الخادم من get_owner_business_insights، لا يقبل facts من العميل ولا يغير المال/الأسعار/المخزون. owner-only جلسة حية، nonce، optimistic version، مسار proposed→approved/dismissed→completed، history immutable/RLS. دورة SQL/رفض العميل والجلسة الملغاة/conflict/replay نجحت في outer rollback، owner-evidence-tasks-review-proof.json.
- واجهة owner_evidence_tasks.dart موصولة من free_owner_assistant.dart عبر زر واحد دون تغيير الملاحة العامة؛ ما زالت قيد الاختبار، ولم تُطبق migration في QA أو الأصل. ست حالات widgets بدأت، كشفت disposal مبكرًا لـTextEditingController عند إغلاق الحوار؛ أزيل controller الخارجي لصالح lifecycle الخاص بـTextField، وإعادة الحالات المتأثرة جارية في owner-evidence-tasks-widget-fixed-tests.log. لا تَعُد الحالات SQL الناجحة دون تغيير مصدرها.
- التالي: تحقق نتائج widgets، ثم checkpoint/تطبيق A02 في QA فقط مع حفظ الصفوف السابقة، واختبارات HTTP/التزامن/المتصفح الجديدة، ثم قبول وربط main محلي. هذه **مهام مراجعة يدوية** وليست محرك تعديل مالي آلي أو شات عام؛ لا تنسب لها تنفيذ أعمال لم تُنفذ. بعد ذلك S02 وبقية نواقص الولاء/الشركات/AI/الأمان حسب المصفوفة. اختبار الطابعات الحقيقي مؤجل صراحة للمراجعة النهائية، فلا يتوقف التطوير عليه. لا إنتاج/نشر/صرف عام/Paymob/ETA/AI مدفوع.

### قبول A02 اليدوي في QA — قبل التطبيق المحلي

- نجحت4 رحلات Chrome حقيقية AR/EN×390/1440: إنشاء مقترح بأدلة فعلية من RPC، ثم موافقة المالك، ثم تسجيل إتمام المراجعة، ثم سجل3 قرارات فعلي. لا money/business execution، وكل مصدر QA مغلق ومحفوظ للتدقيق. AR390 استؤنف من task المحفوظ دون تكرار الإنشاء؛ AR1440 أيضًا استؤنف من proposed. حارس المتصفح وجورنال commands منع أي nonce/طلب غير مؤكد مكرر. owner-evidence-tasks-browser-*-proof.json.
- أثناء التفاعل المتكرر مع حوار السبب، واجه harness إدخالًا لا يصل لحالة Flutter؛ أُصلح الحوار إلى StatefulWidget يملك controller حتى التخلص من route، مع تعطيل تأكيد السبب القصير/الفارغ، واستخدم harness نقرًا وكتابة فعلية. 5 حالات القرار المتأثرة فقط أعيدت بعد pump لتفعيل الزر ونجحت؛ history/session case الناجح لم يعد. AR1440/EN390 يغطيان النسخة الجديدة في المتصفح، ولا تعاد الكتابات الناجحة AR390/EN1440. scopedDialog يزيل محتوى السجل فور تغير الحساب.
- نجح سباقان فعليان مع pg_blocking_pids: nonce واحد يُنشئ task واحدة، وقراران على version واحدة يرفضان المتأخر40001. أول إعداد race تعثر في SQL مراقبة الانتظار قبل commit بسبب مسافة مفقودة؛ rollback تحقق غياب المصدر ثم استؤنف بنفس IDs، لا تكرار سباق ناجح. owner-evidence-tasks-concurrency-proof.json.
- 17 HTTP فحص جديد ناجح، ومنها owner read، manager/employee/customer رفض، جلسة owner غير موجودة رفض، user_metadata.role لا يغير دور القاعدة، والجداول لا تصلح للقراءة/الكتابة المباشرة. dismissal من proposed أو approved وnonce payload substitution اختبرت تكميليًا في rollback. advisors المحلي صفر WARN/ERROR، ليس تدقيق hosted شامل. 6 widgets مميزة مقبولة.
- نسخة QA مشفرة بعد القبول15 source: qa-clone-20261115T124702Z-cb33ad.enc. backup أصل58 الكامل DB+Storage قبل التطبيق في pre-owner-evidence-tasks-primary-backup-proof.json مكتمل. **migration122256 لم تطبق في الأصل بعد**؛ الأصل58. التالي checkpoint ثم تطبيق محلي ذري مع حفظ الصفوف السابقة، وبناء main واحد يشمل المتجر+المقترحات+المحادثة.
- توسعة A02 إضافية: محادثة مجانية للأسئلة التسعة المدعومة في FreeOwnerChatScreen داخل free_owner_assistant.dart، عبر gateway/Edge الموجودة دون مزود جديد. aliases مقيدة بعناوين AR/EN/رمز السؤال، unsupported لا يرسل API ولا يختلق إجابة، حتى10 إجابات في الذاكرة فقط مع citations محققة. أُعيد استخدام validator نفسه دون تغيير عقده. 10 اختبارات جديدة نجحت (4 لغة/مقاس، unknown/no-network، مصادر/paid flags مزورة، ربح ناقص، history/account scope، late period، validator)، وأضيف assert حقيقي للحد10 ولوجود RPC قبل تبديل الفترة ونجحت الحالتان المتأثرتان فقط. أعيد اختبارا summary/invalid citations السابقان فقط لتغيير موضع validator ونجحا. **لم تختبر المحادثة مع Edge من متصفح main بعد**؛ لا تعتبرها معتمدة بمجرد widgets.
- لا تدّعِ اكتمال A02 كاملًا أو كل تحليلات الأعمال من هذه الشريحة؛ المقترحات أعمال مراجعة يدوية، وليست تعديل أسعار/رواتب آليًا أو chat عام. استكمل main route والـEdge الحقيقي ثم انتقل لنواقص S02/بقية الوظائف. لا إنتاج/نشر/صرف عام/مدفوعات/خدمات مدفوعة.

### أحدث حالة — الأصل59، محادثة المالك والـEdge المحلي

- طُبقت122256 ذريًا محليًا فقط: schema59، كل صف سابق وfinancial gates محفوظة، جداول مهام المالك في الأصل خالية (لا نقل مصادر QA). owner-evidence-tasks-original-local-apply-proof.json. backup DB+Storage بعد59 مكتمل في post-owner-evidence-tasks-primary-backup-proof.json. نسخة QA15 بعد5 مهام مراجعة اختبارية مغلقة محفوظة مشفرة؛ لا إعادة backup15 بلا تغير مؤثر.
- نجحت10 اختبارات محادثة جديدة +2 assertions تكميليتين للحد10/وجود الطلب أثناء تغيير الفترة، و2 regression فقط بعد استخراج validator، و2 اختبارات semantics للجواب الكامل بعد إضافة semanticsLabel. لا إعادة هذه الحالات دون تغيير مؤثر. اختبار contract إضافي يستخدم الرد الحقيقي من Edge في ملف خاص، عبر SABIHA_CHAT_DIAGNOSTIC_FILE؛ يظل skipped عند عدم تقديم ملف معزول، وليس بيانات تجربة في التطبيق.
- main جديد ناجح في owner-assistant-integrated-main-web-build-source.json مع بصمات كل lib/dependencies ثابتة. يتضمن checkout+proposals+chat. آخر تعديل إنتاجي للواجهة مجرد semanticsLabel نفسه للنص القابل للنسخ حتى يقرأه قارئ الشاشة؛ لا تغيير تصميم أو أرقام. actual screenshot السابق أظهر الجواب الصحيح فعلًا؛ تعثر harness لأن SelectableText يتحول إلى textarea disabled لا يحتوي value في DOM ولا يصلح له scroll helper الخاص بالأزرار. **استُبدل assert بمحاذاة static answer semantics count، والاختبار AR جارٍ في owner-assistant-main-browser-ar-static-semantics.log**. لا تعد اختبارات SQL/QA كتابة المقترحات المقبولة. EN1440 main لم يبدأ بعد.
- أول main HTTP للمحادثة أعاد503: Edge runtime المحلي لم يكن قائمًا بعد الاستئناف، وليست مشكلة بيانات/AI paid. CLI serve المعزول تعثر في نسخ مجلد main/مشاركة VM؛ أُبقيت كل المحاولات والملفات دون حذف. شُغلت وظيفة المالك المجانية **وحدها** بالصورة الرسمية cached public.ecr.aws/supabase/edge-runtime:v1.78.1، container `sabiha_free_owner_edge_local` على شبكة supabase المحلية، alias `supabase_edge_runtime_supabase-local` ومنفذ داخلي8081 دون host port. نُسخ المصدر عبر Docker API بدل bind mount غير المتاح، وwrapper يرفض كل function paths الأخرى404. h/Auth user وowner insights RPC ما زالا إجباريين؛ لا service-role ولا مفاتيح مزود مدفوع أو تفعيل Paymob/ETA. free-owner-edge-direct-source-proof.json، start_free_owner_edge_direct.py. بعد ذلك HTTP billing الحقيقي200، free-chat-edge-diagnosis-proof.json.
- الملفات المحلية للـEdge: free-owner-edge-direct/ داخل runtime +free-owner-edge-direct.local.env (خاص)، container runtime حي؛ عند الاستئناف افحص وجوده ثم start الموجود عند الحاجة، ولا تنشئ حاوية أخرى أو تعِد محاولات CLI الفاشلة نفسها. config.toml للمشروع الحقيقي **لم يتغير**؛ القيود المؤقتة محلية فقط. تثبت Docs الرسمية الحالية أن verify_jwt يدعم JWT المستخدم بما فيها asymmetric في المنصة الحديثة، فلا تغيّر إعداد الإنتاج تلقائيًا بسبب runtime المحلي المختلف.
- main AR أثبت route المقترحات وقائمة أصلية خالية200 ودخول chat وEdge billing200 يطابق actual SQL، دون تغيير public/private/counters أو paid budget. القبول الكامل ما زال ينتظر assert semantics الأخير وprofit ثم EN. أضيف inbox read `list_my_app_inbox` إلى allowlist الاختبار فقط (قراءة خلفية كانت مرفوضة من الأداة أولًا)، لا تعديل صلاحيات/منتج. لا تنسب نجاح screenshot أو unit إلى native/iOS.
- بعد قبول main: احفظ checkpoint وحدّث المصفوفة ثم انتقل S02. مراجعة المصدر تثبت غياب emergency workflow المتكامل؛ لا توجد cryptography/flutter_secure_storage في pubspec حاليًا. جرى تحقق أولي من المصادر الرسمية: cryptography2.9.0 وflutter_secure_storage11.2.0؛ **لم تُثبت ولم يُنفذ وضع طوارئ بعد**. نقطة بداية آمنة مقترحة: مسودات انتقالات العمل الموجودة مشفرة AES-GCM، مفتاح منفصل عبر OS secure storage، scope للحساب/الفرع، حفظ ذري/منع تعارض الكتّاب، ومصالحة صريحة عبر APIs prepare/place/recover/close/ack القائمة مع حراس الطاقم والسعة والجودة؛ لا تأكيد دفع/فاتورة/حجز أو سلطة جديدة دون اتصال. ابدأ بمراجعة العقود الحالية قبل التنفيذ، ولا تنسَ حدود Web secure storage والتشغيل البارد/native غير المختبر. باقي الشركات/الولاء/المخزون/الأمان ما زال حسب المصفوفة.
- اختبار الطابعات الحقيقية مؤجل صراحة للمراجعة النهائية ولا يوقف التطوير. الرواتب المقفلة تنتظر16Nov00:00UTC طبيعيًا. لا إنتاج/نشر/صرف عام/Paymob/ETA/خدمات مدفوعة.

### تصحيح قبول المحادثة — SelectionArea وmain AR

- فحص screenshot الفعلي أكد أن جواب billing كان ظاهرًا وصحيحًا؛ المشكلة المتبقية كانت web accessibility في SelectableText (textarea disabled باسم البطاقة دون قيمة الجواب). إضافة semanticsLabel وحدها نجحت native widget لكنها لم تُصلح الـweb. استُبدل Renderer **لجواب المحادثة الجديد فقط** بـSelectionArea+Text، يحفظ النسخ والتحديد ويُظهر النص الكامل لقارئ الشاشة، دون تغيير النص/التخطيط/الهوية. أُعيدت حالات الواجهة المتأثرة بهذا renderer فقط:12 حالة ناجحة في free-owner-chat-readable-selection-tests.log، ولم تعد SQL/المقترحات/الفواتير.
- main AR390 مقبول الآن: owner login → Reports → evidence → قائمة مقترحات أصلية خالية → chat billing يطابق aggregate SQL ويظهر semantics كامل → profit missing_data صريح عبر Edge200. billing المقبول لم يعد عند استئناف profit-only؛ كان التعثر الأخير locator لشريحة ActionChip، فاختبر السؤال الثاني عبر textbox/send الفعليين بدل افتراض role. كل صفوف public/private/counters وpaid budget ثابتة. owner-assistant-main-browser-ar-proof.json all_passed=true، مصدر main SHA e92e82f52663981ee5dec9d57ab6da1c8a13ac967c96e364903ddea0d6d02bd6. EN1440 جارٍ الآن في owner-assistant-main-browser-en.log ولم يعتمد بعد. لا تعد AR المقبول.
- لا تغيير لـverify_jwt في config المشروع الحقيقي؛ المصدر الرسمي الحالي https://supabase.com/docs/guides/functions/auth-headers يدعم JWT المستخدم مع asymmetric ويُبقي التحقق مفعّلًا. helper المحلي bypass gateway لا يلغي تحقق Auth/owner RPC داخل handler؛ يجب عدم تعميمه على إنتاج أو وظيفة أخرى. لا مدفوعات/AI provider/نشر.

### قبول main للمساعد59 ثم الانتقال S02

- main EN1440 أصبح all_passed=true في owner-assistant-main-browser-en-proof.json، مع owner login/routes حقيقية وbilling/profit عبر Edge200، ومطابقة SQL، وعدم تغيير public/private/counters/paid budget. كود الإدخال نفسه يعمل؛ تعثر EN الأول كان locator لأول textbox بدل الاسم المحدد، وصُحح harness فقط. AR390 مقبول سابقًا ولا يُعاد. أكملنا الآن رابط المقترحات وchat الحقيقيين؛ لا اعتبار النظام كله/native منجزًا. source SHA المبني e92e82f52663981ee5dec9d57ab6da1c8a13ac967c96e364903ddea0d6d02bd6.
- تم تحديث المصفوفة وFREE_OWNER_ASSISTANT_CONTRACT بحالة القبول الدقيقة. الشريحة الجديدة للمقترحات هي manual-review tasks فقط، لا صرف/تعديل آلي؛ الصرف العام المعطل محفوظ. لا تكرر اختبارات المقترحات/المحادثة الناجحة ما لم تتغير مصادرها أو اعتمادها.
- **المهمة التالية S02** بعد نقطة حفظ: إعادة استخدام get/update_wash_reception القائمة لالتقاط وصول حجز معروف محليًا بصورة مشفرة ثم إعادة نفس p_request/payload بعد التحقق بالخادم؛ API الحالية تمنع التكرار وتراجع الدور/الفرع/revision ويكون replay قبل day/status، فلا جدول مالي/فواتير/نقاط جديدة ولا إنشاء API مكرر. تحقق من تعريف القاعدة الحالي قبل الاعتماد على migration القديمة. يسمح فقط لمن يدير الاستقبال حاليًا owner/manager؛ لا توسيع صلاحية cashier/employee من الواجهة. arrival metadata لا يحجز سعة جديدة ولا يبدأ خدمة/فاتورة.
- خطة تخزين قليلة الاعتمادات: cryptography2.9.0 فقط (غير مثبتة بعد) +AES-GCM وPBKDF2 بكلمة مرور محلية مستقلة لا تُحفظ ولا تُرسل؛ يتجنب حفظ مفتاح فك تشفير بجانب ciphertext خصوصًا على الكاشير المشترك/Web. SharedPreferencesAsync لقيمة مشفرة ذرية، lock واحد داخل العملية وWeb Locks بين tabs، scope للحساب. لا حذف/reset عند كلمة خاطئة أو تلف؛ تحفظ التعارضات والطلبات المعلقة، ولا archival لطلب أرسل ونتيجته مجهولة. إظهار اتصال الخادم من probe مصرح لا من navigator.onLine وحده. نواة هذه الخطة لم تُنفذ بعد؛ لا تدّعِ اكتمال وضع الطوارئ. تشغيل Web البارد دون إنترنت/native يحتاج اختبارًا مستقلًا.

- **main EN1440 مقبول نهائيًا ضمن الشريحة**: owner-assistant-main-browser-en-proof.json all_passed=true. الإدخال بالاسم المحدد للـtextbox/canonical billing ثم profit، Edge200، static semantics والـSQL match، كل الصفوف/العدادات/paid budget ثابتة. لا تعِد AR/EN أو QA المقترحات. لا تعد فاتورة/طابعة/native معتمدة بهذا. احفظ checkpoint ثم ابدأ S02؛ لا خدمات مدفوعة أو إنتاج/نشر.

### S02 قيد التنفيذ — نواة مشفرة حقيقية، لم توصل بالواجهة بعد

- بعد checkpoint owner-assistant59-main-accepted-next-safe-outage-20261115T133307Z وبصماته الصحيحة، أضيف اعتماد مجاني pinned cryptography2.9.0 فقط؛ pub get غيّر حزمة واحدة دون ترقية الباقي. pubspec/lock قبل الإضافة محفوظان في source-drafts. لم يُثبت flutter_secure_storage؛ التصميم يستخدم عبارة محلية مستقلة غير محفوظة/غير مرسلة مع PBKDF2-HMAC-SHA256600000 ثم AES256GCM، ويتجنب مفتاحًا مخزنًا بجانب البيانات على كاشير/متصفح مشترك.
- emergency_reception_vault.dart: مخزن SharedPreferencesAsync لقيمة ciphertext ذرية، actor-bound AAD، salt16/nonce12/tag16، كشف فساد/كلمة خاطئة دون overwrite/reset، UUID/payload ثابت، 100 pending/1000 records وحد1MiB، الحفظ قبل dispatch، منع إسقاط طلب مرسل غير مؤكد، إقرار reception مقيد بالحجز/الفرع/priority/revision. emergency_vault_lock.dart يسلسل UI-isolate writers؛ web adapter يستخدم Web Locks أو يفشل مغلقًا، ولم يختبر في متصفح بعد. لا plaintext customer/secret أو عملية مالية/فاتورة/نقاط في هذا المكوّن.
- عشرة اختبارات جديدة فعلية مع KDF الإنتاجي نجحت على **host Dart VM** في45s، emergency-vault-native-crypto-tests.log (اسم الملف لا يعني Android/iOS). wrong-key/tampered/AAD account substitution، replay/mutation/deepcopy، كاتبان متزامنان، cancel unsubmitted، sent ambiguity محفوظة، receipt identity، فشل persistence وفقد الحساب أثناء await، ورفض KDF downgrade. فُك envelope المنتج من Dart بتنفيذ OpenSSL مستقل مع نفس PBKDF/AAD، ورُفض ciphertext معدل؛ emergency-vault-independent-crypto-proof.json. أثناء مراجعة المصدر قبل هذه الاختبارات صُححت نسخة مواد المفتاح قبل zeroing؛ لا تدّعِ نجاح crypto قبل هذه الأدلة.
- أضيف بعد الاختبارات public scope-key helper وreference اختياري ≤60 لحفظ رقم الحجز الحقيقي من queue؛ لا يغير crypto أوRPCpayload. يلزم فحص supplementary صغير لهما عند توصيل UI، لا إعادة اختبارات crypto العشرة غير المتأثرة. نواة UI/sync **غير موصولة بعد**، فلا تعتبر S02 مكتملًا أو native معتمدًا.
- التنفيذ التالي: EmergencyReceptionScreen/gateway مربوطان بالـget/update_wash_reception الموجودتين، ثم زر حفظ محلي في حوار الوصول ودفتر pending/conflict/retry بنفس nonce في WashReceptionScreen. اعرض وقت الجهاز على أنه غير موثق، ولا تغيّر server arrival clock. تحقّق من role owner/manager الحالي عند المزامنة؛ لا توسيع صلاحيات، ولا تأكيد مال/فاتورة/نقاط offline. أخطاء/تعارضات تحفظ البيانات ولا تعيد nonce. ثم widgets وHTTP QA/متصفح فعلي offline/reconnect/Web Locks، وليس mock وحده. لا تغيّر الإنتاج أو تنشر.

### حفظ فوري قبل احتمال انقطاع الاتصال — S02 موصول بالمصدر، القبول التشغيلي متبقٍ

- طلب المستخدم الحالي: حفظ فورًا ثم استمرار العمل المحلي الآمن، واستئناف تلقائي عند عودة الشبكة **إذا بقيت الجلسة نشطة**. لا تُنشأ automation مدفوعة أو وعد بعمل بعد انتهاء الجلسة؛ عند انتهائها يعتمد الاستئناف على هذا الملف. لا نشر/إنتاج/Paymob/ETA/خدمة مدفوعة.
- آخر قبول مكتمل قبل S02: main59 للمقترحات اليدوية والمحادثة AR390/EN1440/Edge الحقيقي، مع السجلات/العدادات/paid budget ثابتة، موثق في owner-assistant-main-browser-ar/en-proof.json. قاعدة التطبيق59، QA مستقلة؛ كل بوابات الصرف/earning/read العامة ما زالت معطلة. النسخ الكاملة بعد59 محفوظة، ولا إعادة اختبارات AI أو الطباعة/الفواتير المقبولة دون تغير مؤثر.
- S02 أُضيف فعليًا في Flutter: emergency_reception_vault.dart +emergency_vault_lock.dart/web.dart +emergency_reception.dart، وربط في wash_reception.dart. أيقونة دفتر الطوارئ وخيار حفظ مسودة محلية في حوار الاستقبال، لصلاحية owner/manager الحالية فقط. لا تغيير التخطيط/الهوية العامة أو صلاحيات DB. تحفظ مسودة وصول/priority لحجز معروف، ثم تستخدم get/update_wash_reception الموجودة للتحقق والمزامنة بنفس nonce/payload؛ ليست استقبال عميل جديد دون حجز ولا حجز سعة/إصدار فاتورة/منح نقاط offline.
- cryptography2.9.0 مجاني pinned، حزمة واحدة جديدة فقط. المخزن AES256GCM مع PBKDF2-HMAC-SHA256600000 وعبارة محلية مستقلة غير محفوظة/مرسلة. دسار dispatch يُحفظ مشفرًا قبل أي طلب كتابة، ونتيجة ضائعة تعاد بنفس UUID، والتعارضات محفوظة، ولا إسقاط لطلب أُرسل ولم تحسم نتيجته. current session checks، مسح RAM عند تبديل الحساب، وقت الجهاز منسق AR/EN ومعلن غير موثق، واتصال الخادم من probe مصرح وليس navigator.onLine وحده.
- **الاختبارات الناجحة:**10 host Dart VM crypto cases (ليست Android/iOS) في45s، +فك AES/KDF مستقل عبر OpenSSL ورفض العبث؛ emergency-vault-host-crypto-proof.json وemergency-vault-independent-crypto-proof.json.9 widget cases جديدة لـUI protocol AR/EN×390/1440، ولـlost ACK/retry exact،conflict،probe offline دون إرسال،account switch/late receipt،anonymous. هذه widgets تستخدم gateway/journal محاكيين؛ لا تُنسب إلى تشفير المتصفح أو HTTP حقيقي. emergency-reception-widget-proof.json. تحليل5 ملفات إنتاجية نظيف في emergency-reception-wired-analysis.log.
- نواة crypto الأولى لم تتغير منطقيًا بعد الاختبارات، عدا public storage-key helper وreference اختياري/interface annotations لربط UI؛ يلزم supplementary قصير لهما، لا إعادة10 crypto cases. اختبارا الحوار/المحادثة القديمان لا علاقة بهذه المرحلة ولا يعادان.
- **المتبقي الجاري بالترتيب:** (1) supplementary helper/reference وscope hooks في wash_reception (2) اختبار المسار المضاف من مكوّن الاستقبال الفعلي مع Auth session معزولة، وإعادة فقط widgets الاستقبال المتأثرة عند الحاجة (3) QA fixture لحجز حقيقي اليوم دون تغيير صفوف قديمة؛ backend HTTP current permissions/replay/conflict/nonce (4) بناء QA جديد ثم Chrome warm-app offline→encrypted save→reconnect→same request→receipt، حالة ACK ضائع، واختبار Web Locks بين تبويبين. لا قبول Web cold-start/native قبل اختبارهما. (5) تنظيف مصادر QA بإلغاءات/تعطيل canonical دون حذف، ثم checkpoint/backup وقبول main عند نجاح الشريحة.
- لا تبدأ دفعًا/ربط عميل/فاتورة/صرف offline. أعد استخدام private.wash_reception_requests/business_audit_log بدل إنشاء جداول مالية مكررة. تعريفات QA الحالية فُحصت وبُصمت في emergency-reception-existing-contract-proof.json، ولم تُعدل DB لهذه المرحلة. ثبت pending UUID قبل الكتابة؛ عند انقطاع غير مؤكد لا تعِد nonce ولا تمسح ciphertext.
- خدمات محلية: main8080، QA REST54391، Supabase54321/54322، وfree Edge فقط container sabiha_free_owner_edge_local (official cached v1.78.1، alias داخلي8081 بلا host port أو مفاتيح مزود مدفوع). خوادم QA السابقة قد تبقى idle؛ لا تعتبرها اختبارات جارية ولا توقف مهمة فعلية بلا سبب. لا بناء أو محاكٍ جارٍ حسب آخر حالة؛ آخر tests widgets/analysis انتهت ناجحة.
- بعد S02 تابع بقية المصفوفة/الشركات النشطة والمالية/المخزون والولاء/الأمان وAI دون إعادة الأجزاء المقبولة. الرواتب المقفلة لموعد16Nov00:00UTC، والطابعات الحقيقية للمراجعة النهائية. المشروع **غير جاهز للمراجعة النهائية الشاملة بعد**؛ لا تعتبر نجاح هذه المكوّنات اكتمالًا لكل المنصة.

### توقف صريح بطلب المستخدم — آخر حالة محفوظة

- أوقف المستخدم التنفيذ الآن. لا تبدأ اختبارات أو تطويرًا إضافيًا قبل طلب الاستئناف. جميع تعديلات الملفات مكتوبة على القرص.
- S02: نواة التشفير10 اختبارات host VM +oracle مستقل مقبولة؛ UI protocol9 حالات مقبولة. الاختبار التكميلي لحفظ رقم الحجز الحقيقي مع بقاء RPCpayload ثابتًا نجح.4 اختبارات parent reception المتأثرة نجحت بعد دعم Supabase external accessToken mode دون الوصول إلى client.auth فيه؛ هذا النمط لا يفعّل دفتر الطوارئ لغياب هوية GoTrue الموثوقة، والقراءة القديمة تبقى محكومة بالخادم. لا إعادة هذه الحالات الناجحة دون تغيير مؤثر.
- QA fixture موجودة بالفعل:6 حجوزات اليوم في فرع QA جديد غير افتراضي، وservice/car معزولان. journal خاص emergency-reception-browser-fixture-state.private.json، stage=fixture_accepted. أول التحقق بعد commit أخطأ في عمود invoice.booking_id؛ استؤنف التحقق فقط عبر join business_orders **دون إنشاء مصادر ثانية**. جميع الصفوف السابقة محفوظة عدا الزيادة المتوقعة6 في عداد الحجز؛ لا فاتورة/دفع/أمر خدمة صدر. المصادر ما زالت تحتاج cleanup canonical بعد الاختبارات؛ لا تحذفها.
- بناء QA Web الخاص بالطوارئ نجح: emergency-reception-qa-build-proof.json، source_at_acceptance وJS sha محفوظان. خادم QA8098 ومصدر tools/qa_emergency_reception_entry.dart يفتحان مكوّن WashReceptionScreen الفعلي مع جلسة QA معزولة. **لم يبدأ اختبار Chrome offline/reconnect أو Web Locks بين تبويبين بعد**؛ لا تعتبر البناء قبول تشغيل. جلسة QA قد تحتاج تجديد JWT عند الاستئناف، ولا تُنشئ مستخدمًا/fixture بديلة بلا فحص.
- نقطة الاستئناف: تحقق من تاريخ fixture (حجوزات يوم15Nov بتوقيت القاهرة) والجلسة والخدمات المحلية، ثم اختبار Chrome warm-app offline→حفظ مشفر→عودة الاتصال→إرسال نفس nonce→receipt، وحالة ACK ضائع، ثم Web Locks بصفحتين. الزر الحالي في صف الاستقبال اسمه «وصل»/Arrived، عنوان الحوار «تسجيل الوصول»/Register arrival؛ لا تخلط locators. لا تكرر crypto/widgets/AI/الطباعة المقبولة.
- الأصل المحلي schema59 دون تعديل إنتاج، والبوابات العامة المالية معطلة. AI main AR390/EN1440 مقبول؛ native والطابعات الحقيقية/Paymob/ETA والنشر ليست معتمدة أو مفعّلة. لا عمليات كتابة إنتاج أو Git push/merge. جميع ملفات الاستكمال في نسختي PROJECT_HANDOFF.md متطابقة.

- إتمام التوقف: أُوقفت خوادم QA HTTP المملوكة للجلسة وfree owner Edge runtime بأمان؛ قاعدة البيانات والخدمات الأساسية لم تُحذف أو تُوقف قسرًا. لا بناء/اختبار أو تطوير جارٍ. أحدث نسخة QA مشفرة ومتحقق منها: qa-clone-20261115T141500Z-78063f.enc، تشمل fixture الطوارئ وجورنالها الخاص. عند الاستئناف شغّل فقط الخوادم المطلوبة وافحص حالة الحاويات قبل start؛ لا تعِد إنشاء fixture أو اختبارات ناجحة. نقطة توقف صريحة: **لا استئناف تلقائي الآن حتى طلب المستخدم الاستكمال**.

### استئناف مصرح — قبول جزئي فعلي للطوارئ في Chrome

- طلب الاستئناف الحالي يلغي التوقف السابق. تحققت SHA256 لجميع أرشيفات نقطة paused-by-user-all-current-changes-saved-20261115T141550Z؛ سليمة، ولم أعد اختبارات crypto/widgets/AI الناجحة. جلسة QA owner جُدد JWT لها من session موجودة دون إنشاء حساب/تعديل Auth. خادم QA8098 شُغل فقط، والكتابة محصورة في QA54391.
- Chrome الحقيقي actual WashReceptionScreen: AR390 وEN1440 نجحا warm-app offline→حفظ مشفر محلي→reconnect→probe مصرح→update_wash_reception200→حفظ receipt مشفر. AR390 أُسقط رد الخادم بعد commit عمدًا، وأعيد نفس nonce/payload؛ القاعدة أثبتت request واحد وentry واحد وaudit واحد. فك storageState الفعلي مستقلًا عبر OpenSSL/AESGCM+PBKDF600000 نجح والحالة confirmed، دون phrase/reason plaintext. الأدلة emergency-browser-ar390/en1440-proof.json، verify_emergency_browser_storage.py.
- أول harness تعثر في العثور على Text ثابت لا يظهر في semantics رغم وضوحه screenshot، بعد حفظ محلي ناجح ودون إرسال كتابة؛ صُحح assert لزر المزامنة والسجل المشفر/receipt الفعلي. لا تغيير كود المنتج ولا تكرار حالة ناجحة. أول journal محفوظ باسم emergency-browser-ar390-first-locator-failure.private.json؛ لا حذف.
- AR1440 جارٍ، EN390 بعده، Web Locks عبر تبويبين لم يعتمد بعد. 4 مصادر fixture المتبقية لم تنظف؛ لا تعِد إنشاء المصادر أو تستبدل nonce بعد إرسال. native/تشغيل Web البارد غير معتمدين. test_emergency_browser.py يرفض إعادة تشغيل حالة لها journal قبل فحصها؛ لا تتجاوز الحارس عشوائيًا.
- لا إنتاج/نشر/صرف عام/Paymob/ETA/خدمات مدفوعة. باقي المصفوفة مستمر بعد قبول هذه الشريحة، والطابعات الحقيقية مؤجلة للمراجعة النهائية والرواتب المقفلة لموعدها الطبيعي.

- تحديث القبول: AR1440 وEN390 نجحا أيضًا؛ أصبحت4 حالات Chrome actual RPC مقبولة. independent storage decrypt +server exactly-once مثبتة لكل4. اختبار Web Locks وصل إلى contention فعلي بتبويبين لكن انتظار زر العرض بعد تحرير القفل لم ينجح؛ التشخيص جارٍ ولا يُعلن قبول الحالة. لا تعديل كود المنتج حتى تحديد السبب، ولا أُعيدت الحالات الأربع الناجحة.

### S02 متصفح فعلي مقبول ضمن نطاق مسودات الاستقبال

- نجحت4 رحلات Chrome AR/EN×390/1440: حفظ AES-GCM/PBKDF600000 فعلي أثناء انقطاع الشبكة بعد تحميل التطبيق، ثم المزامنة RPC وإقرار مشفر؛ كل4 independent browser-storage decrypt +exactly-one request/entry/audit. ضياع ACK اختبر مرة AR390 مع نفسUUID/payload وعدم تكرار الأثر. لا إعادة هذه الحالات.
- نجح تنافس Web Locks فعليًا بين تبويبين، بوضع قفل حقيقي مؤقت من أداة QA ثم اصطفاف طلبَي Flutter خلفه وتحريره؛ الوثيقة المشفرة النهائية احتفظت بمسودتين مختلفتين pending دون فقد أو كتابة خادم. emergency-browser-tabs-proof.json. سبب التعثر الأول كان إدخال harness غير المستقر: حقل25 حرفًا مقابل24؛ صحح clear/focus/expectvalue قبل الدخول، ولم يتغير كود المنتج. ملفا التشخيص السابقان محفوظان، لا يُحتسبان قبولًا.
- نظفت مصادر QA فقط: ألغيت6 حجوزات fixture الدقيقة دون حذف، وعطلت الخدمة/الفرع الاختباريين؛ لا orders/invoices/payments أنشئت لهذه الشريحة، وكل صف قديم بقي مطابقًا عدا عداد الحجز المتوقع+6. الجورنال stage=browser_accepted_fixture_retained_cancelled، لا تعِد fixture أو اختبارات writes بعد تنظيفها. ملفات storageState/journals خاصة0600. النسخة المشفرة الجديدة QA qa-clone-20261115T145253Z-3e43c4.enc متحقق منها.
- المتبقي لهذه الشريحة: قبول دمج main الجديد؛ لا ادعاء cold-start Web أو استقبال walk-in جديد أو invoice/payment/points/capacity دون اتصال، ولا Android/iOS. بعده استكمال فجوات الولاء والأنظمة وفق المصفوفة.

- دمج S02 في main مقبول AR390 وEN1440: تسجيل دخول المالك الحقيقي محليًا→الجداول→فحصVIP→الاستقبال→فتح دفتر الطوارئ، دون مسودة أو كتابة أعمال. emergency-main-ar/en-proof.json، الصفوف/العدادات ثابتة، وبناء main مصدره موثق emergency-integrated-main-web-build-source.json. لا إعادة الرحلات الأربع QA أو main غير المتأثرة.
- Android debug للشيفرة بعدS02 نجح: emergency-android-debug-build-proof.json معSHA APK. **بناء فقط، لا تشغيل جهاز/محاكي أو اعتماد iOS**. تحذيرات Kotlin/SDK موجودة ولم تغيّر الإعدادات/الإضافات أو توقع الإصدار النهائي.
- أثناء المسار الإنجليزي ظهر عنوان hub للفحص وحالة الخلو/الخطأ بالعربية ثابتة؛ أصلحت هذه النصوص الثلاثة فقط في vehicle_inspections.dart دون إعادة تصميم/تغيير query أو صلاحيات أو زيارة داخلية. النسخة السابقة source-drafts/vehicle_inspections.dart.before-hub-localization. أربعة widgets جديدة AR/EN×390/1440 جارية في inspection-hub-locale-tests.log؛ لا تدّعِ نجاحها قبل النتيجة. APK/main المقبولان سبقا هذا التصحيح النصي.

- تصحيح الفحص نجح6 widgets مستهدفة:4AR/EN×390/1440 لحالة الخلو/الاتجاه وعدم تجاوز الشاشة، و2denied-read لرسالة محلية دون تفاصيل داخلية أو خلو مضلل. التحليل نظيف. تعثر harness الأول لعدم تمرير request إلى HTTPResponse، وبعد إصلاحه قُبل EN390 وحده ثم3الباقية دون تكراره؛ لا تعديل استعلام/صلاحيات المنتج. inspection-hub-locale-proof.json والlogs المنفصلة. بناء Web الجديد بعد النصوص جارٍ في inspection-locale-integrated-main-web-build.log، والنصوص القديمة في التفاصيل/الحالات ليست معتمدة ترجمة شاملة بهذا التصحيح المحدود.

### آخر نقطة فعلية — الطوارئ مقبولة ضمن نطاقها، ترجمة hub مقبولة، iOS محجوب بالأدوات

- بعد التصحيح النصي، نجح main build جديد ببصمات ثابتة في inspection-locale-integrated-main-web-build-source.json. actual main عبر login→Schedules→hub نجح AR390/EN1440 وتحقق العنوان المترجم والاتجاه دون تجاوز، مع كل public/private والعدادات ثابتة. inspection-locale-main-ar/en-proof.json. لا إعادة4offline أوWebLocks أوmainEmergency؛ لم تتغير مصادر هذه المكونات. inspection-hub-locale-proof.json يجمع6widgets+2browser+تحليل نظيف.
- حاولت بناء iOS simulator بالشيفرة الحالية، ولم ينجح قبل compilation: Xcode16.4 متوفر و11 محاكيًا متاحًا دون محاكٍ يعمل، لكن Swift Package Manager رفض firebase-ios-sdk13.1.1 لاعتماده Swift tools6.2.0 غير المتوافق مع أداة البناء الحالية. emergency-ios-simulator-build.log/proof.json. لم أخفّض الاعتمادات أو أغيّر Xcode/النظام، ولم أعد المحاولة نفسها. يتطلب تجهيز أداة متوافقة قبل اختبار iOS؛ ليس نجاح Android/Web اعتمادًا له.
- Android debug ناجح لشيفرةS02 قبل تعديل3نصوصhub فقط؛ SHAAPK محفوظ. لا تشغيلAndroid/nativecrypto أوiOS معتمد. لا تكررbuildAndroid لمجرد النصوص دون حاجة قبول منصة لاحقة.
- **التالي حسب الأولوية:** (1) استكمال نموذج المالك لإنشاء إصدار المكافأة باستخدام اختيارات يقرها الخادم وموافقة العميل القائمة، مع بقاء `public_enabled=false`. توجد واجهات prepare/place المحمية وواجهة قراءة مقبولتان، لكن اختيار المصادر ونموذج الإنشاء غير مكتملين؛ لا تطلب UUID يدويًا من المستخدم ولا تتجاوز بوابة التعطيل للاختبار. (2) الصرف المستقل لمن لا يستخدم التطبيق والتحقق المجاني ما زالا ناقصين. R01/R02 لاسترجاع الزيارات والموافقات والإشعارات مقبولة ولا تعاد. (3) العقود النشطة للشركات والتسعير والفوترة المجمعة والمديونيات، ثم بقية المالية وAI والأمان حسب المصفوفة؛ مسودات العقود ليست نظام حسابات. (4) اختبار H01 في موعده الطبيعي 16 نوفمبر 00:00 UTC، والطابعات الحقيقية للمراجعة النهائية، وPaymob وETA والنشر بموافقات لاحقة فقط.
- مصادر اختبار الطوارئ حالتها `browser_accepted_fixture_retained_cancelled`؛ لا تعِد إنشاءها أو اختبارات الكتابة بعد تنظيفها. النسخة المشفرة لقاعدة QA بعد التنظيف متحقق منها. ملفات storageState الخاصة بصلاحية0600، والسكريبتات تفرض ذلك. قاعدة التطبيق المحلية59 والبوابات المالية العامة لم تتغير. لا إنتاج أو نشر. **المشروع غير مكتمل وليس جاهزًا للمراجعة النهائية الشاملة بعد.**

### عمل جارٍ بطلب مراجعة الكاشير متعدد البنود — لم يكتمل الإصدار

- المستخدم طلب فاتورة واحدة تجمع خدمات ومنتجات مع تعديل الكميات وحذف البنود قبل الدفع، والخصومات والضرائب وعمولات الخدمات المنفذة قبل الخصم. الأولوية التالية بعد مهمة الكاشير: إصلاح iOS بأقل تغييرات آمنة، مع فحص استخدام Firebase والبناء والتشغيل الحقيقي على محاكي iPhone، لا يكفي البناء وحده.
- نقطة قبل التعديل: before-multiline-cashier-review، موجودة تحت checkpoints. لا إنتاج أو نشر أو تعديل فواتير قديمة. لم أغير بوابات الصرف العامة أو Paymob/ETA.
- الفحص الفعلي: Flutter يتيح تحصيل فواتير موجودة ولا يوجد POS مختلط مكتمل. شاشة POS القديمة في Streamlit تختار خدمة واحدة أو منتجًا واحدًا، ولا تصلح لإثبات المطلوب. رواتب legacy تستخدم إجمالي الفاتورة قبل الخصم، وهو ليس أساسًا صحيحًا لفاتورة تجمع منتجات وضرائب مع الخدمات؛ لا توسع هذا المسار أو تمنح عمولات تقديرية باعتبارها مكتسبة.
- اشتباه حد PDF لم يثبت: pdf3.13.1 يستعمل maxPages لكشف عنصر عالق لا حدًا إجماليًا للصفحات. نجح مولد buildInvoicePdf القائم دون تعديل في6 وثائق×500بند، AR/EN وA4/58/80، مع43/44 صفحة لكل وثيقة. كل500 معرّف بند والإجمالي والخصم والضريبة موجودة بالاستخراج، ورُسمت الصفحتان الأولى والأخيرة؛ QR الأخير فُك عبر Vision للنماذج الستة. invoice-many-lines-pdf-proof.json وinvoice-many-lines-qr-verification.log. هذه بيانات QA مصطنعة معزولة فقط، لا بيانات إنتاج، وليست طباعة مادية. لا تكرر هذه الاختبارات دون تغيير مصدر PDF.
- أضيفت migration مصدر 20261115152428_cashier_multiline_draft_quotes.sql، وطُبقت **على نسخة QA فقط**. تضيف private tables لمسوّدات الكاشير وnonce commands وقواعد ضريبة إصدارها المالك، وquote/save/read RPCs مصرحًا بها؛ لا إنشاء فاتورة أو دفع أو خصم مخزون أو استحقاق عمولة. قاعدة التطبيق المحلية الأصلية ما زالت59. قواعد الضرائب صريحة للأسعار قبل الضريبة، لا0/14% افتراضية؛ غياب القاعدة يجعل total/tax null. السعر من catalogue الحالي، توزيع خصم largest-remainder بالسنت، معدل وطاقم EGP حقيقيان لتقدير العمولة على الخدمة قبل الخصم فقط، لا المنتجات. التقدير ليس قيد رواتب أو تحقق تنفيذ.
- cashier-cart-transaction-proof.json مقبول:500بند، كميات/حذف، ثابت/نسبة، independent decimal oracle319.19، توزيع القروش، غياب الضريبة، stock/forged-price/qty guards، replay/nonce mismatch/CAS، رفض العميل/session غير صحيحة. الاختبار كله outer rollback، وكل صف مطابق للبداية. أول خطأ ordinal ambiguity صُحح في المصدر وQA فقط، ثم صُحح expected total خطأ في harness من487.67 إلى482.67؛ لا تغيير حساب المنتج لتلائم توقعًا خاطئًا. لم تبدأ races/HTTP جديدة للـdraft بعد.
- Flutter مكوّن cashier_invoice_draft.dart جديد وQA غير موصول بالمسار الرئيسي بعد: البحث المرقّم للخدمات والمنتجات من الخادم، إضافة وتعديل وحذف، موظفو كل بند، حفظ مسودة/عرض server quote، تجميد retry nonce عند نتيجة ضائعة، وaccount-change/late-result isolation. لا زر إصدار أو دفع. get_cashier_cart_context وget_cashier_cart_draft أضيفا إلى QA فقط؛ اختبارات القراءة/CAS/HTTP والواجهة الفعلية ما زالت مطلوبة. اختبارات widget initial:AR390/AR1440/EN1440 نجحت، EN390 وlostACK/authchange تعثرت في overflow قائمة الخصم الإنجليزية. صُحح dropdown بعناوين قصيرة وisExpanded؛ إعادة الحالات الثلاث فقط جارية في cashier-draft-fixed-affected-widgets.log. لا تعتبرها ناجحة قبل النتيجة. analyze الأول7curly-brace info، استُخدم dart fix لهذه القاعدة في الملف الجديد فقط؛ يلزم إعادة تحليل.
- **متبقي الكاشير صراحة:** ربط شاشة المسودة وتشغيلها الفعلي، محرر قواعد الضريبة للمالك، حماية الاسترجاع بين تبويبين والتزامن/الصلاحيات HTTP، ثم تصميم وتنفيذ إصدار موحد آمن يربط كل خدمة منفذة بعمولتها والمخزون والضرائب والتحصيل والطباعة والـQR دون مضاعفة الإيراد أو تجاوز kernel/quality أو تعديل الفواتير القديمة. الـdraft الحالي ليس إتمامًا للمطلوب، ولا يقدَّم كفاتورة إنتاج.

- توجيه إضافي معتمد من النص المرفق محفوظ في work/requirements/CASHIER_TAX_IOS_APPROVED_20261115.txt: الفاتورة الواحدة للعميل والسيارة تشمل عدة خدمات ومنتجات، خصومات بند وفاتورة وفق offer/coupon stacking، مخزون idempotent، استرداد جزئي/كلي، رقم وQR واحد، واستحقاق العمولة بعد تحقق التنفيذ. إعدادات مستقلة للمالك بعنوان «إعدادات الضرائب والفواتير»، وتدعم أسعارًا شاملة وغير شاملة، وإعفاء/عدم خضوع موثقين قانونيًا لا مجرد toggle. لا14% تلقائية. المصدر الحالي draft v1 **قبل هذا التوجيه** يدعم exclusive فقط ومعدل/تصنيف صريحين؛ يجب توسيعه وعدم عرضه كنظام ضرائب نهائي أو إتاحة تعطيل واجب. إصدار موحد ما زال غير منفذ. اختبارات الرحلة المطلوبة3خدمات+منتجين وكميات وخصومات ودفع QA/PDF/QR/stock/retry لم تنفذ بعد. iOS بعد إتمام الكاشير والضرائب، لا قبلها. لا إنتاج/نشر/Paymob/ETA/خدمة مدفوعة.

### تحديث محفوظ — حسابات الضرائب المتقدمة نواة فقط، والإصدار غير مكتمل

- الحالات الثلاث المتأثرة لـcashier draft نجحت بعد إصلاح dropdown: EN390 وlost ACK وaccount-change/late result. مجموع بروتوكول المسودة6حالات مقبولة، لا إعادة دون تغيير مؤثر. أضيف محرر owner tax بسيط للمسودات فقط؛ ظهر controller disposed أثناء خروج modal وصُحح بامتلاك StatefulWidget مستقل لوحدات الإدخال حتى انتهاء route، وليس تأخيرًا عشوائيًا.3حالات جديدة AR/EN وغياب editor عن cashier نجحت. التحليل نظيف. cashier-cart-widget-proof.json. الشاشة لا تزال غير موصولة بـmain أو مختبرة بمتصفح حقيقي، ولا تدعم إصدارًا/تحصيلًا فعليين.
- مصدر migration الثانية 20261115155149_cashier_tax_amounts_core.sql مطبق **QA فقط**: private arithmetic/refund-slice functions بلا EXECUTE لـanon/authenticated/service_role، ولا public RPC. يدعم inclusive/exclusive/exempt/non_taxable، حسابًا دقيقًا5منازل، خصم بند وفاتورة مع stacking/cap/eligibility، round payable2 وتوزيع original payable cents على البنود للاسترداد. لا يعتبر JSON tax_status proof قانونيًا؛ مدخلات الحساب يجب أن تأتي من تصنيف مرجعي موثوق على الخادم، لا من العميل. ليس مرتبطًا حتى الآن بالـquote v1 أو إعدادات الضرائب النهائية. v1 السابق exclusive فقط وquote_only، لا تعامله كنظام ضرائب جاهز.
- cashier-tax-amounts-core-proof.json: independent oracle لثلاث خدمات ومنتجين674.64، منع الضريبة مرتين، رفض تصنيف غير مراجع/إعفاء دون أساس أو بمعدل غير صفر، caps/stacking، الاسترداد الجزئي333/334/333 سنتًا من الأصل ومنع تجاوز الكمية، ثبات allocation عند ترتيب الصفوف، و500بند. لا إنشاء فاتورة/حركة استرداد أو تحقق قانوني فعلي بهذا الاختبار. cashier-tax-base-split-proof.json تكميلي فقط بعد فصل net621 عن taxable432 وexempt/non-taxable189 مع بقاء total674.64، دون إعادة الحسابات غير المتأثرة. كل الصفوف ثابتة.
- المراجع الرسمية التي روجعت: sdk.invoicing.eta.gov.eg/main-calculations/ وcodes/tax-types/ وdocuments/retail-receipt-v1-2/. تحتفظ الحسابات بمقادير5منازل، وQR الداخلي ليس QR ETA، والـPDF ليس قبولًا رسميًا. Taxable vs non-taxable **fee types** T13-T20 ليست إذنًا بإعفاء خدمة؛ VAT subtype V003/V004 يصف الإعفاء/عدم الخضوع، مع ضرورة التحقق من انطباقه على نشاط المركز. لا14% افتراضية ولا إرسال ETA.
- التالي: إعدادات ضرائب وفواتير رسمية للمالك بإصدارات وتصنيف ومراجعة وأساس موثّق، ومنع zero override من الكاشير، ثم ربط calculation v2 بمسودة العميل والسيارة والعروض/الكوبونات والإصدار الواحد والمخزون وعمولات الخدمات المنفذة والاسترداد. quote/draft v1 لا يكفي ويجب ألا يصبح مصدر إعفاء قانوني أو فاتورة إنتاج. اختبارات HTTP/reads/concurrency وChrome للجزء الجديد ما زالت متبقية؛ لا اعتبار نجاح وحدات الحساب رحلة تشغيل كاملة. iOS مؤجل لهذه الأولوية بطلب المستخدم ولم تتغير Firebase أواعتماداتها في هذا العمل.

### موافقة أساس العمولة ونهاية قبول مراجعة الضرائب في QA

- أجاب المستخدم صراحة: أساس عمولة الخدمة **قبل الخصم مع استبعاد الضريبة**، بما في ذلك السعر الشامل. يطبق على البنود/الفواتير الجديدة مع تثبيت النسخة والقاعدة؛ لا إعادة حساب فواتير أو عمولات أو رواتب سابقة. لم يُعدّل HR أو مصدر Firebase/iOS في هذه الشريحة. يجب أن تستخدم طبقة التأكيد قيمة الخدمة الأصلية بعد استخراج الضريبة وقبل الخصومات، والكميات والموظفين الفعليين، ولا تستحق العمولة قبل تحقق التنفيذ.
- owner_tax_invoice_settings.dart جديد باسم «إعدادات الضرائب والفواتير» مع backend 20261115160332_owner_tax_classification_review.sql: اقتراح موثق منفصل عن مراجعة واعتماد/رفض المالك، نص إقرار AR/EN ثابت بالإصدار، rate/subtype/basis/evidence، إيقاف يمنع الاستخدام ولا ينتج zero fallback، وإعداد display basis ونسبة اقتراح اختيارية لا تتجاوز مراجعة البند. `legally_verified_by_software=false` وETA غير مفعلة؛ النظام يسجل مراجعة المالك ولا يصدر شهادة قانونية. 7widgets أصلية ناجحة +1stale-rejection تكميلي.
- قاعدة QA فقط: owner-tax-review-transaction-proof.json مقبول للصلاحيات والحالات والإصدارات/history/عدم افتراض نسبة. owner-tax-stale-rejection-proof.json تكميلي: المقترح القديم لا يعتمد، لكنه يرفض عند الإصدار الحالي دون تغيير التصنيف النشط. أول محاولة اختبار نقل catalog branch رُفضت أصلًا بالحارس القائم؛ لا تعطّله. استبدل الاختبار بطلب مراجعة عبر فرع خاطئ (رفض42501). لم تعد suite السابقة.
- owner-tax-review-races-proof.json: اتصالا Pg حقيقيان، nonce واحد يعيد receipt واحدة ومراجعة واحدة، واعتمادان متنافسان يفوز أحدهما ويُرفض الآخر بـversion conflict. حُلّ المقترح المتقادم برفض صريح، والتصنيف الاختباري أوقف مع الاحتفاظ بالتاريخ. owner-tax-http-permissions-proof.json:15HTTP جديدة، owner read200؛ رفض customer/employee/manager/anonymous/service-role/invalid session/forged metadata، والتحقق من أساس الإعفاء، وكل الصفوف ثابتة في هذه الفحوص.
- 4Chrome فعلية عبر QA8099/RPC54391 نجحت: AR390exclusive،EN1440inclusive،AR1440exempt،EN390non_taxable، كل منها propose→explicit review→approve→pause. AR390 فقد ACK بعد commit فعليًا ثم أُعيد نفس nonce/payload من الواجهة بمراجعة/audit واحدة. owner-tax-browser-*-proof.json. هذه مراجعة إعدادات فقط لا فاتورة/تحصيل/خصم مخزون/رحلة POS نهائية. source manifest owner-tax-qa-web-build-proof.json ثابت وقت القبول؛ لا إعادة هذه الحالات لغير تغيير مؤثر.
- fixtures خاصة: owner-tax-browser-fixture-state.private.json له5items (3أصلية ثم أضيف فقط ar1440/en390 دون إعادة مصادر)، stage=fixture_accepted/cross_case_stage=accepted. كل مصادر المراجعة موقوفة بعد القبول، لكن **تعطيل branch/catalog النهائي والتحقق من جميع الصفوف والنسخة المشفرة بعد التنظيف لم ينفذ بعد**. لا تحذف أي سجل أو تعِد scriptsإنشاء/race/browser المقبولة؛ فحص journals قبل استئناف أي عملية.
- أُضيفت migrations الثلاثة وowner-tax private journals وcashier private SQL وemergency storageState إلى encrypted QA backup script للحفظ الآمن التالي؛ لم يكن backup السابق قبل هذا التحديث يشمل journals الضرائب الجديدة. source checkpoint التالي يجب أن يشمل owner-tax evidence/scripts، مع استبعاد الملفات الخاصة من الأرشيف غير المشفر.
- المرحلة التالية القابلة للعمل: تنظيف QA exact sources، ثم نقطة حفظ؛ توصيل شاشة إعدادات الضرائب بالمالك في main بعد نسخة أصلية محلية احتياطية وتطبيق migration المراجعة وحدها محليًا دون بيانات مفترضة، واختبار route/read فقط. بعد ذلك ربط quote v2 بالأسعار والتصنيفات المراجعة وبأساس العمولة المعتمد، ثم مسار POS واحد حقيقي للعميل/السيارة والبنود والخدمات المنفذة والمخزون والخصومات والدفع والاسترداد. هذا المسار **غير مكتمل**؛ لا تنشر prototype exclusive-v1 أو توهم أنه يدعم جميع الضرائب والبيع. iOS بعد إنجاز الكاشير/الضرائب كما طلب المستخدم.

- تنظيف QA اكتمل: cleanup_owner_tax_browser.py عطّل5services والفرع المحدد فقط، وجميع التصنيفات موقوفة وكل pending proposals حُسمت، دون حذف. owner-tax-browser-fixture-proof.json يثبت حفظ كل صف سابق بعدraces/HTTP/4Chrome. النسخة المشفرة التالية تتضمن18migration sources مع journals الجديدة بعد تحديثbackup script؛ راجع latest typed-reward-clone-backup-proof.json. لا تعِد اختبارات الكتابة أو fixture المنتهية.
- أضيف launcher OwnerTaxInvoiceSettingsEntry لحل default_branch_id الحقيقي داخل main، وAdminAction للمالك فقط ضمن settings باسم «إعدادات الضرائب والفواتير»؛ لم يتغير ترتيب الأقسام العشرة. مكوّن المراجعة نفسه لم يتغير بعد قبولChrome، عدا launcher جديد. **التطبيق على الأصل المحلي لم يبدأ بعد**: يلزم backupقبلالتطبيق ثمmigration20261115160332 وحدها (لا quote/draft v1/math-only إلى الأصل الآن)، والتحقق من كل الصفوف/بوابات الصرف، ثمmain build وroute/read AR390/EN1440 فقط. المصدر الأصلي59 حاليًا؛ لا إنتاج أو نشر. مكتباتFirebase والاعتمادات لم تتغير.

### تحديث فعلي — قبول إعدادات الضرائب داخل main وحفظ قرار العمولة

- تأكد حفظ موافقة المستخدم: عمولة الخدمات المنفذة قبل الخصم مع استبعاد الضريبة؛ المنتجات لا تدخل في الأساس. هذه قاعدة العمليات الجديدة فقط، وليست إعادة حساب لرواتب أو فواتير سابقة. ربطها بإصدار POS الموحد لا يزال قيد الاستكمال، فلا تعتبر العمولة الجديدة منفذة نهائيًا بمجرد توثيق القرار.
- طُبقت migration مراجعة الضرائب 20261115160332 وحدها على الأصل المحلي بعد نسخة احتياطية مشفرة؛ العدد المحلي60، وكل الصفوف السابقة ثابتة وبوابات الصرف العامة معطلة. owner-tax-original-local-apply-proof.json. مسودة cashier v1 ونواة الحسابات ما زالتا QA فقط؛ لا إنتاج أو نشر.
- نجح بناء main بعد إصلاح lint المحدود في launcher، source_unchanged=true. نجح تسجيل دخول المالك ثم فتح إعدادات الضرائب وقراءة الفرع الحقيقي في Chrome AR390 وEN1440 دون تغييرات أعمال أو طلبات محظورة أو أخطاء عرض: owner-tax-main-ar/en-proof.json. الإعدادات غير مهيأة ولا معدل مفترض، ولم تتغير أسعار أو فواتير. لا تعِد اختبارات المكوّن أو الرحلات المقبولة دون تغيير مؤثر.
- نجحت النسختان المشفرتان للأصل المحلي قبل/بعد التطبيق: pre-owner-tax-review-primary-backup-proof.json وpost-owner-tax-review-primary-backup-proof.json. لا إعادة restore drill ناجح أو حذف بيانات.
- التالي: ربط quote authoritative بالتصنيفات المراجعة وبأساس العمولة المعتمد، ثم العميل والسيارة والبنود والخدمات المنفذة والمخزون والخصومات والإصدار الواحد والدفع والاسترداد. رحلة3خدمات+منتجين الفعلية غير مكتملة. iOS أولوية عالية بعد مهمة الكاشير/الضرائب كما طلب المستخدم؛ لم تتغير Firebase أو Xcode. بقية المشروع غير معلنة جاهزة للمراجعة النهائية.

### جارٍ — تسعير ومسوّدات reviewed-v2 قبل الإصدار الموحد

- migration جديدة عبر CLI: 20261115170208_cashier_reviewed_tax_quote.sql مطبقة QA فقط؛ الأصل المحلي60 لم يتغير. quote جديد يعيد قراءة الأسعار/الكميات/المخزون/صلاحية الخصم والموظفين من الخادم، ويحل التصنيف الضريبي من مراجعة المالك فقط، ثم يستدعي نواة الحسابات. لا يعتمد قواعد exclusive-v1 القديمة، ولا أسعار/نسب من العميل. يلتقط معرف المراجعة والإصدار مع snapshot التصنيف نفسه. الإعفاء الموقوف/غير المراجع مرفوض؛ لا تسرب legal/evidence refs في الرد.
- cashier-reviewed-quote-proof.json نجح لثلاث خدمات ومنتجين مع inclusive/exclusive/exempt/non_taxable؛ total475.20 وcommission bases100/100/200/0/0 قبل الخصم باستبعاد الضريبة. cashier-reviewed-commission-proof.json تكميلي: موظفا QA بمعدلات HR الفعلية، قسمة على منفذي الخدمة، لا عمولة منتجات ولا earned قبل التنفيذ؛ كل الصفوف ثابتة عبر rollback.
- cashier-reviewed-drafts-proof.json: حفظ واسترجاع quote المراجع في جدولين منفصلين عن prototype-v1؛ nonce يعيد نفس الإقرار، payload مختلف مرفوض، CAS متقادم مرفوض، تحديث الخصم بإصدار جديد، العميل ممنوع من مسودات الكاشير. لا دفع أو فاتورة أو stock movement. discounts هنا manual-authorized فقط، عروض/كوبونات stacking غير مربوط بعد.
- حُولت شاشة cashier_invoice_draft.dart غير الموصولة بـmain حتى الآن إلى reviewed endpoints، وأزيل محرر tax القديم منها؛ المالك يراجع الضرائب في قسمه المخصص. totals من5decimal snapshot، ولا تغيير للشعار/تصميم بقية الشاشات. نجحت8widgets متأثرة تشمل AR/EN390/1440 والتعديل والحذف وlostACK/accountchange وعدم وجود override لأي دور؛ cashier-reviewed-draft-widget-tests.log. تحليل2lint في test فقط أصلح بـdartfix، راجع cashier-reviewed-draft-analysis.log. لم تُعد اختبارات PDF500 أو المكونات غير المتأثرة.
- **المتبقي الجاري:** actual HTTP/Chrome للـreviewed draft والتزامن، ثم ربط العميل/السيارة والإصدار الواحد والعمل/السعة/المخزون/الدفع/الاسترداد معcommission snapshots عند التنفيذ؛ لا اعتبار ما سبق فاتورة حقيقية. لا main route لهذه المسودة بعد. iOS بعد مهمة الكاشير/الضرائب. لا إنتاج/نشر/تفعيل صرف عام أو مدفوعات/ETA.

### قبول QA الفعلي لمسوّدات reviewed-v2 — الإصدار لم يكتمل

- actual Chrome AR390 وEN1440 نجحا عبر واجهة Flutter الحقيقية وRPC QA54391: إضافة5بنود (3خدمات+منتجين)، حفظ quote total528.00، إعادة تحميل الصفحة واسترجاع نفس النسخة/المبالغ، وعدم إنشاء فاتورة أو دفع. AR390 commit ثم فقدACK وإعادة نفسnonce من زر Retry أثبت command واحدة. cashier-reviewed-browser-ar390/en1440-proof.json. التفاعل عبر Flutter accessibility click events داخل Chrome، وليس اعتماد نقر جسدي/جهاز. bootstrap جلسة QA لا يعد اختبار تسجيل دخول جديد.
- أول محاولة AR390 لم ترسل أي write: نقرة أداة الإحداثيات أضافت4بنود وكررت منتجًا، ثم عجزت عن بلوغ زر الحفظ. حُفظ journal unwritten-attempt1 الخاص، وفُحص stage=reserved/attempts=[] قبل السماح بمحاولة مصححة تستخدم أحداث الإتاحة. لا تغيير كود المنتج لهذا الخطأ، ولا تعِد رحلة ناجحة. screenshots تحت work/artifacts/cashier-reviewed-draft، لا أسعار إنتاج.
- cashier-reviewed-draft-races-proof.json: اتصالاPostgres فعليان؛ nonce واحد يعيد receipt واحدة وcommand واحدة، وطلبان مختلفان لنفس version يتسببان بفوز واحد ورفض conflict للآخر. drafts/history محفوظة، لا فاتورة/stock/payment/earned commission. cashier-reviewed-source-proof.json يطابق أجسام8functions بالمصدر مع RLS ومنع direct tables/anon/service-role.
- نظفت مصادر QA الدقيقة بعد القبول:10items وفرعان تعطلت مع إيقاف10تصنيفات ضريبية، دون حذف drafts/commands/audit/history. cashier-reviewed-browser-cleanup-proof.json؛ fixture stage=accepted_sources_retained_disabled وrace journal=accepted_retained. **لا تعِد prepare/browser/race scripts المقبولة أو الكتابات على مصادر انتهى اختبارها.**
- أضيفت migration19 وjournals الخاصة الجديدة إلى encrypted QA backup؛ الحفظ التالي بعد التنظيف يعيد النسخة المشفرة دون تكرار restore drill. التحليل cashier-reviewed-draft-analysis.log نظيف بعد إصلاح قوسين في test فقط؛ لا يلزم تكرار8widgets لهذه الأقواس.
- آخر حد تنفيذ: شاشة reviewed draft موجودة وتتعامل مع خادم QA، لكنها غير موصولة بـmain ولا تصدر الفاتورة. يحتاج الإصدار الموحد نموذج عمل/بنود يرتبط بالطابور والسعة والجودة، وcustomer/car binding آمن، وقفل مخزون، وsnapshot مالي/ضريبي وعمولات عند تنفيذ الخدمات، وسياسة خصومات عروض/كوبونات، ودفع/استرداد idempotent. لا تضع مبالغ المنتجات/الضريبة في legacy service commission، ولا تتحايل على typed walk-in guards. الأصل المحلي60 لم يتغير، ولا إنتاج/نشر/Paymob/ETA/صرف عام. Firebase/iOS لم تتغير بعد؛ الأولوية التالية بعد الكاشير/الضرائب كما طلب المستخدم.

### آخر حالة: ربط العميل والسيارة بمسودة الكاشير مقبول في QA

- المصدر الجديد: `20261115171512_cashier_customer_car_binding.sql`، مطبق على QA فقط. الأصل المحلي ما زال60، دون تغيير الإنتاج. نسخة QA تحفظ20 migration sources إضافية في النسخ المشفرة.
- بحث الكاشير بالهاتف المصري الكامل يعيد مرشحي حساب التطبيق والملف بدون تطبيق منفصلين، مع الأسماء والسيارات فقط. لا إيميل أو كلمات سر أو بيانات Auth أو محفظة أو فواتير قديمة. تطابق الهاتف لا يربط حسابًا ولا يثبت ملكية الولاء.
- الربط يتحقق من تبعية السيارة للعميل، ومن فرع الملف offline. يتثبت على إصدار المسودة؛ تعديل البنود يجعل الربط stale حتى تأكيد جديد. يدعم nonce ثابتًا وCAS وسجل تدقيق، مع RLS ومنع الوصول المباشر للجداول. الملف بدون تطبيق لا يحتاج حساب Auth جديدًا.
- `cashier-customer-binding-proof.json`: معاملة QA مع rollback، وكل الصفوف ثابتة. مرشحان بنفس الهاتف دون دمج، رفض سيارة غير مملوكة، إعادة الطلب نفسه، رفض payload مختلف وإصدار قديم، دعم الملف offline، إبطال الربط بعد تعديل البنود، ورفض وصول العميل إلى وظائف الكاشير. فشل أولي بسبب تعارض متغير phone مع العمود أُصلح إلىv_phone في المصدر وQA، ثم نجح الاختبار؛ لا تعِد الاختبار المقبول.
- `cashier-binding-races-proof.json`: اتصالا Postgres فعليان؛ الطلب نفسه يعيد إقرارًا واحدًا وسجل أمر واحدًا، وطلبان بإصدار واحد ينتج عنهما فائز واحد وتعارض واحد. مصدر الاختبار مسودة داخلية فقط، بلا بيع أو فاتورة. الفرع موقوف، والسيارة والمسودة والتدقيق محفوظة. الجورنال `cashier-binding-race.private.json` حالته `accepted_sources_retained_disabled`. محاولة الإعداد الأولى لم تجد سيارة QA قديمة وتوقفت قبل أي كتابة؛ أضيفت سيارة QA محددة بدل تغيير سيارة قديمة.
- `cashier_customer_binding.dart` موصول بآخر تسعير محفوظ داخل شاشة المسودة، التي لم توصل إلىmain بعد. البحث واختيار السيارة والتأكيد من الواجهة، دون حقل إيميل. فقد الرد يجمّد تعديل السلة حتى إعادة الطلب نفسه، وتغيير الحساب يخفي البيانات ويتجاهل الرد المتأخر. تغيير الهاتف يمسح اختيار السيارة السابق.
- نجحت12 حالة Flutter متأثرة (8 للمسودة بعد الدمج و4 للربط)، ثم حالة إضافية لتغيير الهاتف: `cashier-customer-binding-widget-tests.log` و`cashier-customer-phone-change-widget.log`. التحليل النهائي نظيف في `cashier-customer-binding-analysis.log`. إصلاح الأقواس اقتصر على الملفات الجديدة، ولا يحتاج تكرار الاختبارات.
- `cashier-binding-browser-ar390-proof.json` و`cashier-binding-browser-en1440-proof.json` ناجحان في Chrome فعلي: تسجيل ملفين offline عبر وظيفة التسجيل الحالية دون Auth أو إيميل، تجهيز مسودة، بحث بالهاتف، اختيار السيارة المملوكة، تأكيد الربط، ثم استرجاعه بعد إعادة تحميل الصفحة. فقد الرد في AR390 اختُبر بعدcommit، ثم أعيد نفسnonce من زرRetry؛ بقي سجل أمر واحد. لا صرف ولاء أو دمج حسابات أو فاتورة أو دفع. هذه جلسةQA محضرة، وليست اختبار تسجيل دخول جديدًا أو نقرًا فيزيائيًا. الصور: `work/artifacts/cashier-customer-binding`.
- تشخيص أداة المتصفح: انتهت صلاحية جلسة QA المؤقتة قبل المحاولة الأولى، دون أي كتابة؛ جُددت JWT محلية بنفس المالك وAuth session، دون تعديل Auth أو الأعمال. بعد ذلك اتضح أن Flutter يدمج تسمية الحقل والحالة داخل Card semantics. صححت أداة الاختبار لقراءةaria-label؛ استؤنفت منdraft_saved ثمbound للقراءة فقط، دون إعادة الحفظ أو الربط الناجح. الجورنالات الخاصة ذات اللواحق `.expired-bootstrap` و`.saved-before-locator-fix` و`.bound-before-status-locator` محفوظة. هذه أخطاء أداة الاختبار وليست أخطاء مالية.
- `cashier-binding-source-proof.json` يطابق أجسام7 وظائف بالمصدر، ويتحقق من RLS ومنع direct table access وanon/service-role EXECUTE، وعدم إتاحة private snapshot helper لنداء API.
- التنظيف تم عبر `cleanup_cashier_binding_browser.py`: تعطيل فرعي QA والبندين وإيقاف تصنيفاتهما، مع الاحتفاظ بالملفات والسيارات وإيصالات التسجيل والمسودات والروابط وسجل التدقيق دون حذف. `cashier-binding-browser-cleanup-proof.json` مقبول، وجورنال fixture حالته `accepted_sources_retained_disabled`. لا تعِد prepare/browser/races على المصادر المنتهية.

### نقطة الاستئناف التالية والحدود الفعلية

1. تنفيذ الإصدار الموحد بعد قراءة `guard_offline_walk_in_finance` وwork/context/resource admission وHR الحالية. يلزم مصدر مالي واحد، وفاتورة واحدة لكل عميل وسيارة، وقفل مخزون وسجل استردادات جزئية. لا تنشئ فاتورة لكل بند، ولا تستخدم إجمالي الخدمات والمنتجات والضريبة كأساس عمولة legacy.
2. الخدمات المتعددة تحتاج محول work source حقيقيًا للطابور والسعة والجودة؛ النواة الحالية تدعم booking أوtyped walk-in فقط. العمولة تستحق عند تحقق تنفيذ الخدمة، على أصل الخدمة قبل الخصم وبعد استبعاد الضريبة، مع تجميد الشروط للعمليات الجديدة فقط.
3. المسودة والتسعير وربط العميل والسيارة مقبولة في نطاق QA؛ الإصدار والتحصيل والاسترداد وتكامل المخزون والعمل غير مكتملة. لا main route لهذه المسودة حاليًا، ولا يجوز إعلان رحلة بيع كاملة أو جاهزية نهائية.
4. إصلاح iOS/Swift/Firebase أولوية عالية بعد مهمة الكاشير والضرائب وفق ترتيب المستخدم. لم تتغير اعتماداته أو Xcode، ولم ينجح بناء وتشغيل iOS بعد.
5. لا إنتاج أو نشر أو Paymob أو ETA أو صرف عام. لا تعِد PDF500 أو الطباعة البرمجية أو الاختبارات الأخرى الناجحة غير المتأثرة. الرواتب المقفلة في موعدها الطبيعي16نوفمبر00:00UTC؛ الطابعات الحقيقية مؤجلة للمراجعة النهائية. المشروع غير مكتمل وغير جاهز للمراجعة النهائية الشاملة.

### استكمال جديد: أول مسار إصدار وتحصيل واسترداد فعلي للمنتجات — QA فقط

- migration جديدة عبر CLI: `20261115174240_cashier_invoice_posting_core.sql`، مطبقة على QA فقط؛ الأصل المحلي60 دون تغيير. تحفظ private.cashier_invoice_postings مصدرًا ماليًا واحدًا immutable يرتبط بمسودة reviewed-v2 وإصدار ربط العميل والسيارة. `issue_cashier_invoice` يقفل المسودة والبنود والتصنيفات، ويعيد حساب السعر من المصدر ويقارن التسعير المقرّ، ثم ينشئ order واحدًا وفاتورة واحدة بكل البنود، ويخصم المخزون مع pos_sale entries في business_inventory_movements القائمة. ربط invoice_id أضيف إلى دفتر المخزون الحالي مع إبقاء بياناته السابقة. nonce واحد/مسودة مستهلكة يمنعان تكرار الإصدار.
- **حد النطاق الصريح:** هذه الشريحة تقبل منتجات فقط وعميل app_customer بسيارة مملوكة. الخدمات أو mixed أو offline_profile ترفض قبل إنشاء الفاتورة إلى أن تكتمل work/history adapters. لا تعتبرها إنجاز الفاتورة المختلطة المطلوبة. لا واجهة إصدار/تحصيل/استرداد جديدة فيFlutter أوmain بعد؛ الاختبارات الحالية PostgreSQL integration وليست قبول متصفح أو PDF للناتج الجديد.
- الفاتورة تبدأ unpaid/cash_on_receipt، ولا يوجد payment event عند الإصدار. الرد يسمي الحالة `payment_status_at_issuance=unpaid` مع `payment_status_requires_refresh=true`، فلا يزعم حالة حالية عند replay بعد الدفع. التحصيل يستخدم record_shift_payment الحالي منفصلًا وبصلاحية الكاشير/الوردية. التحقق الإلكتروني الحالي لم يتغير، ولا تفعيل Paymob.
- `refund_cashier_invoice` يدعم **الاسترداد النقدي الكامل فقط** بموافقة owner/manager أو صلاحيةrefunds صريحة، مع سبب وخيار إلزامي يحدد رجوع البضاعة. مبلغ الاسترداد من الفاتورة الأصلية، لا السعر الحالي. pos_refund stock entries تنشأ فقط إذا رجعت البضاعة، وبمرة واحدة. طلب refund القديم المباشر لا يستطيع تنفيذ استرداد لهذه الفواتير دون intent صريح. لا استرداد جزئي أو إلكتروني مدعوم بهذه الشريحة.
- أضيفت حماية للفواتير والبنود والمسودات والعميل والسيارة بعد الإصدار. تمنع تغيير الإجماليات أو نقل/حذف/إضافة بنود إلى فاتورة صادرة، وتمنع legacy cancellation من إعادة المخزون مرة ثانية. الطلب المسترد لا يتقدم في الحالات. تبقى حالات الطلب الأصلية دون اختلاق تنفيذ أو تسليم؛ يلزم عرض حالة refund وربط سير العمل في الواجهات القادمة.
- private.invoice_snapshot يضيف branch/lines/tax/exact discount للفاتورة الجديدة فقط، ويبقي fallback legacy كما هو. رقمUUID والتوكن محفوظان، والرقم القصير يستخدم مولد الأرقام القائم. لا شهادة قانونية أو قبول ETA. رقم ملخص discount القديم numeric(12,2) يبقى دون تعديل، بينما الخصم الدقيق5منازل محفوظ فيposting/document؛ snapshot يبين discount_summary_amount وdiscount_precision=5 وlegacy_discount_summary_rounded=true. يلزم استخدام الدقة الأصلية في تقارير هذه الفواتير، لا إعادة اشتقاق مبالغها من ملخصlegacy.

### نتائج الاختبارات الجديدة المحفوظة

- `cashier-product-issuance-proof.json`: إنشاء فاتورة حقيقية داخل معاملة QA لبندين بكميات2و3، شامل14% وغير شامل10% مع خصم10%؛ total353.70/discount35/tax38.70. إعادة الإصدار تعيد الفاتورة نفسها دون خصم ثانٍ للمخزون. لا دفع تلقائي. تحصيل cash منفصل وإعادته بلا تكرار، ثم refund كامل بعد تغيير أسعار الكتالوج إلى999: المبلغ الأصلي353.70 والمخزون يعود10/10 مرة واحدة، والوثيقة الأصلية ثابتة. كل صف عاد كما كان عبرrollback.
- `cashier-product-payment-guards-proof.json`: السعر المتغير يمنع الإصدار دون أي فاتورة أو حركة، العميل لا يصدر ولا يسترد، وrefund مع restock=false لا يزيد المخزون. كل الصفوف ثابتة. لم تعد suite الاسترداد مع رجوع البضاعة.
- `cashier-posted-line-seal-proof.json`: رفض تعديل/حذف/زيادة/نقل البنود الصادرة، ونقل بندlegacy إلى الطلب الصادر؛ fallback ضريبة فاتورةlegacy يبقىnull/not_recorded. أول fixture ناقص service_name رُفض بـNOT NULL قبل أي commit؛ أُصلح fixture فقط ثم نجح الاختبار.
- `cashier-fractional-discount-posting-proof.json`: أصلح توافق حارس الإصدار مع عمود ملخص الخصم القديم ذي منزلتين، دون تغيير نوع أي عمود تاريخي. independent Decimal oracle: total353.72، exactdiscount35.00175، summary35.00، exacttax38.70221. حفظت الدقة الأصلية ولم تُعد الاختبارات غير المتأثرة.
- `cashier-refunded-order-guard-proof.json`: رفض تقدم طلب منتجات بعد استرداده، دون إعادة اختبارات الحساب السابقة. كل الصفوف ثابتة.
- `cashier-posting-source-proof.json`: تطابق أجسام9وظائف بالمصدر، RLS/no direct table ACL علىposting/refund، ورفضanon/service-role للوظائف الجديدة. وظيفة invoice_snapshot القديمة تحافظ علىACL السابق عبرCREATE OR REPLACE.

### نقطة الاستئناف بعد هذه الشريحة

1. اختبارات HTTP والتزامن لنسخة الإصدار الجديدة، والـPDF/QR الناتج منها (اختبار500بند السابق لا يعاد إلا إذا تغير renderer؛ الدقة الضريبية الجديدة تحتاج قبول بياناتها). ثم واجهة إصدار/تحصيل/استرداد بصلاحيات الكاشير، دون الإيحاء بدعم mixed/partial غير المنفذين.
2. work source adapter للخدمات المتعددة، مع الطابور والسعة والجودة والموظفين، وفاتورة واحدة تجمعها والمنتجات؛ commission frozen عند التنفيذ على الأصل قبل الخصم/exVAT، لا إجمالي المنتجات والضرائب. offline invoice history adapter، الخصومات المركبة، والـpartial refund append-only ما زالت متبقية.
3. إصلاح iOS/Swift/Firebase بعد الكاشير بحسب الأولوية المعتمدة؛ لم تتغير الأدوات أو الاعتمادات ولم ينجح بناء وتشغيل iOS بعد. بقية المشروع ما زالت غير مكتملة.
4. لا إنتاج أو نشر أو صرف عام أو Paymob/ETA. QA فقط، بلا معاملات حقيقية. نسخة الحفظ التالية تشمل21 مصدرmigration وحالةGit/الملفات. لا تعِد الاختبارات الناجحة غير المتأثرة أو fixtures المنتهية في الأقسام السابقة.

### جديد: قبول مسار مختلط داخل QA — العمل والسعة والعمولات

- `20261115180434_cashier_mixed_service_work.sql` مطبقة QA فقط، والأصل المحلي60 لم يتغير. تضيف parent order/sale type=mixed وcommission_model=cashier_frozen_lines بدل خلط إجمالي المنتجات/الضرائب فيlegacy commission. `issue_cashier_mixed_invoice` يتطلب موعد بداية مستقبليًا صريحًا وطاقمًا حقيقيًا لكل خدمة؛ يبقي إصدار المنتجات القائم دون تغيير.
- الفاتورة واحدة، ولكل وحدة خدمة حجز وطلب عمل مستقلان **بلا فاتورة فرعية**. الأوقات متتابعة للسيارة نفسها، مع أقفال السيارة والموارد وأيام الموارد، ومشغلات ساعات العمل والسعة المنشورة الحالية. الزيارة يجب أن تلائم يوم عمل واحد حاليًا؛ لا bypass للسعة أو ساعات العمل أو الخدمات غير المنشورة. المخزون ينقص للمنتجات فقط. دعم offline_profile لهذه الفاتورة ما زال مرفوضًا إلى حين محول التاريخ.
- الطاقم ومعدل HR وbase قبل الخصم/exVAT يثبتون عند بدء الخدمة الفعلي، لا عند اختيار السلة. تغيير الطاقم بعد البدء ممنوع حتى وجود مسار توقف/إعادة توزيع صريح. سجل earning ينشأ مرة واحدة فقط بعد completed عبر durable service work command والجودة المطلوبة. حصة المنتج صفر. parent status يتبع مراحل أطفاله ولا يغيّره العميل مباشرة.
- HR approval المستقبلي يضيف earning lines الجديدة حسب وقت الإكمال، دون تعديل approved payroll قديم أو استنتاج عمولة من mixed invoice gross. اختبار الرواتب المقفلة بقي لموعده الطبيعي ولم يعَد أو يُحاكى الوقت.
- تاريخ العميل يربط كل حجز فرعي بالفاتورة الجامعة نفسها ويعرض السعر المخصص لوحدته. وثيقة العميل تستبعدcommission_estimate وstaff_ids. الولاء **غير موصول تلقائيًا للحزمة بعد**؛ منعت احتساب الخدمات الفرعية زيارات منفصلة أو تلويث outbox بحالات مالية ناقصة. يلزم محول حزمة يحسب زيارة واحدة وسياسة نقاط الخدمات لاحقًا. لم تُفعّل أي بوابة صرف عامة.
- `cashier-mixed-service-flow-proof.json` ناجح:3خدمات+منتجان total475.20، invoice واحدة،3حجوزات/أعمال، حركتا مخزون للمنتجين،3physical resource spans مكتملة عبر prepare/place/ack القائم، رفض الإكمال قبل فحص الجودة ثم قبول checklist،6earnings للموظفين بعد الإكمال فقط، replay لا يكررها، parent completed،3صفوف لتاريخ العميل تشير إلى نفسinvoice، ولا HR rates في الوثيقة. كل صف عاد كما كان عبرrollback. قبول SQL integration فقط؛ لا متصفح أوPDF أو أجهزة لهذه الشريحة بعد.
- أول تطبيق migration فشل بخطأ تركيب بسبب اندماج `end` و`or` في نص حارس sale_type المولد؛ المعاملة رجعت كلها، ثم صُحح التعبير بالأقواس وطُبق مرة بنجاح. لا تعِد builder scripts على قاعدة معدلة؛ هي مصادر إنشاء أولي وليست أدوات ترحيل تكرارية.
- التالي الجاري: اختبارات منع التداخل/السعة والعبث والصلاحيات للدمج، source/ACL review، ثم الاسترداد الجزئي مع دفتر append-only ومراعاة العمولات المستحقة والرواتب القديمة. الاسترداد الكامل القديم يُرفض للفواتير ذات الخدمات حتى محول refund المناسب، ولا يدّعي دعمها. واجهة الإصدار/التحصيل/PDF الجديد وiOS ما زالت متبقية. لا إنتاج أو نشر أو Paymob/ETA.

### آخر قبول فعلي: الاسترداد الجزئي وPDF وQR والتزامن — QA فقط

- mixed guards/source مقبولان: `cashier-mixed-guards-proof.json` يثبت رفض سيارة ثانية لنفس المورد والموعد دون فاتورة أو خصم إضافي، ومنع تزوير حالة الأب والتقدم دونdurable command وتغيير الطاقم بعد البداية. `cashier-mixed-source-proof.json` يطابق14وظيفة وRLS/ACL على4جداول. لا إعادة اختبار الرواتب المقفلة؛ HR تغير بإضافةearning sources، ويلزم أن يراعي preflight الخاص باختبارH01 مصدرmigration22 بدل فرضhash قديم أو تعديل بيانات مغلقة.
- `20261115182506_cashier_partial_refund_ledger.sql` مطبقةQA فقط؛ الأصل المحلي60 لم يتغير. دفترappend-only للطلبات والبنود مع مراجعSH-RFD تسلسلية، وrefund_part_id في دفتر المدفوعات القائم. بقيتsale واحدة والـlegacy full refund فريدًا، وأصبحتpartial refunds متعددة بشرطcanonical proof في نفس المعاملة. أقفالshift ثمinvoice وnonce/quantity guards تمنع التكرار والزيادة. الضرائب والمبالغ منsnapshot الأصلي، لا الأسعار الحالية.
- يدعم المنتجات بخيار رجوع مخزون صريح، والخدمات **المكتملة/المسلّمة فقط** بموافقة الإدارة، دون إعادة كتابة عمولات الخدمة المكتسبة أو الرواتب القديمة. الخدمات غير المنتهية ترفض حتىcoordinated stop/cancellation adapter؛ لا تحرير صامت للسعة أو إلغاء عمل نشط. بعدpartial لا يستعملfull refund القديم للباقي؛ يستعمل مسار البنود المتبقية. الاسترداد الإلكتروني يحتاج بوابته ولم يُفعّل.
- الأصل المالي والـUUID/QR/الـsnapshot ثابتة. `get_invoice_refund_document` يمر بجميع تحققات الجلسة والملكية ثم يضيف إيصالًا داخليًا، بلا سبب داخلي أو بياناتHR. invoice document يضيفrefund_history/refund_amount/net_collected/remaining_refundable وpartially_refunded. قوائم الكاشير تميز الجزئي والكامل، مع إبقاء تعبيرlegacy القديم للبيانات التي لا تحتويpartial commands. الطباعة الآلية للجزئي موقوفة حتى ربط مسار الطابعة بالإيصال الصحيح، كي لا تطبع الفاتورة الأصلية كاسترداد كامل. هذه ليست إشعارات دائنةETA معتمدة.
- `cashier-partial-refund-flow-proof.json` ناجح: فاتورة475.20 ثمrefunds45+102.60+327.60=475.20؛ حالةجزئية قبل الأخيرة، مخزون فقط عند رجوع المنتج،VAT credit exact43.20000،6earning records بقيت ثابتة،snapshot الأصلي ثابت، عميلها قرأ الإيصال وعميل آخر بجلسة حية رُفض،replay وexcess quantity محميان. كل الصفوف عادت عبرrollback. sequence الاسترداد قد تحوي قفزات طبيعية منrollback، ولا يعاد استعمال أرقامها. المستندات الخاصة للـPDF محفوظة0600 في`cashier-partial-refund-documents.private.json`.
- `cashier-partial-list-proof.json` يثبت أن قائمة الكاشير لا تعلن الاسترداد الكامل بعد دفعةجزئية102.60. `cashier-zero-value-return-proof.json` يقبل رجوع وحدات منتج سعره0 من فاتورة مدفوعة موجبة، مع إعادة المخزون مرة لكل وحدة، دونpayment event مصطنع ودون تحويل حالةpaid إلىrefunded؛ الإيصال يصرح بعدم وجود حركة مالية. وثيقته في`cashier-partial-zero-document.private.json`، واختبارPDF لهذه الحالة الإضافية لم يكتمل بعد.
- `cashier-partial-races-proof.json`: اتصالاPostgres مستقلان، نفسnonce يعيد إقرارًا واحدًا ودفعة واحدة وحركة مخزون واحدة؛ طلبان متنافسان للوحدة الأخيرة ينتجان فائزًا واحدًا ورفضexcess quantity. اكتمل رد كامل تحصيل353.70 عبر3دفعات، والمخزون عاد10/10. كل صف سابق بقي مطابقًا باستثناءعداد تخصيص أرقام المستندات المتوقع. الفاتورة والمدفوعات والتدقيق محفوظة، والفرع والبندان موقوفان. الورديةsealed بحالة`awaiting_approval`، والمتوقع/الفعلي/الفرق كلها0؛ لم أدّع اعتمادها النهائي ولم أعد كتابة ماليّات. الجورنال`cashier-partial-race.private.json` حالته`accepted_invoice_refunded_shift_sealed_sources_disabled`. **لا تعِد اختبار الكتابة أو إنشاءfixture.**
- تعثر تنظيفrace أولًا بسبب قوس زائد فيSQL الخاص بالأداة قبل أيcleanup commit، ثم نُفذ التنظيف مرة. بعده كانassert الأداة يفترضclosed بينماالعقد الحالي يرجعawaiting_approval؛ فُحصت الحالة ووجودcleanup command، ثم استؤنفت القراءة وتثبيت القبول دون تكرارrefund أوclose. helper`finish_cashier_partial_race_cleanup.py` يتحقق منوجودالأمر قبل أي إعادة. هذه أخطاءharness وليست تكرارصرف.
- `cashier-partial-source-proof.json` يطابق14وظيفة وRLS/ACL علىجدوليالاسترداد، مع الحفاظ علىتحققاتdocument auth قبل إرجاع البيانات. `cashier-product-issuance-after-partial-proof.json` قبولregression محدود لمسارمنتجات/full refund القديم بعدتغييرقيوددفترالمدفوعات؛ بقي353.70/stock/dedup/snapshot صحيحًا. لا تعِد بقيةاختباراتالمسارالقديم غيرالمتأثرة.
- Flutter PDF الجديد يعرضإيصالالاسترداد الداخلي ومراجعه وتاريخه وبنوده ومبلغه وVAT/discount الأصليين، وترجمةpartially_refunded بالعربية/الإنجليزية. لا يحسبledger ماليًا فيالعميل؛display aggregates فقط منقيمالخادم. المستندالناقص أوغيرالمتوازن يرفض بدلطباعة0صامت. الفاتورةالأصلية تضيفإجماليالاسترداد وصافيالتحصيل، وتحفظالدقةعندوجودكسورأقلمنقرش وتعرضpayable_rounding عندالحاجة. اللوجو الأصلي كامل ولم يتغير.
- `cashier-refund-pdf-grouped-qr-tests.log`:10حالات مستهدفة ناجحة (6إيصالاتA4/58/80بالعربية/الإنجليزية،2فاتورةمختلطةأصليةبملخصالاسترداد،ترجمةالحالة ورفضالمستندالمعطوب). `cashier-refund-pdf-proof.json` تحقق8ملفات فعليًا بالاستخراج والرسم وفكQR، مع مطابقةالفاتورةالأصلية. فُحصت صورةالإيصالالعربي58بصريًا:الشعاركامل،النصمقروءوالقيمصحيحة. تحذيراتHelvetica/Courier كانتغيرمصحوبةبفقدالأرقامأوخطالعربية؛استُخدمNotoNaskhالقائم.
- ظهرخللصفحاتفعلي:عبارةSign-in قدتنفصلعنQR فيصفحةحراريةتالية. أصلح بـpw.Inseparable للرمزوالعباراتالتابعة. `cashier-qr-group-long-proof.json` أعاد **حالةواحدةمتأثرة فقط** من500بندAR58:كلالبنودوالقيمباقية،43صفحة،والـQRوالعبارةفيآخرصفحة. لمتعدالمصفوفةالستيةالسابقة. فكVisionيطبعschemeحروفًا صغيرة،لذاقارنverifierالمكوناتالقياسيةللـURL دوناعتبارحالةscheme/host وUUID،مع بقاءpath/queryصحيحين. مشكلةPythonPdfiumnegative indexفيالأداةصُححت إلىlen-1دونتغييرالوثيقةأوإعادةFluttertest.
- التحليلينتظرتأكيدآخرنتيجةبعدإصلاحقوسlintواحدفقطفيinvoiceAmount؛لا يلزمتكرارPDFلتغييرأقواسفقط. ملفاتPDF/PNGالجديدةأضيفتلنسخةQAالمشفرة.المصدرالفعلي23migration sourcesإضافية؛لاإنتاج/نشر/Paymob/ETA/صرفعام.

### الاستئناف الجاري في الوضع الليلي

1. تثبيت آخرنتيجةanalysis/source ونسخةمشفرة/نقطةGit،ثمواجهةFlutterللإصدارالمختلط والتحصيلوالاستردادوالتنزيل،معbackend context/preview للتأكيددونUUIDيدويأوقيممحلية. اختبارمتصفحكمبيوتر/موبايلAR/EN. شاشةالمسودةالحاليةلا تزالغيرموصولةبـmainولا تحتويissue/pay/refundcontrolsالجديدة.
2. الخدماتغيرالمنتهية تحتاجمسارإلغاء/توقفمتكامل،وoffline_profile/history وbundle loyalty ما زالتغيرمكتملة. لا تعاملالخدماتالفرعيةكزياراتولاءمستقلة. الطباعةالجزئيةالآلية تحتاجربطdocument adapterبالإيصال،والأجهزةالحقيقيةلمراجعةالنهاية.
3. بعددورةالبيعواختباراتالواجهة:إصلاحiOSSwift/Firebase ثمbuild+تشغيلعلىمحاكيiPhone. لمتتغيراعتماداتهأويُعلننجاحه. لا تعِدbuildالفاشلنفسهدونتغييرحقيقي.اختبارH01في16Nov00:00UTCبمصدرHRالحالي،ولاإغلاقرواتبتاريخيًا.
4. المستخدممنحعملًا ليليًا محليًا مستقلاً،بلا أسئلةاختيارية. وثّققراراتجديدةتحتاجمالكًا صباحًا وانتقللمهاممستقلة؛لا تفعّلخدمةمدفوعة أوإنتاجًا أوتدفعأموالًا. المشروعلميصبحجاهزًا للمراجعةالنهائيةبعد.

### استكمال ليلي — واجهة إصدار الفاتورة والتحصيل والاسترداد (قيد القبول)

- أضيفت migration QA فقط `20261115190837_cashier_checkout_context_and_confirmations.sql`: سياق بيع من الخادم، توقيت المركز، معاينة استرداد ببصمة، تأكيد تحت الأقفال، وسجل موافقة محمي. لا تعديل في قاعدة التطبيق الأصلية أو الإنتاج. `cashier-checkout-source-proof.json` يثبت تطابق 10 وظائف وحدود RLS/ACL.
- `cashier-checkout-confirmations-proof.json` ناجح: تغيّر الاستردادات يبطل المعاينة، التأكيد/replay مرة واحدة، رفض الوردية المقفلة والعميل. `cashier-cash-confirmation-proof.json` ناجح: تأكيد نقدي بإقرار Map، نفس nonce يعاد حتى بعد قفل الوردية، nonce آخر يرفض، العميل ممنوع. كل صفوف اختبارات SQL عادت عبر rollback.
- واجهة `cashier_checkout.dart` موصولة داخل شاشة المسودة: إصدار منفصل عن التحصيل، خدمات إلى شاشة العمل الموجودة، ورديات موجودة، معاينة استرداد/سبب/إقرار صريح، تنزيل إيصال PDF المحمي. تقفل تعديلات المسودة والربط عند إصدارها أو غموض الرد؛ إعادة المحاولة تحتفظ بنفس nonce والحمولة.
- اختبارات الواجهة: 11 حالة ناجحة من تشغيل `cashier-checkout-ui-tests.log`، وحالة تبديل الحساب كانت مهلة أداة انتظار pumpAndSettle لا خطأ مالي؛ أُصلح انتظار الاختبار فقط ونجحت منفردة في `cashier-checkout-account-switch-test.log`. لا تعِد الـ11 الناجحة دون تغيير مرتبط. العربية390 والإنجليزية390، ومعاينة/إقرار استرداد على1440. ليست بديلًا عن قبول المتصفح الجاري.
- قاعدة QA لها الآن نسختان معزولتان للمتصفح AR390/EN1440: `cashier-checkout-browser-fixture.private.json` حالته prepared؛ مسودات منتجات مرتبطة بعميل وسيارته وورديات اختبار مفتوحة، لا فاتورة حتى الآن عند كتابة هذا القسم. **لا تعِد إنشاء fixture.** أي طلب مالي يسجّل قبل إرساله في `cashier-checkout-browser-{tag}.private.json`، راجع الجورنال قبل أي استئناف. تجربة `test_cashier_checkout_browser.py` لم تبدأ بعد. البناء إلى `qa-cashier-checkout-web` جارٍ، الخادم8103 محلي فقط. بوابة54391 معزولة، جلسةbootstrap ليست اختبار تسجيل دخول.
- النسخة المشفرة `qa-clone-20261115T193058Z-d7a051.enc` تشمل24 مصدر migration، تحقق تشفير/فك ناجح. نقطة المصدر السابقة190409Z سليمة؛ يلزم نقطة جديدة بعد قبول واجهة المتصفح. الشيفرة الجديدة لم توصل بعد إلى main؛ يلزم أولًا قبولها ثم خطة تطبيق migrations الناقصة محليًا مع نسخة وحفظ الصفوف، دون إنتاج.
- التالي: أكمل قبول المتصفح وتنزيلPDF، اغلق ورديات QA برد مبالغها مرة واحدة فقط واحتفظ بالتدقيق ثم عطّل مصادر الاختبار. بعده أولويةiOS: Firebase SDK13.1.1 يتطلبSwift6.2 بينماXcode16.4 المتاح؛ لم تتغير الاعتمادات ولم ينجح تشغيلiOS. لا تدّع اكتمال دورة خدمات في المتصفح أو loyalty bundle/offline adapter أو جاهزية المشروع. H01 ينتظر16Nov00:00UTC.

### قبول المتصفح والانتقال إلى iOS — تحديث لاحق لنفس الليلة

- `cashier-checkout-browser-ar390-proof.json` و`cashier-checkout-browser-en1440-proof.json` ناجحان: Flutter حقيقي عبرHTTP، إصدار فاتورة منتجات ببندين وكميات2و3، سعر353.70 منالخادم معالخصم/الضريبة، تحصيلواحد، معاينةوإقرار ثم استرداد353.70، مخزون10/10، وتنزيلPDFفعليAR/EN. موبايل390 وكمبيوتر1440. هذا قبولمنتجات؛ مسارالخدماتالمختلطة مقبولSQL/widgets فقط حتىالآن، ولميُدّعَ قبولدورةتنفيذخدماتبالمتصفح.
- اكتشفالمتصفح خطأحقيقيًا فيget_invoice_refund_document:كانتSTABLE فتفرضPostgRESTread-only بينماالتحققالموروثيستخدمSELECTFORSHARE. أضيفتmigration CLI `20261115193647_cashier_refund_document_transaction_mode.sql` لتصنيفوظيفتيprivate/publicVOLATILE فقط،دونتغييرالأجسامأوACL. طبقتQAفقط،ونجحالتنزيلعلىالاستردادنفسهدونإعادةأيعمليةمالية. يلزمHTTPpermissionsالمستهدفوتوثيقمصدر25.
- واجهأولطلبcashHTTP404 لأنwrapperأضيفبعدتحديثcache؛تحققعدموجودpaymenteventثمnotifycache واستئنافالفاتورةالموجودة. تعثرdriverمرتينبسببتوقيتfocusلحقلسببالاستردادوترجمةاسممنتجEN؛فُحصكلجورنالقبلالاستئناف،ولمتُكررsale/refund. الجورنالاتالخاصةالأصليةمحفوظة. ليستأخطاءمبالغأوصلاحيات.
- `cashier-checkout-browser-cleanup-proof.json` ناجح:كلالأموالالاختباريةمعكوسة،ورديتانawaiting_approvalبصفر،المصادرمعطلةوالفواتيروالتدقيقمحفوظة. fixtureحالته`accepted_invoices_refunded_shifts_sealed_sources_disabled`. **لا تعِدتشغيلdriverبكتابةعلىهذهالمصادر.** الصوروالPDFفي`work/artifacts/cashier-checkout/`،تحتاجمراجعةالمستندينالمحمّلينوقراءةQR. التحليلالمستهدفcleanقبلتغييرنصتنبيهقديموزرتعطيلالحفظ؛لا إعادةللاختباراتالماليةلذلك.
- حالةالمصدرالجديدةمحفوظةفيcheckpoint193602ZوتحققSHA256للأرشيفيننجح. يلزمنقطةأحدثوتحديثالنسخةالمشفرة25بعدالمهمة. mainلميُوصلبعدبالPOSالجديدوoriginalpostgresمازالبـ60migration،لاتعتبرالشاشةمفعّلةفيالتطبيقالأصلي.
- بدأإصلاحiOSبعدقبولالمتصفح:FirebaseاختياريللـPushفقط،إشعاراتSupabaseداخليةمستقلة. تجنبإزالةالميزةأوتعديلنسخةnativeخلفplugin؛اختيرfirebase_core4.6.0وfirebase_messaging16.1.3متوافقانمعFirebaseApple12.9.0وXcode16.4،بنسخمثبتةلتجنبالترقيةالتلقائيةغيرالمتوافقة. راجعتchangelogsالرسميةومواصفاتPackagesالأصلية؛12.12+يتطلبXcode26.2رسميًا،13.1.1يفشلSwift6.2. تعديلمحدودmainمنonRegistered/registerإلىonTokenRefresh/getToken،معالإبقاءعلىالموافقةوالخادمالحالي. pubgetجارٍ؛لميبنَأويعملiOSبعد،ولايجوزاعتبارهمحلولًا. لاFirebasecredentialsجديدةولاPushمفعّل/مدفوع.

### قبول iOS والتوصيل المحلي الجاري — 16 نوفمبر بتوقيت دبي

- نجح بناء التطبيق العادي على iPhone Simulator: `ios-compatible-simulator-build.log`، Xcode16.4، iPhone16Pro/iOS18.6. ثُبت التطبيق وشُغّل فعلًا (PID25773). صورة الواجهة العامة العربية الفعلية: `work/artifacts/ios-debug/public-ar-ready.png`؛ صورة `public-ar-launch.png` كانت شاشة البدء المبكرة. الشعار كامل، والأسعار غير المختلقة (لا باقات منشورة في هذا المصدر المحلي).
- `ios-readonly-smoke-proof.json` ناجح باختبار integration حقيقي على المحاكي: AR/RTL ثم EN/LTR، تسجيل دخول عميل QA فعلي إلى Supabase المحلي، فتح فواتيره والعودة. سجلات الحجوزات/الأوامر/البنود/الفواتير/المدفوعات/المخزون/الولاء بقيت مطابقة بالهاش. لا إنشاء حجز أو دفع جديد في هذا الاختبار. لا تعِده دون تغيير يؤثر عليه. ملف تعريف الحساب واللوج خاصان0600 ولا يدخلان توزيعًا أوGit.
- تدقيق الاعتمادات `ios-dependency-compatibility-proof.json`: تغيرت7حزمFlutterFire فقط، وبقيت جميع الاعتمادات الأخرى كما كانت في checkpoint193602Z. **تصحيح الدقة:**4.6.0 يحدد SDK12.9 كحد أدنى، لكنSPM حل فعليًا12.19.3 بأدواتSwift6.1، وقد نجح بناء وتشغيلهما محليًا؛ لا تفترض أنه ثبت12.9 حرفيًا. متطلبات دعم أداة الإصدار الرسمية والتوقيع والمراجعة الأمنية قبل النشر باقية. Push غير مهيأ/غير مختبر، ولم يُحذف أو يُفعّل. لا اعتماد كامل لكل رحلاتiOS/الأجهزة لمجرد نجاحsmoke.
- نسخة التطبيق العادي قبل اختبارintegration محفوظة في `work/artifacts/ios-debug/SabihaHub.app`، للاستعادة بدل هدف الاختبار الذي يحتويQAdefines. محاولة إعادة تثبيتها بعد الاختبار عالقة فيsimctl install (جلسة66112/PID27353)؛ لم تُكتب بعد `ios-compatible-simulator-build-proof.json` لأن الأمر ينتظرالاستعادة. **لا تعتبر صورة `customer-ar-normal-run.png` دليلعميل؛ التقطتSpringboard أثناء انتظارالمثبت.** التشخيص/إعادة تشغيل هذا المحاكي وحده مسموحان؛ لا عمل مالي داخله. النجاح الأصلي وsmoke محفوظان، ولا يلزم تكرارهما لعطل أداة الاستعادة.
- اكتمال PDF إضافي: حالتا الإيصال ذي القيمة0AR/EN نجحتا في `cashier-sealing-zero-pdf-tests.log` (+2، والفشل الوحيد يومها كانlocatorلاختبارآخر). `cashier-zero-return-pdf-proof.json` يثبتالمراجعوالـQRونصعدموجودحركةمالية. لم تعد الحالاتالعشر الناجحة. `cashier-parent-sealing-test-fixed-locator.log` ناجح: المسودةالصادرةمقفلةوزرحفظهامعطل،ومسودةجديدةتبقىمتاحة. تعثرlocatorتجريبيمرتينواكتملإصلاحه؛لاخللفيعملياتالبيع.
- `cashier-refund-document-http-proof.json`: owner200/own_customer200/other_customer403، كل الصفوف ثابتة. `cashier-checkout-download-proof.json`: ملفاPDFالمحمّلانمنالمتصفح AR390/EN1440 ومراجعهماومبلغهماوQRللفاتورةالأصلية صحيحة. الصور مرسومة؛ لاETAرسمي ولا اعتمادطابعةمادية.
- فحص التوافق قبل توصيلmain: أُنشئت نسخة QA مستقلة من **قاعدة التطبيق المحلية الحالية**، دون ربطها بأيAPI. `cashier-app-migration-preflight-proof.json` نجح لتسعةmigrations مؤجلة، مع تطابقكلالقيموالأعمدةالسابقةبمافيهاauth/storage، وبقاء بواباتالصرف/الولاء/القراءةالعامةمعطلة. نسخةالفحصوجورنالهافي`cashier-app-migration-preflight.private.json` محفوظان؛ لا تعِدإنشاءها.
- بعد backupمشفّرDB+Storage (`pre-cashier-checkout-primary-backup-proof.json` ناجح)، طبقتالتسعةذرّيًا على **postgresالمحليفقط**. `cashier-original-local-apply-proof.json` ناجح:ledgerمن60إلى69، كل القيم القديمة محفوظة، بواباتالصرفالعامةfalse، وcashier_invoice_postingsفارغ. لا فواتير أو دفعات أو تعديلاتإنتاج. لا تعِدdispatch: `cashier-original-local-apply-state.json` حالتهcommitted.
- أضيفت `CashierPointOfSaleEntry` لجلبdefault_branch_idبالجلسةالمثبتة دونقائمةفروع، ووصلة «نقطة البيع متعددة البنود» داخل reportsللمالك/الإدارة/صلاحيةالكاشير،دونتغييرترتيبالأقسامالعشرة. بناءmainWebالجديدجارٍإلى`work/runtime/main-cashier-web`،وسيُختبرالدخولوالتنقلوالقراءةفقطبحسابQAوالقاعدةالمحلية69. لا تستخدمبياناتتجريبيةلأسعارإنتاجولا تنفذبيعًا علىهذهالقاعدةللقبول؛ دورةالبيعالمعزولةمقبولةفيمصدرQA54391.
- التالي:استكمالتعليقمثبتالمحاكيبأمان،وتثبيتتحليلmain/الدخولإلىPOSفيالمتصفح،ونسخةبعدDDLالمحليمشفرةونقطةاستعادةحديثة. ثم العملالمختلطفيالمتصفح/إلغاءالخدماتغيرالمنتهية/offlinehistory وbundleloyalty والمهامالمتبقية. Androidيحتاجفحصبناءمتأثر بتغييرFlutterFire؛ لا تعِدالتشغيلاتالناجحةغيرالمتأثرة. H01لايزالينتظر16Nov00:00UTC/04:00Dubai،ولايُقدّمموعده.

## آخر حالة موثوقة للاستئناف — 16 نوفمبر، قبل استكمال التقارير

- قاعدة التطبيق **المحلية فقط** أصبحت عند **70 مصدرًا** في `reward-schema-local-applied.json`. ملفا `cashier-original-local-apply-proof.json` و`cashier-metadata-local-apply-proof.json` ناجحان؛ لم تتغير القيم السابقة أو الأسعار أو الفواتير، وبوابات صرف المكافآت العامة ما زالت مغلقة. لا إنتاج أو نشر أو تحصيل حقيقي.
- تجربة التطبيق الكامل عبر المتصفح ناجحة: `cashier-main-browser-ar390-proof.json` و`cashier-main-browser-en1440-proof.json`. تسجيل دخول مالك QA حقيقي ← التقارير ← نقطة البيع، وجلب البيانات الفعلية دون إنشاء مسودة أو فاتورة أو دفعة. بقيت السجلات والعدادات ثابتة. النسخة المختبرة في `main-cashier-web`/منفذ8104 تسبق تعديل نص نطاق الضرائب وأسماء العمل الإنجليزية الأخير؛ لا تُعد استخدامها كقبول شامل للكود الأحدث.
- تجربة البيع بالمتصفح في قاعدة QA المستقلة54391 مقبولة سابقًا للمنتجات: إصدار، تحصيل منفصل، إقرار استرداد، مخزون، وتنزيل PDF/QR بالعربية والموبايل والإنجليزية والكمبيوتر. وردياتها مغلقة بصفر وتنتظر الاعتماد، ومصادرها معطلة. **لا تعِد الكتابة على fixtures المنظفة.** الخدمات المختلطة والعمل والجودة والعمولات والاسترداد مقبولة SQL/widgets، ولم يُعتمد بعد مسار تنفيذ خدمات مختلطة كامل في المتصفح.
- migration26 `20261115202038_cashier_integrated_capability_metadata.sql` طُبقت QA ثم التطبيق المحلي: وصف دقيق لربط الضرائب بفواتير POS الجديدة للعملاء المسجلين فقط، وأسماء خدمات EN من snapshot الأصلي، لا من الكتالوج بعد تغييره. `cashier-integrated-metadata-proof.json` و4 اختبارات `cashier-integrated-metadata-ui-tests.log` ناجحة؛ لا تغييرات مالية. اختبارها الأول احتاج تزويد fixture بأسماء EN قبل حفظ السعر، ثم نجح. محاولة تعديل أداة Python تعثرت نحويًا قبل التنفيذ وصُححت؛ لا أثر بيانات.
- iOS: تعارض Swift/Firebase حُل في نطاق البناء والتشغيل الأساسي المثبتين: بناء التطبيق العادي + تثبيته وتشغيله على iPhone16Pro/iOS18.6، ثم AR/RTL وEN/LTR وتسجيل دخول عميل QA وفتح فواتيره. `ios-readonly-smoke-proof.json` ناجح وسجلات المال ثابتة. FlutterFire4.6.0/16.1.3 مثبتان؛ SPM اختار Apple SDK12.19.3/Swift tools6.1، وليس12.9 حرفيًا. لا اعتماد لكل الرحلات أو جهاز حقيقي أو توقيع توزيع أو Push.
- حفظ تطبيق iOS كحزمة `.app` داخل Documents أضاف Finder/FileProvider metadata؛ فشل فحص التوقيع هناك. النسخة المطابقة بايتًا خارج Documents اجتازت `codesign --verify --deep --strict` دون إعادة توقيع: `ios-normal-artifact-packaging-proof.json`. النسخة النظيفة في `/Users/user/development/sabiha_hub/build/native-review/SabihaHub.app`، وZIP للمحاكي فقط في `work/artifacts/ios-debug/SabihaHub-simulator-only.zip`. محاولات إعادة التثبيت بعد integration انتهت بمهلة، حتى مع المسار النظيف وإعادة تشغيل الجهاز؛ لا تدّع نجاح هذه الاستعادة. المحاكي أُغلق دون مسح بياناته. صور Springboard ليست صور عميل. القبول الأصلي والبناء وsmoke يبقيان مثبتين؛ مشكلة إعادة التثبيت موثقة مستقلة.
- Android: بناء APK الحالي للفواتير وFlutterFire نجح في `android-cashier-firebase-compatible-build.log`. نسخة **غير اختبارية** محفوظة باسم `work/artifacts/android-debug/SabihaHub-local-debug.apk`؛ بصمتها في `current-native-review-artifacts-proof.json`، لكنها تسبق migration26 ونصوصها. **لا توزع raw build/app/outputs/... الحالي: آخر بناء integration يحتوي QA defines.** يلزم بناء main آمن مجددًا قبل تسليم أي APK.
- Android runtime لم يُقبل: `android-native-pos-smoke-proof.json` فشل أثناء ANR لواجهة نظام المحاكي؛ أُوقف الاختبار المحدد فقط وحُفظت البيانات. محاولة الإعداد الافتراضي دون daemon مقيدة بـ600 ثانية انتهت بمهلة أيضًا: `android-native-pos-default-config-proof.json`، وجميع السجلات المالية والمسودات/الفواتير الجديدة بقيت ثابتة وفارغة. لم تصل أي محاولة إلى علامة نجاح تسجيل دخول المالك. ظهرت System UI ANR حتى على Launcher قبل تشغيل Sabiha. محاولة مقارنة النسخة العادية لم تتجاوز `adb am force-stop` الذي انتهى بمهلة120 ثانية؛ لا تعتبره تشغيلًا عاديًا ناجحًا. لا تكرر نفس المحاولة؛ سجلات البيئة والاختبار محفوظة، ويمكن الانتقال لمهمة مستقلة.
- فحص VM كان قراءة فقط: العينة الأولى isolate main في Resume دون stack نشط؛ المحاولة التالية بعد انتهاء الاختبار انتهت بمهلة اتصال. لم تُقرأ قيم كلمات المرور أو العملاء ولم يُنفذ أي تعديل. عناوين VM ومخرجات الأخطاء الحساسة خاصة0600؛ لا تُدرجها في أرشيف عام.
- **الفجوة التالية ذات الأولوية المالية:** `private.admin_console_data` و`private.branch_owner_report` و`private.owner_report` ما زالت تقرأ header `commission_total` للملخصات؛ هذا لا يكفي لعمولات `cashier_frozen_lines` المستحقة فعلًا في `private.cashier_service_earnings`. يجب ربط القراءة بالمصدر المجمد المكتسب، بما فيه خدمة نُفذت ثم رُد مبلغها، دون تغيير مستحقات الموظفين أو بيانات الفواتير. AdminConsole يترك actual_profit=null بالفعل؛ تقارير legacy net_before_tax ليست إثبات ربح فعلي ولا تغطي COGS. لا تختلق تكلفة منتج أو ربحًا عند نقص السجل. راجع أيضًا دلالة فلاتر الموظف/الخدمة للفواتير المختلطة كي لا تُنسب الفاتورة كلها لكل بند دون توضيح.
- بعد ربط التقارير: استكمال mixed browser journey، والإلغاء المنسق للخدمات غير المنتهية، وoffline invoice history، وbundle loyalty، ثم باقي النواقص المعتمدة. H01 ينتظر **16Nov00:00UTC/04:00Dubai**؛ لا تقديم أو إعادة اختبار ناجح. أجهزة الطباعة للمراجعة النهائية، وPaymob/ETA/الإنتاج والخدمات المدفوعة ما زالت معلقة.


## استكمال 16 نوفمبر — اعتماد الاسترداد على البنود ومتابعة التقارير

- طلب المستخدم النهائي: استرداد خدمة/منتج/جزء من الكمية من القيمة المدفوعة الموزعة فعليًا، مع سقف التحصيل وإرجاع مخزون المنتجات المستلمة الصالحة فقط. راجعت migration23 القائمة وأدلة flow/races المقبولة؛ لم أكرر الحركات المالية أو اختبارات التزامن الناجحة. دفتر البنود يحفظ actor/reason/payload، ويقفل الفاتورة وnonce، ويمنع الكمية/القيمة الزائدة. الخدمات المكتملة لا تُلغى ولا تُعكس عمولاتها المكتسبة. الاسترداد الإلكتروني يرفض حتى محول البوابة، وغير المنتهية تنتظر الإلغاء المنسق؛ لا تدّع اكتمالهما.
- أصلحت نص اختيار إعادة المخزون في `lib/cashier_checkout.dart`: إقرار صريح باستلام المنتج وفحص صلاحيته للبيع، AR/EN؛ الخيار false افتراضيًا. اختباران جديدان على390AR و1440EN ناجحان في `cashier-return-condition-tests.log`، تبديل الاختيار لا ينفذ أي حركة. أول محاولة locator لم تفتح قسم الاسترداد؛ صُحح الاختبار فقط ثم نجح. لا تعديل بيانات/DDL لهذا التغيير.
- M27 `20261115211916_cashier_reported_earnings_and_refunds.sql` مطبقة **QA فقط**، الأصل المحلي ما زال70. `cashier-reporting-flow-proof.json` ناجح: عمولات فعلية60 بعد الإكمال من السعر قبل الخصم/exVAT، مخفية عن الكاشير، إجمالي قبل الخصم528 وخصم48 وأثر ضريبي4.8، وبعد استرداد102.6 يصبحnet372.6 وexVAT342؛ ثم الاسترداد الكامل يبقي earnings60 وsnapshot الأصلي. الفلاتر مشاركة في الفاتورة وليست ربحية بند. جميع الصفوف رجعت rollback. تعديل gross_sales_ex_tax اللاحق موجود بالمصدر وQA لكن يحتاج اختبارًا موجهًا قبل قبول M27؛ لا تعِد builder على القاعدة المعدلة.
- أصلحت شرح معادلة PDF/XLSX للتقارير ذات contains_reviewed_cashier: تخصم أثر ضريبة الخصم والاستردادات من الفواتير النشطة وتضيف التقريب. شرح legacy بقي كما كان. `cashier-report-export-reconciliation-tests.log`:4ناجحة،1اختياري بلاfixture تخطاه؛ لا قبول بصري جديد للـPDF ولا إعادة مصفوفة فواتير الطباعة. يظهر تحذير Helvetica Unicode القائم ويحتاج ربطه بمخرجات فعلية قبل تقرير أثره. التحليل على ملفات التعديل والاختبار نظيف في `cashier-return-export-analysis.log`.
- `cashier-line-refund-requirements-proof.json` يربط الأدلة القديمة والجديدة دون ادعاء إعادة اختبار SQL. نقطة الحفظ قبل التعديل `work/checkpoints/before-refundable-product-condition-confirmation-20261116T015851Z`، وتشمل حالة Git والتغييرات القائمة؛ لا commit/push أو حذف.
- التالي: اختبار gross metric وlegacy compatibility/source/ACL لمصدرM27، ربط مؤشرات/تحذيرات التقرير بالواجهة والتصدير دون عرض ربح وهمي، ثم backup وتطبيق محلي ذرّي عند القبول. بعدها mixed browser journey والإلغاء المنسق وoffline history وbundle loyalty وبقية النواقص. Android runtime ما زال غير معتمد؛ iOS scope في القسم السابق فقط. H01 يُراجع موعده الطبيعي قبل التنفيذ ولا يُختبر بوقت مصطنع. لا نشر أو إنتاج أو صرف عام أو Paymob/ETA.


### متابعة التقارير بعد اعتماد الاسترداد على البنود

- `cashier-reporting-gross-proof.json` ناجح QA rollback: gross exVAT350، قبل الخصم شامل الأصل الضريبي393، الخصم35 وأثره الضريبي4.3، الصافي353.70. لم أعد التحصيل أو الاسترداد أو التزامن؛ جميع الصفوف مطابقة بعد الاختبار. هذا يقبل الإضافة العددية اللاحقة فيM27؛ legacy/source/ACL والربط النهائي لا تزال متبقية قبل تطبيقها على الأصل المحلي70.
- أضفت إلى AdminConsole توضيحًا مشروطًا باستجابة الخادم أن فلاتر الموظف والخدمة تعرض فواتير مشاركة وليست مبيعات بند أو كشف راتب. اختبارا `cashier-report-participation-ui-tests.log` ناجحان AR390 وEN1440، دون تغيير التخطيط أو قائمة الأقسام. التعديل الصغير money يترك القيم غير العددية/غير المنتهية غير معروفة بدل صفر. التحليل في `cashier-report-participation-analysis.log` نظيف. محاولة تحليل أولى استعملت مجلد الجذر الخطأ ولم تفحص ملفات؛ أُعيد الأمر الصحيح فقط.
- المخرجات الجديدة لم تُبنَ بعد كنسخ native/web للمراجعة؛ لا تُنسب إلى نسخ Android/iOS السابقة. المتابعة التالية كما أعلاه، ولا اعتماد جاهزية نهائية.


## آخر استكمال موثوق — 16 نوفمبر: التقارير والإلغاء الآمن للخدمات

- **التطبيق المحلي عند72 مصدرًا**. M27 `20261115211916_cashier_reported_earnings_and_refunds.sql` مقبولة: flow/gross/legacy/source، حفظ ACL على القراء ومنع تنفيذ helpers الجديدة من العملاء. `cashier-reporting-local-apply-proof.json` ناجح71؛ القيم والأسعار والفواتير والأرباح المجهولة محفوظة، لا مدفوعات أو إنتاج. فحص legacy عرّف الوظائف القديمة داخل rollback فقط؛ أول أداة افتقدت فاصلة إنهاء بين التعريفات فتعثر SQL ثم صُححت، لا أثر دائم.
- واجهة التقارير تعرض تفصيل أثر الخصم الضريبي والاستردادات والعمولات المكتسبة عند وجودها، وتوضح أن فلتر الموظف/الخدمة يعرض فواتير مشاركة وليس ربح بند أو كشف راتب. `cashier-report-breakdown-ui-tests.log` ناجح2AR390/EN1440؛ `cashier-report-export-metrics-tests.log` ناجح5،1اختياري بلاfixture متخطى. PDF/XLSX معادلة صافي الفاتورة تراعي taxeffect/refunds/rounding، precision5 عند الحاجة؛ لا تُكشف عمولات مخفية في التصدير، ولا NaN/infinity كمال صحيح. `cashier-report-complete-analysis.log` نظيف. لا قبول بصري جديد أو نسخnative محدثة بعد هذه الإضافات.
- M28 `20261116030452_cashier_service_cancellation_commands.sql`: إلغاء/إيقاف **خدمة فرعية محددة من فاتورة كاش مؤكدة فقط**، للمالك/الإدارة ضمن الفرع. status متوقع + سبب + clearance صريح عند بدء العمل. يحفظ booking/order/service_work ledger وresource release معactor/xid/سبب، ويحتفظ بسجل الطاقم والتكلفة المجمد ولا ينشئearning لخدمة غير مكتملة. لا refunds آلية أو إرجاع منتج أو تعديل snapshot. بعد الإلغاء يصبح البند قابلًا لمعاينة الاسترداد المالي وتأكيده منفصلًا. الفاتورة غير المدفوعة/بوابة الدفع تُرفض بأمان حتى محولها، ولا تدّع تغطية كل أنواع الإلغاء.
- `cashier-service-cancellation-flow-proof.json` ناجح rollback: إلغاءreceived وin_progress، رفض نقصclearance/تغييرpayload/العميل/الموظف/التعديل المباشر، بقاء خدمة أخرى تكمل الجودة وعمولاتها؛ رد جزئي منفصل دون تغيير منتجات أوsnapshot. أداةpermission استعملت عاملًا بلاجلسة فتوقفت قبل SQL، صُحح إلىحسابQAبجلسة قائمة. معاينةrefund رفضت الوحدات الملغاة أولًا؛ رُبطت بالstopwitness بدل تخفيفحارسعمومي، ثمنجح.
- `cashier-service-stop-races-proof.json` ناجح باتصالين مستقلين: same nonce→stop/release مرة واحدة، طلبان مختلفان لنفسالخدمة→فائزواحد وstaleرفض، quality_check stop وallcancelled parent، بلاearnings غيرمستحقة. fixture الجديدة المالية فقطQA، أُعيد كامل475.20 بتأكيداستردادمنفصل، المنتجاتالصريحةرجعت، shift صفرawaiting_approval ومصادرمعطلة؛ سجل التدقيق والفواتير محفوظ. الجورنال`cashier-service-stop-races.private.json` **accepted_refunded_shift_sealed_sources_disabled**؛ لا تعِد setup/races/refund/close. أول setup حاول بدء خدمتين لنفسالسيارة معًا فرفضحارسالمركبة ورجعtransactionكلّه؛ أداةresume أبقتخدمةواحدةنشطة. cleanup أولًا اصطدمتبحارسparent القديم ورجعتوحدها؛ أضيفشاهدallchildren الحالي ثم نُفذcleanupفقط دونإعادة السباقات.
- `cashier-service-cancellation-http-boundary-proof.json` ناجحHTTPحقيقي: العميل والكاشير403، والمصدرالمعطل400؛ لم يُعدتفعيلfixture ولم تُعدحركةمالية. **لا يدّعي تجربة زر stop في متصفح حقيقي**. widget dialog حقيقيAR390/EN1440 يطلبreason/clearance/review، LOSTACK يحافظعلىنفسnonce ولايردالمبلغ: `cashier-service-stop-ui-tests.log`2ناجح؛ انحدارالcheckoutالمتأثر8ناجحة في`cashier-service-stop-checkout-regression.log`. إعادةهنا مبررةبتغييرmutate/عرضworkفقط. `cashier-service-stop-analysis.log` نظيف بعدbrace lint واحد.
- مراجعةM28 source/ACL/RLS في`cashier-service-cancellation-source-proof.json`10وظائف. أول dispatchمحلي كُشفبالمصدرbodyقارئمكرر يتيم بسببregexالمولد، رغمسلامةالوظائفالفرديةQA؛ transactionرجعتولمتنشأجدولمحليولمتتغيرالصفوف. صُححالمصدر منتعريفQAالمقبول، ثم **full DDL rollback preflight** علىالمحلي71نجح. الجورنالالفشل محفوظلايُمسح؛ `cashier-service-stop-local-apply-proof.json` committed72/allpreviousvaluespreserved، بواباتالصرفالعامةfalse وجدولالأوامرالمحليالجديدفارغ. **لا تعِد dispatch أو resume لأي rollout ملتزم.**
- backups: DB+Storageمشفّرة قبلM27وقبلM28؛ QAencrypted28sources في`typed-reward-clone-backup-proof.json` تسبق تصحيحbodyالمصدرالأخير، لذا يلزم snapshotمشفّرحديثللمصدرالمصحح. نقاطالاستعادةقبلالعملمحفوظة. احتفظبالملفاتالخاصة0600 خارجالأرشيفالعام ولا secretsفيGit.
- التالي: حفظنسخةالمصدرالمصحح ونقطةاستعادة، ثم قبولمتصفححقيقيلمسارmixed/stop/refundبـfixtureجديدةمعjournalمرةواحدة (القديممنظفممنوعإحياؤه)، وتوصيلطباعةإيصالالاستردادالمختلطعندالحاجة. إلغاءغيرالمدفوع/بوابةالدفعمازالناقصًا؛ انتقللمهمةمستقلةدونتفعيلالتحصيل. offline invoice history وbundleloyalty وباقيالأنظمةمازالتضمنالنواقص. AI الحالييصرحنقصالتكاليفولايتنبأبربحمختلق. H01يُراجعموعدهومتطلباتهالأصليةبعدالعملالحالي، لا backdate. Androidruntimeغيرمعتمد، ومخرجاتnativeالسابقةلاتشملالواجهةالجديدة. لاجاهزيةنهائيةأونشرأوإنتاجأوPaymob/ETA/صرفعام.


### قبول متصفح فعلي وH01 — متابعة لاحقة في16نوفمبر

- **نجح المتصفح الحقيقي الآن**: `cashier-service-stop-browser-ar390-proof.json` و`cashier-service-stop-browser-en1440-proof.json`، Chromium/Flutter component حقيقي +RPC54391، لاMock. AR390: تحصيل نقدي منفصل للفاتورةالمختلطة475.20 ثمإيقافخدمةبدأتفعليًا بعدreason/review/physicalclearance. EN1440: إلغاءخدمةأخرىلمتبدأ دونشاهدتحريرمصطنع. لمينتجعنزرstopأيردأموال. الصورالفعليةفي`work/artifacts/cashier-service-stop/ar390.png` و`en1440.png`؛ تمت مشاهدتهما. الهدفQAloopback8105فقط، bootstrapجلسةمحليةليس قبولتسجيلدخول، ولاقبولشكلmainكاملأوnative.
- fixture `cashier-stop-browser-fixture.private.json` **accepted_refunded_shift_sealed_sources_disabled**؛ لا تعِد prepare/cash/stop/cleanup أوتعدتفعيلالفرع. `cashier-service-stop-browser-cleanup-proof.json` ناجح: الخدمةالثالثةأكملتباختبارالجودةبعدإلغاءالأخريين، عمولتانلهافقطبقيتاثابتتين، ثماستردادكامل475.20بمعاينةوتأكيدمنفصلين، رجوعالمنتجاتالمؤكدفقط، إغلاقكلspansوالورديةصفرawaiting_approvalوتعطيلالمصادرمعحفظالتاريخوالصفوفالسابقة.
- تعثر إعدادالمتصفحقبلأيمعاملة: أصولCanvasKitطلبتCDNالذيمنعهguard، ثمCORSوتوجيهSupabase`/rest/v1`إلىRESTالمعزول`/rpc`؛ استُخدمتنسخةالمحركالمضمنةمحليًاوالتوجيهالقائمفيالأدواتالأخرى. الجورنالاتقبلالطلباتمؤرشفة0600؛ تأكدعدموجوددفعاتقبلاستئنافالأداة. لمتُكررمعاملةنجحت، والمشكلةفيharnessلاالتطبيق. أداةالاختبارالجديدة`test_cashier_stop_real_browser.py`محجوزةبjournalولا تُعادبشكلأعمى.
- أصلحتعرضموعدالورديةبتنسيقMaterialLocalizationsحسبAR/ENبدلtimestampتقني، مععدمإعادةتحويلCairolocalإلىUTC. `cashier-localized-shift-tests.log`2ناجح، والاختبارلايجريأيmutation. الصوروالبناءQAالمقبولانيسبقانإصلاحالتاريخالصغير،لاتنسبإليهماإثباته. نسخةAndroidmainحديثةجارٍبناءهاحاليًا؛ لا توزعrawoutputحتىتأكيدانتهاءالبناءوعزلإعداداتQA.
- **H01أُنجزفيموعدهالطبيعي**: `review_typed_reward_closed_day.py --check`أثبتأنالفاتورة15NovويومUTC16Nov؛ ثم`--execute`نفذالفرعالجديدفقط. `typed-reward-closed-day-payroll-proof.json` all_passed، natural_closed_day_approval_executed=true وself_rollback_verified=true، وكلbusiness/authrowsقبل/بعدمتطابقة، payroll_transferred=false والفاتورةوالعمولاتالمجمدةلمتتغير. المصدرHRالحاليM22قرأهhelperفعليًاولميحتجتغييرhashأوتاريخ. **لاتعِدH01أواختباراتاليومالمفتوح.**
- مازالالنطاقالناقصواضحًا: إلغاءبنودغيرمدفوعة/Gatewayغيرمدعومبعد، والتطبيقالكاملللرحلةالمختلطةواختباراتAndroidruntimeوإخراجnativeالمحدثوباقيofflinehistory/bundleloyaltyوالأنظمةالمعتمدة. لاجاهزيةنهائيةأونشرأوإنتاجأوصرفعام.


## آخر حالة فعلية —74 مصدرًا محليًا، AI ومرونة وحدات الخدمة

- M29 `20261116033939_owner_ai_cashier_refund_evidence.sql`: إصلاحقارئSabihaAIالمجانيليطرحاستردادبنودPOSمنقيمةالفواتيرالنشطة، معبيانprovenanceوأساسالتاريخ. لاpaidproviderولاربح/توقعمصطنع. `owner-ai-cashier-refund-evidence-proof.json` ناجحQArollback:353.70قبلالرد،251.10بعد102.60، صافيالنقد251.10، snapshotثابتوالعميلمرفوض. أولassertانتظرmetadataغيرمضافةففشلورجعكلّه؛ أُضيفالبيانالصريحثمقبل. source/ACLوالـliveownerwrapperثابتان، وwholeDDLrollbackpreflightمحلي.
- M29طُبقتمحليًاكـ73بعدDB+Storagebackup؛ `owner-ai-refund-local-apply-proof.json` committed/allpublic-private-auth-storagerowsunchanged. الشاتوالواجهةAR/ENتسميانالقيمة «صافي قيمة الفواتير النشطة» معتمييزالتحصيلوالربح. `owner-ai-net-invoice-template-test.log`:اختبارDenoجديد1ناجح/13filteredلمتُعد. `owner-ai-net-invoice-basis-ui-tests.log`:2ناجحانAR/EN. أصلحتهارنسالاختبارفقطليوفرAuthfakeمتوافقًامعشاشةFreeAssistantالحالية؛ accessToken-onlyclientالقديمكانيرميAuthExceptionعندقراةauth. لا تخفيفأمانالتطبيق. `owner-ai-net-invoice-http-proof.json` ناجحفعليًاhandlerDenoمحلي+SupabaseRPCبلُغتين، الأجوبةتطابقالدليلالمسموح، AIquotaوكلbusiness/storageصفوفثابتة؛ تسجيلدخولمالكQAغيرفقطmetadataالمتوقعة. paidAIمعطلونطاقشبكةDenoمحصورloopback، وأُوقفخادمذلكالاختبارفقط.
- M30 `20261116034742_cashier_remaining_service_unit_cancellation.sql`: سابقةالاستردادلبندبكمية>1لا تمنعإلغاءوحدةأخرىغيرمنفذةمننفسالبند. الحارسيتحققمنfrontierالكميةالمستردةمقابلunit_numberالأصلي؛ لا يعيدتخصيصالوحداتأويعدلالمكتمل. `cashier-remaining-unit-stop-proof.json` ناجح:وحدتانبنفسline، الأولىأكملتواستُرد102.60، الثانيةأُلغيتواستُرد102.60بشكلمنفصل، إجمالي205.20، عمولتاالأولىبقيتاولاearningsللثانية، والخدمتانالأخريانوالـsnapshotثابتان؛ rollbackكلالصفوف. إعداداختبارأولاصطدمبلوحةQAقديمةمحفوظةفاستُعملبلوكةفريدةللفixtureالجديدة، دونحذفالسجل. أولDDLكانفيهtokenboundary`unit_numberthen`، رُجعوصُححالمصدرQAقبلأيتطبيقمحلي.
- M30source/ACLوالـfullDDLpreflightمقبولانفي`cashier-remaining-unit-stop-source-proof.json`، ثمbackupوتطبيقمحلي74بكلصفوفpublic/private/auth/storageمحفوظة في`cashier-remaining-unit-local-apply-proof.json`. **كلrolloutsM27–M30committedولا تُعاد.** بواباتالصرفالعامةلمتُفعّل.
- إصلاحأمانجديدلاحقفي`cashier_checkout.dart`: خطأبوابة/اتصالملفوففيPostgrestExceptionليسدليلرفضنهائي. يحتفظcheckoutبنفسnonce/payloadللـHTTP502وPGRST/الأخطاءغيرالمؤكدة؛ يُفرغpendingفقطللـSQLSTATEالقطعيةالمعروفةأوقبإرسالالمعاملة. `cashier-proxy-idempotency-tests.log`2ناجحان:HTTP502بعدالنتيجةيعادنفسالطلبتمامًا، و42501لايضعpaidويحررpending. لاتعِدالسباقاتأوالحركاتالماليةالناجحةلهذاالإصلاحالعميلفقط. راجعلحقًاالدلالاتالمشابهةفيحفظمسودةPOS؛ تعديلهاليسشرطأمانحساباتالفواتيرلأنversionguardsقائمة، ولمتتغيرهنا.
- النسخالمحليةالمحفوظة: Androidnormalmainكود72في`work/artifacts/android-debug/SabihaHub-schema72-local-debug.apk`، proofنظيفمنQApasswords، لكنruntimeAndroidغيرمعتمد. iOSnormalmainحدثبناءه45.7ثانيةوكود73في`SabihaHub-schema73-simulator-only.zip`، حزمةنظيفةخارجDocumentsبـcodesign--deep--strictوبلاQAcredentials، `ios-schema73-normal-artifact-proof.json`؛ ليستنسخةجهازحقيقيأوتوقيعمتجر، ولمتُعدruntimeللتغييراتالجديدة. Webmain74الأولمحفوظZIPمعSHA، **هذهالنسخالثلاثتسبقإصلاحproxyretryالأخير**؛ لا توصفبأنهاتتضمنه. جارٍبناءmain-schema74-retry-safe-webليتضمنالإصلاح، لا QAentry؛ احفظartifactبعدنجاحه. لا تكررنشرأواختباراتمنصةنجحتولمتتأثر؛ nativeإعادةبناءنهائيةبعدتجميعالتغييراتالمؤثرة.
- خادمQA8105الخاصباختبارstopأُوقفبعدالتنظيف، ولمتمسخوادمالمحليةالأخرى. النسخالمشفرةأصبحتتضم30مصدرًاوjournalالـstop/racesوالصورالجديدة؛ يلزمتشغيلbackupالحاليبعدإضافةهذهالمسارات. checkpointsتضمhelpersالجديدةالمسموحبها، وتستبعدprivate/localمنأرشيفالأدلةالعام. مفاتيحالنسخخارجالأرشيف.
- **H01مكتملومختبرفياليومالمغلقطبيعيًا**كمافيالقسمالسابق؛ لا تؤجلهأوتعده. إلغاءغيرالمدفوع/Gatewayوofflinehistory/bundleloyaltyوالشركاتالعقودالفعليةوالمديونيةوETAالرسميباقيةحسبالنطاق؛ لاتدّعكلالأنظمةمكتملة. لا نشرأوتعديلإنتاجأوPaymob/ETAأوصرفعام.


## الإغلاق النهائي بطلب المستخدم — 2026-11-16 08:15 +04

- أُوقِف بدءأيعملجديدفوروصولطلبالإيقاف. لاتوجدعمليةبناء/تحليل/اختبارمتروكةأومعاملةDBمفتوحة؛ snapshotالنسخةالأخيرةقبلإطفاءالخدماتمحفوظ.
- `shutdown-preservation-verification.json` ناجح: authenticatedencryptedfilesمنالقرص، DB/Storagechecksum،30مصدرQAمطابقة،74ترحيلمطبقمطابق، المفتاحغيرمضمن؛ لاrestoreأوتغييرإنتاج. النسخةالأصليةفي`work/backups/shutdown-schema74-primary` وQAفيالمسارالمثبتفي`typed-reward-clone-backup-proof.json`.
- `project-user-shutdown-process-proof.json` ناجح: إيقافHTTP8101/8102/8103/8104/8080الخاصةبالمشروع، والحاوياتAPI/Auth/Storage/Realtime/QAثمPostgresأخيرًا، وإطفاءVMبـlimactlstopدونforceأوحذفvolumes. SimulatorأُغلقولاجهازAndroidجارٍ.
- كلماسبقمنأعمالغيرمكتملةمحفوظ: خصوصًاإلغاءغيرالمدفوع/Gateway، offlinehistory/bundleloyalty، العقودوالفوترةالفعليةللشركاتوالمديونيةوETAالتحضيري، ورحلاتnativeالمتبقية. الأخطاءوالقيودوالتجاربالمصححةفيالأقسامالسابقة. لاإعادةH01أوالسباقاتأوPDFmatrixأوالـfixturesالمغلقة.
- `main-schema74-retry-safe-web-artifact-proof.json`ناجح، وأرشيفWebيشملحارس502retry. `android-schema72-normal-artifact-proof.json`و`ios-schema73-normal-artifact-proof.json`ناجحانفيحدودالبناءوسلامةالحزمفقط؛ لايوهمانبتضمينإصلاحproxyالأخيرأواعتمادالأجهزة. لاعمليةبناءمعلقة.
- حفظGitسيظلdirtyعنقصدلعدمإسقاطأواستبدالأيعَمَلقائم. النسخةالنهائيةتحتويالمصدرالمتعقبوغيرالمتعقبوحالةالفهرسوالـpatchesوGitكاملًاللمستودعين. لاتوجدcommitأوpushأونشرجديد.
- **الحالة: متوقفبطلبالمستخدم، ولااستئنافحتىطلبه.** أولمهمةاستئنافمحددةفيأعلىهذاالملف.


## استئناف مصرح وإضافةPOS بالأزرار —16نوفمبر

- عادالمستخدموأذنصراحةبالاستئناف؛ تحققcheckpointالإغلاقو74SHAثمبدأتVMوالحاوياتالمحفوظةدونresetأوحذفعمل. لااختباراتقديمةأُعيدت. source31 `20261116045121_cashier_unpaid_service_credit_core.sql`محجوزبالـCLIوالتنفيذجارٍعلىQAفقط؛ لمتطبقأيإضافةجديدةعلىالمحلي74بعد. backuppre-unpaidونقطةbefore-unpaidمطلوبتثبيتدليلهماقبلأيDDL.
- إضافةالمستخدمالأخيرةمحفوظةنصًاوصورةفيwork/requirements/pos-touch*. أكمِلإلغاءغيرالمدفوعالجاريثمPOSبأزرارخدمات/منتجاتكبيرةبالتبويباتوالبحثوالأكثرشيوعًاوالتحديثالمباشرونفسالفاتورة. الخدماتتطلباختيارعامل/عدةعمالوالمنتجلايطلبعاملًا.
- **قرارعمولاتجديدملزم:** إجماليعمولةكلخدمةيحددهالمالك(نسبةأومبلغثابت)، ويوزععلىالمشاركينبالتساويأوحصصمالكمعتمدةمجموعها100%، ولايتضاعفلكثرةالعمال. الكاشيريختارالعمالفقطولايرى/يعدلإعداداتهمالمالية. أساسقبلالخصم/exVAT، والاستحقاقبعدالإكمالوالجودة. المحركالقائمM22يستعملنسبHRلكلعامل/عددهم؛ لاتعتبرهمحققًالإعدادالخدمةالجديدولا تعدلمستحقاتقديمة. يلزمversionedservicecommissionpolicyوسجلحصصفعليوقتالتنفيذللمستقبل، معبقاءالسجلاتوالرواتبالمقفلةكماهي.


## استكمال تسوية غير المدفوع — QA فقط

- تحقق checkpoint الإغلاق و74 مصدرًا، ثم عادت VM والخدمات دون reset. النسخة السابقة قبل التعديل في `pre-unpaid-service-credit-primary-backup-proof.json` ونقطة `before-unpaid-service-credit-core-20261116T045124Z`. قاعدة التطبيق الأصلية ما زالت74؛ M31/M32 على QA فقط، ولا إنتاج أو نشر.
- M31 `20261116045121_cashier_unpaid_service_credit_core.sql`: تسويات مستقلة ثابتة SH-CRD، إلغاء العمل/السعة بالأذونات والإقرار البدني، حفظ الفاتورة الأصلية، تحصيل المبلغ المعدل مع version/amount consent، منع bypass والتحصيل الصفري وPaymob على فاتورة معدلة. `unpaid-credit-core-flow-proof.json` و`unpaid-credit-guards-proof.json` و`unpaid-credit-zero-due-proof.json` ناجحة rollback.
- M32 `20261116050416_cashier_credit_remaining_refunds_and_documents.sql`: استرداد الوحدات المدفوعة المتبقية حتى إذا ألغيت وحدة وسطية، وإضافة ملحق مستند مأذون دون actor/reason. `unpaid-credit-remaining-refunds-documents-proof.json` ناجح: الأصل680.40، تسوية102.60، تحصيل577.80، استردادات مجمعة577.80 فقط، حفظsnapshot/earnings. لا بيانات إنتاج.
- Flutter: مسار إلغاء غير المدفوع مع قيمة التسوية وإقرار الإخلاء، والتحصيل عبر confirm_cashier_adjusted_cash مع amount/version ثابتين أثناء retry. أضيفت أسماءRPC للبوابة. التحليل نظيف قبل آخر إضافة عرض المبالغ؛ أعد تحليل الملفات المتأثرة فقط. اختبارا إلغاءAR390/EN1440 ناجحان، واختبارا adjusted cash ناجحان قبل إضافة عرض المبالغ؛ إعادة أخيرة محدودة جارية/راجع log. اختباراتcheckoutالـ12 أعيدت مرة واحدة لأنها تأثرت بتعديل dispatch، نجحت.
- PDF: ملحق التسويات دون تعديل البنود الأصلية، ومبالغ/ضريبة/إجمالي متحقق منها، ترجمة settled_by_credit/credit_settlement. `unpaid-credit-pdf-tests.log`8ناجحة؛6PDF جديدةAR/EN×A4/58/80، renderedكلصفحاتها، فحص58ARالصفحةالثانية واضح وQRظاهر. بقية المراجعة البصرية وفكQRلم يكتمل؛ لا قبول شامل للطباعة الجديدة. مصادرالبياناتالحقيقيةQAفيprivatefixture؛ لا تعرضها إنتاجًا.
- **أول متابعة:** تحقق آخر adjustedcashlog والتحليل، اختباراتnonce/التزامنcredit-vs-cash، التقارير وAIلحساب التسويات منفصلة عن refunds، فحصDDL/ACL/RLS ثم backup وتطبيق محلي عند القبول فقط. browserjourney الجديد لم يبدأ. لم تُعد H01 أو PDFmatrix القديم أوfixturesالمغلقة.
- بعد ذلك POSالأزرار والبحث/التبويبات واختيار العمال لكل خدمة، وسياسة إجمالي عمولة الخدمة المملوكة للمالك وتوزيع100% دون تضاعف العاملين؛ M22 القديم لا يحقق السياسة الجديدة ولا يُعاد حساب قديم. الطلب الأصلي محفوظ فيwork/requirements. بقية نواقصالمشروع وقيودAndroid/iOS/ETA/Paymob كماسُجلت؛ لا ادعاء اكتمال. بواباتالصرفالعامةfalse.


## متابعة التزامن والمتصفح والتقارير وPOS —16نوفمبر

- M31–M33 علىQAفقط؛ الأصل المحلي74دونتعديل. `unpaid-credit-races-proof.json` ناجح باتصالين: نفسnonceيعطيإيصالًاواحدًا، وcredit-vs-cashواحدفقطينجح، لاdeadlockولاstaleamountcollected. journal`unpaid-credit-races.private.json`نهائيaccepted_refunded_shift_sealed_sources_disabled؛ لا تُعده.
- M33 `20261116052112_cashier_unpaid_credit_reporting.sql` يحسبالتسوياتمنفصلةعنcashrefundsفيadmin/branchowner/freeAI، الصافي/الضريبة/غيرالمحصل/hourly/mix. `unpaid-credit-reporting-proof.json`نجحrollback:372.60net،102.60credit،12.60credittax،30.60remainingtax،342exVAT،0refund،profitnull؛ يشملfreeAIالمبلغالحقيقيوflags. أولassertللضريبةاستعمل42.60خطأفيالتوقع؛ تحققنا منoriginaltax43.20وصُححالتوقع30.60، لاpatchحساباتللتحايل.
- `unpaid-credit-security-proof.json`ناجحRLS/ACLللجداولوالhelpersوanonactions. تقاريرFlutterوXLSXتظهرcredit/taxمنفصلينومعادلةالمصالحةالمصححة، اختبارexportالجديدنجحوالتحليلنظيف. لاPDFتقاريرجديدمولد.
- متصفحFlutterحقيقيAR390وEN1440نجحا (`unpaid-credit-browser-*-proof.json`): إلغاءخدمةبدأتباخلاءفعليثمخدمةلمتبدأ، الأصل475.20محفوظوالمستحق270.00ثمتحصيلهعبرamount/versionconsent. `unpaid-credit-browser-fixture.private.json`نهائيaccepted_refunded_shift_sealed_sources_disabled بعدرد270واستلامالمنتجاتوفحصهاوإغلاقورديةوتعطيلمصادرQA؛ لاreplayأوتفعيلقديم. الصورفيwork/artifacts/unpaid-credit-browser.
- قيوداختبارالمتصفحالمصححة: bootstrapانتهتجلسةQAفجددناJWTمحليدونAuth/بياناتكتابة؛ RESTcacheأعادPGRST202فثبتناعدموجودcreditقبلreloadschema؛ لمتكررعمليةحساسةمجهولة. ENألغىالخدمةبنجاحثمlocatorنصيCanvasفشل، فاستؤنفتحصلالنقديفقطدونإعادةالإلغاءواستعملaria-label. الجلساتالتجريبيةمحليةفقطليستاختبارlogin.
- أزرارPOSفي`cashier_catalog_buttons.dart`موصولةبالمسودةالقائمة:All/Services/Products،gridمتجاوببأسعارالخادم/iconsوالهويةالزرقاء.الخدمةالجديدةتفرضاختيارعاملواحدعلىالأقلقبلالاحتفاظبالبند؛المنتجلايفتحاختيارعمال. أسماءالعمالمنcontextالمأذونوالخادميفحصأهليتهمعندالحفظوالتشغيل. `pos-touch-catalog-tests.log`2ناجحانAR390/EN1440. مسودةالدمج7حالاتنجحتوواحدةتحتاجتحديثاختبارلاختيارالعاملقبلتغييرالحساب؛ حُدثالاختبارفقطونجحالاختبارالمحددلحالةaccountswitchفي`pos-touch-draft-account-switch-test.log`. لا تعدالسبعةالناجحة. راجعpos-touch-analysis.log.
- M34 `20261116052932_owner_service_commission_policy.sql` علىQAفقط:owner-onlysave+preview،نسخappend-onlyوقفلversion/nonce،percentage/fixed،equal/configured100%،remaindercentمحددلايضاعفالإجمالي. `owner-service-commission-policy-proof.json`نجحrollback:3عمالإجمالي10فقط،fixed10.01موزعتمامًا،النسخوالreplayمحفوظانوالعميلممنوع. أولsetupتعثرلوحةسيارةQAمكررةفاستُعملتلوحةفريدة؛ لاصفوفبقيت. **work_adapter_enabled=false عمدًا؛ لايُدّعىتطبيقهذهالسياسةعلىالأرباحالحالية.**
- النسخةالمشفرةQAالمتحققةفي`unpaid-credit-qa-backup.log`تضم33مصدرًاوجرائدcreditsحتىقبلM34. حدّثها لتضم34قبلالاستكمالالكبير. نسخةالأصلالمحليقبلالإضافاتمحفوظة؛ لاM31–34علىالأصلبعد، بواباتالصرفfalse.
- **أولمتابعة:** تحققpos-touch-analysisوسلامةcheckpoint؛ استكملM34اختباراتcashierdenial/badshares/staleversionوواجهةالمالك، ثممحولتنفيذمستقبليلعمولاتالخدماتعندبدءالعملوتجميدهاوتكاملpayroll/reportsدونتغييرالقديم. يجبحلconstraintالقديمالقائمفيcashier_service_commissionsبأمانوتوثيقsnapshot/rounding؛ لا تفعّلpolicyبدونذلك. POSباقيsidecartdesktop،owner-managedcategories/order/frequentitems،ومعاينةمتصفحالمكونالجديد. M31–33باقيpreflightDDLوصلاحياتالقراءومقارنةالlegacyقبلapplyمحليذريمعbackup؛ لاإنتاج. باقيالمهامحسبالقائمةالمحفوظةولاجدولH01معاد.


## ربط عمولات الخدمة بالتنفيذ ولوحة المالك —16نوفمبر

- قبلالتعديلbackupQAمشفرتحققفي`commission-before-adapter-backup.log`يشمل34مصدرًا؛الأصلالمحلي74بدونتغيير،لا إنتاج/نشر/مدفوعات/صرفعام. checkpointالسابقتمالتحققمنأرشيفيFlutterوwebsiteوحفظGitالكامل؛ لاreset/stash/commit.
- M35 `20261116053802_service_commission_execution_adapter.sql` علىQAفقط: calculatorداخليغيرممنوحللعملاء؛ownerpreviewيحتفظبفحصالمالك. عندبدءالعملتُقفلنفسهويةسياسةالخدمةويُجمَّدsnapshotالإصداروالأساسexVATقبلالخصموالإجماليوالحصص. عمودجديدnullableللسجلاتالجديدةفقط؛الconstraintالسابقمحفوظلـlegacy،والنموذجالجديدلهtriggerيطابقsnapshotومبلغكلعاملوسجلبدءالعملالموثوق. لا UPDATE لأيamount/earning/payrollقديم. خدماتبلاpolicyتبقىlegacy.
- `service-commission-execution-proof.json`نجحrollback: actualdurablework/quality/completion،total10فقطلعاملين،لاearningقبلالجودةوالإكمال،وبعدتغييرالمالكالسياسةإلىversion2قبلالإكمالظلتالمستحقاتversion1وtotal10. المسارالقائملـHRوالتقاريريقرأamountالمجمددونإعادةحسابه؛ **توضيحmetadataالمعدل/shareفيتفاصيلHRللنموذجالجديدمازاليلزممراجعته** لأنrate_percentالتقني0فيصفوفpolicyبينمامبلغالاستحقاقحقيقي. لا تعِدH01المقفلوالناجح؛ اختبرأيmetadataجديدةفقطعندتعديلها.
- M36 `20261116053957_owner_service_commission_context.sql`:owner-onlycontextبخدماتالفرعوالسياساتالأخيرةوالعمالالمؤهلين؛لاواجهةللكاشير. M37 `20261116054334_service_commission_adapter_receipts.sql`:إيصالاتحفظسياسةجديدةتصفadapterenabledtrue؛replayالإيصالاتالقديمةيحتفظبقيمةfalseالتاريخيةدونتغييرالسجلات. `service-commission-permissions-proof.json`نجح:cashierلاread/preview/save،staleversionوsharesغير100%مرفوضان،ownerreaderمقيدبالفرع،وإيصالالجديدenabledtrue. كلrowsrollback.
- واجهةFlutter`owner_service_commission.dart`موصولةفعليًافيmainداخلownerActions/settingsفقط:خدمة،تفعيل،percentage/fixed،equal/configuredحصص100%،سببالتعديل،معاينةالسياسةالمحفوظةوالتقسيمعلىعمالمختارين. حفظversion/nonceثابتوretryنفسpayloadعندغموضالنتيجة،وخروجالحسابيحجبالإعدادات. العربيةوالإنجليزية. `service-commission-owner-ui-tests.log`EN1440نجح؛AR390كشفoverflow23pxفيdropdownفأصلحناisExpandedوأعدناآخرحالةفقطبنجاحفي`service-commission-owner-ar-fix-tests.log`. `service-commission-owner-ui-analysis.log`نظيفعلىmainوالواجهةوالاختبار. لمتنفذbrowserقبولللواجهةالجديدةبعد،ولاnativebuildمحدث.
- `commission-execution-qa-backup.log`يحفظQAالمشفرةمع37مصدرًاوالprivatebaseline،تحققنتيجتهقبلأيDDLلاحق. نقطةحفظالمصدروGitمطلوبتثبيتmanifestهافيهذهالمرحلة. الأصل74لميتغيروبواباتالصرفالعامةfalse.
- **أولمتابعة:** تحققbackup/checkpoint،ثمmetadataتفاصيلHR/تقاريرpolicyونسبةالتوزيعبلاذكر0%مضلل،اختبارثباتالعوائدوالرواتبالقائمةقراءةفقط،واختباراتتزامنownerpolicy-vs-workstart/roundingfixed/customexecution. بعدذلكbrowserللوحةالمالكوعرضكاشيرPOSالحاليAR/EN،وتفصيلsidecartdesktopوcategories/order/frequentitems. M31–37لا تزالQAفقط؛قبلتطبيقمحلييلزمpreflightchain/ACL/schema/sourcecompareوbackupالأصلثمapplyذريإنقبله. لاينشرأويعدلالإنتاج. باقيالنواقصالموثقةوالاختباراتعلىالأجهزةلمتكتمل،ولايدّعىجاهزيةنهائية.


## الرواتب والتزامن ومتصفح المالك والعرض الجانبي للكاشير —16نوفمبر

- M38 `20261116054553_service_commission_payroll_presentation.sql` علىQAفقط؛ الأصل74لميتغير. readerداخلي`cashier_payroll_commission_lines`ممنوعتنفيذهللعملاءيُستدعىمنHRبعدالصلاحياتالقائمة. policylinesتعرضrate_percent=nullوmodel=owner_service_policyوversionوحصةالعاملومبلغالاستحقاقالحقيقيفقط؛ لاكشفكاملpolicyللكاشير. legacyformulaوamountكماأنهي؛ **لاكتابةلكشوفمقفلةأوقديمة**.
- Flutter`hrCommissionExplanation`فيhr_payrollيشرحالتوزيعالمجمدقبلالخصم/exVATبدل0%المضللة. `service-commission-payroll-presentation-tests.log`2ناجحةبالعربيةوالإنجليزية،legacystringمطابق. `service-commission-payroll-metadata-proof.json`نجحQArollbackعلىearningsفعليةبعدالجودة:5للعامل/50%/version1معrate_percentnullوlegacyratesسليمة؛جميعصفوفالقواعدوالرواتبمطابقةقبل/بعد. لاإعادةH01أواختباراعتمادرواتبيوممقفل. أولhelperاستخرجprefixداخلliteralففشلبايثونقبلSQL؛ صُححباستعمالrindexفقط.
- `service-commission-work-race-proof.json`نجحباتصالينbackend3953/3954:ownerpolicyfixed10.01→20.03يتزامنمعactualstart؛ المجمدversion2متسقوتقسيمآخرقرشدقيقدونdeadlock؛ لامستحقلخدمةبدأتولمتكتمل. journal`service-commission-work-race.private.json`نهائيaccepted_refunded_shift_sealed_sources_disabled؛إلغاءفعليباخلاء،خدماتغيرمدفوعةمسواة،تحصيلالمنتجاتوردهاواستلامصالحةللبيع،ورديةمغلقةومصادرتجريبيةمعطلة؛ لاتُعده.
- متصفححقيقيownerAR390وEN1440نجحفي`service-commission-browser-{ar,en}-proof.json`:حفظسياسةخدمةبversion/nonceومعاينة100exVATوتوزيع10ثم20علىعاملين. الصورفيwork/artifacts/service-commission-owner؛ جلسةbootstrapQAوليستاختبارlogin. لاinvoice/payment/earning. journal`service-commission-browser-fixture.private.json`نهائيaccepted_sources_disabled_history_retained؛سياساتنسختانوسجلالتدقيقمحفوظان، لاreactivate/replay. `service-commission-browser-cleanup-proof.json`ناجح.
- browserQAentryالجديد`tools/qa_owner_service_commission_entry.dart`محلي8106فقط،يحقنفرعfixtureفيcontextدونتغييرواجهةproduction. أولbuildسبقإضافةالscope؛أُعيدبعدتعديلالمصدر73.4ثانية. محاولةعلىالحزمةالقديمةأوقفتcontextقبلأيRPCمالي،ثبتعدموجودpolicyقبلالمتابعةولمتكررsaveمجهول. literalifفيأداةالاختبارأُصلحقبلالتنفيذ. المخرجالحاليفيowner-service-commission-browser-web؛ لاnativeacceptance.
- كاشير`CashierWorkspaceLayout`يفصلcatalogueعنdraftبـscrollمستقلعلىwidth≥1100،ويحتفظبنفسالcontrollersوالبنودعلىالموبايلبالترتيبالسابق. `pos-sidecart-layout-tests.log`2ناجحة390/1440بـ200بند،`pos-sidecart-draft-integration-tests.log`حالةEN1440واحدةمتأثرةنجحتتعديلكمية/حذف/سعرخادم،لمتعدباقيالحالاتغيرالمتأثرة. `commission-sidecart-analysis.log`نظيف. لمتنفذbrowserلواجهةPOSبالأزراروالsidecartالجديدةبعد.
- backupQAمشفرمتحقق38مصدرًافي`commission-payroll-browser-qa-backup.log`معجرائدcommissionوالprivatebaseline؛باقيسجلcheckpointبعدهذاالقسم. لاإنتاج/نشر/Paymob/ETA/صرفعام.
- **أولمتابعة:** تحققcheckpointثمbrowserPOSالجديدAR/EN(أزرارالخدمات/المنتجاتواختيارعاملإلزامي/quantity/delete/sidecart)بfixtureجديددونإعادةالfixturesالمغلقة،وبعدهowner-managedcategories/order/frequentitemsوباقيالنواقصالمعتمدة. M31–38مازالتQAفقط؛ preflightDDL/ACL/source/legacyوbackupقبلأيapplyمحليذري. Nativeواختبارالطابعاتوأجزاءالمشروعالمتبقيةحسبالحالةالمحفوظة،لاجاهزيةنهائية.


## الكتالوج الموحد والتصنيفات والمزامنة الآمنة —16نوفمبر

### ما نُفذ واختُبر

- نجح `pos-touch-browser-{ar,en}-proof.json` على Flutter حقيقي AR390 وEN1440: أزرار بيانات Supabase، اختيار عامل قبل إضافة الخدمة، منتجات دون عامل، كمية2 وحذف بند، وحفظ مسودة278.00 من الخادم. `pos-touch-browser-fixture.private.json` نهائي `accepted_drafts_retained_sources_disabled`؛ لا تعِده. أخطاء locator أولية حدثت قبل أي حفظ، وصُححت بناءً على semantics الفعلية (اسم البند يسبق label الكمية).
- M39 `20261116060006_owner_pos_catalog_layout.sql`: تصنيفات عربية/إنجليزية، إيقاف/ترتيب/مفضلة وتوزيع البنود، owner-only مع version/nonce وسجل قبل/بعد ثابت. لا أسعار أو عمولات ضمن هذا API. M40 `20261116060214_cashier_pos_catalog_layout_context.sql` يوصل metadata فقط. أصلح تعارض alias x في M39 قبل قبول QA؛ النسخة الموجودة تطابق التصحيح.
- M41 `20261116061023_owner_catalog_edits_and_images_guard.sql`: image_url HTTPS اختياري، وإدراج الصورة في الكتالوج. حماية trigger لتعريف البنود حتى عبر SECURITY DEFINER، وسياسات restrictive تمنع التفاف سياسة Managers manage catalog القديمة على INSERT/UPDATE. عمليات stock-only الداخلية تبقى كما كانت؛ لم تُعد كتابة فواتير أو مستحقات.
- M42 `20261116061244_owner_catalog_live_editor.sql`: Owner RPC لإنشاء/تعديل الاسم AR/EN والسعر والصورة والتفعيل والنشر والمدة/وصف التصنيف. revision hash يستثني stock/updated_at؛ يقفل الصف ويمنع stale updates، ويحتفظ بـnonce/receipt/audit. المنتج الجديد stock=0 ويُزوّد من المخزون، وليس سعرًا/رصيدًا تجريبيًا. نوع البند القديم ثابت. الواجهة `owner_catalog_editor.dart` موصولة داخل قسم products للمالك في main؛ المفضلة والترتيب بواجهة `owner_pos_layout.dart` الموصولة منها. التعديل لا يحتاج تحديث متجر التطبيق.
- `owner-catalog-editor-ui-tests.log`2 ناجحان AR390/EN1440، بما فيها أرقام عربية وسعر70 وغياب أي كتابة مخزون، وحجب البيانات عند تبديل الحساب. `owner-pos-layout-ui-tests.log`2 ناجحان: ترتيب ومفضلة مع حفظ assignments غير المحملة؛ `pos-category-filter-ui-tests.log` ناجح للترتيب والتصفية دون تغيير source cursor. أول تشغيل مجمع كشف قوسًا زائدًا في اختبار جديد فقط؛ صُحح الملف ثم اختُبر منفصلًا، وأُعيد ملف owner-layout فقط لأن نتيجة loader السابقة لم تكن نظيفة.
- `owner-catalog-price-safety-proof.json` ناجح rollback: إصدار بسعر قديم مرفوض40001، بعد مراجعة المسودة يصبح الإجمالي484.20، وتغيير السعر لاحقًا يحفظ الفاتورة وsnapshot؛ خدمة موقوفة مرفوضة22023، والكاشير لا يعدل عبر RPC أو مسار definer. `owner-catalog-manager-guard-proof.json` يثبت رفض المدير عبر السياسة القديمة ALL والـtrigger. لم نعد اختبار صرف/رواتب مقفلة.
- M43 `20261116062631_cashier_draft_catalogue_review_state.sql`: Own-draft review مأذون يعيد فروق السعر/التوفر دون commission data. يحمي أيضًا استعادة مسودة قديمة بعد reload، ويُجبر المراجعة حتى إذا كانت الأزرار قد حملت أحدث كتالوج. الفشل يبقي المسودة بحاجة مراجعة؛ الفاتورة الصادرة مستثناة ومحفوظة. اختبار فروق50→60 مضمن في price-safety، والمتصفح تحقق50→70.
- `CashierCatalogUpdates` منفصل عن auth events؛ الاشتراك وإعادة الاشتراك/عودة التطبيق وpolling20ثانية يعيدون جلب الصفحات المحملة بأمان. عند الانقطاع تتوقف الإضافة ويُحفظ nonce والكمية والبنود. أي تغير بمسودة غير صادرة يخفي مسار الإصدار حتى حفظ السعر مجددًا، وتظل فروق الأسعار ظاهرة حتى المراجعة. لا تغيير quote صادر أو pending مالي. `pos-live-catalog-ui-tests.log`2 ناجحان، بما فيه محفوظ quote ثم invalidation، إضافة/إيقاف/تعديل أثناء فتح الشاشة وفشل sync ثم تعافيها، دون تحويله إلى تغيير حساب.
- `pos-live-catalog-browser-{ar,en}-proof.json` ناجحان على المتصفح الحقيقي: Owner HTTP RPC أضاف خدمة، غيّر منتجًا50→70 وأوقف خدمة بينما Flutter مفتوح؛ الأزرار تغيرت تلقائيًا، وظهر السعر السابق/الجديد، وأزيل البند الموقوف صراحةً من المسودة قبل إعادة حفظها70.00. أمر المسودة الأول278.00 محفوظ. انقطاع HTTP ثم عودته تحقق فعليًا؛ QA استخدمت polling2ثانية لتقليل زمن الاختبار، والافتراضي20ثانية. هذا **ليس** اختبار WebSocket.
- سُجلت معالجة محاولات المتصفح: Owner API endpoint أولًا كان بلا `/rpc/` فأعاد404/PGRST205؛ ثُبت عدم وجود الأمر فيDB وأُعيد **نفسnonce/payload** على المسار الصحيح، دون تكرار حفظ المسودة. بعد ثلاث تعديلات owner ناجحة تعثر locator التنبيه؛ استؤنف من المسودة المحفوظة دون إعادة أي edit، وأُضيفت مراجعة الاستعادةM43؛ الفروق مثبتة في body وجرائد ما قبل الاستئناف. لا عمليات مالية مجهولة.
- `pos-live-catalog-browser-fixture.private.json` نهائي `accepted_drafts_retained_sources_disabled`؛ كل إضافات الاختبار معطلة، المسودات وإصدارات الأوامر وسجل التدقيق محفوظة. لا invoices/payments/earnings في رحلتي المتصفح. الصور فيwork/artifacts/pos-touch وwork/artifacts/pos-live-catalog. لا تعِد fixture مغلقًا.
- M44 `20261116063047_cashier_catalog_revision_notifications.sql`: جدولpublic يحوي branch_id/revision فقط، SELECT بالفرع وفق صلاحية الكاشير، ولا كتابة للعملاء، وpublication لا ينشر الكتالوج المالي. تغييرات تعريف البنود والتصنيفات تولّد revision؛ stock-only لا يقفل notification row لتفادي إضافة تعارضات إلى المبيعات. `pos-revision-notifications-proof.json` ناجح RLS/الأذونات/publication/تحديث الإصدار، ولا ادعاء تشغيل WebSocket لأن Realtime الحالي غير مربوط بقاعدة QA المنفصلة.
- M45 `20261116063624_cashier_global_owner_catalog_order.sql`: ترتيب المالك يطبق **قبل** pagination؛ البنود غير المرتبة تأتي بعد المعرفة. UUID آخر بند يبقى cursor ويقارن بالترتيب/UUID. `pos-global-order-proof.json` ناجح115 بندًا في صفحتين دون فقد/تكرار، وUUID الأخير يظهر أولًا إذا رتبه المالك أولًا. `pos-catalog-layout-proof.json` أُحدث وأعيد فقط لأن ترتيب RPC تغير؛ الأسعار، owner-only، التصنيف الموقوف، nonce/version سليمة.
- `unified-pos-final-analysis.log` نظيف للملفات الجديدة والمتأثرة وmain والاختبارات. إصلاحات braces فقط لا تغير السلوك. حزمة المتصفح المختبرة فيpos-live-catalog-browser-web تسبق آخر تغيير اشتراكه من جدول الكتالوج إلىrevision ورسالة التعافي الصغيرة؛ الجديد تحقق بالتحليل/اختبارات الواجهة، ولم يُعد بناء native/Web الرئيسي لهذه المرحلة.

### الحفظ وما بقي

- BackupQA مشفر متحقق45 مصدرًا في `unified-pos-schema45-qa-backup.log`، يشمل جرائدpos وbaselines. الأصل المحلي74 لم يكتب، والإنتاج لم يتصل به. مفاتيح النسخة خارج الأرشيف. نقطة Git/source التالية تُحفظ بعد هذا القسم؛ تبقى التعديلات غير الملتزم بها محفوظة دون حذف أو commit/push.
- أول متابعة: تأكيد checkpoint؛ فحص WebSocket على QA عند تجهيز اتصال Realtime بها؛ ثم preflightDDL/source/ACL/RLS/legacy لمجموعةM31–45 وbackup قبل تطبيق محلي ذري. لا تطبق شيئًا على الإنتاج. لا تدّع دعم Realtime مؤكدًا بالكامل من نجاح polling.
- واجهتا owner catalogue/layout موصولتان واختباراتهما ناجحة؛ اختبارهما في متصفح حقيقي (وليس Owner RPC فقط) ما زال متبقيًا. رفع الصور وضغطها/اختبار Storage للأصول الموحدة يحتاج استكمالًا؛ الحالي يحرر روابط HTTPS ويعرض الصورة مع fallback، ولم يولد أي صور. تبويب الأكثر مبيعًا المبني على معاملات حقيقية لم يُنفذ؛ المفضلة الحالية اختيار المالك وليست إحصاء مبيعات.
- في كتالوج ضخم، تصفية التصنيف/النوع في الواجهة تشمل الصفحات المحملة؛ إضافة server-side category filter للحالات الكبيرة تبقى لاحقًا. النشر/المدفوعات/ETA/native/الطابعات والمميزات المتبقية كما في قوائم المشروع. لا جاهزية نهائية أو نسبة إنجاز مخترعة.


## Realtime الحقيقي وواجهات المالك والتطبيق المحلي89 —16نوفمبر

### اختبارات WebSocket وواجهات المالك

- بدأت من checkpoint45 السابق دون إعادة مسارات HTTP أو الرواتب الناجحة. حاوية جديدة **QA فقط** `sabiha_qa_realtime_v1` من الصورة المثبتة`public.ecr.aws/supabase/realtime:v2.154.0`، DB_NAME يطابققاعدة`qa_typed_reward_*`، لا self-host seed إلىpostgres ولا تغيير خدمةRealtime الأصلية. جدولmetadata`_realtime` غير موجود ابتداءً؛ أُنشئ فيQA فقط معusage/createللخدمة، لأنالجلسةpostgresليستعضوًايستطيعSETROLEsupabase_admin. لا بياناتbusiness/Auth تغيّرت عند بدء الخدمة قبل إنشاءfixtures.
- تجهيزtenant`external_id=sabiha-qa` تحقق من قاعدةالاتصال بعد فك إعداداتها داخل الخدمة دون كشفالأسرار. أولOwner managementPOST أعاد401بعدحفظmetadata عندمافشل اتصالDB؛ فثبتنا وجودtenantولمنكررإنشاءه. عُولج SSL المحليبـssl_enforced=falseداخلشبكةDockerالخاصةفقط. تحديثEctoبـatomkeysتجاوزتشفيرsettings، فشخصناالخطأمنالمصدرالمثبتوصححناهباستخدامstringkeys، وأُعيد التحققمنقاعدةQA. الملفاتالمحتملةللأسرار private0600ومشفرةفيالنسخة، لا تطبعها. لا تغييرTLSإنتاجي.
- `probe_qa_realtime_join.py` أكداشتراكPostgreSQLفعليًا قبل أي testmutation. `flutter-realtime-catalog-proof.json` ناجح: عميلFlutterالحقيقي يرسلإلىخدمةRealtimeالحقيقية عبرrelayمحليينقلالإطاراتكماهي دونfake events. poll intervalفيQA600ثانية، ووصلتتغييراتالسعرقبلpolling. parserأداةالاختباريتعاملمعPhoenixarray/objectللتسجيلفقط، ويرسلالرسائل الأصليةدونتعديل.
- اختبارFlutterAR390: تحديث51وصلللزر، تغييرفرعآخر61لميرسلإشعارًا، ثمفصل/إعادةاشتراكوتغيير52أثناءالفصلثم53بعدالاشتراك. حسابcustomerحقيقيمنQAاشتركلنفسالفرعولميتلقpostgres_changes. payloadيحويbranch_id/revisionفقط. Hashes الفواتيروالـearningsوالرواتبمطابقةقبل/بعد. لا invoice/payment/earningجديد.
- تعثرrelayأولًاقبلأيميوتشنلأنهتوقعdictوالإطارarray، صُححالـparser فقط. بعد قبولتحديث51والفرعالأخرىتعثرPlaywrighton_closeبـKeyErrorcode؛ أزيلhandlerغيراللازمواستؤنفاختبارreconnectفقطدونإعادةالميوتشنينالمقبولين. journal`flutter-realtime-catalog.private.json`نهائيaccepted، لا تُعده. الصورفيwork/artifacts/realtime-catalog.
- `owner-catalog-browser-{ar,en}-proof.json` ناجحان: عبرFlutterنفسهتمتعديلمنتجإلى75، إنشاءتصنيفAR/EN، تعيينه، ترتيب1ومفضلةوحفظversion/nonce. ARمرّبعدتعديلlocatorوفقsemanticsالحقيقيةدونإعادةالسعر. فيENنقرتأداةالاختبارحقلorderدونfocusكافٍفحفظ0؛ كُشفمنpayload، ثمصححناالاختباربنقرةفعليةوTabوحُفظتصحيحversion2، معالاحتفاظبversion1وسجلالتدقيقولمتعدّلبياناتتاريخية. لا تعديلFlutterلـdriverissue؛ اختباراتwidgetكانتسليمة.
- journal`owner-catalog-browser-fixture.private.json`نهائيaccepted_owner_versions_retained_sources_disabled. journal`qa-realtime-browser-fixture.private.json`نهائيaccepted_sources_disabled_realtime_stopped. `owner-catalog-browser-cleanup-proof.json` و`qa-realtime-cleanup-proof.json`ناجحان. الحاويةQAمتوقفةبرفق؛ لاslotsنشطة **ولاslotsمتبقية** لقاعدةQA. لا حذف قواعد أو تاريخ. لا تعِد أيfixtureمغلق.
- لاستعمالالخدمةلاحقًا: تحققDB_NAMEوالtenantالمشفرثمابدأ **الحاويةالمحفوظةنفسها** عندالحاجة؛ لا تُعدstart_qa_realtime.pyأوconfiguretenantإنشاءًأعمى، لأنهاsetupمحميضدالتكرار. metadataوenvالمشفرةمحفوظة؛ لا حاجةلإعادةإعدادSSL/المفاتيح.

### قبول السلسلة وتطبيق محلي آمن

- `preflight_unified_pos_migrations.py` أنشأنسخةجديدةمعزولةمنالتطويرالمحلي74واختبرالسلسلةM31–45بكاملها. `unified-pos-migration-preflight-proof.json` ناجح:جميعالأعمدةوالقيمالسابقةمطابقة، والبواباتfalse. خطوةDROPschemaكانتفيقالبفارغحديثالإنشاءفقط، لا جدولقائمأوإنتاج. النسخةالمعزولةمحفوظةوغيرمربوطةبتطبيق.
- `pre-unified-pos-primary-backup-proof.json`: نسخةDB+Storageمشفرّةقبلالتعديل. checkpointقبلالتطبيق`before-unified-pos-local-schema89-20261116T072616Z`. `apply_unified_pos_local_app.py` تحققمن26دليلقبولوالـ74SHA، ونفّذ15مصدرًابمعاملةواحدةمعفحصprojectionداخلها. `unified-pos-original-local-apply-proof.json` ناجح89، وبقيتكلقيمالأعمدةالسابقةكماهي. لاتُعدالتطبيق؛journalcommittedوالledger89. محاولةأولىتوقفتقبلأيDDLبسبباسمملفpreflightغيرمطابقوصُححالمسارفقط. لا إنتاج/نشرأوتمكينصرفعامأوPaymob/ETA.
- `schema89-final-source-integrity-proof.json` ناجح:89SHAمطابقةوالحاويةRealtimeالأصليةنفسId. `post-schema89-primary-backup-proof.json` ناجحDB+Storageبعدالتطبيق. QAbackupالمشفرفي`qa-realtime-schema45-backup.log`يشملpublic/private/auth/storage و_realtime/realtime وإعداداتالخدمةالخاصة، ومفتاحالنسخةخارجالأرشيف. لمأعدrestore drillناجحًا.

### نسخ الاختبار المحفوظة وحدودها

- Webnormalmainبإعدادعميلعاممحليصريح: `work/artifacts/web-debug/SabihaHub-schema89-local-web.zip`، proof`main-schema89-web-artifact-proof.json` ناجح. أولbuildبلامفتاحعميللايُستخدم؛ المخرجالمعتمدmain-schema89-local-webبالمفتاحanonفقطوليسجلسةowner. لمتعدرحلةloginالكاملةغيرالمتأثرة.
- Androidnormalmain: `work/artifacts/android-debug/SabihaHub-schema89-local-debug.apk`، proof`android-schema89-artifact-proof.json` ناجح، APIعلى10.0.2.2:54321للمحاكي. build87.5ثانية؛ لا تشغيلجديد/اعتمادAndroidبسببAVDSystemUIANRالسابقغيرالمتغير. لا تكررالمحاولاتالمتطابقة.
- iOSnormalmain: `work/artifacts/ios-debug/SabihaHub-schema89-simulator-only.zip` وbundleخارجDocumentsفي`/Users/user/development/sabiha_hub/build/native-review/SabihaHub-schema89.app`؛ proof`ios-schema89-artifact-proof.json` ناجحcopiesمطابقةوcodesign--deep--strict. build82.8ثانية؛ APIlocalhost. لا تشغيلجديدلهذهالحزمةولاجهازحقيقي/متجرتوقيع. لا ادعاءiOSمعتمدمنالبناءفقط.
- فُحصتالحزملاستبعادكلQApasswordsالمعروفةوTESTcredentials/serverkeydefines. `prepare_schema89_build_config.py`يعيدإنشاءملفاتdefinesمحليةمن**مفتاحanonالعامفقط**المحفوظفيlocal-statusالمشفر. لا حاجةلإيميلاتأوكلماتمرورأومفاتيحservice_roleللبناء. جميعالحزممحليةولمتُنشر.

### أول متابعة دقيقة

- تحققنقطةالاستعادةالمحدثةوالنسخالمشفرة، ثم استكملupload/ضغطصورالكتالوجوStorageبصلاحياتالمالكوملفاتاختبارمعزولة؛ الحاليواجهةURLHTTPSوعرضمعfallbackفقط. لاصورمولدةجديدة. بعدهserver-side category/typefiltersللكتالوجالكبيروالأكثرمبيعًامنمبيعاتفعلية؛ المفضلةالحاليةليستAIأواحصاءبيع.
- بقيةالنواقصالمعتمدةلـAI/الشركات/الولاء/الطوارئ/المخزونوnative/أجهزةالطباعةحسبقائمةالمشروع. هذهالمرحلةلاتعنيجاهزيةنهائية. لا تعِدH01أوPDFmatrixأوfixtures/اختباراتناجحةغيرمتأثرة. كلتغييراتGitغيرالملتزمبهاوالأصولالمعتمدةمحفوظة، لاreset/stash/merge/pushأوحذف.


## مراجعة تصميم POS بطلب المستخدم — لقطات فعلية حديثة

- تم تشغيل أحدث حزمة Flutter QA المستخدمة لاختبار Realtime دون إعادة بنائها أو إعادة الاختبارات المالية. صور فعلية 1600×1050 و390×1050 في work/artifacts/pos-visual-review: desktop-pos، desktop-workers، mobile-pos، mobile-draft، mobile-workers. شبكة خدمات/منتجات، تصنيفات، مسودة بندين، واختيار عاملين. الكمبيوتر جنبًا إلى جنب، والموبايل ترتيب عمودي مع تمرير.
- كتالوج جديد معزول صراحةً بعناوين «اختبار»، وليس أسعار إنتاج. لم تحفظ مسودة أو تصدر فاتورة أو تحصل مدفوعات أو مستحقات؛ جميع RPC أثناء التصوير get_ فقط. بعد التصوير أوقفت مصادر fixture الجديدة دون حذف السجل. لا إعادة فتح fixtures المقبولة سابقًا.
- أول التقاط لنافذة العمال نقر زر الخدمة مرة ثانية فزاد الكمية محليًا بدل فتح نافذة؛ روجعت الصور وصحح مسار التصوير إلى «اختيار موظفي البند»، وأعيد التقاط الصور فقط دون حفظ. guard الأول منع خط fonts.gstatic.com، فسمح بطلب الخط GET فقط. لا تغيير في كود التطبيق أو الإنتاج.
- الصور للمراجعة البصرية ولم تعتمد التصميم تلقائيًا؛ بقية ترتيب المهام في القسم السابق مستمر دون تغيير. دليل pos-visual-review-capture-proof.json وmanifest للصور محفوظان.


## صور الكتالوج وتحسين POS — تطبيق محلي90 وQA46

- checkpointقبل التعديلbefore-catalog-media-touch-ui-20261116T075709Z؛ pre-catalog-media-qa-backup.log مشفر، وقبل تطبيقLOCAL backup DB+Storage جديد. M46 `20261116080016_catalog_private_images.sql`: bucketخاصcatalog-images محدودPNG2MiB؛ private.catalog_image_versions/commands RLS وimmutable، صلاحيات المالك الحي بالفرع، restrictive guards ضد سياسات legacy الواسعة، منع overwrite/delete، public invoker RPC للقراءة والربط، private مع search_path ثابت، صور غير منشورة لا يراها العميل، المالك/كاشير الفرع يقرآن المخول فقط. تحديث revision metadata بعد الربط يصل للآلية المقبولة سابقًا، دون إعادة اختبارWS غير المتأثر.
- `catalog_media.dart` يقرأ JPEG/PNG headers بأطوال محدودة قبل allocation، ويرفضSVG/ملفات>8MiB/أبعاد>8000/16MP، ثم يصغر1024/768/512 حسبالحاجة ويعيد ترميز rasterPNG≤2MiB لإزالةmetadata. لا صور مولدة أو تعديل للشعار. يرفع باسمUUID جديد، لا overwrite؛ upload انقطع قبل receipt قد يترك orphan خاصًا لا ينشر أو يحذف تلقائيًا. Signed URLs عرض فقط300s، image_path/version منفصلان عنimage_urlالقديم؛ لا يتسرب signed URL إلى تعريفات أو quotes أو invoices.
- OwnerCatalogGateway +OwnerCatalogMedia وUI زر رفع/preview يشترطان حفظ item أولًا وسبب5حروف، يدعمان إعادة نفس attachnonce بعد فشل غير مؤكد، وإعادة تحميل عند40001. مسح كل pending/selected عند تبدل Auth. صور الموظفين من employee_public_profiles المنشورة بموافقة واعتماد المالك فقط؛ signed staff-photo URL، والفشل يستخدمأيقونة ولا يغيّر أهلية الموظف. QA لا تملك صور موظفين معتمدة، لذلك الصور تظهر أيقونات ولا ندّعي اختبار عرض صورة موظف حقيقية.
- تغييرات POS عرض فقط: min180px، navy/white/silver، مستطيلradius16، type/categoryfilters كماكانت، draftfont20/qty22/total26–28. مجموع الخادم يظهر فيsummary وفيdetails بعدحفظquote، وعند تعديلكمية يختفي حتى إعادةالتسعير. لمتُحسبضريبة/خصم/عمولةمنالواجهة.
- `catalog-media-security-proof.json`: StorageحقيقيمنحاويةQA مستقلةpinnedv1.90.1علىloopback54394، DBQA فقط، volumeخاص؛ ownerupload/signedread، رفضcustomerupload/attach/readغيرالمنشور، MIME/size، overwrite، samenonceمتزامنيرجعنفسreceipt/version1، staleversionيرفض. `catalog-media-version-race-proof.json`: طلبانمختلفانبنفسversionيفوزواحد؛ النسخةالمثبتةPostgRESTترجعSQLSTATE40001بـHTTP500لا409. صححناexpectationواستأنفناreadback/صلاحياتفقط، دونإعادةالسباقأوالرفع. managerمخولبالفرعيقرأصورةمسجلةولايرفعأويربط. ACL/search_path/RLSreviewproofناجح.
- browserownerرفعJPEGفعليًا عبرFilePicker ثمPNGالمنقى وattachversion/preview؛ `catalog-media-owner-browser-proof.json`ناجح. تعثرأولاًserverhandlerقبلinit، ثمQAJWTانتهت؛ tokenbootstrapجديدلنفسauth.sessionالحية، لميتغيرlogin. locatorاختارbuttonبدلoptionفصححناهقبلأيupload. كشفbrowserخطأفعليImageDescriptor.widthعلىWebفأصلحناheaders وأعدنااختبارالضغطالمتأثر. guardالمصورفهمuploadعلىأنهrawPNGبينماSDKيرسلmultipart، فصححناالتحققليقرأpartcontenttype/الحجم، دونتعطيلvalidationأوتغييرالخادم. محاولاتماقبلuploadمحفوظةprivate؛ المقبوللايُعاد. QAonlydiagnosticoverrideفيtools/qa_owner_catalog_entry.dart، لاmain.
- `pos-touch-media-six-browser-proof.json`ناجحلكلAR/ENوالأحجام1600×1100/1024×1200/390×1100. كلquoteمسودةمستقلةمحفوظةبـnonce، خدمة114شاملةضريبة+منتج50معفى=164منالخادم. get-onlyphotosوالـsavequoteفقط، لاissue/payment/stockAPI. recoveryاسترجعمسودةاللغةالسابقةلذلكبدأناNewdraftصريحًامعانتظارenabled؛ لمندّعخللفيالكود. الهاتفListViewlazyيتطلبتمريرًافعلًاقبلالعنصر. تُتجاوزكلcaseمقبولةعندالاستئنافولايتكررsave.
- unit/widget: الضغط/headerرفضملفاتغيرصالحةنجح،6layoutsمعtextscale1.3نجحت، catalogue/type/categories/ownercatalog/livecontextالمتأثرةنجحت. فشلقديمتوقعظهورtotalمرةواحدةبعدإضافةsummary؛ أصبحيتحققمنمرتينكماهومقصودمعنفسحسابالخادم، ولميُخفضتحققالمبلغ. اختبارARlazyاحتاجscrollقبلcheckout. `catalog-media-draft-regression-final.log`:8ناجحة، `catalog-media-touch-analysis-clean.log`:نظيف. لمتعدsuiteالرواتب/PDF/WSأوالسباقاتالمالية.
- الصور15rasterفعليةمعdimensions/SHAوvarianceفوق30في`pos-touch-media-visible-images-proof.json`؛ whitecaptureكانتstartupfailureقديمةوليستمراجعةالكاشير، واستُبدلعرضهابصورمرئيةمفحوصة. لااعتمادتصميمتلقائي؛ المراجعةللمستخدم.
- `apply_catalog_media_local_app.py`تحققمنالأدلةوالـ89SHAوالbackup، طبقM46LOCALذريًاوفحصhashكلالجداولالسابقةداخلنفسالمعاملة، باستثناءسطرbucketالجديدفقط؛ `catalog-media-original-local-apply-proof.json`90ناجح، البواباتfalse. لاreplay. backupبعدهناجح. نسخةQAمشفرّةتشململفاتvolumeالجديدةوDBوالمصدر46وprivatejournals/session/env؛ مفتاحالنسخةخارجها. fixturesمغلقةومصادرهاdisabled، imagehistory/drafts/أوامرالتدقيقباقيةولاحذف.

### متابعة الولاء في الفاتورة المختلطة — طلب جديد مؤكد

- فحصفعلي: `cashier_customer_binding.dart`ومرحلةM20تصَرّحانidentity_verified_by_phone_match=falseوloyalty_redemption_authorized=false؛ لا تعرضwalletبناءعلىهاتففقط. `cashier_invoice_posting_core`يمنعتotal≤0ويحيلإلىمسارrewardمستقل. `service_reward_quotes/redemptions/reward_credit_claims`وtypedoffline reservationsوالconsentآلياتموجودةوليستدليلدعمmixedPOS. نظامlegacybusiness_loyalty_transactionsمنفصلعنcanonicalvisits، ولايجوزدمجهأوافتراضسعرنقدي. **التكاملالمطلوبغيرمكتملولميختبربعد**.
- التاليبرمجيًا: جردقواعدالمالكومحفظةpoints/visitsوالـconsentالحالي؛ صممbindingلـdraftversion+subject/car+eligiblelinequantities+tax/discountfingerprint، reservationينتهي/يُحررعلىالإلغاء، commitatomicعندموثوقيةcash/gatewayفقط؛ تجنبصرفمزدوجواتساقPDF/refundreporting. اختبرعميلAuthوofflineprofileبدونemail/Auth، وصلاحياتعميل/مالك/كاشيروالرفضوالتزامنوالـretry. لا تعِدربطoldrecordsبتطابقهاتففقطولا تفعلpublic_enabled.


## استئناف مستقل — iOS90 والتحديث المنشور للعميل (16 نوفمبر)

- iPhone16 `071A7690-1FDB-4B52-BBF7-27D77FD1C1C1` مختلف عنProالسابق: boot/data migration انتهت خلال108s دون مسح جهاز. Normalmain90نجح build/install/launch، codesignمتأكد وكلماتمرورQAغائبة، والصورةالمفحوصةفيwork/artifacts/ios-schema90/normal-main-launch.png. bundleالنظيففيbuild/native-review/SabihaHub-schema90.app وzipالتجربة66MBفيwork/artifacts/ios-debug. `ios-schema90-normal-artifact-proof.json`نجاحبناءوتشغيلالواجهةالعامةفقط، ليساعتمادرحلةكاملةأوجهازحقيقي/متجر. لمتتغيرFirebase/Swiftالمثبتة.
- NativePOSاختبارقراءة: الأولىفشلFooter hit-testقبلانتظارlayout؛ الثانيةنجحالدخولالفعليبمالكQAوالوصوللشاشةPOSولميجدنصحفظالمسودة؛ continuationالثالثلمتستمرAuthsessionعبرإعادةتثبيتاختبارجديد، فسجلالحدبوضوحدوناعتبارهفقدحساب. محاولةرابعةتهيئAuthبرمجيًاإذاnullبعدالتحققالمحلي، نجحت هوية المالك ودخولPOSوفشلتنفسلاحقةنصالحفظرغمscroll. جميعfinancialhashesمطابقة. **لا تعدنفسالمحاولةولا تعتبرPOSnativeمعتمدًا.** التشخيصالتاليwhitelistedwidgetcounts/locale/authcurrentوقتالفشل، وليستصورةبعدإغلاقRunnerالتيتعرضSpringBoard. ملفاتios-pos-schema90*-proof/log/stateمحفوظة؛ ios-schema90-diagnostic-status.jsonحالةصادقة.
- `catalog_refresh.dart`: قراءةpublish-onlyكل30sوعندresume، pauseعندالخلفية، currentrouteguard، nooverlap/dispose/errorrecovery. موصولبPublicLandingوcustomerfeaturedوCreateBookingScreen، لاRealtimestaffmetadataللعميل. لمتتغيرالصلاحياتأوالأسعارمنالواجهة.14widgettestsللhelper/PublicLandingنجحت، معanalysisنظيفقبلتوسيعالحجز.
- الحجزpreserveSelectionيحافظعلىservice/carIDsوالتاريخ/الوقت، يرفضlatecallbackإذاتغيرالمستخدم/الفرعأوبدأsave/attemptlocked، ولايختارخدمةبديلةإذااختفتالمختارة. عندتغيرprice/duration/availabilityيصفرslotReviewedويعرضreviewnotice؛ p_expected_priceوالnonceوالbackendunchanged. queryيشملduration_minutes.
- اختبارFlutterحقيقيجديد8112بـQAعميل/سياراتهالحقيقيةوREST54391: تعديل114إلى125يظهرقبلmanualreload، وإيقافالخدمةيزيلالاختيارويعرضتنبيهمراجعة، AR390/EN1440. `customer-live-catalog-browser-proof.json`نجحوحافظعلىbookings/invoices/payments/earnings/points hashes. guardيسمحGET/get_فقطمنالواجهة، ownermutationsأُرسلتprivilegedQAبنفسآليةrevision/nonce، لاعمليةحجز/دفع. fixturecustomer-live-catalogمازالتpreparedحتىاختباراتالمتجرالتالية، لا replayلحالتيالحجزالمقبولتين. selectorالأوللميطابقcurrencyج.مفيdropdownفأُصلحregexقبلأيmutation، دونتغييرسعرمقبول.
- جردحديثdocs/PROJECT_COMPLETION_MATRIX_20261116.mdوproject-current-inventory-20261116-proof.jsonيحفظالمصفوفةالسابقةولايفترضأنالعناوينتعنياكتمالًا. H01والـCRUDالشركاتوالطوارئ/qualityالمقبولةتسجلضمننطاقها. الولاءالموحد/الفوترةالشركاتوالمديونية/ETA/Androidruntime/توقيعالمتاجرمابقيتمعلقةأوجزئيةكماهي.
- التالي: تحديث كتالوج المتجر المستخدم **FulfillmentShopScreen فيdelivery_support.dart**؛ CustomerShopScreenالقديمليسالمسارالفعلي فلا تعِد بناءه. حافظعلىDurableCheckoutRecovery وexpected_totalوالـunresolvedpayload، لا pollingأثناءتأكيد/انتظارعمليةمالية. ثمترجمةعناوينخدماتالحجزبـname_enحيثمتاحواختبارعرضمعزولدونإعادةmutationsالناجحة. ثمأولويةالولاءالمختلطوبقيةالمشروع.


## كتالوج العميل المنشور — قبول فعلي وإضافة M47

- PublicServices وCustomerServiceTile يعرضان الاسم/الوصف الإنجليزي من بيانات المالك مع fallback، وEnglish search يشمل name_en/description_en. اكتُشف نقص هذين الحقلين في private.public_home_data نفسه، فأضيفا فقط للمصادر المنشورة مع ثبات كل الحقول القديمة وACL. QA proof published-bilingual-qa-proof.json، anonymous scope proof، ثم LOCAL91 ذري بعد backup: published-bilingual-original-local-apply-proof.json. لا تعديل بيانات إنتاج أو ضريبة/سعر.
- prepare/اختبارات customer-live-catalog استخدمت QA customer/car سابقين، والـ5 بنود الجديدة اختبارية صريحة. الحجز AR/EN accepted دون replay؛ المتجر AR/EN quote50 ثم66 ثمإيقاف البند مع حفظ السلة وحذف غير المتاح يدويًا، دون place/collect. عمود image_url لم يضف إلى صلاحيات المنتجات؛403 كشف هذا وسُحب من SELECT بدل توسيع الوصول، وتُستخدم get_catalog_image_paths المصرح بها.
- enrichCatalogImages مقسّم100ID لكلRPC، signed batch بدل صورة/طلب، cache مرتبط بSupabaseClient وجلسة Auth؛ إيجابي270s/سلبي15s وmax500، permission/path يتراجعان كلpoll. اختبار205بند وbatch/fallback نجح؛ public-services-live-cache-browser-proof نجح بصورتين فعليتين واستخدام توقيع مرة واحدة لكلجلسة عبر عدةpolls. أول harness بحث get_by_text عن السعر المنفصل لكن Flutter يجمع الاسم والسعر في aria-label؛ الفشل قبل أيmutation، شُخصت الصورة/semantics وصُحح selector فقط.
- customer-catalog-latest-analysis.log:8ملفات لاissues. customer-catalog-final-widget.log:3نجاحات ترجمة/cache، وcatalog_refresh/widget/publiclanding والـ14اختبارمتجر/uncertainty السابقة ناجحة. لا H01/PDFmatrix/WS/financial rerun.
- cleanup_customer_live_catalog.py أغلق الـ5مصادر الجديدة فقط بعد التأكد من عدم وجود invoice/payment/booking/orderitem/stockmovement/points لها؛ السجل وmedia محفوظان وdefault branch لم يتغير. كل pending commandjournals مغلقة ولا replay.
- آخر إضافة دفاعية قيد التحقق: عند تغير Auth أثناء قراءة صفحات الصور أو فشل signing، امسح capabilities العابرة من كل القائمة بدل ترك صفحات من الجلسة السابقة؛ test/catalog_media_session_boundary_test.dart وcustomer-media-session-boundary-tests.log. لا تعتبرها ناجحة قبل قراءة النتيجة.


## native POS والتوقف التشخيصي للضغط المحلي

- `ios-pos-schema90-stable-scroll.private.log` انتهى بـAll tests passed! وAR/EN_READ_ONLY_OK، identityQA owner مؤكد، ولا save/issue/payment APIs. أصلح harness انتظار LinearProgressIndicator ثم تمرير lazy بدل إعادة نفس المحاولة. لا تغيير إنتاج/حسابات/Swift/Firebase.
- wrapper واجه timeout45s في postcheck SQL بعد انتهاء الاختبار، وليس فشل Flutter. `finish_ios_pos_schema90_postcheck.py` يستأنف قراءة hash فقط من before_hash المحفوظ، ولا يعيد native test. يكتب proof عند اكتمال المطابقة؛ لا تفترضه موجودًا قبل فحصه. أول إصدار من finish كان فيه assert Python خاطئ، صُحح دون أي تغيير بيانات.
- `customer-media-session-boundary-tests.log`:3اختبارات ناجحة، منها تغير الهوية أثناء ثانيRPC وأثناء فشل signing؛ تمسح كل capabilities العابرة ولا تترك صور جلسة سابقة. لا تغيير الأسعار أو صلاحيات Storage. تحليل الملفين واختبارnative النهائي في customer-native-final-analysis.log جارٍ وقت الحفظ.
- QA47 backup encrypted roundtrip نجح في customer-live-catalog-final-qa-backup.log. طلب إيقاف QAStorage انتهى بtimeout30s تحت ضغطالجهاز؛ **افحص Running أولًا ولا تكرر stop عميانًا**. الأصل Storage لم يُستبدل. قد يبقىHTTP8112 إذا لم يصل cleanup لخطوته؛ finish_customer_catalog_runtime.py يتطلب تحديثًا ليستأنف من الحالة الفعلية فقط. لا تعيد fixture أو tests.
- المحاكيiPhone16 أُوقف بأمر shutdown بعد انتهاءالاختبار دون مسح بياناته. load averages تجاوزت400 وتأخرت Docker/read/analysis؛ لا تبدأbuildsمتزامنة أو تغييرات حساسة في هذه الحالة. الحزم النظيفة السابقة محفوظة، لكنها قبل آخرcache/PublicServices؛ لا توزعbuild/Runner.app الحالي لأنه test-target يحويQAdefines. أعدnormalmainبـanonفقط عندتحسنالجهاز، ثم تحقق من خلوه منبياناتQA.
- الاستئناف: تحققنتائج postcheck/analysis والعمليات المحددة، نقطةالاستعادةوالـ91SHA، أكمل حفظbackup/runtimecleanup دونتكرارالمقبول، ثم **دمج الولاء في الفاتورة المختلطة** وبقيةمصفوفةالمشروع. لا تعِدH01/PDFmatrix/WS/fixturesمغلقة. المشروع **غير جاهز بعد للمراجعةالنهائية**؛ loyaltymixed وB2Bbilling/ETAprep وAndroidruntime ورحلات نهائية شاملة مازالت ناقصة/معلقة حسبالمصفوفة.


### قيد الجهاز الأخير — تعليمات استئناف دون إعادة الاختبارات

- NativePOS Flutter **All tests passed** باللغتين؛ مطابقة hash بعده فشلت بمهلة45s مرتين فيDockerقراءة فقط. لا all_passed نهائي لهذا التكامل قبل استكمال postcheck. راجع finish_ios_pos_schema90_postcheck.py، لا run_ios_pos_schema90_stable_scroll.py مجددًا.
- التحليل الأخير لـ3ملفات أُوقف بأمان بعد تعليقه تحتload>400؛ log لم يصل No issues found. التحليل السابق8ملفات نظيف لكنه قبل تقويةمسحcapabilities الأخيرة؛ اختبارات3ملفاتcacheالجديدة نجحت. استأنف analysisالمحدود فقط عند تحسن الجهاز.
- HTTP8112 أُرسل لهSIGTERM بعد التحقق منPID/المسار، لا مزيد منطلباتواجهةfixtureالمغلق. QAStorage stopكانمرسَلًا وانتهىبtimeout، افحص حالته قبلأيإجراء. المحاكيshutdownنجح. لا killعام/مسحمحاكيات/حذفvolumes.
- لا buildجديد91 أُنجز؛ normalWeb/Android89 وiOS90موجودة، normaliOS90launchمقبول. build/Runner.appالأخير testtarget بQAdefines وليسنسخةتوزيع. لا تعدّ nativePOSمالية/Androidruntime/جاهزيةالمشروعنهائية.
- قاعدةLOCAL91 وقاعدةQA47 والنسخالمشفرةمقبولةقبلضغطالجهاز، آخرتغييرالدفاعيDartفقط. لا إنتاج/نشر/مدفوعاتأوتعديلمستحقاتسابقة. تليحفظالاستكمالمهمةالولاءالمختلطالمذكورةأعلىالملف، ثمبقيةمصفوفةالمتطلبات.


## استئناف المطابقة ودمج الولاء — نواة93/49 مقبولة

- الضغطكانمخفوضًاوقتالمطابقة؛ finish_ios_pos_schema90_postcheck.py نجح hashالمحفوظدونإعادةاختبارFlutter. آخرanalysisكشفunused offers_catalog import فقط، أزيلوأعيدتحليل3ملفاتنظيفًا. cleanupRuntimeقرأRunningقبلstopفلميعِدعملًامجهولًا؛ QAStorageمتوقفوالأصلمطابقومشغّل. توثيقnativeالقديمالمعلقهوتاريخي، proofالجديدهوالمرجع.
- M48 `20261116103819_cashier_mixed_loyalty_intent_boundary.sql` private immutable table RLS، public invoker wrappers فقط لموظفكاشيرحيبالفرع، لاanon/service_role، helperخاصغيرقابلللاستدعاءمنالعميل. seals15min لا تمددبالretry؛ واحدلكلdraft/bindingversion؛ locksدليل/ربط/كتالوج/ضرائب وإعادةحسابالخادم، لاchild-suppliedprices؛ يعيدفحصsessionبعدالانتظار. snapshotخاصلايُكشف، publicreceiptUUID/fingerprint/expiryوflagsfalseفقط.
- M49 `20261116105144_cashier_loyalty_seal_unavailable_state.sql` يحولعدمإتاحةالبندإلىstale بدلخطأ22023؛ لايمسحsealولايوفرصلاحية. كلاالمصدرينثابتانبعدتطبيقQA، ثمLOCAL93ذريًا معhashكلالجداولالسابقةوبواباتالصرفfalse. apply_mixed_loyalty_intent_local_app.py لايعاد.
- الأدلة mixed-loyalty-intent-boundary/races/http/security، mixed-loyalty-seal-invalidation، mixed-loyalty-flutter-http-proof. SQLfixturesالأوليةrollbackبكلصفوفها؛ race/HTTP/SDKfixturesجديدةغيرمنشورةمحفوظةومصادرهاموقوفةبلاdelete. لا إعادةفتحoldfixture. أولassertimmutabilityفيtestالتقط55000بينماtriggerيرفعP0001؛ صُححharnessلرسالتهالدقيقةفقطبعدrollback، لاproductfix/تجاوزحماية. خطأاسمملفproofقبلLOCALتوقفقبلأيمعاملة، ثمتصحح.
- `cashier_loyalty_intent.dart`: adapterينتظرنسخةمحفوظةوربطًاصريحًا، nonceواحدعندACKمجهول، coalescing، يرفضأيreceiptيدعيconsent/spend، يلغيعندAuthchangeويرفضالردالمتأخر. RPC whitelistفقطأضيف، لاUIbuttonولاصرف/محفظة/خصمحتىتكتملالمراحل. 4clienttestsنجحت، analysisنظيف؛ LocalHTTPtestDartSupabaseSDKفعلياعتمدloopback54391فقطو3callsseal/retry/getثمAuthchangeمنعnetwork. testيتخطىتلقائيًابلاprivateQAdefines؛ testkernelقديحويJWTQAمؤقتًا، لا توزّعbuild/unit_test_assetsولاQAdefines. الحزمالنظيفةمحفوظةقبلذلك.
- أولQAbackupللمرحلةانتهى90stimeoutتحتضغطالجهاز؛ pg_stat_activityأثبتعدموجودblocked/idle-in-transaction؛ أعيدbackupقراءةفقطبحد180s فنجحوتحققencryptionroundtripقبلDDL. helperصارينسخملفاتQAStorageالمتوقفبـdocker cp إلىarchiveبدلإعادةتشغيله. لاqueryمحتوىأسرار/مستخدمينبالخارج.
- نواقصالولاءالفعلية: المخططالحاليينفذزياراتtypedوليسبرنامجpointsماليًامرنًا؛ ownerloyaltypolicyيحفظeligible_services/offer/rules، ولايوجدownerper-servicepointvalue موثوقأوتسعيرmixed-redemptionكامل. يلزمقواعدمالكصريحةونواةحساب/allocationsتحتسقفالتخفيض، ثمموافقةماليةباللغةالمختارةدونعرضمحفظةبالهاتففقط، حجزمؤقتcommitعندcash/gatewayالموثوق، expiry/release/refund، offlineبدونAuthبأدلةآمنة، notificationsوPDF. لا تربطكلذلكبsealفقطأوتفترضأنالتكاملمكتمل.


## مرحلة M50 — شروط نقاط مستقبلية متصلة بالمالك (محلي94 / QA50)

تم إنشاء `20261116111000_owner_mixed_points_policy_versions.sql`. لا يوجد seed لسياسة مالك في LOCAL، ولا إدخال أو إعادة تفسير لأي رصيد قديم. جميع الجداول خاصة وRLS مفعّل وصلاحيات العملاء ممنوعة، والواجهات العامة invoker وتتحقق من جلسة مالك حية. يحفظ كل تعديل نسخة وشروطًا وسببًا وactor_id وتاريخًا وسجل before/after. مصدر94 المطبق يحافظ على كل الصفوف السابقة داخل معاملة واحدة؛ `owner-points-policy-original-local-apply-proof.json`.

الاختبارات المقبولة: `owner-mixed-points-policy-proof.json` (حفظ/قراءة/نسخ/إعادة محاولة و19 شرطًا مرفوضًا، وكل الصفوف تعود كما كانت بعد rollback)، و`owner-mixed-points-races-proof.json` لاتصالين مستقلين وnonce واحد/تعارض نسخ، و`owner-mixed-points-security-proof.json` للصلاحيات وRLS وcompiler. `owner-mixed-points-widget-tests.log` ثمانية اختبارات ناجحة. `owner-points-final-analysis.log` نظيف لخمس ملفات جديدة/متأثرة.

`OwnerPointsPolicyPanel` متصل بـ`LoyaltyPolicyScreen` من خلال gateway ثابت على الجلسة، مع الحفاظ على المكونات الحالية والتصميم الأزرق. يُعرض بوضوح أن الشروط مستقبلية وغير مفعّلة. لا توجد قيم مالية افتراضية عند غياب السياسة؛ إدخال المالك مطلوب. الحفظ غير المؤكد يثبت نفس الطلب ويوقف تعديل حقوله حتى استعادة النتيجة. اختبارات parent wiring العربية وصلت لكل assertions ثم تعلقت في تنظيف SDK غير مستخدم في fakeAsync؛ لم تتكرر العربية المقبولة. أزيل تنظيف هذا العميل الوهمي من harness فقط، ونجحت الإنجليزية كاملة في `owner-points-wiring-en-final.log`. لا دليل على تسرب موارد في التطبيق الفعلي من ذلك.

المتصفح الحقيقي اختبر الشاشة الحالية، وليس صفحة HTML بديلة: `owner-points-real-browser-proof.json` ولقطتا `work/artifacts/owner-points-policy/ar.png` و`en.png`. بيانات وشروط اختبار معزولة غير منشورة. حفظ نسخة1 مسبقًا بواجهة المالك ثم تعديلها من Flutter إلى2؛ كل الحالات المقبولة موثّقة بـnonce في journals الخاصة. المشاكل الأولى كانت في harness قبل إرسال أي save: النص المجمع في semantics، ومكان مؤشر التمرير خارج الحاوية على الكمبيوتر، وقيمة HTMLinput الفارغة قبل التركيز رغم ظهور القيمة على Flutter. صُححت أدوات التحقق فقط ولم تتكرر عمليات الحفظ المقبولة. بعد رسالةPASS ومطابقة hashes أعادت العملية exit1 دون خطأ مسجل؛ `owner-points-browser-run-status.json` يترك سبب الإغلاق هذا للمراجعة، دون إعادة الحالات. assertions والـjournal اكتملت فعلًا، ولا يُعتبر هذا اعتمادًا للنظام كله.

تنبيه مهلة SQL: استمر تنفيذ M50 الأصلي بعد انتهاء90s لأداة Docker. أول فحص قرأ عدم وجود الجداول بينما المعاملة لم تنتهِ بعد. قبل محاولة جديدة منع فحص الوجود تكرارDDL؛ `confirm_owner_points_late_commit.py` تحقق من صفر سياسات فعلية ومن تطابق كل أجسام الدوال مع المصدر وحفظ حالة `applied_qa_recovered_late_server_commit_tests_pending`. لم تحدث إعادة تطبيق. أول محاولة اختبار توقفت في fingerprint قبل إنشاء أي fixture؛ بعد تحقق commit، نجح الاختبار مرة واحدة. عند انقطاع/مهلة مستقبلية افحص نشاط المعاملة وحالة nonce/المصدر ولا تعتبر قراءة عدم وجود الصف نهائية قبل انتهاء المعاملة.

حُفظت نسخ مشفرة قبل/بعد LOCAL94 وQA50 (DB وStorage وjournals وsession/defines داخل التشفير فقط)، ومفتاح التشفير خارجها. `owner-points-final-qa-backup.log` و`post-owner-points-policy-primary-backup-proof.json`. أغلقت مصادر فرعي المتصفح وأصنافهما فقط، وكل النسخ والتدقيق باقٍ، وخدمة8150 مغلقة؛ لا خدمات إنتاج مسّت.

### المتبقي المرتبط مباشرة بهذه المرحلة

- الشروط المستقبلية ليست برنامج نقاط فعّالًا. اكتساب حقيقي من خدمة مكتملة ومدفوعة، مع snapshot للنسخة الجديدة على المعاملات المستقبلية فقط، لم يوصل بعد.
- لا تزال هناك حاجة لتحديد أساس قيمة النقطة في إعدادات المالك (خفض المستحق الشامل أم وعاء خصم قبل الضريبة) وتوثيق المعالجة الضريبية؛ لا تفترض معدل14% أو تغير ضرائب الفواتير القديمة.
- حساب توزيع الخصم على البنود والكميات المؤهلة، سقوف الجمع في كل عرض وكوبون، الحجز المؤقت والتزامن وانتهاء الحجز، موافقة مستقلة موثوقة، الدفع النقدي/بوابة موثوقة، ثم refund واسترجاع الرصيد وPDF/التقارير، وربط واجهةPOS: **كلها لم تكتمل لهذه النقاط المختلطة**.
- العميل دون تطبيق يبقى بالاسم والهاتف والسيارة دون Auth أو email؛ مسار استحقاقه/موافقته الآمن للصرف المختلط لم يكتمل، ولا يُستبدل ببحث الهاتف أو ربط تلقائي.
- تعدد معدلات الفئات والمضاعفات الزمنية، تحسين عرض سجل الشروط بالكامل، وأي معاينة نهائية مالية، ما زالت ناقصة. لا تنسب نجاح حفظ الشروط إلى نجاح هذه الوظائف.
- بقية النواقص الأصلية في المصفوفة مستمرة: الشركات والفوترة/المديونيات وETA غير مفعّل، رحلاتAI/الأمان والطوارئ الكاملة، الأجهزة والمنصات. المشروع غير جاهز للمراجعة النهائية الشاملة بعد.


## مرحلة M51 — أساس قيمة النقطة الصريح (محلي95 / QA51)

- `20261116120104_owner_points_value_basis_required.sql` يغيّر تحقق الشروط الجديدة فقط ليطلب `point_value_basis`: إما `gross_payable` أو `pre_tax_base`. لا يعيد كتابة نسخ الشروط القديمة، ولا يضع افتراضًا لها. إعادة nonce قديم تسترجع إيصالها الأصلي قبل التحقق من شروط جديدة. لا تفعيل اكتساب/صرف أو تغيير ضريبة أو سعر فاتورة قائمة.
- اختبار `owner-value-basis-compat-proof.json` نجح: الاختياران الصريحان، رفض الغائب/null/غير المعروف/النوع الرقمي، ثبات النسخ السابقة وإيصالات الأوامر، rollback لكل بيانات الاختبار، وcompiler للدالة المعدلة. كان فشل harness الأول بسبب متغير محلي اسمه rules يلتبس بالعمود؛ أزيل من test فقط، ولا تعديل للمصدر المطبق.
- `OwnerPointsPolicyPanel` يعرض اختيارًا بلا قيمة افتراضية، ويمنع حفظ نسخة جديدة حتى يختاره المالك. `owner-points-explicit-basis-widget-tests.log`:10 اختبارات ناجحة (AR/EN على390/1024/1440، فقد استجابة، تبديل حساب، ورفض حفظ شروط قديمة قبل اختيار صريح). أُعيدت هذه الاختبارات بسبب تغيير فعلي في النموذج؛ لم تُعد اختبارات الفواتير أو الرواتب أو WS غير المتأثرة.
- `owner-basis-real-browser-proof.json`: نجاح Flutter داخل شاشة الولاء الحالية للمالك، AR390 اختار تخفيض المستحق الشامل وEN1440 اختار الخصم قبل الضريبة، وحُفظت نسختان فعليتان مع بقاء النسخة الأولى دون تغيير. الفواتير/المدفوعات/المخزون/أرصدة الولاء hashes مطابقة، وبوابات الاكتساب والصرف false. انتهى runner الجديد0؛ الملاحظة القديمة عنexit1 بعد PASS في M50 لا تخص هذا الاختبار الجديد المقبول.
- `owner-value-basis-original-local-apply-proof.json` يثبت LOCAL95 وكل الصفوف السابقة وACL بقيت كما هي. `owner-value-basis-final-analysis.log` نظيف. لا سياسة مالك مفترضة/seed في LOCAL. البرنامج مستقبلي فقط ولا يساوي رصيد الزيارات أو legacy.
- كل مصادر الحالات الثلاث الجديدة (توافق قديم + حالتا متصفح) أغلقت دون حذف، والنسخ والطلبات والتدقيق محفوظة. `owner-basis-browser-cleanup-proof.json` و`owner-value-basis-runtime-close-proof.json`:8150 مغلق بعد النسخة المشفرة. `owner-value-basis-final-qa-backup.log` يشمل DB/Storage وجميع private journals/sessions و51 مصدرًا، و`post-owner-value-basis-primary-backup-proof.json` بعد LOCAL95. المفتاح خارج النسخ.

### نقطة الاستكمال بعد ضغط الجهاز

عاد load إلى180/52/22 في16:21 بتوقيت الجهاز، وتأخرت حتى قراءات الملفات. لم تبدأ مرحلة مالية جديدة بعد اكتمال M51. جميع المهام الجديدة الحالية مغلقة، ولا توجد عملية تطبيق M51 معلقة؛ المصادر95 مطبقة ومثبتة، وQA51 مغلق الاختبارات.

أول متابعة: افحص الضغط ونقطة الاستعادة ومطابقة ملفاتها فقط، ثم ابدأ **حساب خصم النقاط للبنود المؤهلة** من quote الخادم ونسخة سياسة المالك وأساس القيمة والسقوف، دون أسعار عميل أو خلط الزيارات بالنقاط. بعد قبول الحساب: مقترح مالي بموافقة آمنة محددة للمسودة/العميل/السيارة/البنود/التكلفة، ثم reservation ذري والـcommit عند تحصيل موثوق، والفك والإلغاء والاسترداد وPDF/التقارير. يجب أن يبقى أساس عمولة العامل قبل الخصم مع استبعاد الضريبة، وألا تغيّر خصومات الولاء مستحقات قديمة أو تُلغي خدمة مكتملة.

لا تعِد bootstrap أوseed أوscripts المعاملات ذات journals مقبولة، ولا تعِد متصفح المالك المقبول أو iPhone read-only أو H01/PDF/WS. عند timeout مستقبلًا افحص المعاملة ذات application_name وحالة اكتمالها وأجسام الدوال قبل أي إعادة إرسال؛ قراءة عدم وجود جدول بينما المعاملة ما زالت حية ليست دليل rollback نهائيًا. لا تفعّل الصرف العام، ولا Paymob/ETA أو النشر أو الإنتاج. جميع الحزم91 سابقة لواجهة شروط النقاط الجديدة؛ لا تدّع أنها تحتويها أو أن Android runtime معتمد. لا توزّع ملفات test/QA compiled assets التي قد تحتويdefines مؤقتة.

المشروع **غير جاهز بعد للمراجعة النهائية**. الوظائف المالية المختلطة، وتعدد معدلات الفئات والمضاعفات، ومسارات العميل دون التطبيق، وبقية الشركات/المديونيات/ETA وAI/الطوارئ والاختبارات الشاملة والأجهزة تبقى حسب المصفوفة. الحفظ ليس إعلان اكتمال هذه الوظائف.


## أحدث عمل — حساب خصم الولاء

فحص الضغط تحسن. أُضيف مصدر غير مطبق 20261116124742_mixed_loyalty_discount_arithmetic.sql، دالة داخلية فقط بلا صلاحيات عميل، توزع الخصم على البنود المؤهلة وتحافظ على أساس العمولة وتعيد توزيع السنتات القابلة للاسترداد. نجح اختبار حسابي واحد في معاملة QA تم rollback لها. لا يعني قبول النواة بالكامل: يلزم حالات الحواف والسقوف والتقريب والتحقق من المدخلات، ثم ربط quote الخادم والسياسة قبل أي تطبيق. لا تطبق هذه migration الآن. الحجز/الموافقة/التحصيل/الاسترداد لم تنفذ بعد.


## تحديث اختبار الخصم

نجحت حالات الأساسين gross/pre-tax، وحد المبلغ والنسبة وحد الفاتورة وحدود النقاط، والتكرار. أُصلح taxable/non_taxable aggregate. لم يُطبق المصدر52 حتى الآن. الاختبارات rollback فقط؛ لا يثبت ذلك اكتمال كل الحواف. يلزم التحقق من الاسترداد الجزئي وتقريب السنتات على أعداد كبيرة، وتكامل المصدر canonical والحدود الجامعة للخصومات السابقة. لا توجد محفظة reward_points_v1 قابلة للصرف بعد؛ لا تستعمل legacy أو canonical visits بدلًا منها.


## اختبار80

نجح discount-property-proof.json:80 حالة تشمل مبالغ كبيرة، والأساسين، وتجميع استرداد الخدمة على3 دفعات والمنتج على100 دفعة. أُصلح إدراج خصم الولاء ضمن item_discount_exact كي لا يصبح discount_exact في الاسترداد null. المصدر52 غير مطبق بعد. ما زالت حدود البيانات غير الصالحة بحاجة لتدقيق، ولا يوجد حجز أو موافقة أو صرف جديد.


## المسودات المتعددة — مرحلة أولى

أضيف reader آمن paginated باسم list_cashier_open_drafts، own-cashier/branch فقط، مطبق محليًا96. شاشة CashierOpenDraftsScreen متصلة بالكاشير، وinitialDraftId لاستعادة المعرف المحدد بدل آخر مسودة. حفظ المسودة الحالية قبل الانتقال/إنشاء أخرى يمنع فقد التعديلات. نجحت اختبارات اللغة، وخمس مسودات بخمسة عملاء حضوريين وسيارات متوازية، دون Auth/email. لم يختبر التحصيل والطباعة لخمس عملاء ولم تكتمل حالات الإغلاق والإلغاء أو الهاتف أو الولاء المختلط؛ لا تعتبر الميزة مكتملة. لا تعِد scripts المقبولة.
## استكمال 17 نوفمبر 2026 — إثبات اكتساب فعلي، بوابة الفاتورة، وإدارة الحملات

### الولاء: ما ثبت وما يمنع الإكمال

- **نجح اكتساب مكافأة إيجابي حقيقي داخل نسخة QA المعزولة**: عميل Auth جديد عبر مسار الحجز الرسمي، سيارة وحجز، استلام وتنفيذ العمل ثم تحصيل نقدي اختباري عبر وظائف النظام، وبعدها سجل pg_cron الفعلي استهلاك أحداث الـoutbox واكتساب زيارة واحدة وإنشاء lot مستحق. لم تُكتب نقاط/مكافأة يدويًا. الإثبات وحالة التشغيل الخاصان: `/Users/user/Documents/Codex/2026-11-12/v/work/runtime/auth-visit-positive-state.private.json` (0600؛ لا تعرض معرفاته). النسخة السابقة لم تُمس.
- فُحصت قواعد الحجز والفرع وربط الحساب ووقت تنفيذ الحجز والمجدول؛ لم يكن سبب الفشل نقص زيارة أو رصيد: السبب السابق كان عدم وجود مصدر Auth مستحق ومهمة pg_cron غير مثبتة بالنسخة، وقد تم إنشاء رحلة QA صحيحة وحصل الاكتساب مرة واحدة.
- **لم ينجح ولم يكتمل صرف POS للعميل المستحق**. بعد ثبوت الـlot ظهرت بوابة سلامة الفاتورة: كل عناصر الخدمة/المنتج في فرع QA المختار تفتقر لتصنيف ضريبي راجعه المالك؛ `quote_cashier_cart` لا يصدر عرض سعر ضريبيًا بلا تصنيف معتمد. لم نخترع تصنيفًا أو موافقة ضريبية. كما أن تفعيل runtime لصرف Auth داخل الفاتورة المختلطة ما زال مغلقًا ولا يوجد مسار تفعيل مالك عام معتمد.
- أُصلحت **مصدرًا فقط** مسودة `supabase/migrations/20261117091336_auth_visit_mixed_invoice_bridge.sql` حتى لا تستعير قناة Walk-in غير المتصلة بحساب Auth. اختبار Flutter المحدد `Auth visit redemption never borrows an offline channel` نجح. الترحيل غير مطبق على التطبيق أو الإنتاج؛ تطبيق DDL السابق داخل QA rollback أعاد بصمات الصفوف كما كانت. لا إصدار/تحصيل/استرداد لمكافأة Auth بعد، ولا تكرار لإثبات الاكتساب الناجح.
- المطلوب لاستكمال E2E: مراجعة المالك/المحاسب لتصنيفات الضرائب الصحيحة لعناصر **QA** مع أساس موثق، ومسار مالك صريح لتفعيل صرف QA مع إبقاء الإنتاج مقفولًا. بعدها فقط يعاد التسعير، والموافقة الشفهية، والحجز الذري، والفاتورة المختلطة، التحصيل التجريبي، تحديث الرصيد، الإلغاء والاسترداد الجزئي/الكامل ومنع إعادة الاستخدام. لا تستخدم إقرارًا قانونيًا مفترضًا لتجاوز هذه البوابة.
- إعداد cron المحلي أُعيد كما كان؛ لا تُبدّل إعداد PostgreSQL العام مرة أخرى. ملف حالة QA الخاص خارج المستودع بصلاحية 0600. لا تغييرات على قواعد الإنتاج أو إرسال/دفع حقيقي.

### إشعارات العملاء: واجهة إدارة المالك

- أُضيفت شاشة Flutter `lib/owner_notifications.dart` وربطها بمدخل المالك في `lib/main.dart`. يمكن حفظ مسودة أو جدولة حملة، اختيار شريحة العملاء، نص عربي/إنجليزي، رابط داخلي آمن للعروض/الحجز، وربط عرض منشور من الكتالوج، معاينة، إيقاف مؤقت أو إلغاء جدولة، ومشاهدة سجل التشغيل. الـRLS في قاعدة البيانات يظل مصدر الصلاحية؛ الواجهة لا تستدعي مرسل Push ولا ترسل فورًا.
- أُصلح تجاوز القوائم المنسدلة على عرض الهاتف، وعزلت ملكية الجلسة في Gateway الاختبار. الاختبارات المستهدفة `flutter test test/owner_notifications_test.dart`: **6 ناجحة**، عربي/إنجليزي بعرض 390/1440، حفظ/جدولة وربط العرض، منع جدولة عرض غير منشور، ورفض روابط خارج النطاق. `flutter analyze lib/owner_notifications.dart test/owner_notifications_test.dart`: نظيف. اختبار حارس قناة Auth السابق نجح أيضًا.
- الشاشة لم تُختبر بعد عبر متصفح HTTP متصل بخادم QA حقيقي. لا رفع/ضغط صورة إلى Storage حتى الآن (الحقل يقبل HTTPS فقط)، ولا روابط عميقة لخدمات منفردة؛ schema والراوتر الحاليان يقبلان العروض والحجز فقط. سجل الحملات الذي يعرضه المتصفح محليًا/بعد النشر يعتمد RLS والجداول الموجودة.
- FCM/Edge dispatcher وبوابة الإرسال موجودان في المصدر، لكن الإرسال مغلق افتراضيًا؛ لا أسرار Firebase، أو نشر Edge/Cron/Vault، أو اختبار جهاز فعلي/Push حي. لا تعتبر استقبال Android/iOS مثبتًا.

### Sabiha AI والمتابعة

- مساعد المالك المجاني موصول في `OwnerBusinessInsightsScreen` ويستعمل Edge `owner-evidence-advisor` دون عميل نموذج/مزود مدفوع، مع بيانات أدلة محدودة، citations، وحدود واضحة للربح/التوقعات. اختبارات المساعد الموجودة لم تُعد لأنها لم تتغير. هذه مراجعة مصدر فقط وليست شهادة تغطية لكل التحليلات التسعة أو تشغيل Edge في بيئة خارجية.
- لا تُعلن اكتمال الولاء أو Push. أول عمل مستقل بعد تسجيل هذه الحالة: اختبار حملة المالك عبر متصفح/HTTP QA مع RLS وأرشفة runs، ثم استكمال image upload بوسيط Storage محدود ومراجع، وتدقيق أحداث مركز الإشعارات التلقائية، ومراجعة AI حسب مصفوفة المشروع. عد إلى E2E الولاء عندما تتوفر مراجعة ضريبية صحيحة لـQA ومسار تفعيل QA معزول. راجع متطلبات الاعتماد الخارجية في الأقسام التاريخية أدناه.
- لا اختبار/بناء أو خادم محلي جديد نشط عند حفظ هذا القسم. جميع تغييرات Git غير الملتزم بها محفوظة كما هي؛ لا commit/push/reset/stash/deploy. نقطة الاستعادة: `work/checkpoints/loyalty-notifications-20261117T104949Z/`، ومؤشرها `work/runtime/latest-loyalty-notifications-checkpoint.txt`؛ تحقق SHA-256 ناجح. ملفات حالة QA الخاصة مستبعدة من الحزمة، وتبقى في ملفها الخارجي بصلاحية 0600.

## متابعة 17 نوفمبر 2026 — الورديات والتقارير

- تمت مراجعة `lib/cashier_shifts.dart` و`lib/shift_pdf.dart` ومصادر التقارير الحالية. الموجود هو إغلاق وردية الكاشير: يسجل النقد الفعلي والفرق والسبب، ويقفل الكتابة في انتظار اعتماد المالك، ثم يسجل اعتماد المالك وسجل التدقيق؛ كما يوجد ملخص وPDF. **لم أجد إغلاقًا منفصلًا ليوم العمل** أو قيدًا يوميًا غير قابل للتعديل، لذلك لا أعتبر متطلب تقفيل اليوم مكتملًا.
- شاشة الورديات كانت تعرض تسميات عربية ثابتة ورموز الحالات التقنية. أصبحت تسميات الشاشة ورسائلها ثنائية اللغة، وتظهر الحالات `open/awaiting_approval/closed` بالعربية والإنجليزية، وأصبح PDF يعرض الحالة بلغة مقروءة بدل الكود الداخلي. ملفا `lib/cashier_shifts.dart` و`lib/shift_pdf.dart` فقط تغيرا في التطبيق.
- اختبار جديد `test/cashier_shift_localization_test.dart`: ناجح لحالات الوردية الثلاث بالعربية والإنجليزية والحالة غير المعروفة. `flutter analyze lib/cashier_shifts.dart lib/shift_pdf.dart test/cashier_shift_localization_test.dart`: نظيف. لم تُكرر اختبارات التقارير أو الورديات السابقة لأنها لم تتغير وظيفيًا.
- في المراجعة الأولية لتقارير المالك، كانت تدعم فترة مخصصة حتى 366 يومًا بتوقيت القاهرة، والمبيعات بالساعات، وقيمة الفواتير والخصومات والضرائب/الرسوم حيث تتوفر، والمرتجعات والتحصيلات والعمولات والمصروفات وفق الصلاحية، مع PDF. لا تعرض `actual_profit` عندما تكون لقطات التكلفة والرواتب غير مكتملة؛ يجب إبقاء هذه القيمة غير متاحة بدل احتسابها كتخمين. عندها لم تكن مقارنة الفترات موجودة؛ أضيفت لاحقًا في القسم التالي. لا يزال تقفيل اليوم المستقل غير منفذ.
- لم يتوفر خادم Supabase محلي أو CLI/قاعدة QA في هذه الجلسة، لذلك لا يمكن تأكيد إغلاق الوردية أو اعتماد المالك أو سلامة RLS/HTTP على DB جديد. لم تُطبق migrations ولم تتغير بيانات الإنتاج.
- تحقق قراءةً فقط من اتصال Supabase المتاح: يوجد مشروع نشط واحد باسم `sabiha hub` ولا توجد له فروع تطوير؛ لم أقرأ صفوف بياناته أو أغيّر إعداداته. إنشاء فرع جديد قد يضيف تكلفة، لذلك لم أُنشئه دون موافقة. بيئة `deno` غير موجودة محليًا، لذا لم أشغّل اختبارات Edge للموزّع؛ لا Push فعلي.
- الأولوية التالية: استكمال تحقق الولاء عند توفير تصنيفات ضريبية موثقة لعناصر QA ومسار تفعيل QA معزول؛ بالتوازي، اختبار شاشة حملات المالك عبر HTTP/متصفح QA، ثم إكمال رفع صور الإشعارات إلى Storage بصلاحيات خاصة، واختبار مركز الإشعارات التلقائية. بعد ذلك تصميم/تنفيذ إغلاق يوم مستقل ومقارنة الفترات ضمن معاملة DB معزولة، ثم اختبارات المتصفح والأجهزة المتاحة. FCM الحقيقي والاختبار على أجهزة Android/iOS يبقيان معطلين حتى توفير الأسرار والأجهزة والموافقة.
- نقطة الاستعادة السابقة محفوظة كما هي: `work/checkpoints/loyalty-notifications-20261117T104949Z/`. نقطة الاستعادة الأحدث لهذه الإضافة: `work/checkpoints/shift-localization-20261117T114209Z/`، مؤشرها `work/runtime/latest-project-checkpoint.txt`؛ تحققت جميع بصمات SHA-256. لا secrets أو حالة QA الخاصة ضمن الحزمة. لم أنفذ commit أو push أو نشرًا.

## متابعة 17 نوفمبر 2026 — مقارنة التقارير وPDF

- أضيفت للمالك مقارنة اختيارية للفترة المعروضة مع فترة سابقة مساوية لها في عدد الأيام، مع بقاء الفرع والموظف والخدمة ووسيلة الدفع والبحث نفسها. تستخدم طلب القراءة الموجود `get_admin_console` فقط ولا تعدل قيودًا مالية. تعرض صافي الفواتير والخصومات والمرتجعات والمصروفات والربح، وتوضح النسبة فقط عندما تكون المقارنة قابلة للقسمة؛ فترة الأساس صفر لا تنتج نسبة مختلقة.
- أضيفت المقارنة إلى PDF عند التصدير بعد طلبها، مع أسماء عربية/إنجليزية. تكلفة المصروفات تُجمع من عناصر المصروفات الفعلية التي أعادها الخادم؛ إذا كانت قائمة المصروفات غائبة أو بياناتها ناقصة فتبقى القيمة غير مسجلة. الربح يبقى غير متاح عندما يعيد الخادم `actual_profit=null` بسبب نقص تكاليف المنتجات/الرواتب، ولا يُحتسب من الإيرادات وحدها. في 17 نوفمبر أُضيفت أيضًا ورقة Excel مستقلة للمقارنة الثنائية اللغة وتحافظ على القيم الرقمية كأرقام.
- تحقق العرض بـWidget test على شاشة إنجليزية عريضة وبشاشة عربية 390px، واستُخدمت استجابات HTTP محلية وهمية للاختبار فقط، لا بيانات إنتاج. اختبارات المقارنة الحسابية وPDF نجحت، واختبار ترجمة حالات الورديات نجح. آخر `flutter analyze` للملفات المتأثرة نظيف.
- لا يزال **تقفيل يوم العمل المعتمد غير موجود**؛ الموجود إغلاق كل وردية على حدة واعتماد المالك. يلزم snapshot يومي غير قابل للتحرير مع approval/audit وإعادة اختبار DB QA قبل اعتباره منفذًا. التقارير الحالية توفر نطاق تاريخ حتى 366 يومًا ومبيعات بالساعة.
- نواقص/قيود مستمرة: صرف مكافأة الولاء لم يثبت من البداية للنهاية لأن أصناف QA بلا تصنيف ضريبي موثق ومسار التفعيل معزول غير متاح؛ واجهة الحملات لا ترفع صورًا إلى Storage؛ تشغيل Edge/FCM واختبار أجهزة غير متاحين، وDeno غير مثبت. فحص Supabase للقراءة وجد مشروعًا نشطًا واحدًا ولا فروع تطوير؛ لم أقرأ بياناته أو أغيّره ولم أنشئ فرعًا مدفوعًا.
- بيان الساعات الحالي يعرض المبالغ والفواتير المستردة حسب ساعة الإصدار ولا يعرض عدد السيارات/الزيارات لكل ساعة؛ لا يجوز اعتبار عدد الفواتير عدد السيارات لأن الفاتورة قد تشمل منتجات/خدمات أو أكثر من سيارة. يحتاج هذا المؤشر إلى ربط خادمي موثوق بين الفاتورة والزيارة/السيارة، ثم migration واختبار QA.
- أضيفت اختصارات فترات «هذا الأسبوع/هذا الشهر/هذه السنة» بالإضافة إلى اليوم/أمس والفترة المخصصة، وتُبنى بداياتها من `today_cairo` الذي يرجعه الخادم. الاختبار الموضح لاحقًا يثبت تواريخ النطاق لليوم 2026-11-17 محليًا فقط.
- الخطوة التالية: عند توفير بيئة QA منفصلة وتوثيق التصنيف الضريبي من المالك/المحاسب، إكمال صرف مكافأة عميل مستحق واستردادها. بالتوازي تظل شاشة HTTP campaign وStorage وPush بحاجة QA/أسرار/جهاز؛ يمكن بعد ذلك تصميم إغلاق اليوم المستقل واختباره في DB معزولة. لا تنشر أو تفعّل الصرف أو الدفع الإلكتروني أو Push الحقيقي.
- نقطة الاستعادة الأحدث الحالية: `work/checkpoints/reports-shift-arabic-20261117T115208Z/` ومؤشرها `work/runtime/latest-project-checkpoint.txt`؛ بصمات SHA-256 متحققة. لم ألتزم التغييرات أو أرفعها.

## استكمال 17 نوفمبر 2026 — ورقة مقارنة Excel

- استُكملت النقطة المتبقية من التقرير: عند وجود مقارنة سابقة في لقطة التقرير، يُضيف `buildSalesReportWorkbook` ورقة `Period comparison` ثنائية اللغة تعرض الحالية والسابقة والتغير ونسبته، وتحافظ على الأرقام كقيم رقمية وعلى الربح/المصروفات المجهولة كقيم نصية غير مسجلة. لا يظهر تبويب فارغ عندما لا توجد مقارنة.
- اختبار جديد `flutter test test/report_exports_test.dart --plain-name 'Excel includes comparable period totals in a separate bilingual sheet'` نجح، وتحقق من اسم الورقة، النصين العربي والإنجليزي، التغير الرقمي، والإبقاء على الربح المجهول غير مسجل. `flutter analyze` للملفات المتأثرة نظيف.
- لم تتغير حسابات قاعدة البيانات. ما زال عد السيارات حسب الساعة وتقفيل يوم العمل محتاجين مصدر بيانات وتصميم DB واختبار QA. إصدار الولاء والإشعارات الحقيقية لم يُشغلا.
- اختبار `flutter test test/admin_console_test.dart --plain-name 'owner sales reports provide day, week, month and year ranges'` نجح للنطاقات الأسبوعية والشهرية والسنوية. لم يتصل الاختبار بـSupabase أو بيانات مبيعات فعلية.
- آخر `flutter analyze` للملفات المحاسبية/المتأثرة (8 ملفات) نظيف. الاختبارات المستهدفة الناجحة في هذه الجلسة: ورقة Excel للمقارنة، نطاقات التقارير الأسبوع/الشهر/السنة، وعناصر المقارنة/الـPDF وتسميات الوردية من المرحلة السابقة. لم تُشغّل المجموعة الكاملة.
- تقفيل اليوم المعتمد، عدد السيارات حسب ساعة التنفيذ، QA POS لصرف مكافأة العميل المستحق، Storage upload للحملة، HTTP/RLS على خادم QA، وPush على الأجهزة ما زالت غير مكتملة. عائق QA الحالي موثق في الأعلى: لا توجد فروع QA في مشروع Supabase المتاح، ولا تصنيفات ضريبية مراجعة لعناصر QA. لا تنشئ فرعًا قد يسبب تكلفة ولا تطبق أي تغيير على المشروع النشط دون موافقة.
- نقطة الاستعادة الحالية لهذه المتابعة: `work/checkpoints/reports-period-shortcuts-20261117T120008Z/`؛ ملفات المصدر والتسليم والحالة محفوظة، ولا أسرار/بيانات خاصة بداخلها. المؤشر `work/runtime/latest-project-checkpoint.txt`. لم يحدث commit أو push أو نشر أو تعديل بيانات قاعدة الإنتاج.


## متابعة استئناف التقارير — 20261117T120601Z

- راجعت حالة المصدر والتسليم من مجلد المشروع الصحيح. آخر التعديلات السابقة ما زالت موجودة: مقارنة الفترات في ورقة Excel مستقلة، واختصارات اليوم/الأسبوع/الشهر/السنة. الاختبارات المستهدفة والتحليل مسجلة ناجحة في القسم السابق؛ لم أكررها لأن الكود لم يتغير.
- راجعت مسار تقرير الساعة ومخطط التقرير الخادمي: التجميع المالي حسب ساعة القاهرة موجود، لكن التقرير لا يوفر عدد السيارات حسب ساعة الزيارة ولا تفاصيل ساعة قابلة لربط دقيق وآمن بالسيارة. لا أساوي بين الفواتير والسيارات، لأن الفاتورة قد تحتوي خدمات/منتجات متعددة. يلزم توسيع الخادم مع مصدر زيارة وسيارة موثوق واختبار QA.
- لا تزال وردية الكاشير مدعومة بالإغلاق ومراجعة المالك، لكن إغلاق يوم العمل المستقل غير موجود. لا أضيف ترحيلًا ماليًا لهذا الجزء دون قاعدة QA منفصلة قابلة للاختبار. أدوات Supabase CLI وPostgreSQL وDeno غير متاحة محليًا في هذه الجلسة، والمشروع المتصل النشط ليس بيئة اختبار؛ لن أعدّل بياناته أو مخططه.
- الولاء: إثبات اكتساب QA السابق موجود، لكن اختبار الصرف الإيجابي داخل الفاتورة لم ينجح بعد. عناصر QA تفتقر لتصنيف ضريبي راجعه المالك/المحاسب، ولا يوجد تفعيل QA صريح للصرف. لا احتساب أو تعديل تصنيف من عندي.
- الإشعارات: واجهات إدارة الحملات والمركز موجودة بالحدود الموثقة أعلاه، لكن لا يوجد إثبات HTTP/RLS على QA أو رفع صور Storage أو اختبار FCM/APNs على جهاز. الإرسال الحقيقي باقٍ مغلقًا.
- لم تُعد الاختبارات الناجحة ولم تتغير ملفات التطبيق في هذه المتابعة؛ حُفظت حالة المصدر الحالية وملفات التقارير والاختبارات المرتبطة داخل نقطة الاستعادة المشار إليها بمؤشر latest-project-checkpoint.txt. لا commit/push/reset/stash، ولا نشر أو تعديل إنتاج.

### الخطوة التالية عند الاستئناف
توفير/اختيار بيئة Supabase QA مستقلة لا تفرض تكلفة غير معتمدة، ثم تنفيذ واختبار إغلاق يوم العمل وتفاصيل المبيعات بالساعة وعد السيارات من مصدر الزيارة، وبعدها إزالة عائق تصنيف عناصر QA واختبار صرف الولاء الإيجابي. إلى أن تتوفر بيئة QA وتصنيف موثق، يمكن استكمال مراجعة Flutter المحلية للإشعارات دون تفعيل إرسال خارجي، لكن لا تُعلن هذه التكاملات مكتملة.

## فحص جاهزية QA المحلي — 20261117T121050Z

- فُحصت بيئة الجهاز: لا توجد Supabase CLI أو Docker/OrbStack/Podman أو PostgreSQL CLI/Server أو Deno، ولا توجد عمليات محلية لـSupabase/PostgreSQL/Flutter قيد التشغيل. يوجد مجلد migrations وإعداد supabase/config.toml، لكنه يحدد خيارات verify_jwt لوظائف Edge ولا يشغّل أو يعرّف مكدس Supabase المحلي. لم أكرر محاولة التشغيل السابقة؛ غياب CLI ومحرك الحاويات مانع مباشر.
- القراءة من Supabase MCP أظهرت مشروعًا واحدًا نشطًا بلا فروع تطوير. اقتصر الفحص على بيانات تعريف المشروع والفروع؛ لم تُقرأ صفوف التطبيق ولم ينفذ SQL أو تغيير مخطط. لم أنشئ فرعًا، لأن إنشاءه قد يفرض تكلفة ويتطلب تأكيدًا صريحًا للتكلفة.
- ملفات تهيئة Firebase المحلية google-services.json وGoogleService-Info.plist وlib/firebase_options.dart غير موجودة. لذلك لا يمكن إثبات إعداد FCM للأجهزة. كذلك لا يوجد وسيط Storage خاص بحملات الإشعارات في schema المحلي الحالي؛ إضافة/اختبار bucket وسياسات وصول يحتاج CLI وقاعدة QA. لا يوجد إرسال Push فعلي.
- لا كود مالي أو ولاء جديد في هذا الفحص؛ لم أكرر اختبارات التقارير الناجحة. التقارير الحالية واختباراتها السابقة كما في القسم أعلاه. لم يتغير الإنتاج ولم يتم نشر شيء.
- المحفوظ الحالي يضم ملفات نقطة التقارير السابقة مع سجل فحص البيئة وهذا التسليم؛ SHA-256 متحقق، والـGit HEAD لم يتغير. لا commit أو reset أو stash أو push.

### المطلوب لرفع العوائق
1. تثبيت وتشغيل Docker engine وSupabase CLI محليًا، أو توفير بيئة Supabase QA منفصلة مع تأكيد أي تكلفة إنشاء فرع قبل إنشائه.
2. توفير إعدادات Firebase المناسبة لـAndroid/iOS، ومفاتيح/حساب خدمة الإرسال على الخادم فقط، مع جهاز فعلي أو محاكي صالح للاختبار دون إرسال فعلي للعملاء.
3. اعتماد تصنيف ضريبي لعناصر QA من المالك/المحاسب، ومسار تفعيل صرف QA معزول قبل اختبار الولاء.


## تجهيز Staging خاص للويب — 20261117T121926Z

- المراجعة أثبتت أن التطبيق هو Flutter Web ولا يوجد Streamlit entrypoint؛ Community Cloud ليس استضافة مطابقة لهذا التطبيق. طريقة الاستضافة المقترحة بعد تحقق الشروط: Cloudflare Pages للملفات الثابتة مع Cloudflare Access مفعّل قبل مشاركة أي رابط. وثائق Cloudflare تقول إن معاينات Pages عامة افتراضيًا، وتوضح إعداد Access للمعاينات ولـ`*.pages.dev` كلٌ على حدة؛ لذلك لا نعتبر أي رابط خاصًا حتى التحقق من المنع دون تسجيل الدخول. Streamlit Community Cloud مجاني ويتيح تطبيقًا خاصًا، لكنه مخصص لتطبيق Streamlit ويقيد مساحة العمل بتطبيق خاص واحد.
- أضيفت حماية بناء Staging اختيارية ومغلقة افتراضيًا إلى `lib/app_config.dart`. الوضع المحلي يظل محصورًا بـlocalhost، وStaging يحتاج opt-in صريحًا وعنوان Supabase HTTPS على نطاق Supabase ومفتاح عميل publishable/anon صالحًا فقط.
- أضيفت `tools/staging_web_guard.py` و`tools/build_staging_web.sh`: يطلبان عنواني QA والإنتاج، ويرفضان تطابق المشروع أو عنوانًا غير آمن أو service-role/secret key، ولا يمرران عنوان الإنتاج إلى Flutter. ملف defines المؤقت بصلاحية 0600 ويُحذف بعد البناء. المخرج المحدد هو `build/staging_web`، والسكريبت لا يرفع ولا ينشر.
- أضيفت `docs/STAGING.md` لتوثيق طريقة الاستضافة وحواجز Access والاختبارات قبل مشاركة الرابط. ملفات Firebase الخاصة بالمنصتين غائبة، وبيئة QA غير متاحة كما هو موضح في الفحص السابق. مجلد `build/web` الموجود أقدم من ملفات المصدر الحالية ولا يُستخدم للنشر. لا توجد Cloudflare credentials في بيئة العملية.
- نجح اختبار Flutter الجديد للحماية من الاتصال البعيد دون opt-in ولرفض URL غير صالح ومفتاح الخدمة، ونجح اختبار regression للوضع المحلي. اختبارات Python للحارس: 5 ناجحة، واختبار Bash syntax ناجح، وغياب إعدادات QA يفشل قبل بدء البناء. `flutter analyze lib/app_config.dart test/local_configuration_test.dart` نظيف، و`git diff --check` نظيف. لم يُشغل build كامل لأن بيانات QA غير متوفرة؛ لم يُنشر شيء ولم يُختبر الموقع على الأجهزة أو المتصفح المتصل بقاعدة QA.
- لا تزال التقفيلات اليومية والعد الموثوق للسيارات وصرف الولاء الحقيقي/QA وإشعارات Push معلقة على بيئة QA والتصنيف الضريبي وإعداد Firebase/Storage. لم تُقرأ بيانات المشروع النشط ولم يُعدل مخططه.

### الخطوة التالية
توفير قاعدة QA مستقلة وتهيئة الوصول الخاص إلى Cloudflare Pages/Access، ثم تشغيل `tools/build_staging_web.sh` بإعدادات QA فقط، وفحص دخول غير المصرح وRLS قبل مشاركة الرابط. لا تستخدم `build/web` الحالي. بعد تحقق عزل النشر، ارجع إلى تقفيل اليوم وتقارير الزيارات والولاء؛ اختبارات الهاتف الحقيقية تنتظر إعدادات Firebase والأجهزة.


## تحقق بناء Flutter Web لـStaging — 20261117T122546Z

- بعد نقطة `staging-web-guard-20261117T121926Z` نُفّذ Flutter Web release build محليًا باستخدام إعدادات تعريفية اصطناعية بعنوان QA غير قابل للتوجيه ومفتاح publishable وهمي؛ العنوان الإنتاجي الاختباري كان منفصلًا ولم يُمرر إلى Flutter. البناء اكتمل بنجاح. وُضع المخرج في TemporaryDirectory ثم أزيل تلقائيًا. لا يُستخدم هذا المخرج للنشر ولا يختبر اتصال Supabase أو تسجيل الدخول أو RLS.
- نجاح الإعدادات: Flutter staging guard، رفض الخدمة، الوضع المحلي، Python staging guard خمس حالات، Bash syntax، منع البناء عند غياب المتغيرات، Flutter analysis للملفين، وgit diff --check. الاختبارات السابقة الناجحة للتقارير بقيت دون إعادة.
- Supabase MCP أكد المؤسسة على الخطة المجانية، ومشروعًا واحدًا نشطًا بلا فروع. لم ينشأ مورد ولم تُقرأ بيانات تطبيق أو يُطبق SQL. عرض تكلفة المشروع لم يُطلب بعد؛ طلبتُ من المستخدم تأكيد استخدام المؤسسة لعرض سعر غير ملزم فقط. لا إنشاء قبل موافقة صريحة على أي قيمة غير صفرية.
- بناء Staging الحقيقي واختبار تسجيل دخول المالك والكاشير والعميل لم ينجزا لأن QA URL/key غير موجودين. لا Cloudflare token/account credentials، ولا Access policy مهيأة. لم يجر نشر Cloudflare، ولم يتغير `sabiha-auto.streamlit.app`.
- تبقى إغلاقات اليوم والسيارات في الساعة وصرف الولاء الإيجابي/الاسترداد واختبار Storage/FCM الحقيقي غير مكتملة؛ لا تغييرات بيانات إنتاج أو إرسال أو دفع حقيقي. الدفع الإلكتروني على الإنترنت يبقى غير مفعّل.

### استمرار العمل
لا تغيّر قاعدة نشطة لتجاوز QA. عند وصول تأكيد عرض السعر، اطلبه أولًا؛ إذا كان غير صفرٍ فانتظر موافقة منفصلة قبل إنشاء المورد. بعد وجود QA منفصل، جهّز بيانات اختبار مصطنعة ومسارات RLS، ثم ابنِ Flutter بإعدادات QA واختبر الدخول والأدوار. Cloudflare Access يجب أن يمنع الوصول غير المصرح عبر previews و`pages.dev` قبل رفع أي artifact. بالتوازي استمر محليًا في مراجعة أجزاء Sabiha AI/الإشعارات التي لا تعتمد على خدمة خارجية، مع عدم تكرار اختبارات مثبت نجاحها.


## مشروع QA مجاني وتنظيف واجهة AI — 20261117T123937Z

- بعد موافقة المستخدم على مؤسسة Sabiha Hub الحالية وبخطة Free فقط، أُعيد التحقق من أن المؤسسة على `free` وأن بها مشروعًا نشطًا واحدًا، ثم أُنشئ مشروع مستقل باسم `sabiha-hub-qa` في `eu-central-1` بتاريخ 2026-11-17 11:46 UTC. أداة الإنشاء لم تطلب تكلفة أو ترقية؛ لم تُطلب أداة عرض سعر ولم تُضف موارد مدفوعة. معرّف QA `aspijgoujajgyfgvdcav` وعنوانه `https://aspijgoujajgyfgvdcav.supabase.co`. لا يحتوي هذا التسليم على مفاتيح. المشروع بحالة `ACTIVE_HEALTHY`، وقائمة ترحيلاته فارغة.
- قاعدة QA الجديدة مستقلة وفارغة؛ لم تُنقل بيانات إنتاج أو مخططه ولم يُنفّذ SQL أو تهيئة جداول عليها. لذلك لم تُختبر RLS أو الدخول/الأدوار أو الرحلات التجارية بعد. مخطط الترحيلات المحلي الحالي يبدأ بتغييرات تفترض جداول أساسية غير موجودة، و`test/database/bootstrap.sql` مجرد أساس اختبار جزئي وليس مخطط Supabase جاهزًا؛ لا تنشر الترحيلات قبل تجهيز baseline كامل ومراجع من المصدر المحلي.
- نجح بناء Flutter Web release محليًا باستخدام URL ومفتاح publishable عامين خاصين بـQA فقط؛ خرج البناء في `build/staging_web` وتأكد وجود index وJavaScript. تحقق فحص الملف الناتج من وجود عنوان QA وعدم وجود عنوان الإنتاج. لم يُرفع/يُنشر أي artifact. مفاتيح العميل لم تُحفظ في Git أو PROJECT_HANDOFF. Cloudflare/Access غير مهيأين، لذا لا يوجد رابط عام أو خاص منشور.
- أزيل من `lib/owner_business_insights.dart` المسار القديم الذي يطلب موافقة لإرسال المقاييس لمزود AI خارجي ثم يعرض وظيفة غير متاحة؛ بقي المساعد المجاني المبني على أدلة Supabase في اللوحة دون تغيير. اختبارا العرض العربي والإنجليزي مع اختبارات صلاحية المالك وحالة الأدلة الفارغة في `test/owner_business_insights_test.dart`: 4 ناجحة. `flutter analyze lib/owner_business_insights.dart test/owner_business_insights_test.dart` و`git diff --check` ناجحان. هذا لا يثبت اكتمال تحليلات Sabiha AI التسع ولا تشغيل Edge على قاعدة QA.
- لم تُعد الاختبارات السابقة للتقارير أو الولاء أو الإشعارات. لا تغيير لبيانات الإنتاج، ولا نشر، ولا دفع أو إشعار حقيقي.

### الخطوة التالية
إنشاء ومراجعة أساس QA كامل من مصادر المخطط المحلية/المختبرات دون نسخ بيانات الإنتاج، ثم تطبيق سلسلة الترحيلات على مشروع QA الجديد فقط بعد إثبات قابلية تشغيلها وترتيبها. بعد تهيئة القاعدة، اختبار تسجيل الدخول/RLS ومسارات الوردية والتقارير والولاء والإشعارات. بالتوازي يمكن متابعة المكونات التي لها اختبارات محلية مستقلة. لا تعتبر Staging جاهزًا للمشاركة قبل Cloudflare Access وفحص منع الوصول غير المسجل.


## إيقاف آمن عند طلب المستخدم — 2026-11-17 13:41 UTC

### آخر حالة مؤكدة

- مشروع `sabiha-hub-qa` مستقل باسم/معرّف `aspijgoujajgyfgvdcav` على مؤسسة Sabiha Hub وخطة Free، بحالة `ACTIVE_HEALTHY`. طُبّق عليه baseline QA فقط، وتهيئة امتداد `pg_cron` المجاني، و193 ترحيلًا غير فارغًا من المشروع حتى `auth_visit_mixed_invoice_bridge`. لم تُنسخ بيانات إنتاج أو أسرار. الحسابات التجريبية لم تُنشأ بعد؛ عدد مستخدمي Auth والعملاء ما زال صفرًا حسب القراءة السابقة.
- فحص QA وجد 65 جدولًا عامًا مع RLS مفعّلًا، و10 جداول بلا سياسات (تبقى مغلقة عبر RLS). لم توجد سياسات كتابة لـ`anon`، لكن صلاحيات افتراضية أعطت `anon` منح تعديل مباشرًا على بعض الجداول. كما كشف Supabase Advisor ست دوال `SECURITY DEFINER` قابلة لاستدعاء `anon`، منها إنهاء/عكس ولاء ودوال triggers. هذه نتائج QA فقط؛ لم يُفحص أو يُعدّل المشروع الأصلي في هذه المتابعة.
- أُنشئ محليًا الترحيل `supabase/migrations/20261117133214_harden_public_security_definer_privileges.sql` لمعالجة صلاحيات `anon` الحالية والافتراضية، وإغلاق دوال الولاء الداخلية ودوال triggers مع الإبقاء على checkout المصرح به. **لم يطبّق هذا الترحيل على QA**؛ أوقف المستخدم العمل قبل إرساله، ولا توجد معاملة أو عملية تعديل قاعدة معلقة. يجب مراجعة وتطبيق الترحيل على QA فقط ثم التحقق من ACL/RLS قبل إنشاء مستخدمي QA أو بناء نسخة Staging قابلة للاستخدام.
- أضيف اختباران إلى `test/database/integration.mjs` للتحقق من منع الكتابة المجهولة ومن أن جداول/دوال المستقبل لا تمنح `anon` أو `PUBLIC` تلقائيًا. بعد محاكاة default ACL الخاصة بـSupabase في PGlite، نجحت المجموعة النهائية: **64 سيناريو تكامل محليًا** في `work/runtime/qa-migrations-security-local.log`. محاولات الضبط السابقة واجهت قصور محاكاة دوال trigger/ACL؛ جرى تصحيح الاختبار، والنتيجة النهائية ناجحة.
- مشروع QA يسجل مهمة cron داخل قاعدة البيانات، لكن التنفيذ الفعلي للوظيفة المجدولة لم يُثبت بعد. لا توجد حسابات Auth للاختبار، لذلك لا يوجد حتى الآن اختبار hosted Auth أو RLS عبر جلسات مالك/كاشير/عميل. أداة إنشاء Cloudflare وAccess غير متاحة ولا توجد بيانات اعتماد أو سياسة Access؛ لا نشر ولا رابط Staging.
- `docs/STAGING.md` حُدثت لتزيل الوصف القديم الذي يذكر أن QA فارغة، وتوثق المخطط المطبق وعائق صلاحيات QA الحالي وحاجز النشر الخاص.

### الحفظ والتوقف

- آخر اختبار انتهى، ولا توجد عمليات `npm test` أو Supabase migration أو Flutter أو Cloudflare أو خادم تطوير محلي تعمل. لا تغييرات قاعدة بيانات قيد التنفيذ.
- `git diff --check` نظيف. لا commit أو push أو reset أو stash. جميع التعديلات محفوظة على القرص ضمن worktree غير الملتزم به.
- لا نشر للموقع الرسمي `sabiha-auto.streamlit.app` أو Staging، ولا مدفوعات أو رسائل حقيقية. لم يتم الوصول إلى المشروع الأصلي أو تغيير بياناته في هذه المتابعة؛ نشاط قاعدة البيانات كان على QA المستقلة فقط.
- النسخة الاحتياطية/نقطة الاستعادة لهذه الوقفة موثقة في `work/checkpoints/qa-security-audit-paused-20261117T134138Z/`. تحقق من بصمات SHA-256 قبل استعادة أي ملف. لا تنسخ مفاتيح أو بيانات دخول إلى checkpoint.

### أول خطوة عند الاستئناف

1. راجع ملف الترحيل الأمني أعلاه وطبّقه على **QA فقط** عبر Supabase migration، ثم أعد قراءة ACL: لا منح DML لـ`anon` على الجداول العامة، ولا تنفيذ anon لدوال الولاء/triggers، مع بقاء RPCs المسموح بها ودخول القراءة العامة كما هو.
2. افحص Advisor وأعد إثبات RLS، ثم أنشئ حسابات اختبار مصطنعة بالمسار الآمن واختبر الأدوار عبر Auth/REST/المتصفح. لا تنشئ حسابًا في الإنتاج.
3. لا تنشر Cloudflare Pages قبل توفير وصول الحساب وسياسة Cloudflare Access واختبار منع الجلسة غير المصرح بها. لا يوجد رابط حتى الآن.
4. بعد إزالة عائق QA، تابع الولاء الإيجابي، التقفيل اليومي والتقارير، الحملات/مركز الإشعارات، ثم بقية مصفوفة المشروع. لا تكرر اختبارات ناجحة غير متأثرة.


## متابعة 17 نوفمبر 2026 — تطبيق تقوية QA وبناء الويب المحلي

### ما تغير بعد نقطة الاستعادة السابقة

- راجعت قائمة ترحيلات مشروع `sabiha-hub-qa` عبر Supabase MCP، وتأكدت أن الترحيلين الأمنيين مطبقان هناك فقط:
  - `20261117140715_harden_public_security_definer_privileges`
  - `20261117141047_harden_public_anonymous_sequence_privileges`
- فحوص QA بعد الترحيل أثبتت عدم وجود منح DML لـ`anon` على جداول public، وعدم وجود منح sequences عامة لـ`anon`، وبقاء RLS مفعّلًا على الجداول العامة. دوال الولاء الداخلية وAuth triggers ودالة trigger المخزون المستهدفة غير قابلة للتنفيذ بدور `anon`. الجداول العشرة التي لا تملك policy تبقى مغلقة عبر RLS. لا يعني ذلك خلو قاعدة البيانات من جميع تنبيهات Supabase Security Advisor.
- راجعت أيضًا 8 دوال `SECURITY DEFINER` باقية متاحة للمستخدم المصادق: مطالبات إعلانات المنتجات، عرض الكوبونات، تسجيل أحداث الإعلان، فتح الإشعار التسويقي، معاينة الكوبون، وثلاث دوال طلب منتجات. الفحص أظهر أنها تتطلب `auth.uid()` وتتحقق من ملكية العميل/الأهلية داخل الوظيفة، وتستخدم `search_path=pg_catalog` مع مراجع مؤهلة. أبقيت صلاحياتها للمستخدم المصادق كما هي؛ تتطلب مراجعة دورية واختبارًا بجلسات Auth فعلية قبل اعتبار المراجعة النهائية مكتملة. بقيت تنبيهات INFO في المخطط الخاص.
- نجح فحص صلاحيات أدوار QA داخل معاملة اختبار مؤقتة ثم `ROLLBACK`: العميل يرى ملفه وحده؛ المالك يقرأ سجل الموظفين ويعدل الكتالوج؛ الكاشير يقرأ ورديته المصرح بها ولا يقرأ دليل الموظفين أو يعدل الكتالوج. وفشل `anon` في قراءة/إضافة سجل عميل تجريبي. أثبتت فحوص ما بعد rollback عدم بقاء أي حساب Auth أو عميل أو عنصر كتالوج أو وردية اختبار.
- هذه **محاكاة جلسات/RLS في قاعدة QA وليست تسجيل دخول Auth فعليًا**. إعداد Auth يتطلب تأكيد البريد (`email_autoconfirm=false`)؛ لم تُرسل رسالة اختبار ولم ننشئ حسابات، لذلك لا تزال كلمات المرور/تسجيل الدخول الحقيقي ونداءات PostgREST بجلسة JWT وفحوص المتصفح لكل دور غير مختبرة.
- شغّلت اختبار PGlite المتعلق بالمخطط مرة واحدة بعد آخر تعديل للحارس: **64/64 سيناريو ناجحة**. السجل `work/runtime/qa-sequence-security-local.log`. لا تعِد تشغيله ما لم تتغير migrations أو harness المرتبطة به.
- بنيت Flutter Web محليًا في `build/staging_web` بعنوان QA ومفتاح publishable خاصين بـQA فقط، دون مفتاح service role. تحقق فحص الخرج من وجود عنوان QA وغياب عنوان الإنتاج. مفتاح publishable ظاهر في حزمة المتصفح بحكم طبيعة تطبيقات Supabase، وليس سرًا. هذا بناء محلي ولم يختبر تسجيل الدخول/اتصال المتصفح ولم يُرفع أو يُنشر.
- حدثت `docs/STAGING.md` بحالة QA الراهنة وبالتفريق بين اختبارات RLS التجريبية وAuth الحقيقي، وبقيد حماية Cloudflare. صفحات Cloudflare Preview و`*.pages.dev` عامة افتراضيًا؛ لا اعتماد على حماية واحدة. Cloudflare credentials وسياسة Access غير متاحة في البيئة، لذلك لا نشر ولا رابط آمن حتى الآن. رابط Pages لا يُشارك قبل رفض متصفح غير مصادق لكلا النطاقين. موقع `sabiha-auto.streamlit.app` لم يُستبدل.
- لا تغييرات إنتاج، ولا دفع حقيقي، ولا Push فعلي، ولا مشروع/خدمة مدفوعة جديدة، ولا `git push`. لم تُعد الاختبارات السابقة غير المتأثرة.

### التصنيف الحالي بعد التحقق

- **منفذ ومختبر:** ترحيلا تقوية صلاحيات `anon` على QA، محاكاة حدود RLS للأدوار داخل rollback، اختبارات قاعدة البيانات المحلية 64 حالة، وبناء Flutter Web محلي موجّه إلى QA مع فحص artifact.
- **منفذ ولم يختبر في التشغيل الفعلي:** تسجيل دخول Auth الحقيقي؛ رحلات owner/cashier/customer عبر HTTP/browser؛ اتصال Flutter Web بقاعدة QA؛ التشغيل المجدول الفعلي لـpg_cron.
- **غير مكتمل:** نشر Staging محمي، اختبار التحصيل والطباعة عبر النسخة الحية، تقفيل يوم العمل المستقل، إثبات عدد السيارات حسب ساعة تنفيذ العمل، إكمال صرف ولاء إيجابي مع فاتورة بعد تصنيف QA ضريبي موثق، ورفع صورة حملات المالك عبر Storage.
- **اعتماد خارجي/موافقة:** طريقة بريد QA لا ترسل إلى عنوان حقيقي؛ Cloudflare Pages/Access credentials مع اختبار منع غير المسجل؛ جهاز/إعداد Firebase عند استكمال Push؛ مراجعة تصنيف ضريبي لعناصر QA ومسار تفعيل مكافأة QA. لا يلزم توسيع اشتراك مدفوع.

### الخطوة التالية الدقيقة

1. لا تكرر اختبار PGlite 64 حالة. وفر مسار Auth QA بلا إرسال بريد خارجي، أو انتظر صندوق بريد QA يحدده المستخدم؛ بعدها اختبر login وRLS عبر عميل HTTP/المتصفح بأدوار مصطنعة، مع الاحتفاظ بقاعدة QA فقط.
2. لا تنشر Pages حتى توفير صلاحية الحساب وتكوين Access للمعاينات و`*.pages.dev` واختبار رفض غير المصادق. بناء `build/staging_web` الحالي محلي فقط.
3. استمر في الوظائف المحلية المستقلة: راجع تدفق الحملات/مركز الإشعارات دون إرسال، ثم نفّذ/اختبر تقفيل يوم العمل وربطه بتقفيلات الورديات بعد مراجعة المخطط الموجود. أبقَ الولاء الحقيقي مقفولًا حتى اعتماد التصنيف الضريبي QA ومسار التفعيل.
4. احتفظ بكل تغييرات Git الحالية دون reset/stash/commit/push. الإنتاج والنشر والدفع والإرسال الفعلي يظلون محظورين.


## متابعة 17 نوفمبر 2026 — زيارات الخدمة المكتملة حسب الساعة

- عالجت فجوة تقرير التشغيل: المقياس السابق «قيمة الفواتير حسب ساعة الإصدار» يبقى كما هو ولا يُستخدم بديلًا عن عدد السيارات. أضيفت قيمة مستقلة `completed_service_visits` داخل بيانات كل ساعة، محسوبة من `service_resource_spans.ended_at` مع ربط `end_event_id` بحدث `service_resource_events.action='complete'`. لا تُحتسب عمليات release/cancel أو سجلات الخدمة القديمة التي لا تحتوي على إثبات وقت انتهاء فعلي؛ هذا يحمي التقرير من تخمين وقت إكمال قديم.
- قُيد المقياس بفروع الممثل المصرح بها، ويطابق الموظف الخدمة/الزيارة حسب حقل التصفية عند وجوده. يوضح المصدر أن عدد الزيارات لا يستنتج من ساعة إصدار الفاتورة أو من حركة الدفع. الربح الفعلي يظل غير متاح عند نقص تغطية التكلفة.
- أضيف فهرس جزئي على فروع/وقت انتهاء spans المكتملة، ووُسع جدول ساعة المبيعات في لوحة الإدارة وتصدير PDF وExcel وCSV، مع نص عربي/إنجليزي يوضح وقت كل مقياس. الرسم يعرض الزيارات المحققة في tooltip، مع توضيح أن الحدث الفيزيائي الموثق هو أساس العدد.
- اختبار قاعدة جديد يصنع span/event مترابطين في بيئة PGlite داخل transaction، ويثبت أن إنجاز الخدمة عند 12:45 يظهر في ساعة 12 حتى دون فاتورة في تلك الساعة، ولا يظهر لعميل، ولا تظهر البيانات المالية لموظف لا يملك صلاحية التقارير. مجموعة `node test/database/integration.mjs`: **65 سيناريو ناجح**. واجه إعداد fixture أولًا صلاحيات private table/transaction، وصُحح باستخدام postgres محليًا داخل transaction. محاولة `npm test` غير مناسبة لأن المستودع لا يحتوي `package.json`؛ مدخل قاعدة البيانات الصحيح هو `node test/database/integration.mjs`.
- الاختبارات المركزة `flutter test test/hourly_verified_visits_test.dart test/report_exports_test.dart`: **9 ناجحة، واختبار artifact اختياري واحد متجاوز لغياب إعداد artifact**. `flutter analyze lib/admin_console.dart lib/owner_reports.dart lib/report_exports.dart test/hourly_verified_visits_test.dart test/report_exports_test.dart`: بلا أخطاء. `git diff --check` نظيف. فشل أول في assertion لغة عربية بسبب اختلاف صياغة التوقع؛ صُحح التوقع وأصبحت اختبارات العربية والإنجليزية ناجحة.
- طبقت migration على QA فقط بعد نجاح المجموعة المحلية. اسم ملف المصدر `supabase/migrations/20261117142500_hourly_verified_service_completions.sql`؛ أداة Supabase سجلتها في قائمة QA بالإصدار `20261117143708` والاسم `hourly_verified_service_completions`. قراءة QA أكدت وجود الحقل الجديد في `private.admin_console_data`، منع `anon` من `public.get_admin_console`، وبقاء RLS على `private.service_resource_spans`، وعدم وجود Auth users دائمة. لا بيانات أخرى أنشئت.
- أُعيد بناء `build/staging_web` بعد آخر تعديل للنص بنجاح باستخدام QA URL وpublishable key فقط؛ آخر بناء اكتمل خلال نحو 61 ثانية. فحص artifact النهائي أكد وجود URL QA وغياب الموقع الرسمي والمقارن الإنتاجي وغياب أي قيمة `sb_secret_*` فعلية. ظهور نصوص الحراسة `sb_secret_`/`service_role` في JS هو نص برمجي للحظر وليس مفتاح خدمة. البناء محلي ولم يُرفع أو يُختبر عبر المتصفح.
- لم يتغير حساب/قاعدة الإنتاج، ولم تُنشر صفحات، ولم يُرسل Push أو بريد، ولم تُنفذ مدفوعات. تعذر إنشاء رابط Pages محمي ما زال قائمًا لعدم توفر Cloudflare credentials/Access. Auth الحقيقي ما زال معلقًا لأن تأكيد البريد مطلوب ولا توجد قناة بريد QA آمنة؛ لا توجد حسابات Auth دائمة.

### الحالة والخطوة التالية

- **منفذ ومختبر:** تحديث التقارير بالزيارات الفعلية الموثقة حسب ساعة الانتهاء، عرض ثنائي اللغة والتصدير، بناء Web محلي بربط QA، واختبارات قاعدة/Flutter أعلاه.
- **لا يزال مطلوبًا:** المتصفح المتصل بـQA وتسجيل دخول الأدوار، نشر Pages محمي، تقفيل يوم عمل مستقل فوق الورديات المعتمدة، اختبار الولاء الإيجابي من صرف العميل المستحق حتى الاسترداد بعد اعتماد تصنيف QA الضريبي ومسار تفعيل QA، Storage الصور، Push على جهاز حقيقي، ومصفوفة تغطية Sabiha AI. لا توجد أدوات Cloudflare أو متصفح آلي متاحة محليًا الآن، لذلك لا اختبار HTTP/browser حيًا ولا رابط Staging.
- **الخطوة المستقلة التالية:** تصميم/إكمال تقفيل يوم العمل بمعاملة DB غير قابلة للتعديل بعد الاعتماد، مع تجميع ورديات اليوم المثبتة فقط وسجل تصحيح append-only، ثم اختبارات rollback/RLS في البيئة المحلية قبل تطبيق أي تعديل على QA. لا تعتبر عدّ السيارات كاملًا لجميع السجلات القديمة؛ القيمة الموثقة تستبعد السجلات ذات بداية/نهاية غير مثبتة.


## إيقاف آمن بطلب المستخدم — 2026-11-17 14:56 UTC

### ما تم حفظه عند الإيقاف

- لم يبدأ أي تطوير أو اختبار جديد بعد طلب الإيقاف. آخر مجموعة اختبار محلية كانت `node test/database/integration.mjs` وانتهت بنجاح: **67 سيناريو**، بما فيها فحوص تقفيل اليوم؛ سجلها `work/runtime/daily-close-integration.log`. لا اختبار جارٍ.
- أُضيف محليًا فقط الترحيل `supabase/migrations/20261117150000_owner_branch_daily_closures.sql` لتقفيل اليوم مع لقطة مالية ثابتة، اعتماد المالك، وسجل تصحيحات append-only. نجح في اختبارات PGlite المحلية. **لم يُطبّق على Supabase QA** وما زال يحتاج مراجعة مستقلة واختبار صلاحيات RLS قبل تطبيقه. لا توجد تغييرات قاعدة معلقة.
- لا توجد واجهة Flutter لتقفيل اليوم حتى الآن؛ لا تعتبر الميزة مكتملة. مسار الاستكمال الأول: مراجعة الترحيل محليًا، ثم تغطية RLS/المالك/المدير/الكاشير وسباقات الطلبات في PGlite، وبعد ذلك فقط تطبيقه على QA والتحقق القرائي؛ ثم إضافة واجهة ثنائية اللغة.
- آخر حالة Git: HEAD `674e655c237e46f38cb53c908b2469cf6eb82910`، نحو 308 مسارات معدّلة/غير متتبعة. لم يُنفذ commit أو stash أو reset أو push، ولم تُحذف أو تُستبدل تغييرات. كل الملفات محفوظة في worktree.
- فحص العمليات لم يجد Flutter أو Dart أو Supabase CLI أو Cloudflare أو خادم تطوير/اختبار محليًا قيد التشغيل. ظهرت عملية Chrome Crashpad فقط، وهي تابعة لChrome وليست خادم مشروع؛ لم يتم إغلاق المتصفح أو مساس عمليات المستخدم.
- لا تغيير في الإنتاج، ولا نشر Staging، ولا دفع أو إشعار فعلي. تعديلات Supabase السابقة في هذه المتابعة كانت على مشروع QA المنفصل فقط؛ الترحيل اليومي الجديد بقي محليًا.
- مجلد استعادة جديد: `work/checkpoints/owner-daily-close-paused-20261117T1456Z/`. يحتوي فرق الملفات المتتبعة وأرشيف المصادر غير المتتبعة وسجل الاختبار ونسخة هذا التسليم وحالة Git، دون ملفات أسرار. تم التحقق من SHA-256 لكل محتوى في `SHA256SUMS.txt`. مرجع آخر نقطة: `work/runtime/latest-project-checkpoint.txt`.

### Staging

- بناء Flutter Web السابق محلي ومربوط بـQA فقط؛ ليس مبنيًا من آخر إضافة تقفيل اليوم. لا رابط Staging منشور. لا تتوفر بيانات اعتماد Cloudflare/Access ولا اختبار منع وصول فعلي، لذلك لا ترفع نسخة عامة.
- QA ما زالت بلا حسابات Auth اختبارية فعلية؛ محاكاة RLS السابقة لا تعتبر تسجيل دخول حقيقيًا. المشروع الرسمي وقاعدة الإنتاج لم يتغيرا.

### الاستئناف

ابدأ من قسم تقفيل اليوم أعلاه ومن مجلد الاستعادة الجديد. لا تعِد 67 سيناريو الناجحة إلا إذا تغيرت ملفات الاختبار/المخطط المرتبطة. لا تطبق الترحيل اليومي على QA قبل مراجعة واختبارات الأمان المحلية. لا نشر، لا إنتاج، ولا موارد مدفوعة.


## استئناف 17 نوفمبر 2026 — مراجعة QA وتقفيل اليوم

### تصحيح حالة QA بعد إعادة الفحص

- سلامة نقطة `owner-daily-close-paused-20261117T1456Z` مؤكدة: كل بصمات الملفات تطابقت. العمل مستمر على نفس HEAD؛ لا يوجد reset/stash/commit/push.
- راجعت قائمة Supabase QA الحالية، وتبيّن أن ترحيل تقفيل اليوم **مطبق بالفعل على QA** برقم السجل `20261117145346` (`owner_branch_daily_closures`). هذا يخالف وصف الوقفة السابقة الذي قال إنه غير مطبق؛ لا تُعد تطبيقه.
- قراءة QA تثبت وجود جدولي التقفيل وسجل التصحيح، RLS مفعّل عليهما، لا سياسات تسمح بالوصول المباشر ولا منح جدول لـanon/authenticated، و`anon` لا يستطيع تنفيذ أي من RPC الأربعة. صلاحية `authenticated` موجودة على واجهات RPC مع تحقق الدور/الفرع داخل الدوال. جدولا التقفيل والتصحيح فارغان، وكذلك Auth users؛ لم تُنشأ بيانات اختبار مستمرة.
- QA على مؤسسة `Sabiha Hub` بالخطة Free، ومشروع `sabiha-hub-qa` نشط، وفرع واحد فعّال بتوقيت `Africa/Cairo`. لا رسوم/ترقية/مورد جديد.
- وُحّدت أسماء ملفات الترحيل المحلية الأربعة لتطابق أرقام QA الفعلية، لمنع إعادة تطبيق ترحيل مكرر عند استخدام أداة مزامنة مستقبلًا:
  - `20261117140715_harden_public_security_definer_privileges.sql`
  - `20261117141047_harden_public_anonymous_sequence_privileges.sql`
  - `20261117143708_hourly_verified_service_completions.sql`
  - `20261117145346_owner_branch_daily_closures.sql`
  محتوى SQL لم يتغير أثناء توحيد الأسماء.

### واجهة تقفيل اليوم

- أضيفت شاشة مالك ثنائية اللغة في `lib/owner_daily_closure.dart` وربطت في لوحة تقارير المالك. تعرض لقطة الفواتير والخصومات والضرائب والتحصيل والاسترداد وفروق الورديات والمصروفات. تبقى خانة الربح «غير متاح» عند غياب بيانات التكاليف، ولا يستطيع موظف الكاشير فتح الشاشة.
- الإعداد والاعتماد منفصلان: إعداد اللقطة يحتفظ بمعرّف الطلب لإعادة محاولة آمنة، ثم اعتماد المالك هو إجراء مستقل. الواجهة لا تكتب في جداول التقفيل مباشرة؛ تستخدم RPC محمية، ويمنع الخادم تعديل اللقطة المعتمدة ويضع التصحيحات في سجل إلحاقي.
- اختبارات الشاشة الجديدة: **6 ناجحة** للعربية/الإنجليزية، منع الكاشير، انتهاء الجلسة، الفصل بين الإنشاء والاعتماد، ثبات idempotency عند timeout، والاستجابة على 390px و1440px. تعرض الشاشة أيضًا الفواتير قبل الخصم وبعده والضريبة والعمولات وفروق الورديات والمصروفات والزيارات الموثقة حسب الساعة. `flutter analyze` للملفات المعدلة و`git diff --check` ناجحان. اختبار قاعدة البيانات السابق 67 حالة لم يُعَد.
- لم تُختبر RPC الفعلية بهوية Auth حقيقية أو متصفح حي بسبب عدم وجود مستخدمي QA، لذلك لا تُعد دورة اعتماد يوم حقيقية مختبرة بالكامل بعد. لم تنشأ أي تقفيلات في QA.

### Staging وAuth

- أُعيد بناء Flutter Web محليًا في `build/staging_web` بعد شاشة التقفيل، مستخدمًا عنوان QA ومفتاح العميل العام الخاصين بها فقط. فحص artifact: العنوان التجريبي موجود، رابط Supabase الآخر غير موجود، لا مفتاح secret حرفي، وكود شاشة التقفيل موجود. لم يُرفع البناء.
- `wrangler` غير مثبت ومتغيرا Cloudflare account/token غير موجودين؛ لا يمكن إنشاء Pages أو ضبط Access أو إثبات رفض المستخدم غير المصرح. لا يوجد رابط Staging، ولا يجوز نشر Pages قبل إعداد Access واختبار الجدار.
- عدد QA Auth users ما زال صفرًا، وإعداد تأكيد البريد يمنع اختبار تسجيل دخول ذاتي دون الوصول إلى صندوق بريد QA أو حسابات أنشأها مسؤول عبر Auth admin. الأدوات المتاحة لا تتيح إنشاء مستخدم Auth آمنًا بلا ذلك؛ لم ندرج مستخدمًا مباشرة في جداول Auth ولم نرسل بريدًا.

### الخطوة التالية

1. توفير طريقة Auth QA آمنة: مستخدمو اختبار يجهزهم المالك/المسؤول في لوحة Auth، أو صندوق بريد QA مخصص لتأكيد الحسابات. بعدها اختبر جلسات owner/cashier/customer عبر Flutter وREST/RLS، وأنشئ بيانات QA من مسارات التطبيق فقط.
2. توفير بيانات Cloudflare المجانية اللازمة لتكوين Pages وAccess (من دون مشاركة أسرار في المحادثة)؛ ثم النشر الخاص فقط واختبار منع الوصول غير المصدق. لا رابط حاليًا.
3. استكمل اختبارات تقفيل اليوم بجلسة مالك QA: إعداد لقطة بعد إغلاق واعتماد الورديات، رفض اعتماد المدير/الكاشير، الاعتماد، retry، وسجل التصحيح. لا تكرر 67 اختبار PGlite ما لم يتغير منطق قاعدة البيانات.
4. تابع الولاء الإيجابي وتقارير الورديات/اليوم والإشعارات وSabiha AI محليًا بينما تنتظر وصول Auth/Cloudflare. أبق المدفوعات والإشعارات الفعلية والإنتاج مغلقة.

### تحديث التنفيذ بعد الاستئناف — 2026-11-17 15:18 UTC

- وسّعت شاشة تقفيل اليوم لتعرض المبيعات قبل الخصم، صافي المبيعات قبل الضريبة، عمولات الموظفين المسجلة، والجدول الساعي الذي يفصل قيمة الفواتير بحسب وقت الإصدار عن عدد الزيارات المكتملة بحسب حدث الإكمال الموثق. لا يستنتج ربحًا فعليًا عند نقص التكلفة.
- اختبارات الشاشة النهائية: **6/6 ناجحة**، وتشمل إظهار الجدول الساعي والثبات عند 390px و1440px. التحليل للملفات المعدلة نظيف، و`git diff --check` نظيف. لا إعادة لاختبار قاعدة البيانات 67 سيناريو.
- آخر بناء `build/staging_web` أُنجز بعد تغيير واجهة تقفيل اليوم، وفحصه أكد رابط QA داخل الحزمة، وعدم وجود رابط قاعدة Supabase للإنتاج أو مفتاح بصيغة secret، ووجود واجهة RPC الجديدة. لا رفع ولا رابط عام.
- فحص حالي لمتطلبات النشر: `wrangler` غير متوفر، ولا يوجد `CLOUDFLARE_API_TOKEN` أو `CLOUDFLARE_ACCOUNT_ID`. لذلك يبقى نشر Pages/Access محظورًا حتى تتاح صلاحية الحساب؛ لا بديل مجاني آمن جاهز في البيئة الحالية.
- لم تتوفر طريقة Auth إدارية ضمن أدوات Supabase المتصلة، وAuth QA فارغ مع اشتراط تأكيد البريد. لم تُرسل رسالة ولا يُدرج مستخدم مباشرة في `auth.users`. يلزم مسؤول يجهز مستخدمي QA أو صندوق بريد اختبار آمن لتأكيدهم قبل اختبار دخول الأدوار فعليًا.
- فحص QA الإضافي أثبت أن كتالوج الخدمات والمنتجات فارغ؛ لذلك لا يمكن إنشاء زيارة مؤهلة أو اختبار صرف مكافأة إيجابي. لم تُنشأ عناصر بافتراض تصنيف ضريبي. يلزم تصنيف QA موثق ومراجع من المالك/المحاسب.
- لا يوجد اختبار دخول Auth حقيقي أو دورة تقفيل فعلية عبر المتصفح بعد؛ المتاح الآن فحص ACL/RLS للـRPC وواجهة محاكاة محلية. استكمال دورة المالك ينتظر جلسة QA حقيقية.

## استئناف 17 نوفمبر 2026 — مراجعة QA وStaging

### تحقق الحالة

- نقطة الاستعادة السابقة `work/checkpoints/qa-daily-close-resume-20261117T1522Z` موجودة وبها ملفا التسليم وملفات الاستعادة. HEAD الحالي `674e655c237e46f38cb53c908b2469cf6eb82910`؛ لم يحدث commit أو push أو reset أو stash. التغييرات السابقة محفوظة كما هي.
- مشروع `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) بحالة `ACTIVE_HEALTHY`، ومؤسسة Sabiha Hub ما زالت على خطة `free`. لا توجد رسوم أو موارد جديدة. قائمة ترحيلات QA تؤكد أن تقفيل اليوم موجود بالإصدار `20261117145346`؛ لم يُعَد تطبيقه.
- قراءة QA الحالية (دون كتابة): `auth.users=0`، `staff_profiles=0`، `business_catalog_items=0`، عناصر إعداد الضرائب/المراجعة/التفعيل كلها صفر، وإغلاقات الأيام صفر. يوجد فرع نشط واحد. كذلك كل الجداول العامة التي أعادها فحص مخطط QA مفعّل عليها RLS. لم تُقرأ أو تُعدّل قاعدة الإنتاج.

### تقفيل يوم العمل — مرتبط بالنظام الأساسي، لكن الرحلة الحية غير مثبتة

- migration `20261117145346_owner_branch_daily_closures.sql` ينشئ دفتر إغلاق خاصًا append-only، مع قفل لقطة الفرع/اليوم، ويمنع الإغلاق قبل أن تصبح كل ورديات اليوم مغلقة ومعتمدة. اللقطة تُجمع من `business_cashier_shifts` و`business_payment_events` و`business_expenses` و`private.admin_console_data`، وتستخدم توقيت الفرع، وتفصل ساعة الفاتورة عن وقت الدفع، وتبقي الربح غير متاح عند نقص التكاليف. الاعتماد منفصل ومقصور على المالك؛ التصحيح سجل إضافي موثق ولا يغير اللقطة.
- واجهة `lib/owner_daily_closure.dart` تستدعي RPCs نفسها عبر Supabase، ومربوطة بتقارير المالك. اختبارات الواجهة المركزة السابقة: 6 ناجحة، مع تحليل Dart و`git diff --check` ناجحين. اختبارات قاعدة البيانات 67 حالة والاختبارات الساعية السابقة لم تُكرر لأنها لم تتأثر.
- **لم ينفّذ إغلاق يوم فعلي في QA**؛ لا يوجد مستخدم Auth ولا وردية ولا تحصيل QA، لذلك ربط الوظيفة بالكود والمخطط مثبت، أما تسجيل الدخول، تجميع بيانات الوردية واعتماد المالك عبر متصفح حي فغير مختبر.

### عوائق QA والخطوات المطلوبة من صاحب المشروع

1. **حسابات Auth:** لا يوجد مستخدم أول، ولا مسار إنشاء ذاتي لصاحب/مالك النظام؛ الترقيات وإضافة الحسابات الإدارية تتطلب إجراء مسؤول موثوق. جهّز بريدًا مخصصًا للاختبار تملكه في Supabase Dashboard للمشروع QA فقط (`Authentication → Users`) وأنشئ حساب مالك اختبار مؤكدًا من البريد/مسار Auth الآمن. لا تستخدم حسابًا أو بيانات اعتماد إنتاج، ولا ترسل كلمة مرور أو مفتاحًا في المحادثة. بعد ذلك يلزم إنشاء سجل `staff_profiles` الأول بدور owner بإجراء مسؤول مخصص ومراجع؛ لا توجد الآن هوية مالك تمكّن واجهة التطبيق من ذلك. بعد إتاحة مالك QA أستطيع إعداد موظف الكاشير من الواجهة، ثم ينشئ العميل حسابه بالمسار العادي.
2. **تصنيف الضريبة:** لا توجد خدمات أو منتجات QA ولا تعيينات ضريبية. أرسل/اعتمد لكل عنصر اختبار نوعه، وتصنيفه الضريبي/كود ETA أو GPC/EGS حيث ينطبق، والمعاملة أو النسبة الموثقة من المحاسب/المالك. لا يُفترض 14% ولا يُخترع كود؛ لن نصدر مستندًا أو نفعّل استحقاق ولاء إيجابي اعتمادًا على تصنيف غير موثق.
3. **Cloudflare:** لم يُثبت `wrangler` في البيئة، و`CLOUDFLARE_ACCOUNT_ID` و`CLOUDFLARE_API_TOKEN` غير متاحين. لا تنشر ملف `build/staging_web` الحالي. خطوة المالك: سجّل الدخول إلى حساب Cloudflare المجاني في هذه البيئة عبر `npx wrangler login` (أو وفّر جلسة حساب متصلة دون لصق رمز هنا)، وأنشئ/اختر مشروع Pages المجاني. فعّل Access لكلا نطاقي معاينات Pages و`*.pages.dev` واختبر الرفض عند عدم تسجيل الدخول قبل رفع أو مشاركة الرابط. لا يوجد رابط Staging حتى ينجح هذا الاختبار.

### ما يمكن تأكيده وما لم يُختبر

- **مؤكد/مُختبر سابقًا:** QA Free ونشاطها؛ ترحيلات الحماية وRLS السابقة ومحاكاة الأدوار داخل rollback؛ واجهة الإقفال المختبرة؛ تقرير الزيارات الساعية المبني على حدث إكمال موثق؛ وبناء Flutter Web محليًا ببيانات QA العامة فقط وفحص artifact. لا إعادة للاختبارات السابقة هذه الجولة.
- **موجود وغير مختبر حيًا:** مصادقة owner/cashier/customer الحقيقية، Flutter Web ضد QA في المتصفح، تقفيل وردية/يوم فعلي، المكافأة الإيجابية، إدخالات الضرائب، الحملة/الصورة في Storage، وتشغيل `pg_cron` فعليًا.
- **لا رابط Staging:** لا حماية Access مفعلة/متحقق منها ولا صلاحية حساب Cloudflare. صفحات المعاينة و`pages.dev` لا تُرفع قبل الإعداد والتحقق. لا نشر للرسمي، ولا دفع أو إشعار فعلي.

### الاستئناف التالي

استأنف بعد أن يجهز صاحب المشروع مستخدم المالك في QA وسجل المالك الأول، ويعتمد تصنيفات QA الضريبية، ويصلح Cloudflare Access المجاني على الحساب. ثم اختبر جلسات الأدوار أولًا، أنشئ سجلات QA من المسارات الرسمية، واختبر إغلاق يوم ببيانات ورديات QA، ثم دورة الولاء الإيجابية. إلى حينها لا تعاود محاولات إعداد Auth/Cloudflare نفسها؛ واصل فقط العمل المحلي المستقل الذي لا يتطلب هوية أو بيانات ضريبية أو نشرًا.

## متابعة 17 نوفمبر 2026 — تهيئة مالك QA

- أكد المستخدم أن حساب Auth الذي أنشأه في `sabiha-hub-qa` يخصه، وأنه أكد بريده. القراءة المحدودة من QA وجدت مستخدم Auth واحدًا فقط، مؤكد البريد، ولا يوجد أي ملف موظف أو مالك قبل التهيئة. لم أخرج البريد أو UUID في التقرير.
- بإذن المستخدم، أُنشئ للمستخدم الوحيد سجل واحد في `public.staff_profiles`: الاسم المعروض `QA Owner`، الدور `owner`، نشط، و`permissions={}` (لا منح صلاحيات إضافية؛ صلاحيات المالك مصدرها الدور المعتمد). عملية الإضافة كانت محصورة بالمشروع `aspijgoujajgyfgvdcav` فقط، ومشروطة ذريًا بوجود مستخدم مؤكد وحيد وعدم وجود ملفات موظفين. لم تتغير كلمة المرور أو جدول Auth، ولم تُضف أي صلاحية في الإنتاج.
- سُجلت عملية التهيئة مرة واحدة في `public.business_audit_log` باسم `bootstrap_qa_owner` دون نسخ بريد أو سر. تحقق ما بعد الكتابة أثبت وجود ملف مالك نشط واحد، وأن حسابه مؤكد البريد، ووجود سجل التدقيق. RLS على `staff_profiles` يسمح للمالك/المدير المصادق بقراءة الدليل، كما يسمح للمستخدم بقراءة ملفه؛ لا توجد سياسة كتابة ذاتية لترقية الدور.
- `auth.users.last_sign_in_at` غير فارغ للمستخدم، ما يثبت أن Supabase Auth سجل تسجيل دخول للحساب. هذا لا يثبت أن Flutter فتح لوحة المالك أو نفذ RPC عبر جلسة حية؛ لم يتوفر متصفح/جلسة Auth أو كلمة مرور، ولم يُطلب من المستخدم مشاركة بيانات دخول.
- لم تتغير الملفات البرمجية، ولم تنفذ اختبارات Flutter جديدة. لم تُعد الاختبارات السابقة. الحساب جاهز الآن لتجربة المالك بعد توفير رابط Staging محمي أو تشغيل نسخة QA محلية وإدخال صاحب الحساب بياناته بنفسه.

### الخطوة التالية بعد تهيئة المالك

1. في هذه البيئة لا توجد أداة `wrangler` أو جلسة Cloudflare. سجّل دخولك لحساب Cloudflare المجاني على الجهاز عبر `npx wrangler login`، وأكمل Access على معاينات Pages و`*.pages.dev` مع السماح لحسابك فقط. لا تضع token أو كلمة مرور في المحادثة.
2. بعد التحقق من حماية النطاقين، أبني النسخة من QA وأنشرها Staging فقط؛ ثم افتحها بحساب المالك الذي أنشأته، واختبر تحميل لوحة المالك وطلبات RPC والتقارير. لا رابط حالي قبل ذلك.
3. بعد دخول المالك، أنشئ موظف الكاشير من المسار الإداري المعتمد، واستخدم تسجيل العميل العادي. ما زالت خدمات/منتجات وتصنيفات QA الضريبية فارغة؛ يلزم اعتماد تصنيف QA من المالك/المحاسب قبل اختبار البيع/الولاء الإيجابي.

## متابعة 17 نوفمبر 2026 — إعداد Cloudflare بأقل صلاحية

- راجعت أهلية الخطط من وثائق Cloudflare الرسمية: Pages Free يتيح static assets و500 builds/شهر وحدّ 20,000 ملف؛ Zero Trust Access له خطة Free بسعر $0 حتى 50 مستخدمًا. نسخة Flutter Web هنا أصول ثابتة فقط، ولن نفعّل Pages Functions أو R2 أو خدمة مدفوعة.
- `npx --yes wrangler whoami` أثبت أن Wrangler لم يكن موثقًا. بدأ `npx --yes wrangler login` وأكمل OAuth، لكن شاشة التفويض طلبت نطاقات كثيرة لا تلزم لهذه المهمة (ومنها AI وD1 وQueues وWorkers وPages وغيرها). احترامًا لطلب أقل صلاحية، لم أستخدم الجلسة، ونفذت `wrangler logout`؛ وثائق Cloudflare تؤكد أن الأمر يبطل OAuth token ويمسح بيانات الاعتماد المحلية. تحقق `whoami` بعد ذلك أكد أنه لم يعد موثقًا. لا Pages project أو deployment أو ربط GitHub أنشئ.
- لمشاركة هذا الحساب مع أقل صلاحيات: أنشئ من Cloudflare Dashboard **Custom API Token** باسم `sabiha-qa-pages-access` بصلاحيتين فقط على حساب Cloudflare المقصود: `Cloudflare Pages: Edit` و`Access: Apps and Policies: Edit`، واجعل Resource لكلتيهما `Include → Account → [حساب Cloudflare هذا فقط]`. لا تضف صلاحيات User أو Zone أو Workers أو AI أو GitHub. لا ترسل الرمز في المحادثة. خزّنه خارج المستودع في Keychain/ملف محلي خاص بصلاحية قراءة المستخدم فقط، مع Account ID في إعداد منفصل غير سري؛ بعد ذلك أخبرني أنه أصبح جاهزًا محليًا دون إرسال قيمته.
- بعد توفير الرمز المحدود: أنشئ Pages project منفصلًا `sabiha-hub-qa` عبر Direct Upload فقط (لا GitHub integration)، واضبط Access preview و`*.pages.dev` قبل أول رفع، مع allowlist لبريد المالك فقط. ارفع `build/staging_web` المربوط بـQA بعد فحص Access، ثم اختبر منع غير المصادق من سطحَي Pages. لا رابط حتى الآن.
- لا تغيير في إنتاج/Supabase أو الموقع الرسمي، ولا خدمة/مورد جديد أو رسم أو دفعة أو إشعار فعلي. بناء QA المحلي بقي كما هو.

### تحقق صلاحية مالك QA — 17 نوفمبر 2026

- أُعيد اختبار صلاحيات القراءة بعد التهيئة في معاملة read-only/rollback باستخدام معرف جلسة Auth الحية الموجودة في QA، مع دور PostgreSQL `authenticated`. النتيجة: `active_staff_role=owner`، `has_live_invoice_session=true`، وقراءة RPC `get_branch_daily_close` للفرع واليوم الفارغ مسموحة. لا بيانات أُنشئت أو اعتمدت في العملية.
- محاولة أولى لإسناد role claims دون `session_id` رُفضت برسالة `Current authenticated session required`؛ هذا سلوك الحماية المقصود. أُعيد الاختبار مرة واحدة باستخدام session id حقيقي من `auth.sessions` ونجح ثم `ROLLBACK`.
- هذه قرينة على قبول طبقة الدور/الـRPC لجلسة المالك الحية، لكنها ليست اختبار تسجيل دخول Flutter أو HTTP/PostgREST كاملًا ولا اختبار شاشة لوحة المالك في المتصفح. لم تتوفر جلسة المتصفح أو كلمة المرور، ولم تُطلب أو تُغيّر.
- الخطوة التالية لمراجعة لوحة المالك من واجهة الويب: جهّز Cloudflare Access المجاني على الجهاز (تسجيل دخول `npx wrangler login`، حماية preview و`*.pages.dev` مع allowlist لحساب المالك، واختبار رفض غير المسجل). بعد ذلك أنشر artifact QA فقط وأعطي المستخدم الرابط؛ يدخل بنفسه بكلمة المرور الموجودة ولا يشاركها. لا يوجد رابط حتى الآن.

## متابعة 17 نوفمبر 2026 — التحقق من رمز Cloudflare المحلي

- أدخل المستخدم الرمز عبر مطالبة `security add-generic-password -w` في macOS Terminal. القيمة محفوظة في Keychain item للخدمة `sabiha-hub-staging-only` والحساب `sabiha-hub`؛ لم تُكتب في المستودع أو Git أو سجل الأوامر أو ملف التسليم.
- تحقق Cloudflare API `/user/tokens/verify` نجح دون طباعة الرمز: `success=true`, الحالة `active`, والانتهاء `2026-11-24T19:59:59Z`. أُزيلت القيمة من متغير shell بعد الطلب.
- التحقق من صلاحيات Pages/Access المحددة على الحساب لم يكتمل بعد؛ يلزم Cloudflare Account ID غير السري، لأن API يتطلب تحديد الحساب على مساري Pages وAccess. بعدها نجري طلبات قراءة محدودة إلى `/accounts/{id}/pages/projects` و`/accounts/{id}/access/apps` دون طباعة محتوى حساس.
- لا Pages project أو Access policy أو deployment حتى الآن. لا رسوم أو موارد جديدة، ولا اتصال GitHub أو تغيير إنتاج. الـOAuth الواسع الذي أنشأه تسجيل الدخول السابق أُبطل بـ`wrangler logout`؛ الرمز الحالي منفصل ومحدود كما أفاد المستخدم.

## متابعة 17 نوفمبر 2026 — فحص صلاحيات Cloudflare وشرط تفعيل Access

- زوّد المستخدم Account ID للحساب المقصود: `96a8170ab02d9cd371a1dedb1090cd0a`. أُجريت طلبات API للقراءة فقط باستخدام الرمز من macOS Keychain، دون طباعته أو حفظه في المشروع.
- نتيجة Pages: `GET /accounts/{id}/pages/projects` أعاد HTTP 200 ونجاحًا، وقائمة المشاريع فارغة (`0`). لا يوجد مشروع Pages سابق لهذا الحساب.
- نتيجة Access: `GET /accounts/{id}/access/apps` أعاد رفضًا من Cloudflare بالرمز 9999: `access.api.error.not_enabled`، والنص يطلب تمكين Access من لوحة الحساب عبر زر **Enable Access**. هذا شرط إعداد للحساب؛ لم يُنشأ تطبيق Access أو سياسة حماية.
- بناءً عليه، لم يُنشأ Pages project ولم يُرفع `build/staging_web`؛ لا يجوز النشر قبل تفعيل Access وإنشاء سياسة سماح مقتصرة على بريد مالك QA والتحقق من منع الزائر غير المصرح به على عناوين Pages.
- المطلوب من المالك: في Cloudflare Dashboard للحساب أعلاه، افتح **Zero Trust → Access controls → Applications** وفعّل **Enable Access** على خطة **Free / $0** فقط. لا تختَر ترقية أو توافق على تكلفة؛ إذا ظهرت تكلفة أو طلب ترقية/دفع فتوقف وأبلغنا. بعد التفعيل، نتحقق من Access ثم نطلب بريد الدخول المسموح به لإنشاء السياسة. لا ترسل API token أو كلمة مرور.
- صفحات Cloudflare الرسمية: [البدء بـZero Trust](https://developers.cloudflare.com/cloudflare-one/faq/getting-started-faq/) و[حماية صفحات `pages.dev`](https://developers.cloudflare.com/pages/platform/known-issues/). لم يتغير Supabase QA أو الإنتاج، ولم يتغير الموقع الرسمي، ولم تُنشأ موارد أو رسوم أو نشر أو إشعارات/مدفوعات حقيقية. لم يُكرر البناء لأن مصدر التطبيق والـartifact الموجّه إلى QA لم يتغيرا.
- نقطة الاستكمال: بعد تمكين Access المجاني، أعد قراءة `/access/apps`؛ أنشئ Access application/policy للـPages previews و`*.pages.dev` مع allowlist واحدة للمالك، واختبر الرفض غير المصادق، ثم فقط أنشئ Pages Direct Upload وارفع artifact QA.

## متابعة 17 نوفمبر 2026 — بديل مجاني لحماية Staging دون بطاقة

- رفض المستخدم إدخال وسيلة دفع لتفعيل Cloudflare Zero Trust. لم نضف بطاقة، ولم نوافق على رسوم، ولم نكمل صفحة الدفع. تفعيل Access على الحساب التجاري يبقى متوقفًا.
- فُحص بديل Cloudflare Quick Tunnel الرسمي: لا يتطلب حساب Cloudflare أو نطاقًا، ويدعم `--allowed-mail` لفرض تحقق One-Time PIN على البريد المدرج. صفحة Cloudflare تذكر أن الرابط مؤقت، يتغير مع كل تشغيل، ويتوقف عند إيقاف العملية. المصدر: [Quick Tunnels — Restrict access by email](https://developers.cloudflare.com/tunnel/get-started/quick-tunnels/).
- تحقق محلي عملي دون تطبيق Sabiha Hub: على عينة HTML فارغة وخادم loopback `127.0.0.1:8765`، نُزّل `cloudflared` الرسمي v`2026.11.1` إلى `/tmp` فقط، وطابقت SHA-256 المنشورة على GitHub. خيار `--allowed-mail` موجود؛ Quick Tunnel أعلن صراحةً “protected quick Tunnel” و“One-Time PIN”. طلب HTTP مجهول أعاد `302` إلى `login.trycloudflare.com/authorize` بدل المحتوى. لم يُستخدم بريد حقيقي أو يُدخل رمز، ولم تصل بيانات التطبيق عبر النفق.
- أوقفنا tunnel والخادم بنجاح. لم يُرفع `build/staging_web` ولم يصدر رابط Sabiha Hub، ولم يستخدم رمز Cloudflare API في هذا الاختبار. الموجود محليًا هو artifact QA السابق فقط.
- يوجد حل حماية مؤقت مجاني قابل للتطبيق للمراجعة الشخصية: تشغيل artifact QA على loopback ثم Quick Tunnel ببريد واحد مسموح. هذا ليس استضافة دائمة وله رابط عشوائي مؤقت بلا ضمان uptime. لا يصلح للنشر الرسمي.
- الخطوة المطلوبة قبل تشغيل نسخة Sabiha Hub عبر النفق: تزويد بريد تملكه لاستقبال OTP، أو تفضيل البقاء على اختبار `localhost` فقط. لن نستخدم `--allowed-mail` واسعًا، ولن نسمح لأي بريد/نطاق عام. بعد تحديد البريد، يمكن تشغيل preview مؤقت محمي واختبار رفض المجهول ثم تسجيل دخول المالك على QA. لا يلزم إدخال بطاقة أو تفعيل Access المدفوع.
- Cloudflare Quick Tunnel لا يدعم SSE ولا يضمن الاستمرارية؛ قبل الاعتماد على Realtime في جلسة المتصفح ينبغي التحقق من سلوك الاتصال، أو استخدام polling للمراجعة عند اللزوم. لا تغييرات إنتاج أو DB أو إشعارات أو معاملات مالية.

## معاينة Flutter Web المحمية عبر Quick Tunnel — 17 نوفمبر 2026

- بعد رفض إضافة بطاقة لـZero Trust، استُخدم Quick Tunnel المؤقت الرسمي مع allowlist لبريد واحد قدّمه المالك. يعمل على `cloudflared` v2026.11.1 (الملف المؤقت تحقق SHA-256 قبل التشغيل) ولا يستخدم API token/حساب Cloudflare/خطة مدفوعة. النفق يعرض build QA من خادم loopback فقط؛ لا Pages deployment ولا موقع رسمي.
- فحص إعداد Supabase QA أعاد المشروع `aspijgoujajgyfgvdcav` باسم `sabiha-hub-qa` وحالة `ACTIVE_HEALTHY`. ملف `build/staging_web` يحمل QA URL ومفتاح publishable من role anon فقط؛ لا URL إنتاج في artifact وفق فحص البناء السابق.
- فحص DB QA read-only: 24 جدولًا حساسًا في public عليها RLS؛ صفر منها دون RLS، وصفر لديها policy لـanon/public. لدى 5 جداول SELECT grant لـanon، لكن RLS مفعّل ولا توجد لها policy عامة. توجد هوية Auth واحدة وسجل staff owner واحد.
- اختبار REST مجهول باستخدام مفتاح النشر العام في artifact: `customers`, `vehicles`, و`staff_profiles` أعادت 0 صفوف؛ اختبار `staff_profiles` مهم إذ يوجد owner واحد في DB ولا يظهر للمجهول. `business_loyalty_balances` رفضت بـ401. استدعاء RPC `get_branch_daily_close` أعاد 401؛ استعلام صلاحيات PostgreSQL يؤكد anon لا يستطيع تنفيذه.
- مع Quick Tunnel المحمي، طلبات مجهولة إلى `/`, `/main.dart.js`, `/owner`, `/cashier`, و`/rest/v1/staff_profiles` كلها أعادت HTTP 302 إلى بوابة One-Time PIN `login.trycloudflare.com/authorize`. لا يتجاوز مسار أو ملف حساس مصادقة النفق في هذه العينات. اختبار النفق السابق على صفحة فارغة أثبت أن allowlist أحادي البريد مفعّل بالفعل. لا بيانات QA شخصية عُرضت عبر التصفح المجهول.
- فحص بصري في Chrome باستخدام artifact الفعلي بعد اكتمال التحميل: واجهة عامة بالعربية والإنجليزية على desktop 1440×1000، وعلى mobile 390×844 CSS px (لقطات `/tmp/sabiha-hub-staging-cdp.png`, `/tmp/sabiha-staging-desktop-en.png`, `/tmp/sabiha-staging-mobile-ar-final.png`, `/tmp/sabiha-staging-mobile-after.png`). ظهور Flutter احتاج انتظار اكتمال تحميل محرك الرسم؛ لقطة مبكرة كانت بيضاء ثم نجح العرض بعد تحميل CanvasKit والأصول. لا يُعاد اعتبار اللقطة المبكرة فشلًا في التطبيق.
- المتصفح يفتح الآن رابطًا مؤقتًا محميًا لا يعمل إلا ما دامت خدمة loopback وcloudflared مستمرتين. لا ندوّن المضيف العشوائي هنا؛ الرابط موجود في رسالة المحادثة. يجب إيقاف العمليتين بعد جلسة المراجعة.
- **غير مختبر حتى الآن:** إكمال Cloudflare OTP ببريد المالك في المتصفح؛ تسجيل دخول Supabase بصفته owner (لا نطلب كلمة مرور ولا نحاول تخمينها)؛ فحص صفحات لوحة المالك بعد المصادقة؛ جلسة live للعميل/الكاشير؛ وإشعارات/Realtime عبر tunnel (Quick Tunnels لا تدعم SSE). طلبنا من المالك فتح التبويب، إدخال OTP، ثم استخدام بيانات حساب QA بنفسه. لا يُعد ذلك اختبار دخول مكتملًا قبل ظهور لوحة المالك.
- لم تُرسل إشعارات أو رسائل من النظام، ولم تُجرَ دفعة، ولم تُنشأ أو تعدّل بيانات. الإنتاج والموقع الرسمي دون تغيير. الخادم المربوط بـ127.0.0.1:8766 وQuick Tunnel مؤقتان شغّالان للمراجعة؛ أوقفهما بعد تأكيد المستخدم الانتهاء. لا توجد اختبارات build شاملة إضافية مطلوبة؛ فحص الحماية وREST قراءات فقط.

## تصحيح حالة رابط المعاينة — 17 نوفمبر 2026

- تحقق نهائي بعد فحوصات الصور وجد أن أول Quick Tunnel لم يعد يعمل (HTTP 530) وأن عمليته انتهت؛ لذلك لم نعتمد رابطها ولم نعتبر الحالة السابقة «نشطة» عند التسليم.
- أُنشئ نفق Quick Tunnel جديد ومقيد بنفس بريد المالك الذي وافق عليه. اختُبرت مجددًا المسارات `/`, `/main.dart.js`, `/owner`, `/cashier`, و`/rest/v1/staff_profiles`: كلها HTTP 302 إلى `login.trycloudflare.com/authorize`. الخادم المحلي يجيب HTTP 200 على loopback، والنفق المسجل حاليًا متصل.
- رابط المعاينة الحالي ذو مضيف عشوائي أُرسل في هذه المحادثة وفتح في تبويب المتصفح. لا تحفظ المضيف في المستودع لأنه مؤقت. أوقف رابط النفق السابق؛ استخدم الرابط الأخير فقط.
- يظل تسجيل دخول Supabase للمالك غير مكتمل: على المالك إدخال One-Time PIN على بوابة النفق، ثم إدخال بيانات حساب QA للموظفين بنفسه. لا تطلب/تسجل كلمة المرور. استمر بالمتابعة بعد تأكيد ظهور لوحة المالك، واختبر dashboard واللغة وأحجام viewport المصادق عليها.

## تشخيص بلاغ الصفحة البيضاء — 17 نوفمبر 2026

- تحقق health محليًا: الخادم التشخيصي على `127.0.0.1:8766` يعيد 200. الفحص الخارجي المجهول على Quick Tunnel يعيد 302 إلى One-Time PIN، وما زال النفق متصلًا.
- فتحنا المعاينة في المتصفح المضمّن، ثم Chrome على الماك. حتى آخر فحص لم تصل أي طلبات من جلسة Chrome إلى origin (لا index ولا flutter_bootstrap.js ولا main.dart.js)؛ سجل التشخيص المحلي فارغ. لذلك لم يثبت تحميل Flutter أو حدوث خطأ JavaScript في جلسة المستخدم؛ البوابة لم تسمح بوصول تلك الجلسة إلى التطبيق بعد/لم يكتمل إدخال PIN.
- Quick Tunnel يعرض صفحة OTP HTML بحجم يقارب 61KB عند اتباع التحويل، مع عناصر بريد/رمز؛ مسارات التطبيق مجهولة ما زالت محمية. لا يوجد تجاوز أمني ولا بيانات تم عرضها. المطلوب من المالك إكمال OTP على Chrome المفتوح باستخدام البريد المسموح. بعد وصول الصفحة إلى origin، يلتقط الخادم التشخيصي محليًا فقط أنواع أخطاء runtime/resource وملخصًا آمنًا لسطح Flutter، بلا نصوص الصفحة أو بيانات الدخول.
- نسخة QA نفسها سبق أن رُسمت محليًا على Chrome بعد اكتمال CanvasKit، مع طلبات الأصول 200، ولا تغيرت منذ ذلك. لا تعديل كود أو rebuild جديد حتى نحصل على سجل من جلسة مصادق عليها. لا نعتبر شكوى الصفحة البيضاء محلولة قبل وصول ملفات التطبيق ورؤية صفحة Flutter في Chrome.
- دخول Supabase owner لم يبدأ. بعد OTP وتحميل الصفحة، افتح “دخول الموظفين” من تذييل الصفحة العامة؛ يدخل المالك كلمة المرور بنفسه في Chrome، ثم نتحقق من لوحة المالك على QA. لا تطلب أو تسجل كلمة المرور.
- الحالي يعمل: Cloudflare Quick Tunnel المحمي وبوابة HTML diagnostics على loopback. للاختبارات المجهولة يظل كل المسارات يعيد 302. أوقف server/nفق فقط بعد انتهاء المالك من المراجعة أو عند طلب الإيقاف. لم يحدث تغيير إنتاج أو بيانات/اختبارات مالية/إشعارات.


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

## Flutter Web — مراجعة التنقل والاستجابة — 17 نوفمبر 2026

### ما تم تغييره

- مسار بدء Web أصبح يفتح الموقع العام دائمًا، ولا يرسل الزائر تلقائيًا إلى لوحة العميل أو الموظفين عند وجود جلسة محفوظة. المسارات الشخصية تتطلب جلسة، ومسار لوحة الموظفين يعيد التحقق من `staff_profiles` والدور والنشاط قبل عرض اللوحة.
- أضيف `StaffStartupGuard` لمسار `/staff-home`: لا يفتح لوحة الموظفين لحساب عميل عادي، ويعرض حالة إعادة محاولة عند تعذر التحقق من الاتصال بدل إظهار خطأ دخول مضلل.
- أضيفت مسارات Web مباشرة للصفحات العامة والشخصية (`/`, `/services`, `/shop`, `/offers`, `/careers`, `/login`, `/register`, `/verify`, `/forgot-password`, `/booking`, `/orders`, `/account`, `/vehicles`, `/reviews`, `/complaints`, `/inbox`, `/staff-login`, `/staff-home`, `/customer`). تُفتح الصفحات الخاصة للزائر من خلال تسجيل الدخول مع مسار العودة المقصود.
- أضيفت مساعدة تنقل تحفظ سجل المتصفح على Web وتبقي التنقل الأصلي على iOS وAndroid. المتجر يظل عامًا، لكن الكوبون والشراء يطلبان تسجيل الدخول ثم يعيدان المستخدم إلى مسودة سلة المتجر نفسها.
- صفحة الخدمات أصبحت تستخدم تخطيط Web مستقلًا: شريط موقع عريض، شبكة بطاقات 3/2/1 حسب العرض، وحالة صور احتياطية محلية أثناء تحميل الصورة. شاشات الهاتف ما زالت تستخدم تخطيط العميل الحالي.
- أضيف شريط موقع موحد لصفحة الخدمات والمتجر على الكمبيوتر، مع تبديل لغة ظاهر؛ وجرى تقييد نموذج العميل والموظفين بعرض مناسب على الشاشات العريضة. ظل زر دخول الموظفين في تذييل الصفحات العامة فقط، مع وجوده في تذييل الرئيسية والخدمات والمتجر والعروض.
- لم تُغيّر أي واجهات أو صلاحيات أو بيانات إنتاج. ولم يحدث نشر.

### نتائج التحقق

- `flutter analyze` على ملفات التنقل والواجهات المتأثرة: **نجح، بلا ملاحظات**.
- اختبارات Flutter المركزة (`widget_test`, `public_navigation_test`, `sabiha_web_startup_test`, `customer_visuals_test`, `customer_catalog_tile_locale_test`): **17 اختبارًا ناجحًا**. شملت الصفحة العامة الافتراضية، العودة من شاشة الدخول، تخطيط الرئيسية بالعربية والإنجليزية، وتخطيط العميل الحالي على أحجام الهاتف.
- بناء `flutter build web --release --no-pub --dart-define-from-file=local-config.local.json`: **نجح**. الإعداد المستخدم يشير إلى Supabase محلي على `127.0.0.1:54321` لعزل المعاينة؛ لم يشر إلى الإنتاج.
- Chrome فعلي على localhost: `/#/services` فتح مباشرة، وبقي المسار بعد تحديث الصفحة. التنقل من الرئيسية إلى الخدمات ثم زر الرجوع أعاد الرئيسية. كذلك فتح زر حساب العميل `/login` ثم زر الرجوع أعاد الرئيسية.
- التقطت صور Chrome على 1440×960 و800×1000 و390×844. أظهرت شبكة خدمات 3 أعمدة للكمبيوتر، عمودين للتابلت، وعمودًا للموبايل. تبديل اللغة إلى الإنجليزية نجح على الرئيسية وشريط الخدمات. لم تُسجل أخطاء JavaScript أو فشل تحميل موارد Flutter في صفحات الرئيسية والخدمات.
- فتح `/orders` كزائر عرض تسجيل دخول العميل، وفتح `/staff-home` كزائر عرض تسجيل دخول الموظفين. المتجر بقي عامًا وعرض حالة اتصال واضحة بدل تحويل الزائر إلى شاشة دخول.
- صورة «قبل» وصور «بعد» محفوظة في `work/screenshots/web-navigation-20261117/`.

### حدود الاختبار المتبقية

- لم يُنفذ تسجيل دخول حقيقي كعميل أو موظف أو مالك في Chrome؛ لم تُستخدم أو تُطلب كلمات مرور. صلاحيات الدخول بعد المصادقة تحتاج تجربة صاحب الحساب ببيانات QA الخاصة به.
- واجهة المتجر أكدت عزلًا صحيحًا عن الإنتاج، لكنها تلقت `HTTP 401` من Supabase المحلي في اختبار المنتجات وخيارات الدفع؛ لذلك ظهرت رسالة «تعذر تحميل المتجر». لم يُختبر شراء أو كوبون بهذا الاتصال، ولا يُعد ذلك نجاحًا لتكامل المتجر. لم تُجرَ كتابة أو تعديل قاعدة بيانات.
- تخطيطات لوحات الموظفين والمالك بعد تسجيل الدخول لم تُختبر تفاعليًا بهذا المتصفح. كما لم تُجرَ اختبارات جهاز حقيقي لـiOS أو Android في هذه المرحلة؛ منطق الهواتف الأصلي لم يُستبدل بتخطيط Web.
- المسارات `/verify` و`/forgot-password` تعتمد على معاملات Auth أو تدفق استعادة قائم؛ لم يُرسل رمز أو رسالة أثناء الاختبار.

### النسخ ونقطة الاستعادة

- نسخة ما قبل التعديل: `/Users/user/sabiha_hub_backups/navigation-auth-before-20261117T181552Z`.
- أنشئت بعد هذه المرحلة نسخة ملفات وصور جديدة خارج المستودع؛ المسار وبصمات SHA-256 في نهاية هذا القسم بعد إنشائها.
- البناء والاختبارات محلية فقط. لا Cloudflare/Quick Tunnel، ولا Pages نشر، ولا تغيير Supabase QA بعيد أو إنتاج.

### الاستئناف المقترح

1. إصلاح/تجهيز PostgREST وبيانات الكتالوج في Supabase QA المحلي أو استخدام مشروع QA المنفصل بعد التحقق من الإعدادات، ثم إعادة اختبار المتجر فقط.
2. يختبر المالك تسجيل الدخول بنفسه من `/staff-login` ببيانات QA، ثم نراجع الشاشات الداخلية ذات الصلاحيات دون مشاركة كلمة المرور.
3. بعد ذلك اختبر العميل المسجل والموظف/المالك على Chrome بالعربية والإنجليزية؛ أبقِ النشر الخارجي وموقع الإنتاج خارج النطاق حتى موافقة المستخدم.

- نقطة الاستعادة النهائية بعد مراجعة الويب: `/Users/user/sabiha_hub_backups/web-navigation-review-20261117T192735Z`؛ ملف `SHA256SUMS` داخلها. تحققت كل البصمات وظهرت `OK` للملفات والصور الـ13. نقطة الاستعادة السابقة `navigation-auth-before-20261117T181552Z` لم تُمس.
- التعديل الأخير جعل شريط صفحات الكمبيوتر يربط الرئيسية والخدمات والعروض والحجز والمتجر، مع زر العربية/الإنجليزية؛ البناء النهائي بعده نجح. الصور النهائية محدّثة في مجلد الصور بالمشروع.
- لا يوجد Commit أو Push؛ أبقيت حالة Git السابقة وتغييراتها كما كانت، ولم أضم ملفات/أسرار إعداد QA إلى نقطة الاستعادة.

## معالجة المظهر المكتبي واتصال دخول QA — 18 نوفمبر 2026

### السبب الجذري والإصلاح

- صفحة الخدمات لم تكن تستخدم شريط الهاتف في عرض الكمبيوتر، لكن غلاف الشاشة العريضة كان يعيد تطبيق `customerTheme` الداكن، مع نصوص/أزرار بيضاء وذهبية وخيارات تصنيف داكنة ثابتة. لذلك كانت تبدو كواجهة الموبايل مكبّرة رغم وجود مسار Desktop. أضيف نمط ويب عام فاتح مستقل للخدمات والمتجر، مع شريط أبيض، نص كحلي، درجات أزرق/فضي، وبطاقات خدمة ملائمة لسطح المكتب. تخطيط الموبايل بقي كما هو.
- شريط تنقل صفحات الويب استعمل لونًا من الثيم بدل اللون الفعلي المرئي؛ ثبت لون النص الكحلي مباشرة في عناوين عناصر الشريط وزر اللغة وحساب العميل.
- ظهرت `name resolution failed` سابقًا لأن المعاينة المحلية كانت مبنية بإعداد محلي يشير إلى `127.0.0.1:54321`، وخدمة Auth المحلية لم تكن متاحة (health كان 503). أعد بناء نسخة المعاينة بإعداد Supabase QA فقط. تحقق DNS لمضيف QA ثم `/auth/v1/health` أعاد HTTP 200. لم تتغير كلمة مرور الحساب، ولم يُحذف أو يُنشأ حساب، ولم تُرسل محاولة دخول باسم المالك.
- كان المتجر العام يقرأ جدول الكتالوج مباشرة، وهو ممنوع على `anon` عمدًا ويعيد HTTP 401. نقل تحميل العناصر العامة إلى الإسقاط العام الآمن `get_public_home`، وفلتر المنتجات فقط؛ بقيت بيانات العميل/المشتريات في صلاحياتها المحمية. الاختبار أعاد HTTP 200 للإسقاط العام و0 منتج منشور في QA حاليًا؛ لذلك الحالة المرئية الصحيحة هي «لا توجد منتجات منشورة حالياً»، لا خطأ 401 ولا بطاقات اختبار مصطنعة. لا يمكن إثبات بطاقة منتج حقيقية دون نشر منتج QA من لوحة المالك.

### التحقق الفعلي

- بناء Flutter Web Release بمتغيرات QA: **نجح**. الخادم المحلي يخدم `build/web` الحالي؛ بصمة `main.dart.js` المخدومة تطابق ناتج البناء.
- Chrome مستقل بعرض نافذة فعلية 1440×960 CSS px (Desktop) أظهر `/services` و`/shop` مع شريط الموقع بدل شريط الهاتف. التقطت صورًا فعلية:
  - `work/screenshots/web-root-cause-20261117/services-desktop-1440-final.png`
  - `work/screenshots/web-root-cause-20261117/shop-desktop-1440-final.png`
  - `work/screenshots/web-root-cause-20261117/services-mobile-390-final.png`
  - `work/screenshots/web-root-cause-20261117/qa-staff-login-desktop-1440-ready.png`
- صورة الكمبيوتر تظهر حالة QA الفعلية الخالية من الخدمات المنشورة، مع حقل البحث والتصنيفات والحالة الفارغة وشريط الموقع، ولا تستخدم بيانات أسعار أو خدمات مختلقة. صورة الموبايل تظهر التخطيط الأصلي مع شريط التنقل السفلي؛ لا يوجد شريط هاتف في الكمبيوتر.
- ملفات `flutter_bootstrap.js` و`main.dart.js` حُمّلت في Chrome بنجاح على الصفحات المعاينة؛ لم يكن التطبيق صفحة بيضاء. أزيلت Service Worker/cache الخاصة بملف Chrome المؤقت أثناء التحقق، وأُعيد التحميل من البناء الحديث.
- فحص الرoutes السابق على 19 مسارًا مباشرًا، بما في ذلك الصفحات العامة والشخصية والإدارية، أثبت وجود Flutter view؛ لم تتغير منظومة المسارات في هذه المرحلة. اختبارات الرجوع/التحديث والحراسة السابقة ما زالت المرجع للمنطق غير المتأثر.
- `flutter analyze lib/main.dart lib/customer_visuals.dart lib/app_config.dart test/auth_failure_message_test.dart`: **نجح دون ملاحظات**.
- اختبارات مركزة (`auth_failure_message_test`, `public_navigation_test`, `customer_catalog_tile_locale_test`, `widget_test`): **8 ناجحة**. تغطي تمييز فشل الاتصال عن بيانات الدخول الخاطئة، تنقل الزائر، تخطيط سطح المكتب، ترجمة الخدمات، وعدم تحويل خطأ ملف العميل إلى خطأ شبكة.

### ما بقي يدويًا أو محدودًا ببيانات QA

- شاشة دخول المالك التجريبي مفتوحة في Chrome على `/staff-login` من دون أي بيانات مدخلة. سجل Auth الحالي في QA لا يحتوي عنوان البريد الذي زُوّد سابقًا؛ لا أستطيع تأكيد أن كلمة المرور التي يعرفها المستخدم تخص حساب QA الموجود. بعد أن يدخل المالك عنوان البريد الموجود في مستخدمي Auth لمشروع QA وكلمة مروره بنفسه، يمكن فحص النتيجة دون إرسال بيانات الدخول للمحادثة. لم أغير كلمة مرور أو حسابًا.
- لم تظهر منتجات أو خدمات في الإسقاط العام الحالي لمشروع QA، فلا يمكن اختبار عرض بطاقة فعلية أو حجز حقيقي دون إضافة بيانات QA منشورة من لوحة المالك. لا تُستخدم بيانات وهمية.
- رد 401 على `get_customer_payment_options` لزائر غير مسجل اختياري ومتوقع؛ الواجهة تعود إلى خيار النقد وتبقي الدفع أونلاين غير مفعّل. لا يرتبط ذلك بخطأ تحميل منتجات المتجر.
- اختبارات شاشات المالك/الموظفين بعد مصادقة حقيقية معلقة حتى إدخال المستخدم بيانات حساب QA. لا نشر، لا اتصال بمشروع الإنتاج، ولا كتابة إلى QA.

### الحالة الحالية والاستعادة

- نافذة Chrome المحلية المستقلة تعرض نموذج دخول الموظفين/المالك بحساب QA، جاهزة لإدخال المستخدم بياناته بنفسه. عنوان المعاينة المحلي: `http://127.0.0.1:8790/#/staff-login`.
- البناء المحلي مربوط بمشروع `sabiha-hub-qa` فقط. إعداد QA الخاص موجود خارج المستودع في `/tmp`، ولم يُنسخ إلى الصور أو نقطة الاستعادة.
- اختبارات البناء والتحليل شغلت على الكود المحلي فقط. لم يحدث `git commit` أو `push` أو نشر أو تعديل إنتاج.
- نقطة الاستعادة الجديدة: `/Users/user/sabiha_hub_backups/web-desktop-auth-root-cause-20261118T0012Z`؛ تتضمن المصدر المتأثر والاختبارات وصور Chrome ومعلومات الدليل دون ملف إعداد QA. تم التحقق من جميع البصمات في `SHA256SUMS` وكانت كلها `OK`.
- نقطة الاستعادة/النسخ السابقة محفوظة ولم تُمس.

### الاستئناف

1. على شاشة `/staff-login`، يدخل المستخدم بنفسه بريد وكلمة مرور حساب المالك الموجود في Authentication لمشروع `sabiha-hub-qa`؛ لا تُشارك كلمة المرور هنا. إذا ظهرت `Invalid login credentials` بعد إثبات أن البريد هو نفسه على صف Auth، يراجع المستخدم مسار الاستعادة الذاتي الموجود داخل التطبيق، من دون حذف الحساب أو استبداله.
2. بعد نجاح دخول المستخدم، اختبر لوحة المالك وأدوار QA فقط. لإثبات بطاقات الخدمات والمنتجات، انشر عناصر اختبار حقيقية داخل QA من واجهة المالك، ثم أعد فحص الإسقاط العام. لا تنقل عناصر من الإنتاج.
3. أبقِ استضافة Cloudflare/النشر والدفع والإشعارات الحقيقية خارج النطاق دون موافقة صريحة.

### استعادة كلمة مرور مالك QA — بانتظار إدخال المستخدم — 18 نوفمبر 2026

- تحققنا مجددًا عبر Supabase MCP أن المشروع هو `sabiha-hub-qa` بالمعرّف `aspijgoujajgyfgvdcav` وحالته `ACTIVE_HEALTHY`.
- يوجد حساب Owner واحد نشط ومؤكد وغير محظور، مرتبط بمعرّف Auth الحالي والدور `owner` في `staff_profiles` مع الصلاحيات. لم يُحذف أو يُنشأ أي حساب، ولم تُعدّل كلمة المرور.
- البريد المرتبط بالحساب لا يطابق البريد الذي أُرسل سابقًا للمحادثة؛ عُرض للمستخدم بشكل مخفي فقط. أكّد المستخدم أنه يملك صندوق البريد المرتبط بالحساب الحالي.
- اتصال DNS/Auth لمشروع QA سليم: اسم المضيف يحل بنجاح وAuth health أعاد HTTP 200. لذلك أخطاء الدخول المتبقية ليست خطأ DNS في النسخة الحالية؛ لم تُجرَ محاولة مصادقة أو فحص كلمة المرور.
- فُتحت شاشة الاستعادة الذاتية من النسخة المحلية المتصلة بـQA: `http://127.0.0.1:8790/#/forgot-password`. لم يُرسل رمز بريد بعد. على المستخدم إدخال بريد Auth الحالي، طلب رمز الاستعادة، ثم إدخال الرمز وكلمة المرور الجديدة بنفسه في النموذج. لا تُطلب كلمة المرور أو OTP في المحادثة أو الطرفية.
- بعد نجاح الشاشة وتأكيدها تغيير كلمة المرور، يرجع التطبيق إلى تسجيل دخول العميل؛ عندها أعد فتح `/staff-login` ودع المستخدم يختبر دخول المالك بنفسه، دون قراءة أو التقاط بيانات الاعتماد. لا يمكن للوكيل تأكيد نجاح التغيير أو الدخول قبل أن ينفذ المستخدم ذلك ويبلغ بالنتيجة.
- لا تغيير على قاعدة الإنتاج أو الموقع الرسمي؛ لا كتابة مباشرة إلى قاعدة QA، ولا نشر.

### إصلاح رابط استعادة كلمة مرور QA — 18 نوفمبر 2026

- السبب الجذري مؤكد: `ForgotPasswordScreen` كان يستدعي `resetPasswordForEmail(email)` دون `redirectTo`؛ Auth استخدم Site URL محليًا، لذلك وضع `127.0.0.1:8790` في رابط البريد. المستخدم أكد أن رسالة الاستعادة تصل، والمشكلة في الوجهة.
- حفظت نسخة قبل التعديل في `work/checkpoints/qa-password-recovery-redirect-20261118T0615Z/` للملفات `lib/main.dart` و`lib/app_config.dart` و`PROJECT_HANDOFF.md`؛ تحققت من تطابق SHA256 لكل نسخة.
- أضفت واجهة استعادة منفصلة بسيطة في `tools/qa-password-recovery-site/` (عربية افتراضيًا مع الإنجليزية)، بلا بيانات عملاء أو لوحة تطبيق. تعمل بطلب الاستعادة عبر Auth QA مباشرة، وتعالج رمز recovery في الذاكرة فقط، تمسح fragment قبل أي طلب، لا تحفظ الرمز أو كلمة المرور ولا تسجلها. الإعداد الذي يفعّل الرابط في Flutter مقيد ببيئة `staging` ومضيف مشروع QA فقط، ويتطلب `QA_PASSWORD_RECOVERY_URL` من نوع HTTPS على `pages.dev`؛ لا يؤثر على المشروع الرسمي.
- اختبار JavaScript محلي ببيانات اصطناعية فقط نجح: تحويل الرابط إلى شاشة تعيين كلمة المرور، رفض نوع رمز غير recovery، مسح access/refresh fragments من شريط العنوان، إرسال تحديث كلمة المرور مرة واحدة، مسح حقلي كلمة المرور، وعدم استخدام storage أو console. لا اتصال فعلي بنقطة تحديث المستخدم، ولا كلمة مرور/رمز/رسالة بريد حقيقية.
- `flutter test test/qa_password_recovery_config_test.dart`: PASS. `flutter analyze lib/app_config.dart lib/main.dart test/qa_password_recovery_config_test.dart`: PASS. `node --check tools/qa-password-recovery-site/recovery.js`: PASS. فحص الملفات أكد عدم وجود localhost أو `service_role` فيها.
- محاولة Supabase Edge Function كصفحة HTML فشلت كخيار تقني: نُشرت وظيفة `qa-password-recovery` على QA فقط، لكن اختبار HTTP أظهر أن المنصة تعيد HTML كـ`text/plain` وتفرض CSP `default-src 'none'; sandbox`؛ لذلك الصفحة لا يمكن أن تعمل من Edge Function. لم ترسل بريدًا، ولم تُنفذ Auth أو قاعدة بيانات. لا تستخدم هذه الوظيفة كوجهة استعادة. يجب حذفها/تعطيلها لاحقًا عبر إدارة Supabase بعد توفر وسيلة الإدارة؛ لا تعرض المفتاح العام وحده على أنه سر.
- أعددت صفحة مستقلة للنشر المجاني على Cloudflare Pages؛ لم يحدث نشر حتى الآن. `wrangler login` طلب OAuth بصلاحيات واسعة جدًا، فأوقفته ولم أطلب موافقة على نطاق الصلاحيات هذا. لا يوجد Cloudflare token في البيئة الحالية. استخدم فقط API token المحدد لـPages الذي أدخله المالك محليًا في مطالبة مخفية، ولا تحفظه في الملفات أو Git أو المخرجات.
- يلزم كذلك إضافة العنوان النهائي للصفحة إلى Supabase QA فقط ضمن Authentication → URL Configuration → Redirect URLs. لا تتوفر في أدوات الإدارة الحالية صلاحية تعديل Auth URL Configuration، ولا ينبغي استخدام SQL لذلك. لا ترسل رسالة استعادة جديدة قبل نشر صفحة الاستعادة الثابتة، إضافة العنوان والتحقق منه بطلب QA اصطناعي لا يرسل بريدًا، ثم اختبار الصفحة على الرابط الحي.
- الاختبار الكامل برابط صالح لم ينفذ: لا يمكن إثبات تغيير كلمة مرور حقيقي دون إصدار رابط استعادة جديد ووصول صندوق بريد المالك. لم أرسل رسالة جديدة ولم أغير الحساب أو UID أو دور owner أو بيانات الإنتاج.
- الخطوة التالية: مواصلة إعداد صفحة Cloudflare Pages المجانية عبر token محدود الصلاحيات في مطالبة Terminal مخفية، ثم اختبار الاستجابة والأمان بالعربية/الإنجليزية، فتح شاشة الاستعادة من QA، تحديث Supabase QA Redirect URL يدويًا أو بأداة إدارة مصرح بها، واختبار رد Auth بعنوان وهمي غير مسجل. بعد نجاح ذلك فقط يُطلب من المالك إرسال رسالة استعادة جديدة وتجربة الرابط بنفسه.
- تحديث التنفيذ: اختبر `tools/qa-password-recovery-site/` بخادم HTTP محلي مؤقت؛ الصفحة وCSS وJS وملف إعداد QA أعادت HTTP 200، مع تحقق أن الملف المرسل يخص QA وأن المفتاح العام لم يُعرض في المخرجات. أُوقف الخادم بعد الاختبار. اختبار Node المحاكي وFlutter test/analyze ما زالت جميعها PASS.
- محاولة تفويض Wrangler ذات الصلاحيات الشاملة أُلغيت قبل التفويض. مطالبة إدخال token في Terminal أُلغيت أيضًا قبل إدخال أي قيمة؛ لا يوجد token محمّل لدى العملية ولا مطالبة نشطة. لا حاجة لإعادة فتحها ضمن عمل AI/الإشعارات، واستعادة كلمة المرور مؤجلة لمراجعة المالك غدًا.

## متابعة Sabiha AI والإشعارات — 18 نوفمبر 2026

### مساعد المالك المجاني

- فحصت مجددًا مشروع Supabase QA فقط (`aspijgoujajgyfgvdcav`, `ACTIVE_HEALTHY`)؛ دالة `public.get_owner_business_insights(date,date)` موجودة، وامتياز التنفيذ متاح لـ`authenticated` ومرفوض عن `anon`. لا تزال مقاييس الحجوزات والفواتير والمصروفات والكتالوج المنشور في QA صفرًا؛ لذلك لم تُنشأ عينة أو نتيجة تحليليّة مصطنعة.
- عدّلت `supabase/functions/owner-evidence-advisor/handler.ts` لتسمح، عند غياب إعداد أصل مخصص، بأصلَي QA المحليين المحددين فقط: `http://127.0.0.1:8790` و`http://localhost:8790`. لا يوجد wildcard؛ أي أصل آخر يُرفض. أضيف اختبار لهذا الحد في `supabase/functions/tests/owner_evidence_advisor_test.ts`.
- شغّلت الاختبار المركز عبر `npx --yes deno test supabase/functions/tests/owner_evidence_advisor_test.ts`: **10 ناجحة، 0 فاشلة**. شملت اختبارات عدم استدعاء أي مزود مدفوع، رفض المستخدم غير المصادق/غير المالك في المحاكاة، رفض الأصل غير الموثوق، ونجاح preflight للأصل المحلي المحدد.
- نُشرت Edge Function `owner-evidence-advisor` إلى **QA فقط**، بالإصدار 1 و`verify_jwt=true`؛ لا مفاتيح أو بيانات إنتاج ولا مزود ذكاء اصطناعي مدفوع. فحص HTTP حي: preflight للأصل `127.0.0.1:8790` أعاد 204، والأصل `https://attacker.example` أعاد 403، وطلب POST بلا جلسة أعاد 401. هذا يثبت الربط والرفض المجهول، **ولا يثبت جوابًا موجبًا بحساب المالك**.
- لم نختبر سؤالًا موجبًا داخل Edge/المتصفح لأن المستخدم أجّل مشكلة دخول المالك إلى مراجعته غدًا؛ لم نطلب كلمة مرور أو رمزًا ولم نستخدم الحساب. مساعد Sabiha الحالي يظل قوالب أدلة حتمية محدودة، وليس محادثة عامة أو نموذج تعلم آلي. الربح الفعلي والتنبؤات والسببية تظل غير متاحة مع نقص التكلفة/البيانات. لا تصف التحليلات التسع أو التوقعات كأنها مكتملة.

### الإشعارات

- الموجود: واجهة الحملات التسويقية في `lib/owner_notifications.dart` لإدارة المسودات والجدولة والشرائح؛ الإرسال الفوري معطل. مركز `lib/app_inbox.dart` وإشارات Realtime القائمة يقدمان إشعارات طلبات استرجاع الزيارات فقط مع صلاحياتها الحالية.
- الفحص كشف أن `private.app_inbox_events` مقيد حاليًا بمصدر `visit_recovery` وبمستلمي العميل أو مجموعة المالك النشط؛ لا توجد بعد تغطية إشعارات عمليات الكاشير والموظفين/الحجوزات والمخزون والمصروفات والشكاوى والتقييمات والتوظيف ضمن مركز إداري موحد. جدول `public.business_notifications` الموجود في مخطط QA موروث ومغلق عن أدوار التطبيق، ولم يُفتح أو يُستخدم كاختصار أمني.
- دوال إرسال الطلبات/انتهاء المستندات/الحملات وFCM غير منشورة في QA، ولا أسرار FCM أو جدولة مفعلة. لم يُرسل Push/SMS/WhatsApp حقيقي، ولم يُجر أي إرسال لعميل.
- امتيازات مركز الإشعارات الحالي تحققت بالقراءة: `anon` لا يستطيع استدعاء RPC، و`authenticated` يستطيع فقط عبر حارس الجلسة والدور في الدالة. لم تُغيّر سياسات قاعدة البيانات.

### الخطوة التالية والقيود

1. بعد تجربة المالك بنفسه غدًا، يختبر سؤالًا عربيًا وآخر إنجليزيًا من لوحة المالك على QA، ويتأكد أن الإجابة ومصادرها تطابق RPC؛ لا يُعاد اختبار رفض CORS أو الاختبارات العشر دون تغيير الكود.
2. تصميم وتنفيذ إشعارات تشغيلية إدارية مستقلة: إعدادات مالك لكل نوع، مستلم/فرع مصرح به، سجل غير قابل للتلاعب، منع التكرار، وإنشاء أحداث من مصادر الحجز والكاشير والمخزون والوثائق والشكاوى والتوظيف. لا توسّع جدول إشعارات العميل القديم ولا تمنح `authenticated` وصولًا مباشرًا إلى الجداول الخاصة.
3. استكمال التحليلات التي تتطلب بيانات تشغيلية: لا يوجد حاليًا QA كافٍ للتنبؤ أو ربح حقيقي أو تحليل فعالية تسويق، ولا تصدر نتائج حتى توفر مصادر تكلفة وإيراد حقيقية قابلة للمقارنة.
4. تعذر إجراء اختبار إيجابي للمالك في غيابه بموجب طلبه؛ مشكلة تسجيل الدخول والاستعادة مؤجلة للمراجعة البشرية. لا تغيير على Auth أو الحساب أو الإنتاج.

- نسخة ما قبل التعديل: `work/checkpoints/ai-notifications-before-20261118T025231Z/` مع `SHA256SUMS.txt`. لا commit أو push أو نشر للموقع. نشر Edge أعلاه يخص مشروع QA فقط.

## مركز إشعارات الإدارة ومراجعة Sabiha AI — 18 نوفمبر 2026، 08:05 GST

### ما نُفّذ

- أضيف مركز مستقل للمالك والموظفين في `lib/admin_notification_center.dart` وربط بأيقونة لوحة الإدارة لكل الأدوار. يعرض المقروء وغير المقروء، عداد غير المقروء، مرشح النوع، التحديث اليدوي والتحديث الدوري أثناء فتح الشاشة. عند انتهاء/تبدل جلسة الحساب تُمسح القائمة والإعدادات من الواجهة.
- شاشة المالك فقط تعرض تشغيل/إيقاف الأنواع وتحديد ظهورها للمدير/الموظف/الكاشير. يتطلب حفظ القاعدة نسخة متوقعة، ويثبت المالك دائمًا ضمن المستلمين لمنع فقدان المتابعة. لا يملك الموظف زر إعدادات ولا يقرأ إعداداتها من العميل.
- أضيف مخطط خاص ومشغلات داخلية في ترحيلين QA: `20261118035759_owner_admin_notification_center.sql` و`20261118040138_admin_notification_bounds_and_order_copy.sql`. أنواع الحدث: الحجز الجديد/تغير الحالة، الطلب/الفاتورة التي تحتاج مراجعة الكاشير، نفاد المخزون المسجل إلى صفر، المصروفات، تنبيه المستند، الشكاوى، التقييمات، طلبات التوظيف، واعتماد الرواتب وتعديل المستحقات. النصوص قوالب عامة ثابتة؛ لا تُنسخ أسماء العملاء أو أرقامهم أو نص الشكوى/المراجعة أو المبالغ إلى مركز الإشعارات.
- أحداث السجلات ثابتة وغير قابلة للتعديل؛ إشعار المصدر يُمنع تكراره بمفتاح مصدر/نوع/مراجعة. حالة القراءة لكل مستخدم لا تتيح الوصول لسجل مستخدم آخر. تنبيهات الفروع لا تظهر إلا لموظف له ارتباط الفرع، وتنبيهات الكاشير تحتاج صلاحية الكاشير أو إعدادًا صريحًا من المالك. السجلات بلا فرع تبقى للمالك فقط.
- الإشعارات داخلية فقط: لا FCM، ولا Push أو بريد أو SMS أو WhatsApp أو رسائل تسويقية. لم يُعدل صندوق العميل الخاص باسترجاع الزيارات ولا جدول `business_notifications` القديم.

### الاختبار والدليل

- طُبقت الترحيلات على `sabiha-hub-qa` فقط. سجل QA يعرض الإصدارين `20261118035759` و`20261118040138`. لم يُتصل بالإنتاج.
- فحص QA بعد التطبيق: تسعة أنواع افتراضيًا للمالك فقط، RLS مفعّل على الجداول الخاصة الخمسة، لا امتياز مباشر لـ`authenticated` على جداول الأحداث/الإعدادات، و`anon` لا ينفذ RPC. المسارات المطلوبة لـ`authenticated` متاحة فقط عبر الحارس؛ 11 مشغلًا مثبتة. عدد أحداث QA صفر، لذلك لا ندعي اختبار حدث أعمال حقيقي.
- اختبار SQL تجريبي داخل معاملة PL/pgSQL تراجع ذاتيًا أثبت منع تكرار نفس المصدر، ثم أكد أن عدد السجلات التجريبية المتبقية صفر. لم يترك بيانات اختبار.
- مستشار Supabase أظهر تنبيه معلوماتي `RLS enabled no policy` للجداول الخاصة الجديدة؛ هذا مقصود لأن الوصول المباشر ممنوع بالمنح وRLS، والقراءة/التعديل تمر عبر RPC مدقق. لا توجد صلاحيات جدول مفتوحة.
- اختبارات واجهة جديدة `flutter test test/admin_notification_center_test.dart`: **3 ناجحة**. تغطي عرض الإشعار بالعربية، وضع المقروء، حفظ إعداد المالك، وعدم ظهور إعدادات المالك للمدير؛ تمر على 390×844 و1440×900. `flutter analyze lib/admin_notification_center.dart lib/main.dart test/admin_notification_center_test.dart`: **نظيف**. فحص `pglast` لكلا الترحيلين: **نجاح نحوي**، كما نُفذا على QA.
- لم يُختبر تسجيل دخول مالك إيجابي أو موظف حقيقي/عزل عدة فروع؛ حسابات QA الموظفين غير جاهزة، ومالك QA مؤجل كما طلب المستخدم. سياسة إعدادات المالك جرى اختبارها في Widget fake فقط، وليس بكتابة فعلية بصلاحية المالك.

### Sabiha AI — الحالة الدقيقة

- ما هو موجود: مساعد مجاني بقوالب أدلة مغلقة وتسعة أسئلة، RPC مالك لفواتير/نقد/مصروفات/حجوزات/منتجات نشطة ومراجعات، وحدود صريحة تمنع حساب الربح والتوقع والسببية مع نقص البيانات. Edge `owner-evidence-advisor` المنشورة على QA فقط؛ اختبارات Edge السابقة 10/10 وفحوصات CORS/رفض غير المصادق ما زالت الأدلة الحالية.
- ما لم يكتمل: محادثة طبيعية عامة ليست متاحة؛ الإجابات محصورة في القائمة. تحليلات الولاء والعروض والشراء والتوظيف والمستندات والشكاوى ومقاييس الموظفين ليست ضمن لوحة الأدلة الحالية. لا توقع ضغط حجوزات أو عمالة، ولا What-if مالي، ولا ربح فعلي. QA لا يحوي بيانات أعمال كافية لإثبات تحليلات أو نتائج مالية.

### القيود والخطوة التالية

1. بعد أن يسجل المالك بنفسه في QA، اختبر القراءة والإعدادات من شاشة الإدارة ودور موظف QA حقيقيًا؛ لا تطلب كلمة مرور أو OTP ولا تغير الحساب.
2. اختبر مصدر حدث واحد لكل نوع باستخدام سجلات اختبار قابلة للتراجع في QA، ثم فحص نطاق الفرع/الكاشير بتسجيل موظف QA مخصص إذا أنشأه المالك. لا تزرع أحداثًا مزيفة باقية.
3. المرحلة التالية لـAI: إضافة إحصاءات حتمية مجمعة ومصرح بها عن الوثائق والشكاوى والمشتريات والولاء والتقييم حسب الموظف، ثم فصل صافي التحصيل والتكلفة عن الربح؛ لا تنشئ توقعًا أو What-if من دون تاريخ وتكاليف موثوقة. احتفظ بالأسئلة المدعومة فقط.
4. FCM/APNs والبريد/Push الخارجي والجدولة عبر خدمة خارجية والنشر ما زالت معطلة وتحتاج إعدادات وأجهزة/موافقة. تعذر اختبار كامل من المتصفح بحسابات حقيقية لأن تسجيل دخول المالك مؤجل.

- نقطة ما قبل هذه المرحلة: `work/checkpoints/admin-notifications-before-20261118T034630Z/` وبصماتها سليمة. حالة Git ما زالت غير ملتزمة كما كانت؛ لم أنفذ commit/push. لا نشر للموقع، لا تغيير إنتاج، ولا معاملات دفع أو إرسال خارجية.

### Sabiha AI evidence expansion and notifications UI verification — 18 Nov 2026, 08:25 GST

- Extended the owner-only `get_owner_business_insights` evidence snapshot on QA (`aspijgoujajgyfgvdcav`) with recorded card-terminal net collections, order-linked loyalty movement count, coupon redemptions, active-flag offers, branch complaints count, company-wide documents expiring within 30 days, and pending recruitment count. Local migration `supabase/migrations/20261118041625_owner_operational_ai_evidence_metrics.sql` matches QA migration version `20261118041625`.
- SQL function remains `SECURITY DEFINER` with fixed `search_path=pg_catalog`; it requires an authenticated active Owner, limits the date range to 366 days and reads only the active default branch except company-wide document expiry count. QA metadata checks confirmed the authenticated grant, no anon grant, owner guard, date guard and branch guard. No client/staff identity or narrative is returned.
- Updated the Flutter owner evidence overview and assistant validator/catalog to display all 16 evidence facts. Added a short curated set of Arabic/English natural-language question variants; unsupported questions remain rejected. This is a free deterministic evidence assistant, not a general generative model. No paid model/provider is called. Actual profit, gateway fees, demand/staffing forecasts, individual employee productivity, causal marketing attribution and purchase recommendations remain unavailable or unsupported.
- Deployed `owner-evidence-advisor` to QA only, version 3, with `verify_jwt=true`. Live checks: missing bearer `401`, permitted loopback preflight `204`, untrusted origin `403`. No owner credential or token was used.
- QA aggregate inspection for the prior 30 days found zero active invoices, payment events, expenses, bookings, complaints and recruitment applications. These are actual QA counts; consequently no non-zero trend or financial conclusion is available. No sample/demo figure was inserted into QA.
- Flutter targeted tests across `admin_notification_center`, `free_owner_assistant`, `free_owner_chat`, and `owner_business_insights`: 29 passed. Arabic/English layouts covered 390px and 1440px widget sizes; owner-setting UI is exercised through a fake gateway only. Flutter analyze on the six touched application/test files passed. Deno advisor/evidence tests: 26 passed. PostgreSQL parser, JSON fixture validation and `git diff --check` passed.
- The existing notification center remains internal only: no FCM/APNs, external campaign, SMS, WhatsApp, email or scheduled customer delivery was activated. The rollback-only trigger check and trigger inventory remain as documented above.
- Still pending: owner-positive RPC and save/read of notification settings, real staff role/branch isolation using signed-in QA identities, a browser/device test with the owner's private login, notification production-flow test using controlled QA events, and any push/device delivery verification. Owner sign-in and password recovery remain deferred; no Auth account, password or permission was changed. Production and the official website were untouched; no publish, payment or paid service was activated.
- Next: after the owner independently signs into QA, verify one Arabic and one English live evidence question, then test owner category settings and a least-privilege employee/cashier across branch boundaries. Until then, continue only local/code-based work and do not claim live owner/staff RBAC completion.

### Sabiha AI: quality and received-purchase evidence — 2026-11-18 08:37 Asia/Dubai

- Extended the QA-only owner evidence RPC with two aggregate facts from existing tables: `quality_pass_rate` from branch-linked service quality checks (null when there are no checks), and `received_purchase_costs` from received purchase orders in the selected period. These are explicitly not employee scores, forecasts, or purchase recommendations. No personal identifiers are returned.
- Applied QA migration `20261118043609_owner_ai_quality_purchase_metrics` to `aspijgoujajgyfgvdcav`; local migration filename now matches QA history. Catalog check confirms authenticated execution, anon denial, both facts present, and the active-owner guard remains in the function.
- Deployed `owner-evidence-advisor` to QA as version 4 with `verify_jwt=true`. Live checks: unauthenticated POST 401; allowed QA-local preflight 204; untrusted-origin preflight 403.
- Recent QA evidence remains empty: active invoices 0, payment events 0, expenses 0, bookings 0, complaints 0, quality checks 0, received purchases 0. Therefore there is no basis for actual profit, trends, quality-rate results, or purchasing recommendations yet.
- Verification: targeted Flutter tests (notification center, evidence templates, chat and insight labels) all passed (29 tests); targeted Flutter analyze clean (6 files); Deno assistant/advisor tests 26 passed; new SQL parsed; fixture JSON and `git diff --check` passed.
- Owner login remains explicitly deferred. No positive authenticated owner response or live role/branch test was performed. The new facts and migration are QA-only; no production, official site, payment, push, or paid AI service was touched.
- Next: after the owner independently signs in to QA, verify these two topics against live evidence (including honest empty states), then validate role/branch scoping with actual QA cashier/employee identities. Continue notification event producer coverage separately; do not treat UI/fake-gateway tests as proof of live event delivery.
- Notification status reconciliation: QA catalog inspection confirms 11 installed source triggers across bookings, cashier orders/postings, zero-stock movements, expenses, document alerts, complaints, reviews, recruitment, payroll approvals, and payroll adjustments. The nine configured categories are bookings, cashier, complaints, documents, expenses, inventory, payroll, recruitment, and reviews. Event storage is still empty, so this verifies installed producers/settings and private table grants—not successful durable delivery from each source. Direct `authenticated` and `anon` table reads are denied and RLS is enabled.

### المدخل العام للوظائف والتقديم دون حساب — 2026-11-18

- أضيف «الوظائف المتاحة / Careers» كمدخل مستقل في قائمة الموقع الجانبية العامة، وكعنصر في تنقل الكمبيوتر، مع بقاء رابط دخول الموظفين في الفوتر العام فقط. لا يوجد اعتماد على رابط أسفل شاشة تسجيل دخول الموظفين.
- أضيفت دعوة بارزة في الرئيسية «انضم لفريق Sabiha Hub / Join the Sabiha Hub Team» وزر يفتح المسار المسمى `/careers` مباشرة. رابط القائمة الجانبية يستخدم المسار نفسه.
- فحص الكود أكد أن `/careers` شاشة عامة تعرض الوظائف المنشورة فقط؛ التقديم لا يحتاج حسابًا، والنموذج الحالي يطلب الاسم ووسيلة اتصال (البريد أو الهاتف)، والسيرة الذاتية اختيارية. CV يبقى PDF اختياريًا ويُرفع إلى منطقة الحجر الخاصة بعد إرسال الطلب؛ لم تتغير لوحة المالك أو قواعد مراجعة المتقدمين.
- QA الفعلي: امتياز anon لاستدعاء `public.recruitment_action` موجود، وقراءة `jobs` بدور anon نجحت. لا توجد وظائف منشورة حاليًا. لاختبار التقديم الإيجابي دون ترك بيانات، أُنشئت وظيفة وطلب مرشح اصطناعيان في معاملة QA بدور anon ثم أُلغيت المعاملة؛ أعاد المسار `received`، وبعد rollback تأكد صفر صفوف للوظيفة والمرشح والإشعارات. طلب `owner_read` بدور anon رُفض بـ`Active owner required`. لم يُرفع CV في الاختبار.
- اختبارات الواجهة المستهدفة `test/public_landing_test.dart` و`test/recruitment_test.dart`: **18 ناجحة**، شملت زر الرئيسية والقائمة الجانبية/تنقل الكمبيوتر والفوتر، العربية RTL بعرض 390، الإنجليزية بعرض 1440، تقديم بلا حساب دون CV، واختبار CV الاختياري وإعادة رفعه. `flutter analyze` للملفات الخمسة: نظيف.
- لم يُنشر الموقع. لا تغيير على الإنتاج أو Auth المالك. المتبقي: نشر وظيفة تجريبية من حساب المالك واختبار تفاصيل إعلان حي على QA بعد أن يسجل المالك بنفسه؛ لم يحدث أي إرسال أو تخزين دائم لطلب اختبار.


### Auth/navigation hardening and launcher icon — 2026-11-18

- **Root cause fixed in code:** cold startup previously treated any cached Supabase `currentUser` as an authenticated customer and routed to the customer dashboard. Personal routes and some vehicle actions also relied on that cached identity or opened a screen directly; the vehicle add button could appear before profile verification. This could expose customer UI after restoring an old session. We cannot determine whether the Samsung incident came from a persisted session because that handset was not connected for inspection.
- Added `lib/customer_session_guard.dart`: requires a current session, validates it against Supabase Auth (`getUser` and matching UUID), rejects staff identities, and requires the customer profile UUID to match. It reacts to auth changes and app resume; an unavailable network shows retry rather than silently treating the user as signed out.
- Updated `lib/main.dart`: startup keeps public home public for customers; public services, pricing, offers, packages, shop and careers remain guest-accessible. Booking/account/vehicles/orders/reviews/complaints/inbox/customer routes are gated. Login preserves the intended destination, and direct vehicle open/update/delete operations re-check the verified owner. UI checks complement, and do not replace, QA RLS.
- **QA RLS review (read-only):** `customers` and `vehicles` have RLS enabled. Customer rows are constrained to `id = auth.uid()`; vehicle read/write rules are constrained to the authenticated customer UUID, with ownership checks on writes. No policies were changed and no production project was queried.
- **Exact provided icon installed:** the original 1254×1254 reference is preserved as `assets/sabiha_app_icon_reference.png`; Android legacy density icons, Android adaptive foreground/background, and all iOS AppIcon slots were generated by resizing only (no crop/recreation). Package/bundle id remains `com.sabihahub.app`. Small icon preview was visually inspected.
- **Verification:** focused Flutter navigation/auth/UI tests: **25 passed**; analyzer on the changed guard/main/test files: **no issues**. Web release build for QA config: passed. iOS simulator no-codesign build: passed. ARM64 QA debug APK build: passed at `build/staging/android/sabiha-hub-qa-android-arm64-debug-v2.apk` (versionCode 2002; same application id and debug certificate as the prior v2 QA APK, so it can update in place). SHA-256: `0954de91a74da555e8232799bc4f2b38a7ddb50d6afe471d863682dfd052372d`.
- Full Flutter suite previously completed with **770 passed, 13 skipped, 13 failed** across existing report/offline-walk-in/cashier/loyalty areas. One initial welcome UI failure was related to a login-return parameter and passed in the later focused rerun; the full suite was not rerun after that fix. Do not describe the full suite as clean.
- **Device limitation:** no Samsung device was attached to this Mac, so this APK was not installed or exercised on the handset here. The iPhone simulator app compiled, but simulator installation stalled and was safely interrupted; runtime launch remains unverified. The simulator is now shut down. Need user/device testing for Samsung persisted-session behavior and install/launch; need iPhone signing/APNs/device setup for iPhone runtime.
- No account/password change, no Auth or RLS write, no customer data access, no production change, no website publication, no payment, and no push message. All existing Git changes were preserved uncommitted.
- **Next:** install the APK over the existing QA app on Samsung without uninstalling, then test fresh guest, persisted session, sign-in/out, expired session, relaunch, back navigation and own/other-user vehicle denial. If any issue remains, capture only non-secret screen/error information; do not share tokens/passwords.

## Language-switch lifecycle fix and customer Push readiness — 2026-11-18

### Implemented
- Root cause of `Looking up a deactivated widget's ancestor is unsafe`: language switching previously searched upward from the active drawer/page `BuildContext` while the app root and route tree could rebuild. The toggle now calls the app-level language controller directly; delayed preference reads/writes are guarded after disposal. Regression coverage also caught and fixed a stale locale snapshot on the web landing page.
- Chrome regression uncovered a public web booking/login route mismatch: `/booking` route generation bypassed the intended login screen. Login now carries the booking intent through `/login` and returns to the requested route after authentication.
- Customer permission education and OS permission request are presented at first app startup when supported; the customer can decline. The customer settings page displays the actual OS permission state, supports operational preferences and an explicit marketing opt-in, and offers the phone's notification settings when permission is denied. Marketing remains off until explicit opt-in.
- Push token registration is gated by OS permission, saved customer consent, verified Supabase user, and matching active customer profile. Token refresh is handled; sign-out attempts to unregister the current device before clearing the session. Token values and user identifiers are not written to debug logs. Safe internal deep links and duplicate foreground-message suppression are implemented.
- Android and iOS remain on Firebase QA configuration while Supabase remains the identity/database source. No production configuration or database was changed and no push message was sent.

### Verification performed
- Targeted Flutter tests: 33 passed, including language rapid-toggle/persistence/disposal, notification policy/settings, session guard, public navigation and web booking-intent regression. Chrome platform run also passed 33/33.
- `flutter analyze` for the changed Dart source and tests: no issues.
- Flutter Web QA build: succeeded. A local static preview was inspected in headless Chrome after allowing Flutter initialization to finish; `index.html`, bootstrap, `main.dart.js`, CanvasKit, fonts/assets and QA public data requests returned successfully. The earlier white screenshot was an early capture before first Flutter paint; later screenshots show the actual public Offers page. Evidence: `work/runtime/visual-evidence/language-push-desktop-1440.png` (1440x857) and `work/runtime/visual-evidence/language-push-mobile-390.png` (390x844).
- Android ARM64 QA debug APK v6 is available at `build/staging/android/sabiha-hub-qa-android-arm64-debug-v6.apk`, package `com.sabihahub.app`, APK SHA-256 `fac8039fee978c28b956781cb26b15d67cc2528915d24868e5df13de0f2202d`. It is debug-signed for QA sideloading. No Samsung device was attached during this session, so this build was not installed or exercised on the physical phone in this turn.
- iOS simulator build with QA configuration and `--no-codesign` succeeded; the simulator app was installed and launched in the available simulator. No real iPhone push delivery was tested.

### Still pending / limits
- Do not mark Push end-to-end complete: no real FCM message was sent (user approval required), no sender/scheduler is deployed, and foreground/background/terminated delivery plus tap-through still need a one-device Android test and an iPhone test.
- Real iOS Push requires Apple signing/provisioning and APNs credentials associated with Firebase. These are not configured here. A no-codesign simulator build does not prove APNs/device delivery.
- A separate QA customer identity is still required for account-bound token registration tests; do not use the owner account as a customer substitute.
- Physical Samsung installation/runtime and the user's real-device language/session scenarios remain to be confirmed. Keep tests and sends limited to the user's devices and only after explicit approval.
- No live push, payment, deployment, production change, owner account/password change, or paid service activation occurred.

### Next step
After the user installs APK v6 on their Samsung and approves a one-device test, verify permission status, FCM token registration under a distinct QA customer (or isolated device-only test that does not bind to the owner), foreground/background/terminated receipt, and deep-link behavior. Then review Apple Developer/APNs requirements with the user before any real iPhone push test.
- A manual Chrome interaction test also clicked the desktop language control to switch Arabic → English → Arabic at 1440px; the English page rendered in LTR and the Arabic page returned to RTL. Evidence: `work/runtime/visual-evidence/language-web-english.png` and `work/runtime/visual-evidence/language-web-arabic-restored.png`.
- The Samsung runtime stack-trace file was not present in the workspace. The lifecycle cause was isolated from the reported exception and reproduced by tracing the old ancestor lookup and stale-locale callback paths, then covered by regression tests; no raw handset stack trace is claimed.


### Final approved icon safe-area adjustment and QA APK — 2026-11-18

- Supersedes the earlier icon entry above: the approved transparent reference is `assets/sabiha_app_icon_reference.png` (SHA-256 `d35ddd1cb47201fd82d22e04f7116b166d59bc0594d89b7910bada00499032be`). The Android adaptive foreground now scales the original artwork uniformly to **66%** and centers it on the matching blue background, keeping the complete SH mark and “Sabiha Hub” wordmark inside Android's central safe area. No logo redraw or extra outer frame was added. The source master retains transparency; iOS app icons are opaque as required by iOS.
- Android launcher/adaptive assets and legacy launcher fallback use the same safe-area treatment. Circular-mask proof and rounded One UI-mask simulation: `build/staging/icon-previews/sabiha-icon-adaptive-circle.png` and `build/staging/icon-previews/sabiha-icon-adaptive-oneui.png`. These are mask simulations, **not** Samsung device screenshots.
- Built and installed QA universal Debug APK v11: `build/staging/android/sabiha-hub-qa-android-debug-v11.apk`, package `com.sabihahub.app`, versionCode `2011`, arm64-v8a + x86_64, SHA-256 `62dc504d46d631d7077d3c443a6511021e603d661072cb573f86607e3d8742df`. It is debug-signed for private QA sideloading. The existing QA signing identity and package ID were retained; the connected AVD reports installed versionCode 2011. APK v11 signing-certificate SHA-256 matches the earlier QA v6 APK: `e664e1877d4ba03fbf647fae60fdf115053946b5830320da4f79f315684762c5`. Do not uninstall the existing Samsung build before applying this update; Android should update in place and preserve app data.
- Actual Android emulator screenshots: `build/staging/screenshots/android-home-icon-v11.png`, `build/staging/screenshots/android-appdrawer-icon-v11.png`, and `build/staging/screenshots/android-app-startup-v11.png`. The circular AVD launcher shows the full wordmark. The app drawer screenshot contains an unrelated old test package, so the home-screen image is the clean presentation. The startup image is one frame, not a recording of the full animation.
- Actual iPhone 16 simulator screenshots: `build/staging/screenshots/ios-home-icon.png` and `build/staging/screenshots/ios-app-startup.png`. These are simulator captures, not a physical iPhone. ADB currently sees only the x86_64 emulator; no Samsung handset is attached. Physical Samsung/One UI appearance and physical iPhone appearance remain unverified.
- Existing animated splash, centered responsive header, and Careers placement were retained. `flutter test test/sabiha_splash_test.dart test/public_landing_test.dart`: **29 passed**. Targeted `flutter analyze` reported no issues. Flutter Web QA release build, iOS simulator no-code-sign build, and Android universal APK build/install succeeded.
- No production/site changes, database changes, publish, payment, or external push occurred. Current working changes remain uncommitted and preserved. Pre-adjustment restore point: `work/checkpoints/adaptive-icon-safe-zone-before-20261118T150500Z/`. The post-change restore point is recorded in `work/checkpoints/latest-project-checkpoint.txt`.
- **Pending before final icon approval:** install v11 on the physical Samsung and check its rounded One UI mask with the complete wordmark; inspect on a physical iPhone if available. Emulator previews cannot substitute for these checks. APK v11 is ready for private QA sideloading, but the Samsung icon test is not claimed as passed.

### تحقق دخول مالك QA — 18 نوفمبر 2026

- فحص قراءة فقط على مشروع Supabase QA `aspijgoujajgyfgvdcav`: يوجد حساب Owner نشط واحد، بريده مؤكد وغير محظور، وملف `staff_profiles` مطابق لمعرّف Auth نفسه، بدور `owner` و`is_active=true`. دور `owner` هو مصدر صلاحيات الإدارة؛ حقل الامتيازات الإضافية فارغ (`{}`).
- كلمة المرور الحالية غير قابلة للقراءة من Supabase، ولم تُغيّر ولم يُحذف الحساب أو يُنشأ بديل.
- فُتحت شاشة `/#/forgot-password` من نسخة Flutter المحلية الموجهة إلى QA على الماك. لم يُرسل طلب استعادة جديد. صفحة الاستعادة المستقلة التي تتعامل مع رابط البريد لم تُنشر؛ لذلك لا نطلب من المستخدم فتح رابط قديم يعيد إلى localhost على الهاتف.
- اختبار المصادقة الفعلي وفتح لوحة المالك ما زالا بانتظار إدخال المستخدم لكلمة مرور يختارها بنفسه. لا يمكن للوكيل إجراء الاختبار دون الاطلاع على كلمة المرور.

### منع إعادة توجيه استعادة QA إلى localhost — 18 نوفمبر 2026

- راجعت مسار Flutter: `resetPasswordForEmail` لم يمرر `redirectTo`، وصفحة الاستعادة المنفصلة في `tools/qa-password-recovery-site/` هي المسار المعد للروابط عبر الأجهزة. قيدت `AppConfig` إلى المضيف المحدد فقط `sabiha-hub-qa-password-reset.pages.dev` (HTTPS والجذر فقط)، ورفض أي مضيف `pages.dev` آخر أو مسار إضافي.
- منعت شاشة QA من إرسال طلب استعادة إذا لم تُضبط صفحة HTTPS الآمنة، حتى لا يُعاد إرسال رابط إلى عنوان الموقع المحلي. المسار المحلي غير البعيد يبقى كما كان. لم يُرسل بريد جديد ولم تتغير كلمة المرور أو بيانات الحساب.
- الاختبارات: `flutter test test/qa_password_recovery_config_test.dart` نجح؛ `flutter analyze lib/app_config.dart lib/main.dart test/qa_password_recovery_config_test.dart` بلا ملاحظات؛ `git diff --check` نظيف.
- تعذر نشر الصفحة: رابط Pages المحدد لا يحل DNS بعد، وWrangler أفاد أن الجلسة غير موثقة؛ لا يوجد Cloudflare token في البيئة الحالية. كما لا تتيح أدوات Supabase المتاحة قراءة/تعديل Auth URL Configuration، لذلك لم تُضف Redirect URL إلى allowlist ولم يُغيّر Site URL. لا يمكن اعتبار الاستعادة أو اختبار iPhone ناجحين بعد.
- المطلوب للاستكمال: مصادقة Cloudflare Pages Free محليًا (أو إدخال Pages API token محدود الصلاحية عبر مطالبة آمنة، لا المحادثة) لإنشاء/نشر الصفحة وحدها مع إعداد QA العام فقط؛ ثم إضافة `https://sabiha-hub-qa-password-reset.pages.dev/` كـRedirect URL وحيد للاستعادة في Auth QA، وبناء تطبيق QA مع `QA_PASSWORD_RECOVERY_URL` لهذا العنوان. بعد ذلك فقط يُطلب من المالك إرسال رابط جديد وتجربته على iPhone؛ تغيير كلمة المرور يتم منه ولا يطّلع عليه الوكيل.
- أضفت `tools/qa-password-recovery-site/build.py` لتجميع الملفات الثابتة وإنتاج `config.js` وقت التجهيز فقط، مع رفض أي عنوان غير رابط QA المحدد وأي مفتاح ليس publishable. اختبار التجميع بمفتاح اصطناعي نجح ولم يُحفظ مفتاح حقيقي.

### حزمة الرفع اليدوي لصفحة استعادة QA — 18 نوفمبر 2026

- جهزت `/Users/user/Desktop/Sabiha Hub QA Password Reset Upload` للرفع المباشر إلى Cloudflare Pages project `sabiha-hub-qa-password-reset`. يحتوي المجلد فقط على `index.html`, `styles.css`, `recovery.js`, `_headers`, و`config.js` المتولد بمفتاح Supabase QA من نوع publishable؛ لا يوجد service_role أو Flutter app.
- ثبتّ التحقق الصريح من origin/path للصفحة في JavaScript؛ طلب الاستعادة يضع redirect_to الثابت لعنوان Pages، وتحذف الصفحة رمز الاستعادة من شريط العنوان فور قراءته ولا تخزن كلمة المرور أو الرمز. CSP يسمح باتصال مشروع QA فقط.
- شغّلت `node tools/test_qa_password_recovery.mjs`: PASS، بما في ذلك محاكاة الطلب، تحديث كلمة المرور ببيانات اصطناعية، ومسار رفض origin غير معتمد؛ لم يصل أي طلب إلى Supabase Auth ولم تُرسل رسالة.
- الحزمة جاهزة للرفع، لكن لا رابط فعلي بعد. بعد الرفع اليدوي يجب إضافة عنوانها المطابق بدقة إلى Redirect URLs في Auth QA؛ أدوات Supabase الحالية لا تسمح بتعديل هذا الإعداد. لا تُرسل رسالة استعادة قبل ذلك.

### رابط استعادة من دخول الموظفين — 18 نوفمبر 2026

- أضيف رابط «نسيت كلمة المرور؟ / Forgot password?» أسفل كلمة مرور شاشة دخول الموظفين، ويفتح مسار `ForgotPasswordScreen` المشترك؛ لا ينشئ مستخدمًا ولا يغيّر الدور أو الصلاحيات. في QA يفتح صفحة Pages المحددة فقط. قيمة صفحة QA أصبحت الافتراضية الآمنة في `AppConfig`، وما زالت لا تُقبل إلا مع بيئة staging ومضيف Supabase QA المحدد.
- تحقق حي من Cloudflare Pages: الصفحة و`config.js` و`recovery.js` وCSS أعادت HTTP 200 مع User-Agent iPhone؛ إعداد الصفحة يشير لمضيف Supabase QA ومفتاح publishable فقط، وسياسة CSP تقصر الاتصال على QA وتمنع التخزين المؤقت والتضمين. لم يُختبر جهاز iPhone حقيقي.
- فحص redirect عبر Recover API بعناوين بريد `example.invalid` لا يرسل بريدًا، لكن كلًا من redirect المعتمد وغير المعتمد أعادا استجابة عامة 200 بسبب عدم كشف وجود الحساب؛ لذلك لا يمكن اعتبار هذا دليلًا على إعداد allowlist. Auth URL Configuration غير مكشوفة عبر Supabase MCP الحالي.
- اختبارات: `flutter test test/qa_password_recovery_config_test.dart test/staff_login_recovery_link_test.dart` نجحت (2)، `flutter analyze` للملفات الأربع نظيف، ومحاكاة صفحة الاستعادة `node tools/test_qa_password_recovery.mjs` ناجحة اصطناعيًا. لم تُرسل رسالة فعلية ولم تُحدّث كلمة المرور.
- المطلوب قبل رسالة المالك: في Dashboard لمشروع QA فقط، Authentication → URL Configuration → Redirect URLs، إضافة `https://sabiha-hub-qa-password-reset.pages.dev/` كعنوان دقيق وحيد للاستعادة. لا تغيّر Site URL ولا إعدادات الإنتاج. بعدها أعد بناء QA، ثم يطلب المستخدم الرسالة ويفتح الرابط على iPhone ويدخل كلمة مروره بنفسه؛ لا تُطلب كلمة السر أو الرمز من الوكيل.

### رابط «نسيت كلمة المرور؟» لدخول الموظفين — 18 نوفمبر 2026

- أضيف الرابط تحت حقل كلمة المرور في `StaffLoginScreen`، ويفتح شاشة الاستعادة المشتركة. في إعداد staging للـQA يستخدم تلقائيًا الصفحة المحددة `https://sabiha-hub-qa-password-reset.pages.dev/`; لا يغيّر الحساب أو الدور عند تحديث كلمة المرور.
- الصفحة المنشورة أعادت HTTP 200 للأصل وملفات config/script/CSS مع User-Agent iPhone. الإعداد العام فيها من QA فقط، وCSP يقيد الاتصالات بمضيف QA. اختبار تدفقها اصطناعيًا نجح.
- لا توجد أداة موثوقة لقراءة/تعديل `Authentication → URL Configuration` عبر Supabase MCP. فحص Recover API بحساب `example.invalid` لم يثبت السماح، إذ أعاد Supabase استجابة عامة متطابقة لكلا رابط الاختبار؛ لا نستنتج منه حالة allowlist. لذلك لم أرسل بريد المالك.
- إضافة الرابط في لوحة QA يدويًا لازمة قبل إرسال البريد: Authentication → URL Configuration → Redirect URLs → `https://sabiha-hub-qa-password-reset.pages.dev/` (مطابقة تامة فقط). اترك Site URL والإنتاج دون تغيير. بعد تأكيد الإضافة، يمكن إرسال رسالة جديدة للمالك واختبارها على iPhone. لا تشارك كلمة السر/رمز الاستعادة.
- `flutter test test/qa_password_recovery_config_test.dart test/staff_login_recovery_link_test.dart`: 2 ناجحة؛ `flutter analyze` للملفات المتأثرة: بلا ملاحظات؛ `node tools/test_qa_password_recovery.mjs`: PASS ببيانات اصطناعية. لا جهاز iPhone/Android فعلي موصول في جلسة التطوير، ولم يحدث تسجيل دخول حي أو إرسال رسالة.

### تشخيص خطأ إرسال استعادة QA — 18 نوفمبر 2026

- راجعت سجلات Supabase Auth لمشروع QA للفترة حتى 13:30 UTC، دون قراءة عناوين المستلمين أو نص الرسائل. طلبات الفشل عند 13:10 و13:11 و13:23 UTC تحمل HTTP `429` ورمز `over_email_send_rate_limit`. هذا هو السبب المحدد لرسالة الواجهة العامة؛ ليس فشل DNS أو SMTP أو رفض redirect.
- ظهرت أحداث تسليم بريد recovery عند 12:44 و13:08 UTC، ثم تسجيل GET/303 مرتبط بمرجع `sabiha-hub-qa-password-reset.pages.dev` عند 13:09 UTC؛ هذه قرينة أن الصفحة/الرابط الجديدان يعملان وأن العنوان المصرح قُبل. لم تظهر رموز SMTP failure في الفشل؛ الخطأ حصل عند حد الإرسال.
- طلبات فحص redirect الوحيدة في هذه الجلسة استعملت بريدًا محجوزًا من `example.invalid`، ولم ترسل بريدًا. استجاب Auth بـ200 للعنوان المعتمد وغير المعتمد بسبب منع كشف وجود الحساب؛ لذلك لا يعتمد إثبات allowlist على هذه الاستجابة وحدها.
- لم نقرأ القيمة الفعلية لـSite URL أو حالة/بيانات SMTP؛ Supabase MCP لا يكشف إعدادات Auth هذه. لم نغيّرها. سجل البريد السابق والتوجيه إلى المضيف الجديد يجعلان SMTP وRedirect غير مرجحين كسبب للخطأ الحالي.
- وثائق Supabase الحالية: SMTP المدمج محدود حاليًا ببريدين في الساعة على مستوى المشروع، وAuth يعيد 429 / `over_email_send_rate_limit` عند تجاوز الحد؛ الخدمة المدمجة مخصصة للاختبار وقد تقتصر على أعضاء فريق المؤسسة. لا نرفع الحد بتغيير آمن محلي؛ رفعه يتطلب SMTP مخصصًا أو Send Email Hook، وقد يتطلب خدمة/تكلفة خارجية، ولم يُفعّل شيء.
- الخطوة الآمنة: لا تطلب رسالة أخرى حتى 14:23 UTC (18:23 بتوقيت الإمارات) على الأقل، ثم أرسل طلبًا واحدًا فقط من صفحة Pages. لم يُرسل أي طلب إلى بريد المالك أثناء هذا التشخيص، ولم يتغير الحساب أو الإنتاج.

### مراجعة ما قبل الإطلاق: البريد وSMTP — 18 نوفمبر 2026

- سبب فشل رسائل QA الحالي محدد من سجل Auth السابق: HTTP `429` / `over_email_send_rate_limit`، وهو حد مزود Supabase الافتراضي (رسالتان/ساعة للمشروع)، وليس فشل DNS أو SMTP. لم أعد إرسال رسائل ولم ألمس المالك أو إعدادات الإنتاج.
- أضيفت رسائل خطأ عربية وإنجليزية لحالات حد البريد، حد الطلبات، عنوان غير مسموح، OTP منتهي/غير صحيح، SMTP أو أخطاء المزود. أضيفت مهلة إعادة إرسال 60 ثانية، وتصبح ساعة عند حد المشروع، في شاشة التحقق واستعادة كلمة المرور؛ صفحة Cloudflare تعرض رسالة حد الإرسال وتوقف الزر مؤقتًا. لا يجري تسجيل البريد/كلمة المرور/رمز الاستعادة.
- التحقق المحلي: `flutter test test/auth_failure_message_test.dart test/qa_password_recovery_config_test.dart test/staff_login_recovery_link_test.dart` نجح (5 اختبارات)، `flutter analyze` للملفات المتأثرة بلا ملاحظات، محاكاة صفحة الاستعادة `node tools/test_qa_password_recovery.mjs` نجحت ببيانات اصطناعية دون طلب Auth، و`git diff --check` نظيف.
- لم يُختبر إرسال عدة رسائل حقيقية في QA: لم تُضبط خدمة SMTP مخصصة ولا تتوفر بيانات اعتماد/نطاق موثق في بيئة العمل، وتكرار الإرسال سيستهلك الحصة المحدودة. لا توجد رسائل اختبار جديدة أُرسلت.
- الخيار المجاني المقترح كبداية: Brevo Free، بحد معلن 300 رسالة يوميًا، ويشمل البريد التشغيلي عبر SMTP؛ لا يوجد حد شهري منفصل معلن في صفحة الخطة، لذا يظل الحد اليومي هو الحاكم. Supabase يدعم عبر SMTP تأكيد التسجيل واستعادة كلمة المرور ودعوات Auth. بديل Resend Free هو 3,000 شهريًا و100 يوميًا. كلا الخيارين محدود ولا يضمن موجة إطلاق كبيرة؛ لا يجوز وصف أي منهما بأنه يتحمل عددًا غير محدود. يلزم تنسيق حد Supabase (الافتراضي بعد SMTP هو 30/ساعة) مع حصة المزود قبل الإطلاق.
- ربط Brevo المقترح (لم يُفعّل): إثبات ملكية نطاق الإرسال وإضافة SPF/DKIM، ثم استخدام `smtp-relay.brevo.com` والمنفذ 587، واسم دخول حساب Brevo ومفتاح SMTP المخصص. تُدخل بيانات SMTP في Supabase Auth QA من لوحة الإعدادات أو Management API آمن؛ لا توضع في تطبيق Flutter أو ملفات المشروع. أبقِ تأكيد البريد مفعّلًا، واختبر عينة صغيرة على عناوين QA يملكها الفريق ثم راقب سجلات المزود وAuth. لا تستخدم النطاق نفسه للتسويق والمصادقة؛ جهّز عنوانًا/نطاقًا فرعيًا للمصادقة مع SPF/DKIM/DMARC.
- بريد Auth يدعم تقنيًا signup confirmation وpassword recovery وinvites. لكن بحث الكود الحالي لا يظهر مسار دعوة موظف مربوطًا بـAuth Admin API؛ إضافة الدعوات تتطلب Edge Function/خادمًا موثوقًا يحفظ سر الإدارة خارج العميل ويطبق صلاحية المالك وسجل التدقيق. لا تنفذ عبر Flutter بمفتاح service role.
- متطلبات قرار/تجهيز قبل الإطلاق: المستخدم يختار مزودًا مجانيًا ويملك نطاقًا يمكن إضافة سجلات DNS له، ويجهّز حساب المزود ومفتاح SMTP بنفسه، ثم يُدخل السر في لوحة Supabase QA. لا تُنشأ خدمة ولا تُضبط Auth أو الإنتاج قبل ذلك. Free SMTP وحده لا يكفي لضمان حملة تسجيل كبيرة في ساعة الافتتاح؛ إذا كان الحجم المتوقع أعلى من الحصة، يلزم قرار واعٍ بشأن خطة مدفوعة أو طابور/دعوات دفعات، ولم يُتخذ أي قرار تكلفة.

### إصلاح ظهور أقسام المالك والكاشير والكوبونات — 18 نوفمبر 2026

- رتبت لوحة المالك إلى أقسام واضحة للكاشير، Sabiha AI، والعروض/الولاء، وأضفت اختصارات بارزة عالية التباين في نظرة المالك العامة. أزرار الإدارة تظل مبنية من قائمة الإجراءات التي ينشئها `StaffDashboardScreen` بعد التحقق من الدور؛ POS/الفواتير/الورديات تظهر للمالك أو المدير أو مفوض الكاشير، بينما تحليلات المالك والكوبونات والعروض مقيدة بدور owner. الخادم يظل المرجع للصلاحيات.
- أضيفت واجهة مالك لإدارة كوبونات QA في `lib/owner_coupons.dart`: إنشاء/تعديل، نسبة أو مبلغ، سقف وحد أدنى، بداية/نهاية الصلاحية، حد إجمالي ولكل عميل، خدمات مؤهلة، أول عملية شراء، تفعيل/نشر. القراءة والكتابة تستخدم جدول `business_coupons` مع جلسة ثابتة، والفرع النشط، وسياسات RLS الحالية؛ التحقق النهائي للخصم ما زال على Postgres. إعداد الجمع مع نقاط الولاء منفصل في سياسة الولاء؛ لا تغير هذه الشاشة سياسة الدمج. واجهة الدعوات لا تعرض إنشاء كوبونات للعملاء من الموظفين.
- أصلحت نموذج عرض الزيارات: اختيار الخدمة الفعلية مطلوب الآن، ولا يسمح بالحفظ دون خدمة حقيقية مؤهلة؛ إذا لم توجد خدمة يظهر سبب واضح وزر يفتح محرر كتالوج المالك. خطأ صلاحية المالك يظهر برسالة محددة. ما زال النظام يصرح صراحةً بأن نشر عرض الزيارات لا يفعّل الاكتساب/الصرف تلقائيًا.
- فحوص قراءة فقط في Supabase QA (`aspijgoujajgyfgvdcav`): يوجد ملف owner نشط واحد؛ الفرع الرئيسي النشط لديه 0 خدمات و0 خدمات نشطة/منشورة؛ جدول `business_coupons` لديه RLS مفعّل وسياسة `Owners manage coupons` بشرطي `USING` و`WITH CHECK` على حساب موظف owner نشط. لذلك القائمة الخالية في بيئة QA سببها عدم وجود خدمة، وليس نقص خدمة مزروعة افتراضيًا. لم أضف بيانات خدمة ولا كوبون إلى QA.
- الاختبارات: `flutter test test/admin_console_test.dart test/loyalty_policy_test.dart test/owner_coupons_test.dart` نجح (27)، `flutter analyze` للملفات المعدلة نظيف، و`git diff --check` نظيف. الاختبارات تغطي اختصارات الإدارة، الترجمة/RTL، رفض نسبة أكبر من 100، ومنع إنشاء مكافأة دون خدمة فعلية.
- بُني APK Android Debug على تعريفات Supabase QA وFirebase QA، package id `com.sabihahub.app`: `build/app/outputs/flutter-apk/app-debug.apk` (190 MB، SHA-256 `573c60489991954d64815326c0efe5aaf7abc970d517f6b94923899aa19eb162`). البناء نجح؛ لا يوجد جهاز ADB متصل في جلسة البناء، لذا لم يُثبت الملف أو يُختبر تسجيل دخول مالك/كاشير حقيقي على Samsung. توقيع ملف APK هو توقيع debug الحالي ولم تتم مقارنته بشهادة النسخة المثبتة على هاتف المستخدم.
- لا يمكن تأكيد اختبار وظيفي حي لقراءة/حفظ كوبون أو الواجهة على Samsung لأن لا توجد جلسة مالك مصادق عليها/جهاز موصول. لا تغييرات قاعدة بيانات أو إنتاج أو نشر، ولا معاملات خصم فعلية. الخطوة التالية: ثبّت APK كتحديث فقط إذا تطابقت شهادة التوقيع مع النسخة الحالية؛ ثم سجّل المالك بنفسه، أضف خدمة QA مصنفة ضريبيًا من كتالوج المالك، وأعد اختبار قائمة مكافأة الزيارة والكوبون. لا تحذف التطبيق الحالي إذا ظهر تعارض توقيع قبل حفظ بياناته.
## Vehicle-class service pricing — 2026-11-18 (Asia/Dubai)

- Implemented per-service vehicle-class prices for Sedan and SUV, with owner-configurable future classes and optional branch-specific price rows. No duplicate service records are required. Existing legacy service prices are retained; the owner editor may show them as suggestions, but checkout does not silently use a legacy flat rate where a class price is missing.
- Customer booking and cashier flows now require a selected/verified vehicle class and an authoritative quote for that exact class. Missing class prices are surfaced and block checkout. Booking/order/invoice snapshots preserve the vehicle class and agreed price; promotion cards display class prices. Commission calculations continue to use the service's original frozen class price before discount under the existing owner policy. Class corrections are permission-gated.
- QA migration `20261118170152_service_vehicle_class_pricing.sql` was applied to Supabase QA project `aspijgoujajgyfgvdcav` only. First attempt failed before commit due to a PL/pgSQL variable/alias collision; the transaction rolled back, the variable was renamed, and the migration then applied. RLS is enabled on private pricing tables; API roles cannot directly select those tables, and pricing command RPCs are not executable by `anon`. No production schema/data was changed.
- Current QA catalog has 2 active services but **0 class-price rows, 0 vehicles, and 0 invoices**. No service price was invented or copied into the new rate table. Therefore the positive real Sedan-versus-SUV booking/invoice/commission/report end-to-end case is not yet executable. The owner must enter the approved Sedan/SUV prices for the active QA services, then authenticated owner/customer/cashier sessions can verify the full lifecycle.
- Verification: 28 targeted Flutter tests passed across vehicle price resolution, owner catalog editing, cashier quoting/buttons, and offer display. Targeted `flutter analyze --no-pub` reported no issues; `git diff --check` passed. QA Flutter Web release build succeeded at `build/staging_web_vehicle_prices` and artifact inspection confirmed QA Firebase/Supabase configuration only. Android QA debug APK built as `build/staging/android/sabiha-hub-vehicle-class-pricing-qa-debug-20261118.apk`, package `com.sabihahub.app`, versionCode 2017, SHA-256 `73954240dfd69b16b6d2bd650ac4623ebd924f8bec9f1cb8ae7b882390364f87`; its debug signing certificate matches the previously installed QA app, so it can be installed as an update. No production host/config was included.
- Device test status: no physical Android/iPhone was attached. An Android emulator launch was attempted; the first capture was navy/blank. A fresh emulator boot did not reach `sys.boot_completed` and Android's package service was unavailable, so the screenshot is inconclusive about app rendering. The emulator was stopped cleanly; no visual Android pass is claimed. iOS was not run on a physical device. The build artifacts are ready for QA review, not final acceptance.
- Restore point created after implementation: `work/checkpoints/vehicle-class-pricing-after-20261118/` with a SHA-256 manifest. No deployment, Git push, real payment, customer notification, or production modification occurred.
- Next: install the APK over the existing QA app without clearing app data, enter approved per-class prices in Owner → Catalog for the active services, then run one Sedan and one SUV booking/POS checkout with authenticated QA accounts and compare frozen invoice, commission, and report values. Revisit emulator rendering on a functioning emulator; complete physical Samsung and iPhone checks when devices are available.

## Owner-controlled VAT price display and calculation — 2026-11-18 (Asia/Dubai)

- Reviewed existing QA tax architecture before changing code. The branch-level default setting (`private.owner_tax_defaults.display_mode`) and owner-only, audited RPCs already existed; item tax classifications are separately versioned and reviewed, and the canonical server calculator already extracts VAT from inclusive prices or adds it to exclusive prices. Posted invoice quote snapshots are immutable, refunds use the original exact tax allocation, commissions use service value excluding VAT before discounts, and finance P&L computes revenue excluding VAT when source tax is complete.
- Improved the owner screen to clearly show the price-display/tax method for the selected branch, its current value, both inclusive/exclusive choices, and that item classifications remain separately reviewed. The branch default preselects a new classification proposal; it does not automatically apply legal tax treatment to every item, infer a rate, change old invoices, or certify Egyptian tax compliance. This preserves documented exempt/non-taxable treatment.
- QA-only arithmetic verification against `private.cashier_tax_amounts_core` passed: EGP 200 inclusive at 14% => base 175.4386, VAT 24.5614, total 200; EGP 200 exclusive at 14% => base 200, VAT 28, total 228. These were quote-only calculator checks, **not issued invoices**. No real/official invoice or payment was created.
- Read-only QA inspection reports 0 branch defaults, 0 owner-reviewed item tax classifications, and 0 issued invoices. This means the owner must enter the branch default and approve documented classifications for actual eligible QA items before end-to-end invoice verification. No 14% rate or legal classification was inserted on the owner's behalf. ETA submission remains disabled; no production/legal invoice integration is claimed.
- Tests: `flutter test test/owner_tax_invoice_settings_test.dart` passed (9 tests, Arabic/English, phone/desktop), `dart analyze lib/owner_tax_invoice_settings.dart test/owner_tax_invoice_settings_test.dart` clean, and `git diff --check` clean. Added SQL regression `supabase/tests/cashier_tax_display_examples.sql`; equivalent assertions passed on QA.
- QA Web release build: `build/staging_web_vat_20261118`; artifact inspection found QA Supabase reference present and production project/official host absent. Android QA APK: `build/staging/android/sabiha-hub-vat-inclusive-exclusive-qa-debug-20261118.apk`, package `com.sabihahub.app`, versionCode 2018, SHA-256 `5ab396ac92f0868bb9e4233b53a08bda13782ccb37bcd27ce34b272f706e00fe`. Debug certificate SHA-256 matches existing QA app (`e664e1877d4ba03fbf647fae60fdf115053946b5830320da4f79f315684762c5`). No physical device/emulator visual check completed.
- No new database migration was needed: the required per-branch default and reviewed item classifications are already on QA. No database writes, production changes, deployment, official invoicing, real payment, or customer notification occurred in this addition.
- Restore point before UI/test edits: `work/checkpoints/vat-price-display-before-20261118/`; post-change restore point: `work/checkpoints/vat-price-display-after-20261118/` (manifest verified).
- Next: the owner selects inclusive/exclusive per QA branch and completes legally documented review for each eligible QA item. Then perform authenticated Sedan/SUV POS quote/invoice tests for both conventions and reconcile invoice, discount, tax, commission, refund, and P&L totals. Do not label the result an official tax invoice or enable ETA submission until legal/account readiness is confirmed.


## Protected Flutter Web QA preview — 2026-11-18

- Built current Flutter Web source to `build/staging_web_qa_20261118` using the local QA-only defines file. Artifact inspection confirms Supabase project `aspijgoujajgyfgvdcav` and Firebase QA project `sabiha-hub-qa`; the official-site host and known production Supabase reference are absent. The bundle contains only the publishable Supabase client key, not a service-role credential.
- Added a fixed Arabic/English QA strip above the Flutter navigator for web builds targeting the QA Supabase project. Production/local app frame is unchanged. `flutter test test/qa_environment_banner_test.dart`: 2 passed; focused Dart analysis and `git diff --check` clean.
- Local Chrome/CDP rendered at desktop 1440×1000 and mobile 390×844. Arabic default and a real language-toggle to English both rendered; zero browser runtime exceptions were observed. Screenshots: `build/staging_web_qa_20261118/smoke/desktop-1440.png`, `mobile-390.png`, and `desktop-language-toggle.png`. No physical phone login was performed.
- Static local HTTP checks returned 200 for `/`, `flutter_bootstrap.js`, `main.dart.js`, `assets/FontManifest.json`, and the brand image. The external Cloudflare Quick Tunnel was started with `--allowed-mail` restricted to the user's previously authorized address. Anonymous requests to every one of those paths returned HTTP 302 to Cloudflare's email one-time-PIN gate, not the app origin; do not remove this restriction. Temporary preview: `https://surround-accomplished-giants-likewise.trycloudflare.com`. The user's OTP has not been requested or entered, so post-OTP phone rendering/login remains pending. Quick Tunnels are temporary; this link depends on the Mac, local server port 8891, network, and cloudflared session remaining alive.
- QA anonymous REST spot-check: `customers`, `vehicles`, and `staff_profiles` returned zero visible rows; `business_invoices`, `business_cashier_shifts`, and `business_payment_events` denied anonymous access (401). This is an anonymous boundary check, not an authenticated cashier-role test.
- Current QA has one active Owner staff profile, zero Employee/Cashier profiles, one branch, two active catalog items, zero Sedan/SUV rate rows, zero branch tax defaults, zero reviewed item tax classifications, zero vehicles, and zero invoices. No data was inserted, no price or tax category was guessed, and no invoice/payment/reception/photo record was fabricated.
- The staff schema only allows roles `owner`, `manager`, and `employee`; cashier is an employee with `permissions.cashier=true` and explicit branch access. The cashier flag enables POS/reception/invoice/own-shift workflows. Keep `refunds`, `invoice_discount`, `financial_reports`, `manage_expenses`, `inventory`, and owner capabilities unset; finance-screen server authorization remains owner/manager-only. Owner-controlled permission mutation requires a signed-in Owner context. No Auth user was created or role assigned in this pass. User confirmed `alaasabiha633+cashier@gmail.com`; no Auth account or email was created. The Auth `on_auth_user_created` trigger currently creates a `public.customers` row for every new Auth user, while staff_profiles has no authenticated INSERT policy and the available owner switch only toggles pre-existing staff. No safe Auth Admin invitation/profile-provisioning operation is available in this session; direct `auth.users` writes are prohibited. Build a QA-only, owner-authorized staff onboarding path (or perform verified Admin invitation plus owner-controlled staff linkage) before creating this account.
- No Pages deployment, production change, live payment, customer push, or official-site modification occurred. Temporary local processes: Python static server PID 47187 bound to `127.0.0.1:8891`, cloudflared Quick Tunnel PID 47519; Chrome CDP test PID 47329 should be stopped after visual checks.
- Restore point before banner: `work/checkpoints/qa-preview-banner-before-20261118/`. Post-preview restore point and build manifest are recorded in `work/checkpoints/qa-preview-web-ready-20261118/`.
- Next: user opens the temporary URL and requests the Cloudflare one-time PIN to their allowed email, then confirms desktop/mobile rendering. The user confirmed `alaasabiha633+cashier@gmail.com`. Before creating the Auth user, implement or use a secure owner-authorized staff onboarding flow that avoids granting customer permissions and creates the staff profile/branch binding; then send one Auth-supported invitation to that address and let the user set their own password. Never insert directly into `auth.users`. Owner must enter approved Sedan/SUV rates, select the branch VAT display, and review item-specific tax classifications before the positive service/coupon/tax/invoice/PDF test. No external-device session was available for login/save verification in this pass.

## QA preview and cashier onboarding update — 18 November 2026 (late session)

- Applied QA migration `20261118184500_public_service_vehicle_class_prices.sql` to project `aspijgoujajgyfgvdcav`; the migration exists in the repository. `get_public_home()` now includes active Sedan/SUV class rows and exact per-branch service-rate values only for published, active services. RLS/privilege spot-check confirmed anonymous access only through the public read RPC and no direct access to `private.business_service_vehicle_prices`.
- Readback showed both active QA service records have Sedan and SUV entries with `price=null`; configured service-rate rows remain 0. UI no longer shows legacy EGP 100 for those services and visibly reports that a rate is unavailable. The service page currently has two distinct active catalog records named “غسل خارجي” (30 and 60 minutes); neither was merged or deleted. Owner review is needed to determine whether both are intentional.
- Corrected the repeated-service-ID crash in linked offer creation by de-duplicating `get_owner_promotions` service rows by `item_id`. Regression test reproduces the duplicate UUID from the supplied screenshot and verifies only one dropdown item is created.
- Tests: `flutter test test/customer_catalog_tile_locale_test.dart` 3 passed; `flutter test test/offer_management_test.dart` 5 passed; focused Dart analysis clean; `git diff --check` clean. QA Flutter Web build succeeded to `build/staging_web_qa_20261118`. Actual Chrome/Playwright rendering at desktop 1440×1000 Arabic and mobile 390×844 Arabic/English showed the QA banner and responsive layouts; desktop services capture shows both class labels as unavailable (not legacy price), two active QA catalog rows, images, and booking actions. No page runtime exception occurred. Browser network guard allowed only GET/HEAD/OPTIONS and named public read RPCs; no write request was allowed. Screenshots and `browser-proof-final.json` are in `build/staging_web_qa_20261118/smoke/`.
- QA Android debug APK built: `build/staging/android/sabiha-hub-qa-catalog-pricing-cashier-dropdown-2019.apk`; package `com.sabihahub.app`, versionCode 2019. `apksigner` verification confirms the same debug certificate as the prior QA 2018 APK. APK SHA-256: `2af1bb21c4206f14fcbb7758a3891f8548711ac9fda8fa77bb6b5f54f8f5c096`. It has not been installed on Samsung in this session; no connected physical device verification is claimed.
- Cashier alias `alaasabiha633+cashier@gmail.com` is confirmed by the user, but read-only QA Auth check confirms no Auth user/profile exists for it. No invitation was sent. Current tools provide no Auth Admin invite action; the Auth user-created trigger auto-creates a customer row, while staff_profiles rejects direct authenticated inserts. The owner UI cashier toggle only updates an existing employee and requires a live Owner session. Creating/promoting this account safely therefore remains blocked on an owner-authorized staff onboarding function and server-side Auth Admin invitation; do not write auth.users/staff_profiles directly or send a customer signup link as a substitute.
- Protected temporary QA preview remains `https://surround-accomplished-giants-likewise.trycloudflare.com`; Cloudflare Access restricts it to the approved email PIN. After the latest build, `/` and `/main.dart.js` returned 302 to the Access gate without revealing app files. Local server `127.0.0.1:8891` and `cloudflared --allowed-mail alaasabiha633@gmail.com` remain running. This is not stable hosting; the user must enter the email PIN, and the preview is available only while the Mac, server, and tunnel process remain active.
- No production URL/database, payment, customer push, official deployment, or secret client key was used. Android/iOS physical-device login, authenticated owner/cashier save, tax classification/default, actual class-rate entry, and real Sedan/SUV invoice/commission/report reconciliation remain incomplete.
- Restore-before: `work/checkpoints/public-service-class-prices-before-20261118/`. Restore-after: `work/checkpoints/qa-class-prices-dropdown-20261118/` (manifest checked). Resume from owner-authorized cashier onboarding; then owner enters approved per-class prices and reviewed tax classifications before any invoice lifecycle test.

## Confirmed cashier address and final QA access verification — 18 November 2026

- The user explicitly confirmed `alaasabiha633+cashier@gmail.com` as the intended separate cashier mailbox. This confirmation authorizes using the address, but is not itself an Auth invitation or employee creation.
- Rechecked available connected Supabase capabilities: database migrations/queries and project inspection are available, but no Auth Admin invite/create-user operation or authenticated Owner session is available. QA still reports no Auth user and no staff profile for the alias. No invite was sent and no password or confirmation link was generated. Safe completion requires the Owner-authorized staff onboarding flow plus server-side Auth Admin invitation; do not substitute customer signup or direct writes to `auth.users` / `staff_profiles`.
- Revalidated all unauthenticated paths against the temporary external Quick Tunnel after the refreshed build: `/`, `/flutter_bootstrap.js`, `/main.dart.js`, and `/assets/FontManifest.json` each return HTTP 403 at the Cloudflare Access gate. No Flutter payload is exposed before the approved email PIN. The tunnel still needs the Mac, local server, network, and `cloudflared` process; it is temporary rather than durable hosting.
- Corrected the mobile browser evidence: Arabic Services navigation was tapped at x=274; English at x=117; both 390×844 cases report no browser errors, no blocked calls, and no writes. Refreshed service screenshots show class-specific price state. See `build/staging_web_qa_20261118/smoke/`.
- Current protected preview: `https://surround-accomplished-giants-likewise.trycloudflare.com` (Cloudflare Access email PIN to `alaasabiha633@gmail.com`). The address is shareable only as a temporary QA preview; owner/cashier login and save were not authenticated or tested in this session.
- Android QA APK is available at `build/staging/android/sabiha-hub-qa-catalog-pricing-cashier-dropdown-2019.apk`; package `com.sabihahub.app`, versionCode 2019, signing certificate matches prior QA build, SHA-256 `2af1bb21c4206f14fcbb7758a3891f8548711ac9fda8fa77bb6b5f54f8f5c096`. No physical Android device was connected, so installation/runtime on Samsung is not claimed.
- Applied QA-only migration `20261118191500_vehicle_price_fk_indexes.sql` for the class-price foreign-key indexes. Existing focused tests remain green: customer catalog locale test (3), offer management test (5), focused analyzer clean; no code changes were made after those tests except evidence/docs/SQL index migration.
- Safe restore snapshot `work/checkpoints/qa-class-prices-dropdown-20261118/` was refreshed after this note; checksum manifest regenerated and verified. Earlier checkpoints retained.
- Remaining for user/Owner: enter through Access PIN; perform authenticated Owner review; provision the confirmed cashier address only via the secure server-side onboarding/invitation flow; set approved QA Sedan/SUV prices and reviewed tax classifications; then run real authenticated cashier permissions and invoice tests. No production, real payment, customer Push, or public deployment changes occurred.
- Final QA verification detail: the database migration registry records the FK-index migration as version `20261118191840` (`vehicle_price_fk_indexes`); both expected private-schema indexes are present. Read-only Auth check confirms the confirmed cashier alias still has no Auth user or staff profile. Available Edge Functions contain no staff-invitation endpoint, and public staff-related RPCs only cover directory/profile operations, not Auth Admin provisioning.

## iOS QA Personal Team build — 18 November 2026

- Added a separate shared Xcode scheme `qa-free` with Debug/Profile/Release QA configurations. Existing Debug/Profile/Release configuration dictionaries were compared against the pre-change recovery snapshot and are unchanged; standard entitlements and `Info.plist` are byte-identical to their pre-change copies.
- QA-only files: `ios/Runner/Runner.QA.entitlements` is empty (no `aps-environment`); `ios/Runner/Info-QA.plist` retains the app's other plist entries but omits `UIBackgroundModes=remote-notification`. Existing standard iOS configurations keep their APS entitlements and remote-notification background mode.
- `PushNotificationService` now consults the compile-time `IOS_QA_DISABLE_PUSH` flag through `lib/push_build_policy.dart`. The QA iOS build uses the flag; no Firebase Messaging initialization/token registration occurs in that flavor. Standard builds default the flag to false and Android is unaffected. This keeps the FCM code and formal configuration in source; physical iOS Push testing is intentionally deferred.
- Added `tools/build_ios_qa_personal_team.sh`: it requires the local ignored QA defines file, builds `qa-free` for iPhone without code signing, then opens `ios/Runner.xcworkspace`. It does not expose credentials or write any production configuration.
- Checks passed: 3 Push build-policy Flutter tests; focused Dart analysis clean; plist and PBX project lint; Xcode project parsed with matching QA configurations for Runner and RunnerTests. `./tools/build_ios_qa_personal_team.sh` completed successfully in 239s and produced `build/ios/iphoneos/Runner.app` (device/arm64 build, 178 MiB). Its bundle ID is `com.sabihahub.app`; QA compile defines include `APP_ENV=staging`, the QA Supabase URL, and `IOS_QA_DISABLE_PUSH=true`. Binary SHA-256: `ca4b9b257f37995563e5a28c55e8e21c89fc69f4bed785225915b6c658398e4f`. This is deliberately unsigned until Personal Team is selected in Xcode.
- No iPhone was available to install: `devicectl` currently lists iPhone 17 Pro Max as `unavailable`. Therefore device installation and runtime are not yet verified. No Apple account/team was changed by this session.
- Personal Team next step: connect/unlock the phone and accept Trust/Developer Mode prompts; in Xcode open the workspace, choose shared scheme `qa-free`, select the phone, open Runner > Signing & Capabilities, enable automatic signing and select the account marked Personal Team, then press Run. Only QA configurations need signing changes. If Xcode reports bundle-ID availability or device-registration issues, stop and report the exact message. Apple currently documents Personal Team provisioning as temporary: App IDs and registered devices expire after 7 days; a development profile must be refreshed and the app rebuilt/reinstalled when it expires. Push Notifications, iCloud, App Groups, and other restricted capabilities remain unavailable without the required paid program/capability. Source: [Apple Developer account overview](https://developer.apple.com/help/account/basics/about-your-developer-account/), [capabilities overview](https://developer.apple.com/help/account/capabilities/capabilities-overview/).
- Recovery before: `work/checkpoints/ios-personal-team-before-20261118/`. No production database/site, payment, or customer notification was changed. iOS FCM delivery remains deferred as requested; the iPhone real-device smoke test remains the next validation after the user signs with Personal Team and makes the device available.

## Visit route lifecycle guard and Owner Finance Arabic PDF review — 2026-11-19

- Reproduced status: the Samsung report supplied only the Flutter assertion message, not the stack frames. No Android device was attached in this session (`adb devices` empty), so the exact runtime route/widget/root cause and a live QA visit could not be reproduced or proven here. Flutter framework source associates this assertion with `InheritedElement.debugDeactivated()` asserting that dependents are empty; that fact alone does not identify the app widget responsible.
- Source review found cashier route builders retaining `receiptContext` and `walkInContext` in callbacks that can run after async staging/acknowledgement and route replacement. Replaced those closures with a `NavigatorState` captured from the still-mounted cashier screen, and a one-shot route replacement guard. This removes stale route-owned BuildContext usage and prevents duplicate navigation attempts. It is a lifecycle hardening fix, not a proven explanation for the reported `_dependents` assertion. Existing visit UUID/recovery flows remain unchanged; registration tests confirm retry keeps the same request ID.
- Added `test/safe_route_replacement_test.dart`; route replacement exactly once passed. `test/offline_customer_registration_test.dart` passed (9); `test/owner_finance_pdf_test.dart` passed (1). Focused `flutter analyze` and `git diff --check` passed. A broader run of existing walk-in tests exposed two failures unrelated to the edited route helper: `offline_walk_in_test.dart` `staff invoice route preserves role...` cannot find its `Print / Reprint` row during scrolling; `offline_walk_in_handoff_test.dart` `reload before clear...` cannot find `prepare_walk_in`. These remain open and were not hidden or weakened. The visit registration behavior is verified with local fake gateway tests only; no QA database write occurred.
- Owner Finance PDF changes now use RTL Arabic font/direction for Arabic values, separate bilingual labels/headers into distinct directional lines/cells, and avoid mixing English identifiers/date digits inside Arabic prose. Generated fictional QA render fixtures to `build/staging/pdf-review/owner-finance-ar.pdf` and `owner-finance-en.pdf`; all pages rendered with `pdftoppm` and visually reviewed at A4/120 dpi. This is local visual review, not a phone PDF viewer test. The PDF unit test still prints the pdf package's generic Helvetica Unicode warning, but passes and the Arabic pages render with the bundled Noto Naskh font.
- QA APK built from `local-config/firebase-qa-dart-defines.json`: `build/staging/android/sabiha-hub-visit-lifecycle-pdf-qa-debug-20261119.apk`, package `com.sabihahub.app`, versionCode `2020`, SHA-256 `5cc13e0784f3fc6cc831007ccd7b436db976155f34ee007509628cf0ed776cae`. Debug signer SHA-256 remains `e664e1877d4ba03fbf647fae60fdf115053946b5830320da4f79f315684762c5`, matching earlier QA APKs. Static artifact check found QA Supabase project ID and no production project ID or official website host. APK is available for in-place update; it was not installed or run on a physical device in this session.
- No Supabase data, production systems, official website, payment, or notifications were changed. Restore points: pre-change `work/checkpoints/visit-assertion-pdf-before-20261119/` and post-change `work/checkpoints/visit-assertion-pdf-after-20261119/`; post-change SHA-256 manifest included.
- Next to close the reported crash: install the APK over the existing Samsung app (do not uninstall), reproduce cashier → customer registration → receive visit, and capture full Android Studio Logcat from `E/AndroidRuntime`/Flutter exception through all `#` frames. Then verify create/open/edit/cancel and navigation/language change on QA. Do not call the crash resolved until that device flow succeeds and the assertion no longer occurs.

## VIP walk-in reception and class-aware intake follow-up — 2026-11-19

- Preserved the earlier work and checkpoint `work/checkpoints/vip-intake-before-20261119/`. Added Arabic/English “Receive a new car” and “Receive a VIP car” actions to the staff vehicle-intake hub. Each routes through the existing branch-scoped registration → walk-in preparation workflow; VIP is passed in the durable walk-in request and only changes queue priority. It does not start service or collect payment.
- The registration form now requires a selected Sedan/SUV class and accepts a validated odometer reading. The server snapshots class and mileage with the car, rejects unsupported class or mileage data, and idempotent registration retry retains the exact payload/request UUID. Current class selector exposes the two configured classes; adding future classes still needs a dynamic owner-managed class-options reader.
- QA migration source `supabase/migrations/20261119124500_offline_walk_in_vehicle_class.sql` was applied through the migration tool and appears in QA migration history as `offline_walk_in_vehicle_class` (version `20261118203636`). The VIP priority migration is recorded as `offline_walk_in_vip_intake` (version `20261118202815`). The RPC context now exposes only explicit active branch/class price rows; there is no legacy-price fallback. It reports missing class rates, and the client shows an owner-action message instead of selecting the wrong rate. Queue rows include the walk-in customer/vehicle/class/mileage and open a walk-in details page rather than being sent into a booking-only inspection route. The detail page can open the linked invoice document using the scoped invoice token.
- QA read-only counts after migration: 2 active vehicle classes; 0 class price rows; 0 active employee profiles; 0 current EGP employment rows; 0 walk-in visits; 0 walk-in commands. Therefore no employee-authenticated service preparation or positive QA visit could be performed without creating/altering operational data. No test visit, employee, employment, service rate, or invoice was fabricated. `place_offline_walk_in_with_priority(uuid,text)` is unavailable to `anon` and executable by `authenticated`; underlying role, branch and same-cashier constraints remain in the security-definer kernel. Owner/cashier branch and permissions checks remain enforced.
- QA migration preparation history: an earlier raw `execute_sql` attempt unexpectedly persisted DDL despite a surrounding rollback; the subsequent migration-tool retry initially encountered already-created state, was made repeatable, and then applied successfully using the dedicated migration tool. This affected schema only in QA; read-only verification confirms the walk-in visit/command tables still have zero rows. Production was not connected or changed.
- Focused verification: registration, inspection-hub localization/CTA and reception queue suites passed (21 tests); the VIP durable-command test passed (1). Focused analyzer and `git diff --check` passed; `pglast` parsed both source migration files. A broader prior walk-in suite still has one pre-existing UI test failure: `staff invoice route preserves role and omits customer payment flow` cannot find its expected print row while scrolling. The new VIP durable-command test passes when run individually. No stack trace from a Samsung device was available, so the previously reported Flutter `_dependents.isEmpty` assertion is not considered physically reproduced or resolved.
- Built QA debug APK `build/staging/android/sabiha-hub-walk-in-vip-qa-debug-20261119.apk`, package `com.sabihahub.app`, version `1.0.0`, versionCode `2021`, SHA-256 `ebb4980794ac43a69480c39049273af301e5858add18c5cd0d5f98336dd99558`. APK signer certificate matches preceding v2020 debug QA build (`e664e1877d4ba03fbf647fae60fdf115053946b5830320da4f79f315684762c5`). Static package inspection confirms the app ID and QA Supabase host; it contains no official-site host. It can be installed as an update to preserve app-local data. It was not installed: the Android SDK reports no attached devices.
- Still incomplete: actual customer/car search/link choices, intake-condition and damage checklist, pre-service camera/gallery image capture, customer signature/consent record, PDF intake report with Arabic, post-service media and delivery workflow for walk-in orders, and a complete Samsung capture of create/reopen/cancel/navigation/language change with the reported framework assertion absent. Existing booking inspections/photos are not evidence that these walk-in operations work. Exact assertion root cause remains unproven without full Android Logcat frames.
- Required next action: the QA Owner must configure explicit branch Sedan/SUV rates, create/enable an authorized QA cashier and at least one current branch-employed worker with the expected permission, confirm branch hours, then connect the Samsung device. Install the APK **over** the existing package (do not uninstall), run a normal intake and a VIP intake, capture photos/signature once the walk-in inspection adapter is implemented, verify both appear in queue and invoice, then collect full Logcat for any Flutter framework error. Keep all work on QA. A post-change source checkpoint is in `work/checkpoints/vip-intake-after-20261119/` with a verified SHA-256 manifest.
- Post-migration Supabase advisors still report the project’s broader baseline (`rls_enabled_no_policy`: 235 private-schema tables, `unindexed_foreign_keys`: 399, plus existing security/performance findings). Touched private ledgers are intentionally RLS-enabled with no direct client policies and are reached through authenticated, scoped wrappers/security-definer checks; advisor output is a review item and was not silently treated as a clean security audit. No new tables were created by this follow-up.

## Staff profile self-edit and private avatar — 2026-11-19

- Added an always-available “My profile / ملفي الشخصي” action in the staff/owner dashboard header and a profile editor with display-name update, gallery/camera selection, replace/remove-to-default, Arabic/English labels, image size/type checks, and clear success/failure feedback. Owner/employee dashboard name and avatar update immediately after save; the database remains the canonical source and the screen reloads it on next launch.
- Added `lib/staff_profile.dart` and QA migrations `20261119160000_staff_self_profile_edit.sql` and `20261119161000_staff_profile_avatar_policy_session_safe.sql`. Applied them to Supabase QA `aspijgoujajgyfgvdcav` only; remote history records `staff_self_profile_edit` and `staff_profile_avatar_policy_session_safe`. The non-public `staff-profile-avatars` bucket is limited to JPEG/PNG/WebP and 3 MiB. Profile APIs are authenticated and self-scoped; their only `staff_profiles` update is `full_name`. Role, permissions, branch membership and activation are not writable by this feature. Avatar objects are restricted to the current active staff folder; active owners may read staff avatars for authorized admin surfaces.
- Fixed the public-photo suggestion path: the UI no longer blocks when `employee_public_profiles` is absent. The QA RPC safely creates an unpublished profile using the staff’s allowed branch/default branch and stores a candidate as pending; it does not publish it or mark it approved. Storage checks use active staff identity instead of the existing live cashier-session helper, which is intentionally stricter for financial/operational actions.
- Added iOS photo-library permission text to both standard and QA Info.plists and `image_picker 1.2.4`. The Android debug build and iOS QA simulator build compile with the picker. iOS real-device behavior and permission dialogs still need device confirmation.
- Verification: 28 targeted tests passed (new profile security contract tests, AdminConsole suite, customer-care suite, and app home widget suite); focused Dart analysis of `staff_profile.dart`, `main.dart`, `admin_console.dart`, and `customer_care.dart` passed with no issues. QA transaction simulations successfully round-tripped a temporary staff display name without changing role/permissions, and exercised creation of a missing unpublished pending employee profile; transactions rolled back, and follow-up checks found no temporary name, object or pending profile left behind. QA storage bucket is private and the three expected avatar policies are present. Post-migration Supabase advisors remain non-empty across the existing project; this is not a blanket security-audit pass.
- Built QA Android APK `build/staging/android/sabiha-hub-profile-edit-qa-debug-20261119.apk`, package `com.sabihahub.app`, version `1.0.0`, versionCode `2022`, SHA-256 `d7147f12d70d594c757752cab47b5acbcc1c747efcfa571a9a0961472887c666`. Signer SHA-256 `e664e1877d4ba03fbf647fae60fdf115053946b5830320da4f79f315684762c5` matches the preceding QA APK; inspection found the QA Supabase host and no production host. The APK can be installed over the existing app to preserve local data. iOS QA simulator build `qa-free` passed with no signing. No production system was accessed or changed.
- Physical verification remains outstanding: `adb devices` returned no attached device. We could not install on Samsung, choose/upload a real image, close/reopen the installed app, or verify persistence through the actual Android UI. No iPhone was attached either. Do not describe profile editing as phone-tested until the user installs v2022 and successfully saves a name and photo, removes the photo, then relaunches and confirms both states.
- Restore points: pre-change `work/checkpoints/profile-edit-before-20261119/` (manifest verifies) and post-change `work/checkpoints/profile-edit-after-20261119/` (manifest verifies). Next: install the APK as an in-place update, sign in as QA owner or active QA staff, test camera/gallery/save/remove/reopen in Arabic and English, and verify another account cannot retrieve that avatar. Keep the Samsung connected and preserve its app data.

## iOS QA Personal Team install attempt — 19 November 2026

- Prepared the newest Flutter source for an iPhone device build using the existing `qa-free` Xcode scheme and local QA-only Dart defines. `./tools/build_ios_qa_personal_team.sh` succeeded and produced `build/ios/iphoneos/Runner.app` for arm64. `Info.plist` reports bundle ID `com.sabihahub.app`, version `1.0.0`, build `1`; the app is **unsigned** (`codesign` confirms no signature). The embedded QA config was previously checked against Supabase QA project `aspijgoujajgyfgvdcav`; the production project/site references were absent. No local config contents or keys were printed.
- The opened workspace is `ios/Runner.xcworkspace`; the shared `qa-free` scheme preserves the bundle ID and uses `IOS_QA_DISABLE_PUSH=true`, empty QA entitlements, and no remote-notification background mode. APNs/FCM Push is intentionally unavailable/off for Personal Team testing. Standard production signing settings were not changed.
- `xcodebuild -list` did not finish resolving the Swift package graph, so no successful Xcode package-list result is claimed. A separate attempt to set build number 2022 while building unsigned failed because Xcode required a Development Team/provisioning profile; the known QA build script was rerun successfully. Current artifact remains build number 1.
- The iPhone 17 Pro Max is now visible to `devicectl` as connected, but it reports no DDI services; its Developer Mode was disabled in the preceding device check. `security find-identity -v -p codesigning` reports 0 valid signing identities. No install or on-device launch/test occurred. Thus this is a successful **device-targeted build only**, not an installable signed IPA and not a device-tested app.
- User action required: on iPhone open Settings → Privacy & Security → Developer Mode, enable it and restart; after restart confirm enabling Developer Mode, keep the phone unlocked and trust this Mac. In Xcode add/sign in to the user's Apple ID if needed, open the workspace, select `qa-free`, select the iPhone, then Runner → Signing & Capabilities → Automatically manage signing → choose Personal Team. If Xcode says the bundle ID is unavailable or needs alteration, stop before changing `com.sabihahub.app` and report that message. Once Xcode creates the Personal Team profile, Run on the device. The seven-day free provisioning and APNs limitations still apply.
- Splash, login, language switching, navigation, and red-screen regression have **not** been physically tested on iPhone in this attempt. Existing automated tests/builds are not a substitute for those device checks. No production database/site, App Store, real payment, or actual notification was changed or used.
- Restore point: `work/checkpoints/ios-qa-device-prepared-20261119/`; it contains the pre-update handoff docs and current QA signing configuration, with a SHA-256 manifest. No running Flutter/Xcode build remains.

## iPhone install follow-up — 19 November 2026 (current device check)

- Reopened `ios/Runner.xcworkspace`. The iPhone 17 Pro Max is currently connected by USB and paired; Xcode enumerates it as available and Developer Mode is enabled. However, `devicectl device info details` reports `ddiServicesAvailable=false` and `The developer disk image could not be mounted on this device`.
- Device OS is iOS 27.2.1; this Mac has Xcode 16.4 and macOS 15.8.1. Apple lists Xcode 27.2 with iOS 27.2 support and requires macOS Tahoe 26.6 or later, so the present host toolchain cannot provide the device support image required for debugging/installation. Only `/Applications/Xcode.app` is installed. The macOS/Xcode upgrade is an external system change and was not performed.
- `security find-identity -v -p codesigning` reports zero valid identities. The `qa-free` Runner team remains blank for QA automatic signing; no Apple account was added or changed. After the Mac is on a compatible macOS/Xcode, sign into Xcode > Settings > Accounts with the user's Apple ID, select `qa-free`, choose the iPhone and Personal Team, keep automatic signing enabled, and Run. Keep bundle ID `com.sabihahub.app`; if provisioning reports an identifier conflict, stop and ask before changing it.
- Current artifact remains unsigned at `build/ios/iphoneos/Runner.app` (bundle `com.sabihahub.app`, QA Supabase host present; production project and official website host absent). QA entitlements remain empty, no remote-notification background mode, and `IOS_QA_DISABLE_PUSH=true`; no Push/APNs source code was deleted and standard build configurations were not modified. No install, launch, or physical UI test has occurred.
- Apple's compatibility references: [Xcode system requirements](https://developer.apple.com/xcode/system-requirements) and [Xcode 27 release notes](https://developer.apple.com/documentation/Xcode-Release-Notes/xcode-27-release-notes). Personal Team signing still needs a valid Apple account/team and is temporary; iOS Push remains unsupported in this free QA configuration.
- Restore note: `work/checkpoints/ios-qa-install-blocker-20261119/` preserves the handoff documents before recording this device/toolchain blocker. No source or production changes were made in this follow-up.

## Full project handoff / backup prep — 19 November 2026

- Current QA database read-only status: project `sabiha-hub-qa` / `aspijgoujajgyfgvdcav` is `ACTIVE_HEALTHY`; 219 migrations are applied, latest `20261119034652_staff_profile_avatar_policy_session_safe`. No rows or settings were changed in this backup pass.
- No Supabase backup/download/restore listing or export tool is available through the connected Supabase tools, and Supabase CLI is not installed. Therefore a recent managed QA database backup could not be verified or created here. Repository migrations provide schema recovery only; they are not a data backup. Database data was neither dumped nor copied.
- Local QA/runtime configuration files are ignored by Git and contain integration test credentials. Preserve them only in the separate FileVault-protected, mode-restricted private-config copy in `SabihaHub_Backup`; never include them in the GitHub branch or shareable project archive. FileVault was confirmed On. `local-config.example.json` contains placeholders only.
- Latest Android QA install artifact documented above: profile-edit APK v2022 (`com.sabihahub.app`); the latest iOS artifact is unsigned QA-only and requires compatible Xcode/macOS plus Personal Team re-signing. The current host Xcode is 16.4 on macOS 15.8.1 and cannot mount the connected iPhone 17 Pro Max iOS 27.2.1 developer disk image. Do not change bundle ID or production signing. See the iOS install blocker section for Apple-supported host requirements and next steps.
- No dedicated Streamlit app source was found in this repository; the maintained application here is Flutter with Supabase, plus test/automation scripts.
- This is a backup/handoff-only checkpoint. No tests were rerun, no application code was changed, and no production deployment, payment, customer push, or database mutation occurred.


## QA Flutter Web preview — 19 November 2026

- Built latest Flutter Web source to `build/staging_web_qa_20261119` with the local QA dart-defines file. Configuration inspection confirms Supabase QA project `aspijgoujajgyfgvdcav`, no production project reference or official website host, and no service-role/secret key. The only `service_role` / `sb_secret_` strings in the artifact are client-side guards that reject such keys.
- The app was served by a read-only static host bound only to `127.0.0.1:8891`; GET/HEAD are served and write methods are rejected. Local HTTP smoke checks returned 200 for `/`, `flutter_bootstrap.js`, `main.dart.js`, `assets/FontManifest.json`, and SPA routes `/owner` and `/cashier`. The in-app browser visibly rendered the Sabiha Hub QA home navigation and offer/package section. No owner/cashier account was signed in and no database writes were tested.
- Temporary HTTPS preview: `https://italia-magnitude-graph-hunter.trycloudflare.com`. The Quick Tunnel uses `--allowed-mail` for the single previously authorized mailbox and Cloudflare One-Time PIN. Public-edge requests to `/`, bootstrap, Dart JS, font manifest, `/owner`, `/cashier`, `/rest/v1/staff_profiles`, and `/auth/v1/user` all returned HTTP 302 to `login.trycloudflare.com`; no app/API response was exposed before the email gate. No OTP was requested or sent by this build/check.
- This is an ephemeral protected tunnel, not a durable public deployment. Keep this Mac online with the loopback server and tunnel running; the hostname expires/changes when the tunnel stops. The user must open the URL, request/enter their own OTP, and then manually test post-gate rendering and privately enter any QA credentials. That post-OTP device/browser session has not been verified here; the separate web preview tool could not fetch the gated URL.
- Flutter 3.47.9 release build completed in 75.7 seconds. Key artifact SHA-256: `main.dart.js` `e787c3804b74032139a8e16673b2c8bed31fc7e7fcc81a1ff3764d44aee5c812`; `index.html` `53b1baade25e6de48a7679fe773b784a84a3eb3bab56c141fcbf58f3355c45d3`. Build path and restore docs: `build/staging_web_qa_20261119/` and `work/checkpoints/qa-web-preview-20261119/`.
- No production database/site, account, payments, customer notifications, or persistent Pages deployment was changed. Owner/cashier authenticated features and real mobile-device rendering remain for the user's gated review.

## Cashier session, QA login diagnostics and empty-draft bootstrap — 19 November 2026

- Preserved the pre-change snapshot at `work/checkpoints/cashier-auth-refresh-before-20261119/` (manifest verified before edits). Added a QA-only restore-after snapshot at `work/checkpoints/cashier-auth-pos-after-20261119/` after documentation and build fingerprints are finalized.
- Root cause of the intermittent “Sign in again to view the draft” UI: `SupabaseCashierCartGateway.current` required the original access-token string to remain identical. Supabase rotates access tokens during normal refresh while the same Auth session remains active. The cashier route consequently invalidated itself during navigation/refresh. It is now bound to the same Auth `session_id` and user ID across token refresh; sign-out, a different account, or a different session still invalidates the view. Server-side authorization and RLS remain the authority.
- Found a separate cashier start-flow deadlock: service selection requires a class-specific price and customer vehicle, but the customer/vehicle selection panel previously appeared only after saving a nonempty quote, and save rejected an empty cart. Added migration `20261119174000_cashier_empty_quote_draft_bootstrap.sql` plus follow-up `20261119175500_cashier_empty_quote_draft_reopen_payload.sql`; both were applied only to QA project `aspijgoujajgyfgvdcav` (`sabiha-hub-qa`). The new authenticated, branch-scoped, idempotent RPC creates an empty quote-only shell with `can_issue=false`; it records an audit event and exposes no direct table access. The cashier can bind the actual customer/car before adding a service. UI then refreshes the class-rate list; missing prices remain unavailable, with no base-price fallback.
- QA schema verification: RPC is `SECURITY INVOKER`, fixed `search_path=pg_catalog`, `EXECUTE` denied to `anon` and granted to `authenticated`. The internal mutation uses the existing live-staff/branch guard. The project is ACTIVE_HEALTHY. No invoice, draft, shift, payment, customer, or profile rows were inserted or deleted during this verification.
- QA shift verification (read-only): exactly one open shift; it belongs to the single active owner profile, on the active default branch, with explicit branch access. It was not changed or closed.
- Current QA catalog is incomplete for a positive real invoice test: 2 active services, 0 active products, and 0 services with a Sedan/SUV branch price. The class-rate count is genuine configuration state, not a query failure. No prices, products, tax rules, or test invoices were fabricated. Until the owner configures actual QA class rates, those service lines correctly cannot be added/issued. There is no active cashier profile; the only active staff role returned by the read-only profile count is owner. The previously confirmed `+cashier` mailbox still needs secure Owner-authorized onboarding; no account/invite was created.
- Supabase Auth log review (no credential material accessed or exposed): recent login requests included `invalid_credentials` responses and a later successful login for the QA Owner. A password-recovery Auth request received HTTP 200; this means Auth accepted the request, not that the mailbox received it. Older recovery requests show `429 over_email_send_rate_limit`. No repeated recovery request was sent and no Auth/SMTP/redirect setting or password was changed. Mail delivery remains unresolved without provider delivery logs / a configured custom SMTP confirmation.
- Added regression coverage for same-session access-token refresh, logout/relogin, user/session change, and legacy opaque-token refresh. Added a widget regression showing an empty draft can be started, a QA customer/car selection can be bound before service selection, and a class-priced service becomes selectable without using a legacy list price. Fake QA fixture used for UI coverage only; it is not a real QA transaction.
- Passed focused tests: 23 tests across `cashier_session_binding_test.dart`, `cashier_open_drafts_test.dart`, `cashier_invoice_draft_test.dart`, and `cashier_customer_binding_test.dart`. Focused analyzer: no issues. `git diff --check`: passed. Flutter Web release build succeeded to `build/staging_web_qa_20261119`.
- Updated protected temporary preview at `https://italia-magnitude-graph-hunter.trycloudflare.com`. Local root returns HTTP 200. External unauthenticated requests to `/`, `/flutter_bootstrap.js`, `/main.dart.js`, `/assets/FontManifest.json`, and `/cashier` each redirect HTTP 302 to the Cloudflare OTP gate. Post-OTP authenticated web behavior was not verified here because no OTP was requested/entered. Only the previously authorized mailbox is allowlisted; the temporary tunnel requires the Mac/server/cloudflared process to stay online.
- Web artifact checks: QA Supabase host is present; production project ref and official website host are absent; no embedded service-role JWT was found. The source marker text `service_role` exists as a client-side guard string and is not itself a key. `main.dart.js` SHA-256: `e787c3804b74032139a8e16673b2c8bed31fc7e7fcc81a1ff3764d44aee5c812`; `index.html` SHA-256: `53b1baade25e6de48a7679fe773b784a84a3eb3bab56c141fcbf58f3355c45d3`.
- Supabase security advisor still reports the project's pre-existing baseline: private tables with RLS/no direct policies (expected for private RPC-only storage) and several pre-existing public `SECURITY DEFINER` RPC findings unrelated to this migration. The new public wrapper was not among the reported definer findings. No broad baseline remediation was attempted in this scoped cashier fix.
- Still not verified: real post-refresh Owner login/draft reopen in browser or mobile, a real QA draft saved/reopened by an authenticated user, invoice totals/tax/commission, discount, product entry, payment, cashier-role isolation, or recovery-email delivery. Those require an OTP-gated authenticated session, configured prices/products/tax classifications, and a cashier account. The known QA Owner sign-in identifier is `alaasabiha633@gmail.com`; no password is stored or available here. Do not reset it or send more recovery messages without a new request.
- Next: open the temporary QA URL and complete its OTP gate; sign in as the existing QA Owner privately; set approved QA Sedan/SUV prices and tax classifications and create QA products through the owner UI. Then test real draft save/reopen. Create/authorize a cashier only via the approved staff onboarding flow; do not directly insert Auth or staff rows. Recheck reset delivery using Auth + SMTP provider logs without sending repeated messages.
- Migration follow-up verification: `20261119175500_cashier_empty_quote_draft_reopen_payload.sql` corrected the shell's stored payload to the same `discount_mode`/`discount_value` shape consumed by the existing reopen reader. This was verified from the deployed function definition. Query confirms `anon_exec=false`, `authenticated_exec=true`, quote-only guard present, and zero empty shell rows were created during testing. The original migration source is also corrected for clean fresh environments.
- Restore-after: `work/checkpoints/cashier-auth-pos-after-20261119/`; it includes the changed Flutter source, regression tests, both QA migrations, handoff/staging notes, and web build fingerprints with a SHA-256 manifest. Before snapshot checksum verification passes.
- Auth configuration limitation: the connected Supabase control surface exposes project status, migrations, database, advisors and aggregated Auth logs, but no read API for SMTP credentials/delivery status or Auth Site URL/redirect allowlist. Those settings were not modified and cannot be certified from this session. Do not claim delivery or redirect correctness until the QA dashboard/provider delivery log is checked.

## Comprehensive QA follow-up — cashier/owner modules — 19 November 2026

- Audited the current owner notification center, supplier purchasing panel, commission settings, offer editing, and finance expense UI against the comprehensive request. Implemented a 20-second timeout for admin-notification RPCs and an explicit Retry control, so a stalled request returns to an actionable error state instead of leaving the page busy indefinitely.
- Regression coverage: `flutter test test/admin_notification_center_test.dart` passed (5 tests, including a deliberately hanging request followed by retry); targeted Dart analysis passed for the notification source/test; `git diff --check` passed.
- Rebuilt QA Flutter Web to `build/staging_web_qa_20261119` using the existing QA-only defines; compiled app SHA-256 is `99b5d3eb940ef9e6132db473c65023b5981603b7431acc55326c1b52988b811c`. The protected temporary URL remains `https://italia-magnitude-graph-hunter.trycloudflare.com`; the existing OTP tunnel is still required and no public unprotected deployment was made. External authenticated app behavior was not tested in this turn.
- Built a fresh QA Android debug APK with versionCode 2023: `build/staging/android/sabiha-hub-comprehensive-qa-debug-20261119.apk`, package `com.sabihahub.app`, SHA-256 `86363c253beccad1dc1f70e17dd753162371a85f54a2e92a0f3f1f1f995d349d`. APK signature SHA-256 matches the prior QA debug signer (`e664e1877d4ba03fbf647fae60fdf115053946b5830320da4f79f315684762c5`), so it is eligible as an in-place update. No physical device was attached or tested in this turn.
- QA configuration remains isolated to Supabase QA project `aspijgoujajgyfgvdcav`; no production host was added. No database mutation was made in this follow-up.
- Important unresolved data prerequisites from read-only QA checks: 2 active services, 0 products, and 0 Sedan/SUV branch-class service prices; there is no active cashier employee profile. Thus positive service/product invoice and role-isolation flows still need valid owner-configured QA catalog/tax data and an authorized cashier account. No fake rates/products/staff or invoices were inserted.
- Remaining audited gaps: supplier panel allows add but not edit/archive/reactivate; recurring expense records exist but no approved monthly accrual-close ledger, so P&L must keep warning that recurring expenses are not accrued; offer editor stores schedule timestamps but a complete campaign lifecycle and delivery path are not verified; commission payout ledger for paid/remaining values still needs evidence; finance and supplier account workflows need their own regression/integration coverage. Recovery email acceptance still does not establish delivery and SMTP/auth redirect settings are unavailable via current tools.
- Restore-before: `work/checkpoints/comprehensive-qa-before-20261119/`. Restore-after: `work/checkpoints/comprehensive-qa-after-20261119/` (source/test/docs/APK/Web fingerprint and SHA-256 manifest). No production, payment, real customer notification, Auth account, owner credentials, or official site was changed.

## Owner settings hub follow-up — 19 November 2026

- Added an owner-only central Settings Hub in Flutter. It groups links to existing authoritative screens for branch/hours/access, delivery and WhatsApp, profile, business documents, tax/invoices, payment policy, printer settings, commissions, payroll, employee reviews, catalogue/pricing, supplier/inventory operations, offers/coupons/loyalty, admin/customer notifications, system health, finance and sales reports. It does not duplicate settings storage; underlying server/RLS paths remain the source of truth.
- Improved Delivery & WhatsApp settings to render Arabic/English labels and errors, normalize Arabic digits before numeric save, validate nonnegative minimum subtotal, and retain server-confirmed update/reload behavior. Existing database role policies remain the authorization boundary.
- Tests: `test/owner_settings_hub_test.dart` passed across Arabic/English, phone/desktop widths and card navigation; `test/delivery_support_test.dart` passed (3 tests). Targeted Dart analysis of main, settings hub, delivery screen and hub test passed. `git diff --check` passed.
- Flutter Web QA was rebuilt at `build/staging_web_qa_20261119`; latest `main.dart.js` SHA-256 `2092f535a7e311ec90d6390f652e3c1967c230534bb273a7ffae165b707e2f34`. Local serving check returned 200; public Quick Tunnel returned 302 at the OTP gate. No post-OTP login or authenticated settings write was performed.
- No database, owner profile, role, QA settings or production data was modified. We did not run the requested persistence/RLS write tests because there was no active authorized Owner session. The new hub is UI-tested and points to real existing modules; this is not proof every linked setting saves successfully.
- Gaps that remain: a business identity/general profile editor (business name/logo/description/tax-registration fields) is not backed by a verified QA data model; recurring expenses still lack an approved accrual close; QA has no active cashier and has no Sedan/SUV service price or active inventory products; payment-fee save/persistence, staff permission mutation, branch-hours persistence, offer expiry lifecycle and profile camera behavior still need authenticated QA verification. Physical Android/iOS checks remain outstanding. The latest APK remains build 2023 and does not contain this settings-hub UI change; no new APK was requested in this settings addition.
- Restore-before: `work/checkpoints/owner-settings-hub-before-20261119/`. Restore-after: `work/checkpoints/owner-settings-hub-after-20261119/` (changed Flutter files/tests/docs plus Web build fingerprint and SHA-256 manifest).

## Admin UI organization redesign — 19 November 2026

- Replaced the crowded wide-screen section strip with grouped, persistent responsive navigation: collapsible navy/royal sidebar from 1000px, compact horizontal chips for tablet widths, and an accessible grouped drawer on phones. All 13 existing admin sections remain represented and retain their existing state/data handlers. Dashboard tables now provide local search, sortable columns and 10-row pagination, with a clear empty-search result. Added a breadcrumb row showing group and current section.
- Introduced shared `sabihaAdminTheme` tokens for Sabiha Hub colors, compact dense inputs/tables, normalized buttons/cards, while preserving 48px minimum touch height. Admin module routes opened from the staff dashboard receive the same theme. Existing business calculations, permissions and Supabase RPCs were not changed.
- Made report tabs wrap inside available width. Regression found during layout work: payment tab could be positioned beyond the viewport once the sidebar reduced content width. It now wraps and the payment report navigation test passes.
- Validation passed: 24 widget tests across AdminConsole + settings hub; 41 tests passed across AdminConsole, settings hub, catalog, branch localization and tax settings suites; Dart analysis clean for `admin_console.dart`, `main.dart`, and AdminConsole tests. Flutter QA Web release build succeeded. Latest `main.dart.js` SHA-256: `7611fbf6a215311ee2a3c59bb9bc67dde0674de14a0525c75469bf76f4adff6a`; local HTTP 200; public temporary tunnel remains OTP protected (302). No authenticated browser/admin screenshot or physical-device screenshot was captured because owner OTP/login was not completed.
- Latest preview URL: `https://italia-magnitude-graph-hunter.trycloudflare.com` (temporary; requires OTP and Mac tunnel process). Post-OTP UI, authenticated save/actions and physical phone layouts remain unverified.
- No Supabase row/migration, business data, payment, owner account, notification, production site or release APK was changed. Existing Android QA APK predates this admin UI redesign.
- Scope limitation: the shared AdminConsole shell and its immediate admin module routes now use the new navigation/theme; separately routed modules with locally hard-coded styles may override parts of the shared theme. Detailed page-by-page visual QA for every nested form/table and a before/after authenticated screenshot comparison still require a private Owner login. POS-specific screen geometry also needs a manual authenticated browser/device pass.
- Restore-before: `work/checkpoints/admin-redesign-before-20261119/`. Restore-after: `work/checkpoints/admin-redesign-after-20261119/` with source/test/docs, web fingerprint and SHA-256 manifest.

## Employee administration — QA implementation — 19 November 2026

- Added an owner-only **Employee accounts & permissions** entry to the existing Employees area. The bilingual responsive screen lists staff status, role, branches, supported permissions, salary/commission summary, and supports search, invite, edit, password reset request, deactivate/reactivate, and safe archive.
- Staff invitations go through the QA `staff-admin` Edge Function (`verify_jwt=true`). It verifies the current Auth user and active `owner` profile before any privileged work. Auth invitation uses `inviteUserByEmail`; no password is entered or returned. If staff-profile creation fails after the invitation is accepted, the function attempts to remove that newly invited Auth user. Duplicate addresses are rejected by Auth and surfaced as a safe message.
- Added QA-only private tables for employment contact details and audit events. Names/roles/permissions remain in `staff_profiles`; phone, title, avatar path and archive time are held in the private schema; salary/commission use `private.hr_employment`. Private tables have RLS, no direct `authenticated` SELECT, and mutation is restricted to the server wrapper. QA verification: authenticated direct read=false, authenticated mutation=false, service-role mutation=true, RLS=true. Unauthenticated function request returned **401**.
- Editing supports name, phone, job title, role, active branches, seven permission keys that exist in the current backend (`cashier`, `financial_reports`, `inventory`, `invoice_discount`, `manage_expenses`, `refunds`, `vip_reception`), salary, commission and staff photo. The owner-only role gate is also checked by the server; owner profiles cannot be edited, deleted or assigned as a new employee. `manager` currently has broader legacy access; the UI warns about it. This screen does not claim to offer arbitrary per-button permissions beyond the listed server-backed keys.
- Email changes use the Auth Admin endpoint on the existing Auth user ID and require the owner to attest that the employee can access the destination email. Supabase's Admin update applies directly without a confirmation flow, so this is **owner attestation**, not a new-address email verification. The update is rolled back on a failed profile write where possible. No email was changed in QA during this implementation.
- Deactivation sets the profile inactive first (the app/RLS active-profile check is the authoritative immediate block), then sets an Auth ban; this does not retroactively invalidate an already-issued JWT cryptographically. Re-enable clears the ban and activates the same profile. “Delete” is intentionally a soft archive preserving the Auth ID and historic invoices/payroll/commission links; permanent Auth deletion is unavailable. The archived employee can be reactivated.
- Staff photos upload to the existing private `staff-profile-avatars` bucket using random object names and a 3 MB image limit; the Edge Function returns 15-minute signed display URLs. No photo was uploaded in this session.
- Found and fixed the current file-picker API mismatch (the installed `file_picker` package no longer has `.platform`/`withData`); file bytes are read after checking size/type. Also wait for the dialog route's reverse transition before disposing its text controllers, preventing a disposed-controller exception. If an invite succeeds but the optional photo upload fails, the screen now refreshes and explicitly warns not to resend the invite.
- Branch edits preserve existing per-branch `can_edit_prices` flags for retained branches; newly added branches start with that right disabled. Verified deployed SQL function source after the forward QA migration.
- QA schema migrations applied: `20261119092137_employee_admin_secure_workflow` and `20261119102458_employee_admin_preserve_branch_price_access`. Edge Function `staff-admin` is `ACTIVE`, `verify_jwt=true`. The public `staff-admin` function rejects requests without a valid JWT (HTTP 401); DB ACL checks confirm direct authenticated private-table read/mutation is denied.
- Local tests: `flutter test test/employee_admin_test.dart` **3 passed** (list/status/permissions, invite with no password field, and editing contact/email attestation/salary/commission); `flutter analyze lib/employee_admin.dart test/employee_admin_test.dart lib/main.dart` **no issues**; `git diff --check` passed. The tests use a fake gateway and do not count as a live Auth invitation/CRUD test.
- QA Web release build: `build/staging_web_employee_qa_20261119_r3`; compiled `main.dart.js` SHA-256 `d05a3743578f7329d2ce57870251f34cc713f62d6d31452787d64d58a5dbfcdc`. QA Supabase host is embedded; production project URL and service-role variable are absent. Local browser paths `/`, bootstrap, compiled JS, font manifest and SPA route all returned HTTP 200. External probes for those routes and the Edge Function path all returned HTTP 302 to the existing Cloudflare OTP gate. Temporary URL: [Sabiha Hub QA](https://italia-magnitude-graph-hunter.trycloudflare.com). The Mac, local preview server and Quick Tunnel must remain running; the link is not permanent hosting.
- **Live account tests still pending:** no active owner browser session was available, and no separate staff mailbox was designated for this turn. I did not create a test Auth account, send an invitation or reset email, change any email, upload a photo, or mutate a staff profile. Therefore invite delivery, positive owner CRUD, email-change login, reset delivery, deactivate/reactivate and archive history are not claimed as live-tested. Next step: open the protected URL, pass the existing email OTP gate, sign in privately as the QA Owner, then provide/choose a mailbox you control for one test employee before authorizing an invite. Do not use a real employee/client address. Email sending is subject to current Supabase QA rate limits.
- Restore points: `work/checkpoints/employee-management-before-20261119T131516/` (before snapshot includes the then-current worktree patches and previous Web build; SHA manifest verified) and `work/checkpoints/employee-management-after-20261119/` (new employee-management source/migrations/function/test and build fingerprint; SHA manifest verified). Existing unrelated user changes remain in the worktree; no reset, clean, commit, production change, or official publish was performed.

### Final refresh — employee administration QA — 19 November 2026

- Follow-up hardening now reports an explicit warning if Auth email/reset initiation succeeded but the audit insert failed. The owner UI shows that warning rather than implying full audit success. Edge Function redeployed as **version 2**, `verify_jwt=true`, with Supabase JS pinned to `2.57.4`; unauthenticated direct request still returns 401.
- Latest Flutter Web build is `build/staging_web_employee_qa_20261119_r4`; `main.dart.js` SHA-256: `a2118f2850bc59014d9de63b161fb120e9632dc3b5529fa777aa759c6984ab6c`. Loopback files/SPA route return 200. All external app paths remain behind the previously approved Cloudflare email OTP gate (302 before content); current URL remains [Sabiha Hub QA](https://italia-magnitude-graph-hunter.trycloudflare.com).
- The before snapshot was checksum-verified (20 entries); the employee after snapshot was checksum-verified (9 entries). Final full-source handoff snapshot: `work/checkpoints/employee-management-final-20261119/` with manifest.


## Sales Summary Revel-style review — 19 November 2026

- Updated the AdminConsole desktop header to grouped horizontal primary navigation and compact horizontal section tabs; narrow layouts retain their existing mobile drawer. The Reports area now presents compact report tabs, a blue title/date strip, period and filter/export actions, payment activity chart area, and adjacent Sales Summary and Analytics tables on desktop (stacked on narrow screens). Sabiha Hub brand colors and identity remain. Business calculations, permissions and Supabase RPCs were not changed.
- The design-only browser capture was rendered in the review session at 1440×1000. It contains no live business data: chart says no payment events and unsupported metrics read “Not recorded / incomplete.” This avoids fabricated totals. No Owner login was used, so this capture is not proof of live QA report values or authenticated filters/export.
- Targeted verification: `flutter analyze lib/admin_console.dart test/admin_console_test.dart work/sales-summary-review/preview.dart` clean; `flutter test test/admin_console_test.dart --reporter expanded` — 26 passed; `git diff --check` clean.
- A separate QA-configured Web artifact was built at `build/staging_web_sales_summary_review_20261119`; compiled JS SHA-256: `c93ddb5afb75de949c9c7f2b47e25c9c72db098e22736548cea570b024d8376d`. Artifact inspection confirmed the dedicated QA Supabase project and publishable client key, and no production host or secret-key value. It was not uploaded or deployed.
- Owner approved rollout on 2026-11-19. The remaining pages have not been comprehensively redesigned yet; see the stop-safe handoff below for the current partial rollout and resume steps.
- Restore-before: `work/checkpoints/admin-sales-summary-before-20261119/`.
# Employee invitation and payroll status — 2026-11-19

- Resolved the invitation button's silent behavior for invalid forms. Required fields and basic input ranges are validated in both the UI and QA server function; duplicate email is checked locally then definitively by Auth Admin. Dialog scrolling, visible validation, busy state, duplicate-submit lock, friendly failure messages and safe partial-success guidance are implemented. No password is included in invitation requests.
- Supabase QA only (`aspijgoujajgyfgvdcav`): deployed `staff-admin` v3 with `verify_jwt=true`, SHA-256 `52d37cd88c2789074b07f4c597cf140dd495fb81ba2054db8758074f2717e326`. Direct unauthenticated request returned 401. Prior 24-hour Auth logs showed no identifiable invite attempt and four aggregate email-rate-limit events not attributable to invites. SMTP authorization/provider configuration was not inspectable; no email was sent.
- QA Flutter Web artifact: `build/staging_web_employee_hr_fix_20261119`; `main.dart.js` SHA-256 `fd30be44eba2dcc8f8c7361fe9c80fa112ad0c5d71f9824867f730cf6c18e433`; QA host present, production Supabase host absent. Temporary preview [Sabiha Hub QA](https://italia-magnitude-graph-hunter.trycloudflare.com) remains Cloudflare email-OTP gated (external 302); local static HTTP 200. This is not durable hosting.
- **13 targeted tests passed** (`employee_admin_test`, `hr_payroll_test`, `hr_service_commission_presentation_test`); targeted `dart analyze` and `git diff --check` passed. No live employee, payroll, email, login, or financial data was created or changed.
- Existing canonical HR supports owner-maintained compensation, self-scoped employee reads, attendance/leave, bonus/deduction/advance entries, immutable approvals, idempotent request IDs and service commission snapshots. Remaining requested scope: employee daily/weekly/monthly completed vehicle/service rollups; bilingual payroll PDF statement; explicit advance installment/balance tracking. Real employee-specific RLS, employee login, 3000 EGP / 10% fixture, assigned completed service, commission, advance and persisted reload tests remain pending.
- Required to complete live QA: owner OTP/login and a distinct controlled QA mailbox authorized for this single invitation. Do not use real employee/customer addresses or the previously used cashier address. No production was accessed or modified.

## Stop-safe handoff — approved admin design, employee HR and QA status — 2026-11-19

- Owner approved the Sales Summary design as the final visual basis, with no per-section review gate. Created `work/checkpoints/approved-revel-admin-foundation-before-rollout-20261119T133650Z/` before this rollout; SHA-256 manifest has seven verified entries.
- Latest source edits before stopping: compact horizontal action sub-tabs in `lib/admin_console.dart`; factual separation of legacy advance balances from canonical HR in that admin page; self-scoped completed-service query and today/week/month view in `lib/hr_payroll.dart`; Arabic/English payroll PDF export in `lib/hr_payroll_export.dart`; regression tests in `test/admin_console_test.dart`, `test/hr_payroll_test.dart`, and `test/hr_payroll_export_test.dart`.
- Applied only to QA `aspijgoujajgyfgvdcav`: migrations `20261119135000_hr_completed_service_activity` and `20261119135200_hr_completed_service_activity_acl`. The function reads completed cashier service worklines; ordinary employees are constrained to `auth.uid()`, only a live owner may select another staff id. Privilege inspection: anon false, authenticated true only on the public wrapper; private function direct call false. A no-session call returned `42501 Active staff access required`. No rows were inserted or edited. Note local migration creation via `supabase migration new` was unavailable (`npx` absent); source migration files were authored and parsed with `pglast` before apply.
- Last focused UI/HR run: **42 passed**. The larger combined suite ended **118 passed / 11 failed**. Known failing groups: six touch-design cases and two live-catalog cases use service fixtures without verified/available vehicle class pricing; the UI correctly disables unverified service pricing, causing test setup to fail. Two mixed-issue checkout retry cases expect two mutations but observe three. One additional failed case was lost in truncated output. Do not release the Web build until those failures are re-run and reconciled. The last analyzer run had one informational lint on null-aware collection syntax; final range/PDF punctuation edits followed, so rerun analyzer. The PDF focused test passed before the final punctuation cleanup; rerun it.
- The latest static QA Web artifact `build/staging_web_employee_hr_fix_20261119` predates the approved subsection-tab and HR activity/PDF edits. It is stale and is not the final QA build. No current build or publication was done after these edits.
- Live QA invitation and financial validation remain unperformed: no controlled employee mailbox or authenticated Owner session was used, no Auth user/email/test payroll/advance/commission/service fixture was created, and no account-isolation HTTP test was possible. `staff-admin` v3 remains deployed to QA with JWT verification; unauthenticated call returned 401. Explicit installment repayment/balance model remains unimplemented.
- Stop completed: no Flutter test/build process remained; stopped only the temporary static preview server PID 55870 and Cloudflare Quick Tunnel PID 11471. The approved QA URL is offline until intentionally restarted. Production was not touched; no app/site published. All current source edits remain in the working tree; nothing was reset, cleaned, committed, stashed, or deleted.
- Resume from the verified restore point and current working tree: rerun the failed test groups and analyzer; inspect the exact eleventh failure; finish installment ledger and payroll visual check; obtain an owner session plus controlled QA mailbox for live invitation/role tests; then produce a fresh QA Web build and verify the gated preview. Keep production isolated.


## Resume from stop-safe handoff — QA continuation — 19 November 2026

- Resumed from `work/checkpoints/stop-safe-handoff-20261119T141927Z`. The existing checkpoint manifest was verified (45/45 checksums), and no reset, stash, clean, deletion, commit, or push was performed. Existing dirty/untracked work is preserved.
- Supabase project checked read-only: QA `aspijgoujajgyfgvdcav` (`sabiha-hub-qa`) is `ACTIVE_HEALTHY`. No production project was accessed and no QA business rows were written during this resume.
- Resolved the previous 11 failures relevant to the approved admin redesign and POS: cashier startup now uses a valid vehicle/class-price fixture, checkout retry assertions align with the idempotent context-read flow, brand tests validate the approved responsive horizontal navigation, and report mocks supply the QA branch. Focused relevant suites passed: 86 tests across cashier/POS, admin navigation, sales reports, HR, employee administration, payroll export and owner settings. Arabic/English at phone/tablet/desktop breakpoints passed; fixed a real narrow Arabic breadcrumb overflow. `flutter analyze` on the changed application and regression files reported no issues; `git diff --check` passed.
- Full suite completed: **859 passed, 6 failed, 13 skipped**. Remaining failures are outside the focused POS/admin suites: four walk-in/offline registration tests fail to find expected widgets (`offline_walk_in_test.dart`, `offline_walk_in_handoff_test.dart`, `offline_registration_semantics_test.dart`); two loyalty visit lifecycle tests cannot find their expected unavailable-points labels. They were not hidden or relaxed and remain open.
- Rebuilt QA Web at `build/staging_web_resume_20261119`. The served app bundle SHA-256 is `3881ac48271554b4eb81fbd748fe43fe4d6f40aa076c5a3565512524e226c329`. Build scan found the QA Supabase host and no production project host. Local read-only preview is running on loopback port 8891 (HTTP 200); write methods are disabled by the preview host. Protected Quick Tunnel is `https://jvc-afford-customize-surge.trycloudflare.com`; external requests redirect (HTTP 302) to the existing Cloudflare email OTP page. Keep the Mac, local preview server and tunnel process running. The tunnel is temporary and the authenticated post-OTP app flow was not tested.
- The current employee invite form has required-field validation, visible progress/error/partial-completion states and repeat-submit protection; `staff-admin` v3 is deployed to QA with JWT verification. UI/backend tests pass, and unauthenticated function access returns 401. No employee was created and no invite/reset email was sent: a current Owner browser session and controlled mailbox are still required for live validation.
- End-to-end limits remain: QA has no active cashier, no active product, and no service with Sedan/SUV class prices, so a truthful paid invoice cannot be tested yet. No owner-authenticated live writes were made. Employee salary/commission/advance records, secure invite delivery, self-only access and payroll reload persistence remain unverified. Requested advance installment schedule/balance, daily/weekly/monthly employee service drilldown, and bilingual statement PDF are not fully implemented/verified. Nested page visual review and physical Android/iOS checks also remain.
- Working tree remains modified/untracked (39 status entries at handoff); preserve it. Current QA build is separate from official releases. No APK was rebuilt in this resume. The previous restore checkpoint remains intact; the new continuation checkpoint and SHA-256 manifest are in `work/checkpoints/resume-safe-qa-20261119T152900Z/`.
- Next: first address the six unrelated full-suite failures without weakening assertions; then continue private authenticated QA after Owner OTP and controlled test-mailbox confirmation, configure real QA vehicle-class prices and test catalog/POS/report writes, complete remaining payroll requirements, and re-run full suite before presenting a final-ready claim.


## Regression closure and refreshed QA artifacts — 19 November 2026

- Reproduced and fixed all six failures from the earlier full run. The loyalty card's unavailable/zero states now explicitly say its lifetime visit balance is not redeemable and remains separate from legacy points. The Arabic registration widget fixtures now select the vehicle class using the active locale. The walk-in recovery screen exposes a disabled preparation affordance when a saved reception context is present but not ready; the widget test scrolls the virtualized list item into view before reading its enabled state. Invoice printing uses the consistent label “Print / Reprint”, and its exact-label regression assertion follows the new casing. No business assertion was removed or weakened.
- Full suite after fixes: **865 passed / 0 failed / 13 skipped**. The four directly affected test files passed 36/36; the additional loyalty/invoice regression group passed 29/29. Flutter analysis passed for the changed resume/failure files and `git diff --check` passed.
- Latest QA Web release: `build/staging_web_verified_20261119`; `main.dart.js` SHA-256 `06afe7519527600ccee604ce41ad8d351464cc16cc195fb2786024a86bd02cbd`. Bundle scan found Supabase QA host `aspijgoujajgyfgvdcav.supabase.co` and no production host. Local root/SPA returned HTTP 200 and POST returned 405. The currently served temporary, OTP-gated preview is [Sabiha Hub QA](https://jvc-afford-customize-surge.trycloudflare.com); an outside request returned HTTP 302 to the Cloudflare email OTP gate. The link requires the Mac, loopback port 8891 and the Cloudflare tunnel process to remain active. No authenticated post-OTP browser flow was performed.
- New arm64 QA debug APK: `build/staging/android/sabiha-hub-qa-debug-20261119-resume.apk`, package `com.sabihahub.app`, versionCode `2024`, SHA-256 `c955728442577d6558ef0aa207f28e2a3285afb32bf8a8e120fc3baa7cebfbd0`. APK metadata and embedded QA/production-host scan passed. The prior `app-debug.apk` was preserved byte-for-byte at SHA-256 `86363c253beccad1dc1f70e17dd753162371a85f54a2e92a0f3f1f1f995d349d` and separately copied to `build/staging/android/sabiha-hub-pre-resume-debug-20261119.apk`. APK signature verification and physical install were not possible in this environment because the Android signing verifier could not locate a Java runtime and `adb` is unavailable/no device is connected.
- The browser artifact and debug APK were built from QA defines only. No release signing, production deployment, official-site change, test employee, invitation, reset email, payment, or QA business-row mutation occurred.
- Still blocked from proving real employee and cashier transaction workflows: no active authenticated Owner session for this pass; QA still has no active cashier profile, active products, or Sedan/SUV service rates. Consequently actual employee salary/commission/advance persistence, invite delivery, role isolation, real saved invoice/tax/commission, catalog updates, report persistence/printing, and owner setting writes remain unverified. The APK is a successful build but was not installed on a physical device.
- Current local preview and both artifact outputs are preserved without replacing earlier builds. The worktree remains intentionally uncommitted; no reset/stash/clean/delete/force-push was used.

## QA design and cashier follow-up — 2026-11-19 18:45 UTC

- Preserved the prior workspace and added checkpoint `work/checkpoints/revel-cashier-before-20261119T175544Z/`; all 9 SHA-256 entries verify. Current worktree remains on `backup/sabiha-hub-2026-11-19` with prior uncommitted work preserved.
- Latest source/build now has grouped horizontal desktop navigation with compact subtabs, smaller owner quick actions, paired Sales Summary/Analytics panels, and a chart that states when payment rows lack the server-computed Cairo hour needed to plot them. Cashier catalog tiles are smaller and readable; a tap on an unpriced/missing-class service explains the required customer/vehicle step and never falls back to a generic price.
- Focused regression group passed **65 tests**. Flutter analyze reported no issues for the touched admin/cashier files. Latest QA Web release built to `build/staging_web_revel_cashier_20261119`; root and `main.dart.js` return HTTP 200 locally. Bundle has exactly the configured QA Supabase project host and no other Supabase host.
- Read-only Cloudflare checks: the existing Quick Tunnel remains alive and protected with `--allowed-mail`; no auth settings or tunnel process were changed. Cloudflare One for the signed-in account still shows the Zero Trust onboarding screen, with no configured Access app/policy. The failing login page is `sso.cloudflare.dev` / MyIdentity for `APP-CFA-cf-sec`, an SSO/SAML flow, not Quick Tunnel email OTP. Tunnel logs recorded missing auth-state cookie and invalid callback method. Official cloudflared issue #1752 remains open; similar post-OTP Quick Tunnel session failures were reported on 2026.11.0. Current CLI is 2026.11.1. Do not call the external tunnel link usable until its auth flow succeeds.
- QA screenshot confirmed the approved metallic SH logo on the actual local bundle. Safari also had a live owner tab at local port 8891 with a service edit form containing unsaved values; it was left untouched. The protected owner dashboard after refresh and actual cashier click/save flow remain unverified because of the Cloudflare SSO redirect. No payment or QA business-row mutation occurred.
- Safe next step for a stable protected URL is to create/configure a Cloudflare Zero Trust Access app for QA with One-time PIN and an allowlist, preserving authentication. This changes security policy and requires explicit action-time confirmation before applying it. Alternatively Cloudflare must fix the Quick Tunnel OTP broker callback/session regression. No MyIdentity credentials are available or needed.

## Cashier empty-draft fix and OTP callback follow-up — 2026-11-19

- Reopened empty quote-only drafts now skip stale-catalogue review when they have no saved lines, keeping customer/car binding available. Regression coverage added; cashier draft tests **10/10 passed**, affected Dart analyze clean, `git diff --check` clean.
- QA Web artifact `build/staging_web_cashier_empty_draft_fix_qa_20261119` SHA-256 (`main.dart.js`): `b51a19f3400a50b02d282d1d7c292c981717a84813e7eb1b2d44c9a8a787a035`. It compiles for Supabase QA only and includes the approved SH logo. Local app assets return HTTP 200; Safari visibly rendered the QA home and banner. A before-edit snapshot is at `work/checkpoints/cashier-empty-draft-before-20261119/`.
- A corrected, still-protected Quick Tunnel now shows the email/OTP form rather than MyIdentity. The latest post-OTP attempt was rejected by Cloudflare before origin selection (`broker assertion identity is not authorized`). Confirm the exact email used matches the allowlisted owner mailbox; do not disable or broaden Access. Cloudflare documents `--allowed-mail` as the Quick Tunnel OTP restriction; issue #1752 remains open with post-OTP Quick Tunnel session/callback failures. [Cloudflare Quick Tunnel docs](https://developers.cloudflare.com/tunnel/get-started/quick-tunnels/), [cloudflared issue #1752](https://github.com/cloudflare/cloudflared/issues/1752).
- Current read-only QA counts: 1 customer, 0 vehicles, 3 active services, 0 active products, 0 service-class prices, 1 active staff profile, 0 open cashier shifts, 0 invoices, 0 payment events and 11 quote-only empty drafts. Actual paid cashier flow is still not tested; the refreshed Safari local QA tab is at the public home and needs the owner to authenticate. No production or customer data was changed.

## Cloudflare OTP recipient correction — 2026-11-20

- Root cause for `identity is not authorized`: QA owner Auth email is `alaasabiha6@gmail.com`, while the previous stopped Quick Tunnel allowed a different address (`alaasabiha633@gmail.com`). This is an OTP recipient mismatch before the local origin, not MyIdentity login.
- Started a protected one-recipient Quick Tunnel using the QA owner's actual Auth email. URL: `https://shareware-layers-swap-cute.trycloudflare.com/`. Verified the Cloudflare email/OTP form appears. Agent did not send an OTP or enter credentials.
- Local origin `127.0.0.1:8891` serves only the QA artifact `build/staging_web_cashier_empty_draft_fix_qa_20261119`; GET/HEAD verified for app bootstrap, JS, and original SH logo. Direct write methods return 405. Main JS SHA-256: `b51a19f3400a50b02d282d1d7c292c981717a84813e7eb1b2d44c9a8a787a035`; bundle points to QA Supabase project only.
- Read-only QA inventory: 1 existing customer, 0 vehicles, 1 owner profile and no worker, 3 active services, 0 products, 1 closed shift, 0 invoices. Existing customer and shift are excluded from testing. Create visibly synthetic QA fixtures from the owner UI after login; no real gateway payments.
- Waiting for the owner to submit their own email and enter their OTP, then continue the requested actual UI cashier tests.

## Direct POS flow — QA continuation — 2026-11-20

- Implemented direct basket entry in `lib/cashier_invoice_draft.dart` and `lib/cashier_catalog_buttons.dart`: selecting an available catalog item creates a quote draft only on first item addition; cashier can add services without a customer, choose configured Sedan/SUV pricing, optionally bind a customer, and autosave cart/quantity/worker/discount edits. Opening the cashier alone does not create an empty draft. Service selection refuses to invent a price if active class prices are not configured.
- Applied QA migrations `20261120054000_pos_direct_vehicle_class_drafts.sql` and `20261120090000_pos_class_catalog_active_prices_only.sql` to `aspijgoujajgyfgvdcav`. These add server-quoted vehicle-class draft pricing and only expose classes backed by active branch price rows. Production was not accessed.
- Focused cashier suite passed **42 tests** (`cashier_invoice_draft`, `cashier_catalog_buttons`, `cashier_checkout`, `cashier_open_drafts`, `cashier_customer_binding`). Includes direct service/class selection with no customer and an autosaved draft reopened after simulated 30-second delay. `flutter analyze` for changed cashier files and `git diff --check` passed.
- QA Web release artifact: `build/staging_web_pos_direct_qa_20261120`; `main.dart.js` SHA-256 `af8da0190be90eebe437f5eb3975c460fc1b1af10369db90ad8bcc26859adc99`. Built with QA Dart-defines. Local read-only origin serves `127.0.0.1:8891`; `/` and `/main.dart.js` return HTTP 200; writes are rejected. Protected Cloudflare URL remains `https://shareware-layers-swap-cute.trycloudflare.com/`, which returns the expected OTP redirect (HTTP 302). Keep the Mac and both server/tunnel processes running during access.
- **Not complete:** authenticated visual POS execution is pending a fresh owner OTP/login. QA currently has no active Sedan/SUV service price rows, active products, or active non-owner worker profiles. Thus actual class pricing, mixed service/product sale, worker commission, payment, invoice issuance, and report reflection could not be verified. The invoice issuance backend still requires a customer/car for service sale and lacks a confirmed guest-cashier issue path. No invoice/payment/customer/worker row was created and no real gateway payment was initiated.
- Continue after the owner confirms the console is visible: configure isolated QA-only service class prices, a product and worker through the approved owner workflow; implement and verify guest invoice issuance on the secured server path before claiming cash-sale completion. Test only a non-gateway QA payment, then reopen the invoice and reports. Preserve the dirty worktree; do not reset/stash/clean.

## Approved admin design and sales chart — 2026-11-20

- Added shared compact admin styling based on the approved Sales Summary: compact royal-blue title bands, light-blue section headers, consistent small icons and spacing, and gold selected tabs. Applied through shared admin components so reports, cashier, employees, inventory, catalog and settings retain the same visual language. Original SH assets were not edited.
- Added owner sales chart to overview, Sales Summary, and hourly-report view. Supports hourly/daily/weekly/monthly/yearly grouping, line/bar, Cairo-time periods from server series, previous-period comparison, hover/tap values, zero-state messaging, and responsive Arabic/English layout. Series comes from the existing owner-only `get_branch_owner_report` and represents active invoice sales (not collection); it excludes void/cancelled invoices. Existing hourly series remains server-built. Chart explains when detailed employee/service/payment/search filters are not applied rather than showing misleading totals.
- Financial strip distinguishes active invoice gross/net sales, actual cash received, verified terminal card totals when that owner RPC is applicable, unclassified electronic payments, discounts, and taxes. Unverified electronic payments are not labeled as card sales. Currency is EGP.
- Read-only QA RPCs were called for owner report data and the existing verified payment summary when available. No schema migration, database write, synthetic sale, or production access/change occurred.
- Focused verification: **41 tests passed** across admin brand, admin console, report and trend-chart suites; targeted analyzer clean; `git diff --check` clean. Widget goldens cover responsive Arabic/English zero-data states; these are not live-browser screenshots.
- QA Web artifact: `build/staging_web_admin_sales_chart_20261120`; `main.dart.js` SHA-256 `7c43c4ce6dcb9c4b8a5c1b9171acef2ac9068fc72f21aa12744ac4b8ae99383a`. Built with `local-config/firebase-qa-dart-defines.json`; bundle includes QA host `aspijgoujajgyfgvdcav.supabase.co` only. Loopback origin `127.0.0.1:8891` and existing owner-email-restricted Quick Tunnel now serve this artifact. Local root and JS return HTTP 200, write methods remain rejected, external request returns Cloudflare OTP redirect (302).
- Visual acceptance is pending: the in-app browser is at the Cloudflare email/OTP form. Owner must enter OTP personally; no code was requested in chat or entered by the agent. After owner access, inspect actual screenshots of overview and Sales Summary and verify the chart against live QA data. No live owner-console screenshot or actual chart observation is claimed. Cashier E2E remains blocked by missing QA service class prices, product, vehicle and non-owner worker, as recorded above.
- Restore point: `work/checkpoints/admin-sales-chart-before-20261120/` with `manifest.sha256`. No reset, clean, stash, commit, or deployment was done.

## Owner catalogue save/edit repair — 2026-11-20

- QA Postgres logs for catalogue save attempts recorded `Explicit valid bilingual catalogue item required` (`22023`). The UI did not validate all required catalogue values or translate this server validation failure clearly; this was the confirmed save failure path. Owner-only server checks and audited catalog RPC were already in place. No production endpoint was used.
- Updated `lib/owner_catalog_editor.dart` with required-field validation, friendly localized server errors, success only after the RPC returns, preserved entered form data on failure, explicit edit actions, bilingual descriptions, and product stock adjustments through the audited inventory-count RPC. Service/product rows refresh after successful operations; invoice snapshots remain unchanged.
- Added and applied QA-only migration `20261120101500_owner_catalog_bilingual_descriptions.sql` to project `aspijgoujajgyfgvdcav`. It extends the existing owner RPC contract for bilingual descriptions while preserving owner checks, idempotency, optimistic revision checks and audit history. It changes no existing catalogue data. Post-apply read-only checks confirmed the owner wrapper is executable by authenticated users, anonymous execution is denied, and the audited stock-count RPC exists.
- Focused catalog editor tests: **6 passed**; targeted `flutter analyze` clean; `git diff --check` clean. QA Web release built at `build/staging_web_owner_catalog_fix_20261120`; `main.dart.js` SHA-256 `b1815e52adf4725aec1b68cc23ae0365080c84ee5193383fb1cac2db85e4e7f0`. Bundle scan found only QA Supabase host. Loopback server is GET/HEAD-only at `127.0.0.1:8891`; protected tunnel is `https://shareware-layers-swap-cute.trycloudflare.com/`.
- **Still pending:** authenticated owner UI verification of creating a QA-labeled service and product, refreshing/reopening, editing/toggling, and confirming the new service price in cashier. This requires the owner to complete the Cloudflare OTP in the browser. No real catalogue item was edited and no QA business row was created during this coding pass; do not describe the live create/edit scenario as complete until observed.

## Live QA catalogue UI verification — 2026-11-20

- Owner completed Cloudflare OTP and the protected QA app opened. In the real owner catalogue screen, created only a clearly labeled QA service (`خدمة QA تجريبية 20261120` / `QA Test Service 20261120`) at EGP 137, 45 min, sedan 137, SUV 180, active and published. The UI displayed its save-confirmation message and the row appeared immediately in the catalogue.
- Edited that same test item through its row edit action to `خدمة QA معدلة 20261120` / `QA Edited Service 20261120`, EGP 145, 50 min, sedan 145, SUV 190. The UI displayed the save confirmation and refreshed row. Read-only QA SQL independently confirmed the exact item ID `49f44701-d862-4dcd-a305-7833fed9bd3e`, values, active/public flags, and persisted sedan/SUV price rows. The catalogue's in-app Reload action re-fetched the saved values.
- A full browser reload then expired the temporary Cloudflare session and redirected to `sso.cloudflare.dev` / MyIdentity. No credentials were entered or guessed. Product create/edit, service off/on toggle, and cashier price appearance remain pending a stable owner QA session. The test service remains enabled/published so it is available for the subsequent cashier check. No existing service/product/customer/invoice was changed; no payment was made.

## Live QA follow-up — service toggles and cashier tax gate — 2026-11-20

- The owner completed Cloudflare email OTP and reached the real Sabiha Hub owner console through the protected tunnel `https://shareware-layers-swap-cute.trycloudflare.com/`; no MyIdentity credentials or OTP were handled by the agent. The real dashboard showed the original SH logo, interactive sales chart, and honest zero-data state for the selected period.
- In the real owner service editor, the QA-only service `خدمة QA معدلة 20261120` (item `49f44701-d862-4dcd-a305-7833fed9bd3e`) was disabled, saved, and visibly listed as stopped; then re-enabled and visibly listed active. Its published switch was turned off and saved, then restored to on and saved. Final QA state is active and published. No other catalogue rows were edited.
- The authenticated cashier displayed the QA service at EGP 145 on its catalog tile before the toggles. This verifies the new price reaches the cashier catalog. Existing other service rows lacking Sedan pricing were explicitly marked unavailable; the UI did not fall back to their generic price.
- Attempting the real cashier draft/quote flow was blocked by the server's required owner-reviewed tax classification (`55000: Active owner-reviewed item tax classification required`). The QA service has no active reviewed tax record (`private.owner_tax_active` was false). No tax was invented, no invoice was issued, and no payment was made. Consequently persistence/reopen/old-invoice-price and worker commission effects remain unverified end-to-end.
- Product creation/edit was not completed through the real owner UI in this session. Do not claim it operationally verified. A prior stale QA draft appeared in cashier; it was not modified or removed.
- Updated `test/cashier_live_catalog_test.dart` to follow the direct-sale interaction (select service, choose Sedan, then add product) rather than the removed empty-draft/vehicle flow. Combined cashier live-catalog and owner-catalog tests passed **8/8**; focused analyzer found no issues and `git diff --check` passed.
- QA-only app and protected tunnel remained in use; no production data, customer records, paid transactions, or access policy was changed. Pre-edit restore point `work/checkpoints/catalog-editor-before-20261120T072300Z/` remains available.
- Remaining: create/edit and persist a QA product from owner UI; resolve the cashier tax gate using an owner-approved tax classification and evidence; then repeat direct cashier draft/reopen, worker allocation, checkout using a non-gateway test-only method, and reporting verification. Full browser refresh and old invoice price immutability were not tested.

### QA product UI save/edit continuation — 2026-11-20

- In the authenticated owner unified catalogue UI, created `منتج QA تجريبي 20261120` / `QA Test Product 20261120`, EGP 25, active and published, with one explicitly labeled QA stock-count unit. The row appeared immediately; the editor's reload preserved it.
- Edited the same QA product to EGP 35 with reason `Update isolated QA product price to 35 EGP`. The refreshed owner list displayed EGP 35 and active status. This verifies real UI create/edit persistence at the catalogue list level. No existing product was touched.
- The cashier section could not be stably reached from the current owner-menu UI state to verify the product card; product visibility in POS is therefore still unverified. The QA test product remains as a clearly labeled QA fixture; its listing is published in QA.


## Resume point — cashier QA operational run — 2026-11-20

- Verified restore point `work/checkpoints/catalog-editor-before-20261120T072300Z/` (six SHA-256 manifest entries match). Existing worktree changes preserved; no reset/stash/clean. No source/database schema write this run.
- QA catalog state read-only confirmed: service `خدمة QA معدلة 20261120` / `QA Edited Service 20261120`, ID `49f44701-d862-4dcd-a305-7833fed9bd3e`, Sedan 145 EGP, SUV 190 EGP; product `منتج QA تجريبي 20261120` / `QA Test Product 20261120`, ID `1ff94497-fcd6-4364-a26f-cbe182e50ebe`, 35 EGP. Both active/public and labeled QA.
- QA branch has zero active owner-reviewed tax classifications, zero invoices, 16 pre-existing drafts (untouched), zero open shifts, zero active legacy workers, one active Auth staff profile and no service commission policy. Saved quote/draft stops at the intentional server guard: `55000 Active owner-reviewed item tax classification required`. Do not guess a legal basis or tax subtype.
- The app's cashier crew/commission path references authenticated `staff_profiles`; `public.business_workers` is legacy, has no client workflow/permissions and does not feed cashier commission. Therefore the requested three no-login workers cannot be selected or earn tracked commissions in this current schema. Do not fabricate Auth accounts or bypass the worker FK.
- Focused local regression group completed: **24 passed / 0 failed** across live catalog, draft/reopen, owner catalog, service commission policy and reports. This is not live sales proof.
- QA origin is on loopback 8891 (HTTP 200 app shell/bootstrap/main JS). 8892/8893 are stopped. The old Quick Tunnel process was absent, so a fresh protected one is running: `https://encoding-hong-demand-conditional.trycloudflare.com/`, OTP-only for the one previously authorized owner email. External unauthenticated root/bootstrap/main JS each redirect (302) to Cloudflare Access. The OTP screen is open in the browser; owner must enter email/code personally. No Access policy was changed.
- After the owner returns with the authenticated dashboard, continue read-only UI verification first. The next dependent steps require (a) an owner-reviewed classification for the QA service and product based on evidence supplied/reviewed by the responsible tax specialist and (b) a supported no-login crew workflow or explicit approval to use real QA employee accounts. Then verify draft save/reopen, simulated cash confirmation under a valid QA shift, cancellation, chart/report and commission results. Until then no sales transaction is safe to post.
- No QA invoices, payments, refunds, tax reviews, employee/auth users, customer records, worker rows, or existing draft changes were made. Production untouched. Latest details are recorded in `docs/STAGING.md`.

## Resume point — preliminary unpriced drafts — 2026-11-20

- Added an owner-facing tax classification guidance panel with approved ETA subtype labels and explicit requirements for the legal basis, evidence/specialist review, rate and owner acknowledgment. No rate or treatment is preselected; ETA submission remains disabled. The tax UI is available through Owner Settings.
- After confirming the tax gate, added `save_cashier_preliminary_draft` and updated the open-draft reader in `supabase/migrations/20261120113000_cashier_preliminary_unpriced_drafts.sql`; applied it to QA project `aspijgoujajgyfgvdcav` only. It stores item identity, quantities, optional vehicle class and authorized worker IDs without client prices or financial totals. Receipt explicitly disables issue/payment/earned commission. RPC verification: authenticated execute true, anonymous execute false; open-draft payload reports the preliminary state.
- UI fallback now saves an unpriced request only when the server rejects normal tax-reviewed quotation for missing owner-reviewed item classification. Reopening restores the saved lines without requiring a price quote. It cannot issue an invoice or accept a payment until the regular reviewed quote succeeds.
- Focused Flutter tests: **all passed** for cashier draft, reopen, and owner tax settings (Arabic/English/mobile/desktop; 26 tests in the run). `git diff --check` clean. A previous offscreen widget assertion was corrected to scroll the virtualized row into view before checking its disabled review control.
- QA inventory read-only after migration: 0 active reviewed tax items, 0 pending proposals, 0 invoice postings, 0 active non-owner employment rows. No existing draft, customer, invoice, payment, worker, or tax review was changed. This is why a real priced sale or commission is still blocked.
- QA Web release rebuilt with QA defines at `build/staging_web_tax_preliminary_qa_20261120`; `main.dart.js` SHA-256 `9439119a6a189b60bcfd780444276533adbbad060a8ac87268089bf0ae3e0a11`. It contains only the QA Supabase host. The existing read-only origin at 127.0.0.1:8891 now serves this bundle; shell, bootstrap, main JS, and original SH SVG return HTTP 200; POST returns 405. Prior live artifact is preserved in `work/checkpoints/live-qa-origin-before-20261120T0938Z/` with a verified SHA-256 manifest. Source restore point `work/checkpoints/tax-preliminary-draft-before-20261120T/` also verifies.
- Cloudflare quick-tunnel OTP access remains enabled and restricted to the previously authorized owner email; external requests redirect to Cloudflare OTP. Current checked URL: `https://encoding-hong-demand-conditional.trycloudflare.com/`. Quick Tunnel is temporary, not a stable named host. The account does not expose an already-configured stable Access app/policy here; keep the existing protection and ask the Cloudflare administrator to configure a durable hostname/Access policy if a stable URL is required. Do not use MyIdentity credentials or widen access.
- Remaining owner inputs before tax review: for each QA test service/product, the responsible tax specialist must provide the legally applicable tax mode, rate, ETA subtype, legal basis, and an evidence/review reference; owner must then affirm the review in the UI. Do not infer the correct treatment. Remaining worker blocker: no active non-owner `staff_profiles`/`hr_employment` in QA. No fake Auth users or unlinked legacy worker records were created. Obtain an authorized QA employee identity/branch access, or approve a separately designed no-login crew-worker model before testing commission end to end.
- The owner OTP has not been completed in this browser pass (the latest reply was not a confirmed successful sign-in). Therefore UI-level persistence of the preliminary draft, final sale, commission, report/chart appearance, and screenshots remain unverified. Do not describe the operational POS or reports as complete.
- The owner retried the protected Quick Tunnel in the visible browser and Cloudflare redirected from its email/OTP broker to `sso.cloudflare.dev` / MyIdentity (`APP-CFA-cf-sec`); no username/password were entered. The exact rejection screen is outside the Sabiha Hub origin. This tunnel path is not a usable owner OTP experience and is not stable. A Cloudflare administrator must configure a named tunnel + Access application using One-time PIN and the existing owner allowlist (or repair the Quick Tunnel broker integration); do not disable Access or attempt MyIdentity.
- Owner has now approved designing an operational crew roster without login accounts. Design must use a separate branch-scoped Supabase identity and owner-managed RPC/UI, with immutable attribution and explicit worker pay rules; it must not insert fake Auth users, treat legacy `business_workers` as cashier crew, or bypass existing authorization. This design is approved, but roster schema/UI, quote/commission integration, tests, and QA fixture records are not implemented yet. Full earned commission/reporting still needs a tested server ledger path.
- Owner said specialist-confirmed tax values will be sent. Until each QA service/product has mode, rate, ETA subtype, legal basis and evidence reference, and owner review acknowledgment, no final quote, tax invoice, payment or sale test is permitted.
### 2026-11-20 — resume check: worker identity and QA gate

- Owner reported Cloudflare sign-in reached an error after entering OTP. A read-only browser check showed the Quick Tunnel gate redirects to `sso.cloudflare.dev` / MyIdentity before the app origin; no credentials were entered, and no Access policy or protection was weakened. The temporary tunnel is not a stable, verified owner login path.
- Owner said approved tax values/evidence will be sent, but none have been supplied yet. The QA tax catalog still has zero active reviewed classifications. Do not activate a tax treatment, calculate/issue a tax invoice, or record payment until the owner supplies the specialist-approved type/rate/ETA code/legal basis/evidence reference and confirms it.
- Owner approved designing operational crew records without login accounts. Schema inspection confirms `public.staff_profiles.user_id` has an FK to `auth.users`; `private.cashier_service_commissions.staff_id` also references `staff_profiles.user_id`; current draft validation, service start/completion, payroll, commission policies and reports all assume authenticated employee profiles. The old `public.business_workers` table is disconnected from the cashier and commission ledger. Do not insert synthetic Auth users or profiles. A secure no-login crew feature needs its own branch-scoped identity and a deliberate end-to-end ledger/report adapter; it is not implemented yet.
- QA remains unchanged by this inspection. No worker rows, invoices, payments, or customer data were created. Existing checkpoint `work/checkpoints/tax-preliminary-draft-before-20261120T/manifest.sha256` and live-origin checkpoint `work/checkpoints/live-qa-origin-before-20261120T0938Z/manifest.sha256` are the recovery points for this turn.
- Existing verified work still stands: preliminary unpriced draft RPC is applied to QA, remains blocked from issue/payment/earned commission, 26 focused Flutter tests passed, scoped analyzer was clean, and the built QA web bundle SHA-256 is `9439119a6a189b60bcfd780444276533adbbad060a8ac87268089bf0ae3e0a11`. No real checkout or live UI transaction was completed.
### 2026-11-20 — follow-up: no-login crew and Cloudflare capabilities

- Re-read working tree status before changes; all prior user work remains uncommitted on `backup/sabiha-hub-2026-11-19`. No reset, stash, clean, or destructive action was used.
- Confirmed no-login crew cannot be represented by `staff_profiles`: `user_id` has a hard FK to `auth.users`. Existing cashier commission rows also require an authenticated `staff_profiles.user_id`, and quote eligibility, owner service policies, work-start/completion, HR earnings, and reporting all assume that identity. The old `business_workers` records do not feed these paths. No partial worker records were inserted. Implementing the requested behavior requires a distinct branch-scoped operational-worker key carried through draft/quote, immutable commission and earning ledgers, work lifecycle, report filters, and a safe optional link to Auth; this end-to-end adapter is not yet implemented.
- Cloudflare read-only follow-up: the current Quick Tunnel link still redirects into `login.trycloudflare.com` / Cloudflare Access; this is the auth broker upstream of the Flutter origin. This host has no Cloudflare origin certificate/config for a named tunnel and no Cloudflare Access management connector, so the stable protected Access policy cannot be changed here. No attempt to bypass Access was made.
- QA remains at 0 active reviewed tax classifications, 0 no-login/legacy workers, 0 active non-owner Auth employees, and 0 posted cashier invoices; 16 existing reviewed drafts remain. Existing preliminary-draft RPC and code remain in place. No production, real-customer or payment data was touched.
- Latest verified restore point for this work is `work/checkpoints/qa-tax-draft-no-login-worker-inspection-20261120/`; its manifest covers current cashier/tax source, tests, QA migration and handoff docs.

### 2026-11-20 — operational workers and QA continuation

- Restore points: `work/checkpoints/operational-workers-auth-split-before-20261120/` preserves the pre-change worktree state; `work/checkpoints/qa-origin-before-operational-workers-20261120/` preserves the prior QA origin bundle and server config (manifest verified).
- Applied QA-only migrations `20261120120000_operational_workers_auth_split.sql`, `20261120121000_operational_worker_admin_request_id_fix.sql`, `20261120122000_operational_worker_quote_commission_rules.sql`, and `20261120123000_operational_worker_commission_report_gateway.sql`. Production was not queried or changed.
- Three QA-only operational worker records now exist on the QA branch: عامل تجريبي 1–3. Each has EGP 3,000 base salary and 10% commission, no Auth link, and no invitation. Private tables are RLS-enabled, have no direct anon/authenticated table privileges, and are accessed through owner-checked/service-only RPC paths with audit records.
- The owner staff UI and `staff-admin` Edge Function now support operational worker listing, create/update/archive/reactivate, linking an existing Auth account, and per-service commission policies. QA `staff-admin` is deployed at version 4 with JWT verification enabled. A POST without credentials returned 401; no owner-authenticated request was run because no browser session was available.
- Commission estimation and frozen snapshots use the service's pre-discount amount and service-specific percentage/fixed rule when configured, otherwise the worker rate. Multi-worker shares are split evenly; `(order_id, worker_id)` prevents duplicates; an earning is recorded only after service completion and confirmed payment, with confirmed refunds recorded as reversals. A read-only QA calculation for EGP 100 at 10% shared between two workers returned EGP 5 each. A report-gateway privilege defect was corrected; the private report still requires the active owner role.
- QA Flutter Web built to `build/staging_web_operational_workers_qa_20261120`; `main.dart.js` SHA-256 `88acdb6b15b6bbd3b0dc4fd5f0af7c76f3f6497f32f88e8c7112e9cf27830b6f`. QA host present; production host absent. Loopback 8891 now serves this build (root/bootstrap/bundle HTTP 200, POST 405). The tested Quick Tunnel hostnames both redirect unauthenticated traffic to Cloudflare Access (302); protection remains on.
- Focused test run: **55 passed, 0 failed** across employee administration, cashier preliminary draft/reopen/checkout, owner tax settings, and service/product editor. Focused analyzer clean; `git diff --check` clean. QA security-advisor INFO for private RLS/no-policy tables is deny-by-default and intentional; other project warnings remain and are not represented as cleared.
- No authenticated UI proof is claimed: worker creation in the UI, draft persistence in an owner session, service completion, invoice/payment/refund, commission ledger/report display, and screenshots remain unverified. Existing 16 QA drafts are untouched. QA currently has zero owner-reviewed tax classifications, so final issue/payment remains blocked until the tax specialist supplies treatment, rate, ETA subtype, legal basis and evidence reference, and the owner reviews it.
- Cloudflare still needs an account administrator to create/provide a named tunnel and host credentials; point the QA hostname only to `http://127.0.0.1:8891`; create a self-hosted Access app for that hostname with the existing single-owner email allowlist and One-time PIN enabled; verify sign-in does not route to organizational MyIdentity. Keep Access enabled and do not create bypass/public rules. The temporary link checked here is `https://encoding-hong-demand-conditional.trycloudflare.com/`; it is not durable.
- Added and executed `supabase/tests/operational_worker_commission_estimate.sql` as a read-only QA contract assertion: 10% of EGP 100 split across two workers returns EGP 5 each before discount, direct worker/commission-table reads remain denied, and the snapshot uniqueness constraint exists. It passed without creating a sale, invoice, payment, or ledger row.

## 2026-11-20 — POS per-line vehicle class and live QA draft check

- Preserved the current workspace without reset/stash/clean and verified the pre-change checkpoint `work/checkpoints/pos-pin-multivehicle-before-20261120/` remains. QA project only: `aspijgoujajgyfgvdcav` (`sabiha-hub-qa`); no production project accessed.
- Implemented per-service-line Sedan/SUV selection. Same service can be represented once per selected class in the cart; class travels with the line to quote/save, and each line displays its own class price. Desktop layout code separates invoice ticket and item grid; touch catalog sizing remains touch oriented.
- Applied QA migration `20261120123500_cashier_per_line_vehicle_classes`. Live logs exposed a JSON validator bug (`column "key" does not exist`). Fixed the function on QA and added forward migration `20261120131000_repair_cashier_per_line_vehicle_key_validation.sql`; corrected the original local migration for clean replay. Classified save continues to reject unapproved tax; the UI fallback stores only an unpriced preliminary draft.
- Actual local QA UI run: selected the QA service as Sedan (145 EGP) and SUV (190 EGP), added the QA product (35 EGP), and assigned `عامل تجريبي 1` to a service line. The UI displayed EGP 370 estimated pre-tax for the initial three-line state. Because owner-reviewed tax classification is absent, the record stayed `cashier_preliminary_draft_v1`, `can_issue=false`, `payment_enabled=false`; no final tax, invoice, payment or earned commission. Reopen/additional QA checks left draft `3607585b-4f18-425b-ba9e-4d481626eae5` at version 10 with five QA lines; it remains preliminary and locked and was not deleted.
- Read-only QA DB verification confirms independent `suv` and `sedan` service lines, the QA product, and the operational worker ID; issuance/payment flags remain false. No final sale was attempted.
- Focused checks: Flutter analyze clean; 51 POS tests passed; `git diff --check` clean. The local QA build on port 8891 showed the original SH logo, owner dashboard, and QA POS catalog. Browser viewport was 584px; full desktop appearance was not visually verified.
- Not complete: full Revel-style POS redesign; secure PIN login and owner PIN management are not delivered end-to-end. A client-only PIN screen would bypass Supabase Auth identity/authorization. Complete a server-issued, rate-limited POS employee session integrated into every cashier RPC before claiming PIN support. No PINs or Auth users were created.
- Final invoice/payment/commission proof requires specialist and owner approval for each QA service/product: tax mode, rate, ETA classification/subtype, legal basis, evidence reference, and owner acknowledgment. Until then issue/payment/earned commission remain prohibited. No real or simulated payment was posted.
- Restore point remains `work/checkpoints/pos-pin-multivehicle-before-20261120/`. Do not overwrite newer edits or change production. Stable named Cloudflare hosting remains an administrator task.

### 2026-11-20 — owner tax registration status setting

- Added and applied `20261120131533_owner_tax_registration_status` to QA project `aspijgoujajgyfgvdcav` only. It stores an owner-attested branch status (registered / not registered), reason/reference, version, actor and audit entry. Initial state is unconfirmed. The value explicitly does not constitute legal verification, enable invoice issuance, enable VAT collection, or enable ETA.
- Updated `lib/owner_tax_invoice_settings.dart` with a bilingual owner status card and explicit attestation dialog. The RPC is owner/live-session and active-branch guarded; table has RLS and no direct anon/authenticated table access. Public functions are invoker wrappers; anon execute is denied. QA schema check confirms the table exists, RLS is on, and zero status rows exist.
- Focused owner-tax analyzer clean; owner-tax UI tests **10/10 passed**, including an attested status test proving issue/tax/ETA remain disabled.
- The current local browser is on the cashier open-drafts view, not the owner settings screen. No owner attestation was made and no live owner UI submission was verified. Do not describe this setting as operationally verified by an owner.
- Remaining original request: ordinary Walk-in sale issuance, snapshot tax/discount breakdown, cash confirmation, commercial receipt/PDF/print and sales/commission reporting are not implemented or proven as a complete QA transaction. Existing mixed-service issue path still demands a reviewed tax quote and customer/car binding. Do not bypass that gate or label an internal receipt as ETA-compliant. No invoice/payment or QA status row was created; production untouched.
- QA web bundle for this update is `build/staging_web_tax_registration_qa_20261120` (main JS SHA-256 `9511ae751b2695482e6d20514eb2945dd320c7339037c07c870ece146b1aebfa`). The bundle contains only QA host `aspijgoujajgyfgvdcav.supabase.co`. Read-only origin 127.0.0.1:8891 serves it; root, bootstrap, main JS, and approved SH logo returned 200; POST returned 405. Real authenticated UI showed the tax registration card and attestation form in Arabic; both status choices were visible. The form was canceled without saving, leaving QA status unconfirmed (0 rows). Existing draft list state is preserved in QA.

## Owner tax declaration session-refresh fix and commercial receipt boundary — 2026-11-20

- Owner explicitly selected “registered — owner attestation only” for the QA branch through the actual owner UI. The record is saved in QA `aspijgoujajgyfgvdcav`, branch `cdfebc95-f914-46a7-af66-25feb5e472ee`, version 1. Reason records that the owner made the QA-only declaration and that the registration documents were not reviewed in-app. Read-only DB verification confirms the saved status. This is not documentary/legal verification; VAT collection, invoice issuance unlock, and ETA remain false/disabled by the server contract. Do not treat this attestation as proof of VAT eligibility.
- Fixed owner tax UI session handling: a refreshed token or same-user auth event no longer invalidates the screen; signing out or switching user identity still invalidates it. Added a regression test for those cases. Focused tax settings suite: 11 passed; targeted analyzer clean; `git diff --check` clean.
- Actual QA UI verification after reload showed the signed-in owner, SH logo, saved “registered (owner attestation)” status, active owner controls, zero/classification-unconfigured items, and explicit VAT/ETA restrictions. The prior bundle demonstrated the issue: controls disabled after an auth-state event even though the owner session remained. The corrected web bundle is `build/staging_web_tax_receipt_session_fix_v2_20261120`; `main.dart.js` SHA-256 `164b5ee9df1dc7ab12e7b9c971592fa6a91e7842f305066fe81c2c29ebfab7ab`. Bundle scan found the QA Supabase host only. Local loopback 8891 serves the corrected artifact; root and JS return 200 and POST returns 405.
- The existing temporary Cloudflare tunnel still returns HTTP 302 to its OTP authorization broker for unauthenticated requests. Access was not weakened or changed, and no production endpoint was touched. This remains a temporary tunnel rather than a stable named QA URL.
- PDF rendering support for an explicitly tagged `commercial_sales_receipt` snapshot was added earlier in this continuation. It labels the document as an internal commercial sales receipt (not ETA-approved), omits VAT where the snapshot says none was charged, and supports A4/58/80mm output; the focused invoice PDF tests passed (3). No current secure server route creates that snapshot or posts a mixed service/product Walk-in sale. The existing issue paths still require tax-reviewed items and/or customer/vehicle bindings. Therefore no receipt was issued or printed, no payment recorded, no stock moved, no earned commission posted, and no sale chart/report updated in this run.
- Remaining before operational commercial receipts: implement and review an idempotent server-side mixed service/product Walk-in issuer, receipt numbering/document snapshot and internal QR, safe cash-payment confirmation, stock posting and worker commission ledger/report integration. Verify the receipt/PDF/printing and sales reporting end-to-end only in QA. A tax specialist and owner must confirm each service/product tax treatment and evidence before any VAT is collected; ETA stays deferred. Owner tax declaration alone is insufficient.
- Restore points preserved: `work/checkpoints/ordinary-receipt-tax-settings-before-20261120/` and `work/checkpoints/tax-registration-ui-before-20261120/`. Production Supabase/site, customer data, real payments, and external messages were not used or changed.

## Walk-in POS QA continuation — 2026-11-20

- Reopened the authenticated QA cashier UI on loopback `127.0.0.1:8891` and exercised the existing isolated draft `3607585b-4f18-425b-ba9e-4d481626eae5`. The UI showed five lines, including the same QA service with Sedan (100 EGP) and SUV (150 EGP), a QA product (35 EGP), one other service at 190 EGP, and a 20% discount. Display estimate was 620 EGP gross less 124 EGP discount = 496 EGP before tax. No customer was bound.
- Selected `عامل تجريبي 1` for a service line and saved/rechecked the existing preliminary draft. The live UI reported it open with no payment. After a full browser reload, the owner reopened POS and the same draft appeared at version 14 with all five lines. Read-only QA verification of `private.cashier_reviewed_drafts` confirmed `cashier_preliminary_draft_v1`, five lines, `has_customer=false`, the two vehicle classes, and the worker assignment. No invoice/payment/commission was created.
- The owner sales overview after reload still showed 0.00 EGP collected and the zero-state chart. QA currently has 0 reviewed tax classifications and 0 business invoices/payment events. The draft is intentionally excluded from sales totals.
- End-to-end issuance and customer receipt printing remain blocked by the lack of reviewed tax classifications and verified tax/legal status. The UI does not provide an ordinary non-tax invoice/payment route, and no ETA integration is involved in this observed block. Do not circumvent the existing issuance/payment safeguards by altering owner attestation or inserting directly into canonical finance tables.
- No production contact/change, real payment, receipt issued, inventory movement from this test, or commission accrual occurred. Current tax status is still only the owner QA attestation; supporting documents were not reviewed. A customer-facing receipt shape should be confirmed by the tax/accounting adviser and checked against current ETA e-receipt applicability for this taxpayer before real use.
### 2026-11-20 — owner declaration updated: establishment in formation

- The owner signed in to the local QA build at `127.0.0.1:8891` and submitted the owner-only tax-registration declaration in the real settings UI. Selected `غير مسجل ضريبيًا`; reason records that the establishment is being formed and has no commercial registration, tax card, or VAT registration. This is an owner declaration, not legal verification.
- Read-only QA database confirmation: branch `cdfebc95-f914-46a7-af66-25feb5e472ee`, `private.owner_tax_registration_status.version=2`, `registration_status=not_registered`, and the saved reason matches the owner's declaration. The UI confirms no VAT collection, tax invoice issuance, or ETA submission is enabled. No tax classification was invented or activated.
- The current settings screen still shows the branch's stored price-display default as tax-inclusive. This is not itself an active VAT classification or collection rule. Do not infer VAT or change this default without the owner choosing it; item tax treatment remains unreviewed and invoice issuance remains locked.
- No application source, migration, catalog row, invoice, payment, stock movement, commission, or customer data was changed in this pass. The current QA POS records remain preliminary drafts only. No sale/receipt/PDF was issued and no simulated sale lane exists yet.
- Continue with a clearly isolated QA-only simulation workflow if implementing sample sales; keep it out of canonical sales, tax, stock, earned commissions, and customer-facing documents. Do not issue or collect against canonical ledgers while owner-reviewed legal classifications are absent. ETA stays off. No production changes or deployment.

### 2026-11-20 — isolated QA POS simulation completed

- Owner explicitly set the QA branch to `not_registered` because the establishment is in formation with no commercial registration, tax card, or VAT registration. QA readback confirms this branch status; VAT collection, tax invoice issuance, and ETA remain off. This is the owner's declaration, not legal verification.
- Kept a before-change restore point at `work/checkpoints/qa-pos-simulation-before-20261120/`; no reset/stash was used. Existing working-tree edits were retained. Applied QA-only migration `20261120161500_qa_pos_simulation_price_lookup_fix.sql` after the actual POS save exposed PostgreSQL `42702` (ambiguous `class_code`) in the Sedan/SUV price lookup. The corrected UI save then succeeded.
- On the authenticated local QA owner UI at `127.0.0.1:8891`, created and reopened Walk-in simulation `QA-SIM-20261120-000002`; after browser reload the draft persisted. Lines: service Sedan EGP145 (worker 1), service SUV EGP190 (worker 3), test product EGP35; gross/total EGP370, discount EGP0, VAT EGP0. Simulated cash confirmation changed the status to “مدفوع تجريبيًا”. No real payment was made.
- Read-only QA verification: simulation sale state `paid_simulated`, version 2, total EGP370, explicit `QA SIMULATION — NOT A REAL SALE OR TAX DOCUMENT` label and `not_charged_owner_attested_not_registered` status; simulation commission estimates are EGP14.50 (10% of Sedan 145) and EGP19.00 (10% of SUV 190); simulated product inventory delta is -1. Canonical `public.business_invoices` has no invoice with that simulation number. These records do not post actual payments, stock movements, or earned payroll.
- The dedicated QA simulation dashboard visibly showed EGP405 total (current simulation EGP370 plus earlier isolated QA receipt EGP35), EGP0 discounts, a daily bar for 2026-11-20 at EGP405, worker commission estimates and simulation inventory. The chart/report is explicitly separate from real sales.
- Downloaded the simulation receipt PDFs from the actual UI for A4, 58 mm and 80 mm. A4 opened and showed the original SH logo, QR, receipt number, EGP370 and clear warnings that it is test-only, not a real sale/tax document, and not ETA/e-receipt approved. A4 currently renders across two sparse pages; layout needs refinement. Browser print preview opened successfully, but printing was canceled; no physical printer was used. The 58/80 files were confirmed complete in Chrome's download history, but their page layouts were not visually inspected.
- The cart had no discount applied (EGP0), so a non-zero discount path was not operationally exercised. The workers' amounts remain explicitly estimated, not earned/settled commissions. This is an isolated demonstration; it does not represent production-ready real checkout, official receipt compliance, or canonical sales reporting.
- Flutter analyze, focused invoice PDF tests (4/4), and `git diff --check` passed. Local QA build remains on `127.0.0.1:8891` and points to QA Supabase `aspijgoujajgyfgvdcav` only. Cloudflare protection was not changed. Production site/database and real payments were not touched.
- Remaining: improve the A4 page layout; inspect 58/80 PDFs visually and validate actual printer output; exercise a non-zero discount and more idempotency/reversal paths; get professional legal/tax advice before any real customer receipts or VAT. ETA and VAT stay disabled until eligibility and reviewed settings are established.

### 2026-11-20 — expanded cashier/customer/loyalty verification request audit

- Rechecked QA project `aspijgoujajgyfgvdcav` read-only: branch tax declaration remains `not_registered`, version 2, matching the owner's statement. Existing QA simulation `QA-SIM-20261120-000002` remains `paid_simulated`, version 2, EGP370, discount EGP0, VAT EGP0, with an explicit test-only/non-tax label. No duplicate sale was created during this audit.
- The preceding run proved the isolated QA simulation lane only. It did not prove integration with canonical invoice/payment/report, real branch stock, or customer/loyalty ledgers. The simulation endpoint explicitly sets canonical sales/payment/inventory/earned-commission writes false and uses its own report and inventory/commission estimate tables. Do not describe it as the requested end-to-end operational POS integration.
- Read-only inventory of QA routines found real cashier/customer/loyalty/inventory functions (`find_cashier_customers`, invoice issuers, loyalty policy/visit RPCs, inventory context). The current POS checkout-state contract still reports offline-profile issuance unsupported. The QA simulation has no customer identifier or loyalty event fields. Customer consent/phone ownership cannot be asserted by a fabricated test identity.
- Newly requested items still unverified: customer create/search from POS and phone ownership/consent checks; real customer visit and loyalty accrual/reversal; canonical QA test sale reflected in actual QA sales/stock/worker reports while segregated from genuine records; actual inventory before/after; void/refund reversal across stock/commissions/points; QA-only inclusive/exclusive tax preview; nonzero discount; and visual review/physical printing of 58/80mm. No tax/VAT setting was enabled and no customer/loyalty/canonical inventory or invoice data was changed in this audit.
- Next implementation must provide an explicit QA test transaction classification through the normal cashier issuer and dependent ledgers/reports, with safe separation/filtering and idempotent reversal, while retaining the non-registered tax guard. If that cannot be designed without bypassing phone verification, tax review, or owner authorization, leave that path blocked and report the exact gate instead of writing directly to ledgers.

### 2026-11-20 — final request: decouple tax settings from QA checkout

- Re-inspected `OwnerTaxInvoiceSettingsScreen`: it has owner-only registration attestation, branch price display mode/rate defaults, and item classification proposal/review controls. It does not currently provide a separate VAT-enable switch guarded by verified registration, receipt tax-line display control, or a non-persisted inclusive/exclusive tax invoice preview. Do not enable VAT using an owner attestation alone.
- Existing QA POS simulation already saves/reopens a Walk-in cart and simulated cash without tax classification or ETA. It has no customer, tax-preview selection, or loyalty simulation integration. Its stock and commission figures are expressly simulation-only; canonical stock/invoice/payment/payroll and loyalty ledgers stay unchanged.
- This pass revalidated only the saved QA registration status and existing simulation receipt by read-only query. No additional sale/payment, customer, stock, points, or tax settings were written. The requirements for owner tax controls/previews and an end-to-end QA transaction connecting cashier, customer, loyalty, inventory and report workflows remain incomplete.

## Integrated QA POS simulation — 2026-11-20 (latest)

- Restore points: source/config/tests before the integrated simulation at `work/checkpoints/qa-pos-integrated-simulation-before-20261120/` (`SHA256SUMS`); prior QA web artifact at `work/checkpoints/qa-origin-before-integrated-simulation-20261120/`. No reset, stash, clean, or deletion was used. QA project only: `aspijgoujajgyfgvdcav`; production was not changed.
- Applied QA-only migrations `20261120175500_qa_pos_integrated_simulation.sql`, `20261120180000_fix_qa_simulation_inventory_report_alias.sql`, and `20261120181500_fix_qa_simulation_void_inventory_balance.sql`. The report alias fix corrected an initial RPC 400 (`q.returned` alias). The later correction makes stock reporting count gross simulated sale movements together with their explicit return so void does not overstate available balance.
- Actual owner UI completed simulated order `QA-SIM-20261120-000003`: Walk-in, linked synthetic customer `QA-TEST-0001`, Sedan service EGP145 (worker 1 at 10%), product EGP35, SUV service EGP190 (worker 3 at 10%). Subtotal EGP370, 10% discount EGP37, simulated cash total EGP333, VAT EGP0. Saved open; after browser reload reopened same order; simulated cash action changed state to paid-simulated. No canonical invoice or real payment exists.
- During payment simulation QA-only report reached EGP738 total / EGP37 discounts; stock fixture opening 10, gross sold 3, returned 0, balance 7; estimated cumulative worker 1 EGP29 and worker 3 EGP38; customer points 33. Redemption attempt was denied because test identity was unverified. 14% preview on EGP333: inclusive base EGP292.11, illustrative tax EGP40.89, total EGP333; exclusive illustrative tax EGP46.62, total EGP379.62. These amounts were not saved as a tax configuration or collected.
- Actual UI voided the simulated sale. Read-only QA DB and refreshed report agree: state `void`; active simulation sales EGP405 / discounts EGP0 / chart EGP405. Stock fixture opening 10, gross sold 3, returned 1, balance 8. The sale’s EGP14.50 + EGP19.00 commission estimates were fully reversed (net EGP0); 33 points were reversed (test customer net 0). Unique reversal keys and report show one reversal per effect. Canonical sales, payments, inventory, worker earnings/payroll and customer loyalty tables were untouched.
- A4 PDF with QR was generated and visually inspected in Chrome; it is explicitly QA-only, not a real sale/tax/ETA document. QR is internal and requires sign-in. First inspected PDF said “Payment method: Not recorded” despite its snapshot storing `cash_simulated`; source now normalizes missing/`not_recorded` to simulated cash and this is included in the latest build, but the reprinted label was not visually rechecked. Tests verified local QR and PDF renderer at A4/58/80; physical printer output was not tested.
- Latest QA web build: `build/staging_web_integrated_simulation_qa_20261120_v5`, JS SHA-256 `d74021a2350de2e34b1749e170bbdfc9f6da4dbba4ac57adf298515f4bd92259`. It uses the QA Supabase URL and public publishable key, `APP_ENV=staging`, and remote QA gate enabled; loopback read-only preview `127.0.0.1:8891` serves v5, with write verbs rejected. Actual desktop UI showed the corrected post-void chart/report and stock balance 8. Scoped analyzer clean; `test/invoices_test.dart` 4/4 passed.
- QA owner declaration remains `not_registered`; VAT and ETA are off; tax invoice unlock is false. The owner tax screen has registration declaration/default/classification workflows, but a persistent VAT enable control and receipt tax-line preference tied to a legal gate were not proven complete here; the 14% UI above is only an in-memory preview. Remaining: re-open/reprint a paid simulation PDF on v5 to verify its payment-method label; inspect 58/80 rendered pages and test physical hardware; complete/persist any missing legally gated owner tax controls before real operations. No Cloudflare Access or production setting was altered.
### 2026-11-20 — QA cashier-entry routing and cancellation verification

- Created a before-change recovery checkpoint at `work/checkpoints/operational-pos-link-before-20261120T172259Z/` with selected cashier/simulation/tax sources, QA migrations, current handoff documents, v5 build, git status, and a SHA-256 manifest. Existing edits were preserved; no reset, stash, or delete was used.
- Added compile-time `QA_POS_SIMULATION_MODE` (default off) and a project/environment guard: only `APP_ENV=staging` plus the dedicated QA Supabase project can route the owner/cashier POS entry to the isolated QA simulation screen. Production, other Supabase projects, local environment, and the off flag all retain the operational route. Added guard tests.
- Built Web QA v6 at `build/staging_web_pos_operational_qa_20261120_v6` and served it read-only on loopback `127.0.0.1:8891`. Static app/logo requests returned 200; write methods to the preview server returned 405. `main.dart.js` SHA-256: `7dc0f2fed38f9f162ace2be763c9006a998690e1b769372e3a0c8ae9edadadff`. No public deployment or production change occurred.
- From the authenticated owner UI, opened the normal POS entry and verified that this QA build routed to “محاكاة الكاشير في QA”. Created Walk-in order `QA-SIM-20261120-000004` with Sedan service EGP145, SUV service EGP190, and QA product EGP35; assigned Worker 1 and Worker 2 to the two service lines. UI total was EGP370, with EGP0 discount and EGP0 VAT. Saved the draft, simulated cash collection (no real payment), then voided the simulated sale. The UI confirmed the order was voided and that simulation-only inventory, commission, and loyalty reversals were recorded.
- Downloaded the A4 simulation receipt from the UI. A prior test had visually checked the A4 output’s SH logo, QR, and test-only/non-tax/non-ETA warning; this new receipt was not separately reopened for visual layout review. No physical printer was attached. 58/80 mm output and physical print remain unverified in this pass.
- Focused verification: `flutter test test/qa_password_recovery_config_test.dart` passed; targeted `flutter analyze` on `app_config.dart`, `cashier_point_of_sale.dart`, and that test passed with no issues.
- Scope boundary: this is a QA-only route to a distinct private simulation ledger, not integration with canonical operational invoices, payments, branch stock, earned payroll, or real customer loyalty. The screen is still a large-form simulation UI rather than the requested Revel touch POS. Employee PIN login/owner PIN administration, operational customer creation and verified loyalty, canonical POS sale/void/refund, and receipt printer hardware testing remain incomplete. Only simulation void was exercised; a distinct refund flow was not.
- VAT, ETA and tax invoice issuance remain disabled per the owner’s not-registered/in-formation declaration. Do not use this test receipt with customers or treat it as a legal tax document. Keep all future mutations on QA only until the owner explicitly requests otherwise and legal/device prerequisites are met.

### 2026-11-20 — QA POS touch-layout iteration v8

- Saved a second recovery point before this iteration at `work/checkpoints/operational-pos-qa-workflow-before-20261120T174204Z/`, including current cashier, checkout, simulation, employee, tax settings, tests, and handoff files with checksums.
- Updated the POS-entry QA screen to a wide-screen split workspace: ticket and totals on the left, compact service/product tiles on the right, direct Sedan/SUV add buttons, smaller control density, and a responsive single-column layout below desktop width. Added working All/Services/Products filters. VAT/ETA and the test-only warning remain explicit; this is still a separate QA simulation ledger, not canonical operational checkout.
- Build v8: `build/staging_web_pos_operational_qa_20261120_v8`, JS SHA-256 `39f3a2bb181c4348b14746c97cf8e242149d9683fd54062a45b0d0f16d931b2d`; local read-only origin `127.0.0.1:8891` now serves v8. Targeted analyze on the simulation and POS entry passed; QA route and catalog touch tests passed (6 tests total).
- Visual verification is partial: opening the actual owner POS entry showed the split workspace and catalog tiles. The browser session changed while the origin was replaced and the final captured view still displayed the tax preview beside the catalog, so the v8-only relocation/collapse change was not confirmed in a fresh browser load. A `QA-SIM-20261120-000005` paid-simulated SUV row also appeared in the UI during this session; its provenance is uncertain and it was not created or changed by this agent. Leave it unchanged and verify its report state on the next owner UI session before using it as test evidence.
- No new void/refund path was exercised in this iteration. No physical printer was available; 58/80 print output remains unverified. Employee PIN management and operational customer-create/verified-loyalty are still absent; canonical invoice, payment, stock, commission, and loyalty ledgers have not been connected to the QA simulation.


## 2026-11-20 — QA v9 operational POS route check

- Preserved v8 and its pre-change checkpoint. Built `build/staging_web_pos_operational_qa_20261120_v9` from the current working tree with the QA-only Supabase defines and `QA_POS_SIMULATION_MODE=false`; JavaScript SHA-256: `3cde575752a8f91eb148068b7e356d59859ab61694e7ea629dcd0f6b5affd255`. Bundle scan found only `aspijgoujajgyfgvdcav.supabase.co`. The read-only local preview on `127.0.0.1:8891` now serves v9; GET app shell/bootstrap/JS/logo returned 200 and POST returned 405. No production deployment or data mutation was made. v8 remains available at `build/staging_web_pos_operational_qa_20261120_v8` and its preserved server script can restore it.
- Authenticated owner UI opened the operational multi-item POS, not the QA simulation route. At 2880×1600 the screen displayed a persisted QA reviewed draft (5 line items; EGP 620 subtotal, EGP 124 discount, EGP 496 estimate; no payment recorded), current draft id prefix `3607585b`. A read-only QA query confirmed this draft exists in `private.cashier_reviewed_drafts` and has no invoice posting. Existing draft was not edited. The catalog displayed services/products and a clear unavailable-price tooltip on a service missing its Sedan/SUV rates.
- Separate read-only QA counts: reviewed drafts 17; canonical `cashier_invoice_postings` 0; canonical `business_invoices` 0; QA simulation sales 5 (2 paid-simulated totaling EGP 560, 3 void); simulation inventory rows 4, commission rows 7, loyalty events 3. The simulation remains explicitly isolated from the canonical ledgers. Owner registration status remains `not_registered` (version 2).
- QA v8 simulation layout was visually opened on desktop; All/Services/Products filters switched successfully. The v9 operational POS was visually opened, but further interactive checks stopped when Chrome changed under user activity. No physical touchscreen device was available; touch-layout tests cover 390 px and 1024 px in Arabic and English only.
- Validation: targeted `flutter analyze` clean. Cashier catalog/touch, checkout, employee admin and owner-tax tests passed 45/45. These tests do not substitute for the unfinished live UI checkout/refund/PDF workflow.
- Outstanding: no employee PIN tables or server-side PIN functions exist; live cashier customer search has no create-customer action; v9 live sale/void/refund and receipt/PDF have not been operationally completed; canonical inventory/commission/loyalty effects remain unverified by an issued invoice; owner tax settings remain VAT/ETA-disabled and the not-registered state is retained. Need continue with isolated QA transactions only after the owner confirms the intended test draft/session, and use a physical touch display for hardware verification.

### 2026-11-20 — QA v9 operational cashier continuation

- Kept the v9 build and existing local owner draft intact. Recovery point before this handoff update: `work/checkpoints/qa-v9-live-pos-audit-20261120T181900Z/`; earlier full-code recovery points are listed above. No reset, stash, deletion, production write, or transaction was performed.
- Read-only QA database check at 2026-11-20 18:18 UTC: canonical invoice postings 0; reviewed drafts 17; isolated simulation sales 5; test operational workers 3; server-side PIN tables 0. The active UI draft remains `3607585b-4f18-425b-ba9e-4d481626eae5`, version 18, with no invoice posting.
- Actual owner UI screenshot on `127.0.0.1:8891/#/staff-home` showed the operational POS (not the simulation route): saved draft, five pending lines, subtotal EGP 770, discount EGP 154, estimated pre-tax total EGP 616. The interface explicitly says the tax classification is pending and that no invoice or payment exists. The “غسيل خارجي” tile displayed a missing Sedan/SUV branch-price warning. Left the owner draft unchanged.
- Focused checks: PDF/invoice, checkout, customer binding, and open-draft suite passed 30/30. Flutter analyze over the cashier, employee admin, tax settings, and invoice/PDF files found no issues. PDF renderer emitted Helvetica/Courier Unicode warnings in test output; no live-issued receipt was produced or visually checked in this pass.
- Remaining, not complete: secure employee PIN lifecycle and employee-scoped POS authorization; a cashier create-customer action with optional car and identity-safe loyalty; live operational issuance for Walk-in mixed service/product carts; end-to-end payment, invoice, stock, commission, loyalty, cancellation and refund reversals; service Sedan/SUV price data; live report/chart reflection; visual PDF checks at A4/58/80 mm and physical printer output.
- Do not bypass the reviewed-classification and customer-binding gates or modify the active draft to manufacture a result. The owner’s not-registered declaration and VAT/ETA-off state remain in effect. Continue only in QA, with a separate clearly identified fixture transaction once the supported non-tax QA issuance route is available.


### 2026-11-20 — QA v10 touch-density pass and reload finding

- Recovery copy before this POS density adjustment: `work/checkpoints/pos-operational-touch-density-before-20261120T183000Z/` (copies of `lib/cashier_catalog_buttons.dart` and `test/cashier_touch_design_test.dart`). Existing v8/v9 artifacts and the owner's persisted draft were retained; no reset, stash, deletion, database write, payment, or production change occurred.
- Reduced POS catalog tile minimum height from 132 to 104 logical pixels, icon size from 26 to 22, and item title size from 14 to 13; retained the 104-pixel touch target. `flutter test test/cashier_catalog_buttons_test.dart test/cashier_touch_design_test.dart` passed 11/11; focused analyze was clean.
- Built QA-only artifact `build/staging_web_pos_operational_qa_20261120_v10`; `main.dart.js` SHA-256 `46d06f66c826eda6df2c302c16e492094889e8dc3b5ebeb0daa92a803bc4764d`. Bundle scan showed the QA Supabase host only. The local preview at `127.0.0.1:8891` is GET/HEAD-only; writes return 405. App shell, bootstrap and main bundle returned HTTP 200. Keep the read-only server available for the next review; v8/v9 artifacts remain available.
- Visual reload check is **not passed**: before reload, the authenticated page showed the saved operational POS and untouched five-line owner draft. After reloading the same origin to receive v10, Chrome displayed the original SH logo and QA banner but remained on “Starting the app…”. Cause is not identified; HTTP 200 does not prove Flutter startup. Inspect runtime errors and asset requests before claiming v10 visually verified.
- Latest known owner draft `3607585b-4f18-425b-ba9e-4d481626eae5`, version 18, five lines, estimated pre-tax EGP 616, no invoice/payment remains unchanged. Do not modify it to diagnose startup.
- No new live sale, PIN flow, customer creation, stock/commission/loyalty posting, refund, report/chart update, or live PDF/printer output was performed. VAT/ETA-off and not-registered state remain unchanged.

### QA v10 visual check addendum — 2026-11-20

- Continued observing the authenticated Chrome session after the reload delay: the app eventually left the startup screen, displayed the owner dashboard and then the real POS at 127.0.0.1:8891/#/staff-home. The original SH logo rendered. Chrome DevTools Console showed zero visible messages (one filtered/hidden message and a browser breaking-change issue notice); no app runtime error was visible.
- The owner dashboard chart rendered with EGP 0.00 and the explicit no-sales-in-selected-period state, consistent with there being no canonical posted invoices. On the actual POS, the existing five-line saved draft reloaded unchanged (EGP 770 subtotal / EGP 154 discount / EGP 616 pre-tax estimate; no payment). All, Services and Products filters each changed the actual catalog contents as expected. The exterior wash item continues to show its missing Sedan/SUV price warning.
- This confirms visual delivery of the v10 tile-density adjustment and filters on this desktop session after delayed initialization. It does not establish the cause or acceptable startup speed, nor authorize editing the existing draft. No sale, inventory change, commission, loyalty event, invoice, payment, refund or settings change occurred.

### 2026-11-21 — QA v13: PIN and cashier customer-intake foundation

- Continued from the dirty QA v10 worktree without reset, stash, clean, or deleting files. A recovery checkpoint with selected source, QA migrations, tests, current diff/status, and v13 web files is saved at `work/checkpoints/qa-v13-pin-customer-foundation-20261121T0415Z/` with `SHA256SUMS`.
- The PIN foundation is present on QA: owner-only one-time random six-digit PIN issuance/reset/disable/list, bcrypt salted hashes, session token hashes, five-failure/15-minute lock, expiry and revocation, branch/active-worker checks, audit rows, and Auth session/branch checks. PIN setup is served through the `cashier-pin` Edge Function with `verify_jwt=true`; an earlier v2 boot error was fixed in v3. Anonymous calls were verified to fail closed (401). No owner PIN was issued in this pass.
- PIN permissions currently grant only the cashier bit. Discount, refund, inventory and shift-close PIN rights are deliberately fail-closed; they remain constrained by the signed-in Supabase account because server enforcement per action has not been completed. The PIN identifies the selected worker in its server session, but end-to-end operator attribution across invoice/payment/work/audit events is not yet proven. Do not represent this as standalone employee authentication or full per-action permissions.
- Optional cashier customer-intake is implemented for a no-match search: explicit bilingual consent, Egyptian phone validation, duplicate/owner-review block, idempotent retry, private profile/contact rows and audit; the profile is unverified, creates no Auth account or vehicle, and cannot accrue/redeem loyalty. Customer intake command payloads were minimized in a forward migration so name, phone and phone fingerprint are not copied into the immutable request journal.
- The created profile is not yet linkable to an invoice from this widget: existing binding/issuance still requires an eligible customer and registered vehicle; invoice issuance rejects the offline-profile subject. This leaves the requested optional customer link and canonical Walk-in invoice path incomplete. No profile was created because the browser session is logged out and no real test identity/consent was supplied.
- QA migrations verified in the remote ledger: `20261121032750`, `20261121033206`, `20261121033316`, `20261121035543`, `20261121035712`, `20261121040636`, `20261121040805`. QA reads show RLS enabled for all touched private tables and zero rows in `cashier_worker_pins`, `cashier_pin_sessions`, and `cashier_customer_intake_commands`. No customer, sale, payment, stock or loyalty rows were added.
- Flutter analyze on PIN/customer/employee focused sources: clean. Focused customer/PIN/employee/session suite: 17 tests passed. These tests do not prove owner issuance, employee PIN login, invoice attribution, or database posting.
- QA Web v13 is built at `build/staging_web_pos_operational_qa_20261121_v13` (JS SHA-256 `346725da93c3b1de95c707d64cc87f2a5a364db58c68711cf8058850a84a86a2`) with only the QA Supabase project configured. Read-only localhost preview `http://127.0.0.1:8892/`: GET 200, POST 405. Visual check showed the public landing screen and original SH logo; it did not show the owner panel because the browser session is signed out. v12 remains on `8891`, and v10 artifact is retained.
- Current blockers for continuing actual UI steps: owner must sign into QA on `127.0.0.1:8892`, then the owner can issue a PIN to an existing operational test worker. After that, the actual PIN flow can be verified. The current canonical POS issuer requires an eligible customer/car; do not bypass it or fabricate a customer identity to force issuance. No canonical sale, payment, stock movement, commission earning, loyalty accrual/reversal, refund or receipt was run in this pass. QA tax declaration remains `not_registered`; VAT/ETA remain off; production and Cloudflare were untouched.
- QA security advisor still reports existing public SECURITY DEFINER endpoints and the Auth leaked-password-protection setting. They were not changed as part of this cashier task; private tables and new PIN/customer APIs remain RLS/private-scoped. Health lints returned none.

#### 2026-11-21 — live-session check after owner sign-in notice

- Browser inspection found the owner dashboard still open on v12 at `127.0.0.1:8891/#/staff-home`; v12 bundle hash matches `70841b059c0af1fa2b2c9f02d93d6aa60c48a68b16e2029b6bd5aa898831e3e6`. The separate v13 tab at `127.0.0.1:8892/#/staff-login` is not authenticated. v13 hash matches `346725da93c3b1de95c707d64cc87f2a5a364db58c68711cf8058850a84a86a2`. Do not confuse the v12 owner session with v13.
- Read-only QA query confirms three active synthetic operational workers (`عامل تجريبي 1–3`) are already present on the QA branch. No additional worker was created. PINs/sessions/customer-intake commands remain zero; no PIN issuance or customer creation occurred.
- The browser must be signed into v13 by the owner before PIN administration can proceed. No credential was copied or submitted. The v12 tab remains open to preserve the existing session. No application writes or sale tests occurred.

## 2026-11-21 — QA v13 employee admin recovery

- QA-only root causes for the owner employee list were corrected. The `staff-admin` Edge Function called `admin.rpc('operational_staff_admin_apply')`, but QA exposed only the private-schema implementation; added `20261121052847_operational_worker_public_admin_rpc.sql`, a `public` wrapper executable by `service_role` only. A safe-forward fix `20261121053300_operational_worker_list_alias_fix.sql` corrected ambiguous `worker_id` references in the list query.
- Redeployed QA `staff-admin` with JWT verification still enabled (version 5). Safe structured diagnostic logging records action/stage and error codes only; it does not log credentials, personal fields, PINs, or raw error messages.
- Actual owner UI on v13 (`127.0.0.1:8892`) now returns the three existing synthetic test workers and displays their branch, salary/commission, and PIN setup controls. Read-only QA verification: public wrapper exists; `service_role` can execute it; `anon` and `authenticated` cannot. QA has 3 active test workers, 0 PINs and 0 PIN sessions.
- Checkpoint before the list-query correction: `work/checkpoints/qa-v13-worker-list-fix-before-20261121T0534Z/`. Earlier checkpoint before wrapper: `work/checkpoints/qa-v13-staff-rpc-before-20261121T0528Z/`. Forward migrations were applied to QA only. No production changes, customer creation, PIN issuance, sale, payment, stock, commission, or loyalty writes were made.
- Owner handoff is now required to create and enter the one-time PIN privately in the actual UI; assistant must not view or handle the PIN. After the employee enters POS, continue testing permissions and then isolated customer/order flows. Do not report PIN login or POS transaction complete until observed in the interface and confirmed in QA.

### 2026-11-21 — QA cashier PIN request root cause

- Owner UI submitted PIN set/list requests but QA had no active PIN/session record. Read-only function metadata showed the service invoked `admin.rpc('cashier_pin_owner_apply')` while the function existed only as `private.cashier_pin_owner_apply`; this caused HTTP 400 before any PIN was persisted.
- Applied QA-only forward migration `20261121060500_cashier_pin_owner_rpc_service_only.sql`, a `public` invoker wrapper around the existing owner-checking private function, with execute permission granted only to `service_role`. Read-only privilege verification: service_role=true, authenticated=false, anon=false. No plaintext/hash/session token was queried.
- Before-change checkpoint: `work/checkpoints/qa-v13-pin-rpc-before-fix/`. No PIN or session was issued, no cashier login succeeded, and no customer/order/sale/payment/inventory/commission/loyalty writes occurred. The owner must retry issuance and enter the one-time PIN privately; wait for that outcome before claiming PIN functionality.

### 2026-11-21 — QA PIN administration and verification RPC repair

- The owner PIN setup call returned HTTP 200 and persisted an active, salted-hash PIN for synthetic Worker 1 with `cashier:true` only; other permissions are false. I did not read or log the PIN or hash. No successful verification/session was recorded.
- The UI refresh/list call failed because the PL/pgSQL record variable `w` shadowed the worker table alias in the list query (`w.full_name` ambiguous). QA PostgreSQL logs confirmed this exact error. Applied alias-only forward fix as migration `20261121060848_cashier_pin_owner_list_alias_fix.sql`.
- Found and closed a second gap before login: Edge verification called `admin.rpc('cashier_pin_issue')` while that function existed only in `private`. The applied migration `20261121061036_cashier_pin_owner_list_alias_and_login_rpc.sql` preserves the alias fix and adds a public invoker wrapper for login RPC. Both public wrappers (`cashier_pin_owner_apply`, `cashier_pin_issue`) are executable only by `service_role`; verified `authenticated=false`, `anon=false`.
- The earlier error was in the owner-list refresh, not evidence of a failed PIN comparison. No login attempt or active PIN session appears in QA at the last read. If the owner retained the one-time PIN shown by the UI, enter it privately in the employee PIN screen; otherwise issue a replacement through the owner UI and enter it privately. Do not ask the owner to share the code.
- Recovery copy before this fix: `work/checkpoints/qa-v13-pin-list-alias-before-20261121T0608Z/`; pre-fix equivalent: `work/checkpoints/qa-v13-pin-rpc-before-fix/`. No customer/order/sale/payment/inventory/commission/loyalty writes occurred; production remains untouched.

### 2026-11-21 — v13 cashier PIN retry and draft continuity (06:25 UTC)

- Owner privately retried the cashier PIN; the verified QA Edge request completed with HTTP 200 at 06:15 UTC. The actual QA v13 Chrome screen at `http://127.0.0.1:8892/` is now the POS, not the PIN entry or error screen. No PIN value or hash was read or captured.
- QA read-only verification for synthetic `عامل تجريبي 1`: active PIN, cashier permission only; discount/refunds/inventory/shift-close false; failed attempts 0; no lock. The live POS item-assignment dialog showed Worker 1 selected on the Sedan service. The existing test draft `f4a21928-062d-46ab-a19b-7ace7efe6ca7` remained open with a Sedan service EGP145 plus QA product EGP35; clicking “Recheck and calculate price” persisted version 6, estimate EGP180, and still showed no invoice/payment. Tax classification is pending, so the UI blocks issuance/payment.
- Applied and verified QA-only migration `20261121062119_cashier_pin_permission_enforced_for_discount` (local migration filename `20261121061700_cashier_pin_permission_enforced_for_discount.sql`). Quote RPC now checks the validated PIN session's `invoice_discount` permission; cart context only reports `can_discount` when both session permission and normal account authorization allow it. Current cashier-only PIN does not expose a discount control. No discount was attempted, no invoice/payment/stock/earned commission/loyalty was created.
- A before-change recovery checkpoint exists at `work/checkpoints/qa-v13-pin-discount-permission-before/`; its SHA256 manifest verifies. Remote migration ledger confirms `20261121062119` is applied to QA. `git diff --check` passed. `flutter test test/cashier_session_binding_test.dart test/employee_admin_test.dart` passed 11 tests.
- Scope remains incomplete: PIN verification and visible POS access work, but employee PIN is layered on the existing owner Supabase Auth session. Do not claim end-to-end least-privilege identity or test owner-sensitive operations as the cashier until every relevant server mutation is checked against the PIN session. Current patch covers cart discount capability only. Customer creation, operational sale issuance/payment, canonical stock/commission/loyalty posting and reversals remain untested. The tax-classification gate remains active by design. No production changes or real payments/messages.

## 2026-11-21 — QA v14 supplier lifecycle root-cause repair

- Preserved the dirty worktree and previous checkpoints. Reproduced supplier creation failure from the real QA owner screen. Supabase/Postgres returned `function jsonb_object_length(jsonb) does not exist` from the supplier create/update RPC path on the current PostgreSQL version.
- Added and applied QA-only migration `local file `20261121070500_supplier_payload_validation_pg17.sql` (QA migration ledger version `20261121065655`, name `supplier_payload_validation_pg17`). It counts JSON object keys using `jsonb_object_keys`, retaining strict payload-key/length validation, owner/branch checks, idempotency locking, optimistic revision checks, archival/reactivation, and audit logging. No direct table write was used.
- On the authenticated owner UI at `http://127.0.0.1:8892/`, created an explicitly labeled synthetic supplier, edited its notes, archived it with a reason, and reactivated it. The interface showed success after each server response and refreshed the row. A read-only QA verification found exactly one matching synthetic row active and four lifecycle audit events (create/update/archive/reactivate). Existing supplier rows were not edited. No purchase order, receipt, or stock movement was made.
- Visual verification: the actual v14 owner page displayed the original SH logo, QA banner, supplier search/status filter, active synthetic supplier, and edit/archive controls. The build is `build/staging_web_supplier_qa_20261121_v14`; `index.html`, bootstrap, and main bundle SHA-256 values are recorded in `docs/STAGING.md`.
- Focused validation: `flutter test test/inventory_purchasing_test.dart` passed 8/8; `flutter analyze lib/inventory_purchasing.dart test/inventory_purchasing_test.dart` reported no issues; `git diff --check` was clean.
- Recovery checkpoint: `work/checkpoints/qa-v14-supplier-lifecycle-fixed-20261121T0703Z/` (manifest verified). The migration has been applied to QA only; no production schema/data, real payment, or external message was changed.
- Still incomplete from the attached broad request: PINs can only be issued/reset/disabled and the new code shown once. Plaintext retrieval of an existing PIN is intentionally not supported; rotate/reset instead. PIN identity is still layered on the owner's Auth session and needs a complete employee-scoped authorization audit. Normal operational POS sale/payment/receipt, cancellation/refund, canonical stock/commission/loyalty posting, live sales analytics, service/product CRUD from UI, and physical printer checks remain to be verified separately. Supplier lifecycle success does not establish completion of those flows.

### 2026-11-21 — QA thermal receipt PDF layout

- Before-edit checkpoint: `work/checkpoints/qa-v15-thermal-receipt-before-20261121/` with source copies and checksum manifest. Existing dirty worktree was preserved.
- Updated `lib/invoices.dart` receipt rendering for dynamic thermal roll height, adding wrap allowance for 58 mm, reducing margins/spacing, keeping the original SH mark, including optional customer/cashier/POS/branch details, line items/discounts/totals/payment, notes/thanks, QA disclaimer, and secure invoice QR. Existing print preview/reprint authorization and server-audited print job remain in place.
- Generated a **local synthetic fixture** (two car-class services, product, discount and simulated cash, VAT off) to `build/qa_receipt_preview_20261121/`. `pdfinfo` verified one page each: 58 mm (164.409 x 677.480 pt), 80 mm (226.772 x 620.787 pt), and A4 (595.276 x 841.890 pt). Visual PNGs are alongside the PDFs. No Supabase invoice or order was created or changed and the PDF is not linked to a database order.
- `flutter test test/invoice_receipt_pdf_test.dart test/invoice_printing_test.dart test/invoices_test.dart` passed (19 tests); `git diff --check` passed. The fixture confirms the SH logo, QA/non-tax wording, lines, total and QR render on a single page for the tested sample.
- Not verified: writing owner tax settings, linking a stored PDF to a real QA order, physical printer output/cutter, or complete printer-specific Arabic glyph handling. No printer was available. Prior QA status was `not_registered`, VAT off, ETA off; no legal status was changed or inferred during this PDF-only pass.


### QA v14 catalog-edit UI follow-up — 2026-11-21

- Continued in the real authenticated owner UI on `127.0.0.1:8892` using the existing synthetic QA service. The bilingual editor and Sedan/SUV price fields were visible. An attempted save produced the editor's validation message requiring a reason of at least five characters, even though the accessibility snapshot showed text in that field. The same snapshot and screenshot did not agree on some edited values; no successful save toast or DB change was observed. A later UI-control interruption prevented a clean retry and verification.
- Read-only QA check found no row with the proposed test name; the existing synthetic service remains at its previous stored values. No catalog price, invoice, customer, payment, inventory or commission data was changed by this follow-up.
- Treat service/product edit persistence as **unverified**, not passed. Re-test by entering values with normal browser keyboard input in the QA owner session, check visible field contents, then require a success receipt and read-after-write confirmation before reporting success. The prior attempted UI interaction does not establish a product defect or a successful save.
- The catalog save gateway uses `save_owner_catalog_item_with_vehicle_prices` with an idempotency request ID and expected revision; do not bypass its owner/revision checks. Existing synthetic test service is safe for a retry; do not modify real catalog rows.

### 2026-11-21 — QA v15 receipt POS bundle and catalog status action

- The listener on `8892` still serves v14. Built `build/staging_web_receipt_pos_qa_v15` with the QA-only defines and started a separate GET/HEAD-only local origin at `http://127.0.0.1:8893/`; write methods return 405. Index/bootstrap/app bundle return 200. The bundle contains the QA Supabase host and no official site hostname; existing listeners and tunnel were not changed.
- Actual invoice documents and the QA cashier simulation share `buildInvoicePdf`. Existing invoice-token authorization, preview/reprint checks, and audited print job remain in place. The v15 UI is open at the owner sign-in page but is not authenticated. Owner tax-setting persistence and a saved/paid QA order whose receipt is opened/downloaded/printed are pending owner login.
- Added owner catalog status action beside edit: deactivate/reactivate requires a reason and uses the existing owner-authorized versioned/idempotent save, retaining catalog rows and historical invoices. This is safe inactivation, not physical deletion. Focused catalog suite: **7 passed**, including service deactivation with both class prices, bilingual edits, inventory ledger save, and failed-save feedback. Focused analyze passed; no QA catalog data was changed.
- Receipt/print/invoice suites: **19 passed**; owner tax-settings suite: **11 passed**. Local synthetic PDFs remain one page each at 58, 80 and A4. Bundle hashes are documented in `docs/STAGING.md`.
- Pre-change catalog checkpoint: `work/checkpoints/catalog-disable-before-20261121/`; receipt source/PDF checkpoint: `work/checkpoints/qa-v15-thermal-receipt-ready-20261121/`. No live tax setting, invoice, payment, stock, commission, customer or loyalty row was changed.
- Still pending: owner login to v15; actual owner tax setting save/read-after-reload; canonical POS order-to-invoice and sales/inventory/commission linkage; PDF download from that saved invoice; printer hardware and cutter verification. Do not count the local fixture or this static build as end-to-end transaction proof.

### 2026-11-21 — QA v15 owner settings and catalogue lifecycle UI follow-up

- Owner signed into local QA v15 (`127.0.0.1:8893`). Tax settings UI reported owner-attested `not_registered`; branch price display was `inclusive`; UI explicitly says this does not activate VAT or ETA. Preserved existing optional 14% suggestion; no item-level tax classification was proposed or approved.
- Saved unchanged branch defaults through the UI with an audit reason. Read-only Supabase QA audit confirms `owner_tax_defaults_saved`, version `3 -> 4`, inclusive, suggested rate 14, `requires_item_review=true`, and `changes_existing_invoices=false`. Reloaded the page and the same setting remained visible. This is a saved branch suggestion only, not a tax application.
- In the owner catalogue UI, changed only the description of synthetic QA service `خدمة QA معدلة 20261120`. Visible save receipt appeared. QA database read-after-write confirmed description `QA edit verified 2026-11-21`, base price 145.00, Sedan 145.00, SUV 190.00, active and published. No historical invoice was edited.
- The service was disabled and restored through the audited UI status action, with separate reasons. The UI showed inactive and then active; a database read confirms the service is active again. This is soft deactivation/reactivation; no record was deleted.
- Owner entered the cashier PIN and v15 POS opened. It showed one existing open draft with two lines and estimated total 180.00 EGP; that draft was left untouched. Some other QA services lack branch vehicle prices, but the synthetic service has both Sedan and SUV prices.
- QA branch `cdfebc95-f914-46a7-af66-25feb5e472ee` had no issued `business_invoices` rows at verification time. The saved/paid actual POS invoice, thermal PDF opened from that invoice, inventory/commission reporting and cashier sale lifecycle remain unverified. No real payment or production change occurred.


## QA v15 POS follow-up (2026-11-21)

Live UI now verifies the ordinary POS path through a persisted and reopened Walk-in preliminary draft: one QA product (35 EGP), one QA Sedan service (145 EGP), and Worker 1 selected, with 180 EGP estimated total. Draft ID: `2a56fbec-312d-4621-af0d-c6dde78d8d91`, version 5. Database read-after-write confirms no invoice posting, payment, inventory movement, or stock decrement. The original open draft was left untouched.

Issuance is still blocked by current server rules: zero active owner-reviewed tax classifications on QA branch items; no app/offline customer+owned vehicle bound to this order; service invoice requires a future appointment start. Do not alter legal classifications or bypass these checks. Continue with a narrowly scoped QA-only non-tax commercial receipt design only after its security, audit, and reporting isolation are reviewed; preserve VAT/ETA off. Actual invoice-linked PDF/print, payment simulation, reports, inventory/commission settlement, cancellation/refund, and loyalty remain unverified.

Owner UI evidence from this phase: branch invoice/tax settings saved and persisted after reload, not_registered remains selected; VAT and ETA remain off. The QA service description update and reversible activation toggle were read back successfully. Physical service deletion and product edit were not tested. Focused Flutter test run: 52 passed.

## Historical QA v16 follow-up: PIN issuance blank-result report (superseded 2026-11-27)

> The encrypted recovery behavior below was later retired. Current reset-only
> policy and QA evidence are in the newest checkpoint at the top of this file.

Owner reported that a newly issued cashier PIN did not appear. QA logs show `cashier-pin` set calls returning 400 while list calls returned 200. The Edge function had attempted to call a wrapper in the private schema through the public PostgREST RPC endpoint. Added a `public.cashier_pin_owner_set_recoverable` wrapper with `service_role`-only execution, preserving owner checks, bcrypt verification storage, encrypted owner recovery, MFA-gated reveal, and audit. QA ACL readback is `anon=false`, `authenticated=false`, `service_role=true`. Deployed Edge Function v5 to QA. UI now refuses to show an empty code and presents an explicit error.

No new PIN was issued or revealed by the agent. QA remains separate from production, VAT/ETA off, and existing drafts untouched. The owner must complete PIN reset/create and enter the credential personally; the next proof point is a successful set response, then actual cashier login. Web build and focused validation are in progress; do not claim PIN workflow or POS sale cycle complete until that hands-on step and downstream tests succeed.

Updated QA v16 bundle built from the QA-only dart define file and served on `127.0.0.1:8893`; direct GET returned HTTP 200 and static bundle inspection found 11 QA Supabase project references and zero production references. `flutter analyze lib/employee_admin.dart lib/cashier_invoice_draft.dart` passed. Targeted employee admin and cashier draft test files passed (24 tests). The actual owner dashboard and employee list loaded in Chrome after refresh. Awaiting the owner to personally reset/issue a PIN and enter it; no credential was generated or revealed by the agent.

## Historical QA v17 follow-up: PIN MFA gate and kiosk app (superseded 2026-11-27)

> Historical recovery behavior below has been retired. Current PIN policy is
> one-time display on issue/reset; there is no existing-PIN reveal. See the
> newest checkpoint above and the unified acceptance plan for the rotation step.

- Created restore point `work/checkpoints/pin-mfa-gate-before-20261121/` and verified checksums.
- QA logs confirm the prior PIN-set requests failed on Edge v4 with HTTP 400; there was no successful later set call. Read-only database checks show two active legacy PINs, both missing encrypted recovery data, zero verified MFA factors for the owner, and zero approved terminals. No PIN value was read or changed.
- Added `20261121110000_cashier_pin_fresh_owner_mfa.sql` and applied it to QA only. PIN reveal is now guarded in the database by owner role, AAL2, and a recent MFA timestamp; `anon` has no execute privilege. Server-side PIN set/reset/disable/reveal and terminal approval/revoke enforce recent MFA. Deployed `cashier-pin` v6 and `cashier-terminal` v1 to QA only.
- Added owner TOTP enrollment UI and a step-up prompt before PIN mutation. PIN codes are surfaced only when the server confirms a successful saved result and returns the matching code. Failures remain visible after the roster refresh.
- Built the current normal owner QA bundle at `build/staging_web_owner_mfa_qa_v17` and a separate kiosk build at `build/staging_web_cashier_kiosk_qa_v17`. The kiosk opens directly to terminal pairing and then PIN login; it uses a device-scoped Supabase Auth identity, not a shared owner account. The browser visually showed the QA kiosk pairing screen. Static check found QA host present 11 times and production host zero times.
- Verification: employee-admin UI tests 9 passed; focused Flutter analyzer clean; Deno type check clean for both Edge functions; QA SQL confirms migration guard active, anon cannot reveal, and no terminal/pairing/recoverable PIN was created. `git diff --check` clean.
- Owner must enroll a verified MFA authenticator in the updated owner build before revealing/resetting PIN or pairing a terminal. Then personally verify and either reveal an existing legacy PIN only if recovery exists (current two do not) or reset one QA test worker; confirm the returned code appears. Do not bulk-reset existing worker codes.
- Operational acceptance remains pending: owner MFA enrollment, approved terminal pairing, real PIN login, employee-scoped permissions and manager approvals, and complete UI sale/payment/receipt/report/inventory/commission/loyalty/cancel/refund flow. No production changes, real payment, VAT activation, ETA activation, or customer data changes.

## 2026-11-21 10:42 UTC — QA owner MFA/PIN recheck

QA remains isolated and healthy. The owner page at `http://127.0.0.1:8895/` currently shows the app sign-in form. Read-only checks found one active owner, zero verified MFA factors, two active PINs, no encrypted recovery copies, no active paired terminal, and no valid pending pairing. PIN/device list requests returned HTTP 200, but the latest PIN verification returned HTTP 401 and one `pin_failed` audit event; maximum failed attempts is one and no PIN is locked. No reset, reveal, pairing, or business write was performed. Wait for the owner to sign in and verify an authenticator, then reset one QA worker PIN, pair the kiosk using the owner-issued one-use code, and test employee login before proceeding to sales/inventory/commission acceptance. Production and real payments remain untouched.

### 2026-11-21 10:50 UTC — MFA completion recheck

Owner reported MFA setup complete, but QA Auth (`aspijgoujajgyfgvdcav`) still has no MFA factor rows and all ten owner sessions are `aal1`. Thus no verified QA MFA/AAL2 state is present. Do not issue/reveal PINs or pair a cashier until the owner enrolls and verifies TOTP in the QA owner UI at `http://127.0.0.1:8895/` and the QA database/session reflects it. No PIN, pairing, transaction, or production writes were made.
## 2026-11-21 — QA v18 cashier terminal pairing fix

The pairing HTTP 400 was traced to a valid, unexpired one-use code being consumed, followed by Supabase Auth rejecting the newly generated 86-character device password (Auth limit: 72). Fixed the generator to use 43 random characters and hardened safe stage/error reporting; the kiosk now translates failures into actionable Arabic/English messages. QA `cashier-terminal` v2 is deployed. Kiosk v18 is served read-only at `http://127.0.0.1:8896/`. Checkpoint: `work/checkpoints/cashier-terminal-auth-fix-before-20261121T1205Z/`.

Validation: 11 focused tests passed, Flutter analyze/Deno check/diff check passed, and the QA kiosk loads. Device registration and the PIN screen are not yet verified: the previous code was consumed before the failed Auth step. Owner must issue a fresh pairing code after a fresh MFA prompt, then enter it privately on the open kiosk page. Do not share pairing codes/PINs. No production changes or real payments.
## 2026-11-21 — QA v19 invalid refresh-token handling

Adjusted the standalone kiosk Auth lifecycle after `Invalid Refresh Token`: it now stores its device session under a project-scoped kiosk-only key, posts one-time pairing codes through a stateless publishable-key client, clears stale local kiosk state, and persists the fresh session using both server-issued tokens without an initial refresh grant. Owner approval continues to require owner Auth plus fresh MFA. Expired owner sessions receive a clear Arabic re-login message; kiosk errors are localized and no longer expose raw exception strings.

QA kiosk v19 is live locally at `http://127.0.0.1:8897/`, and the pairing form has been visually confirmed. Focused validation: 13 tests passed, analyze/diff check clean. QA contains no production host in the bundle. Checkpoints with verified hashes: `work/checkpoints/cashier-kiosk-refresh-token-before-20261121/` and `work/checkpoints/cashier-kiosk-session-fix-after-20261121/`. The old one-use code is consumed. Owner must issue a fresh code after MFA and enter it directly on the kiosk to finish practical pairing/PIN verification. No production or payment action occurred.

## 2026-11-21 — QA cashier pairing session revocation fix

- Root cause established from QA Auth/Edge events: owner issue call and `cashier-terminal` request passed, pairing-code exchange and device password grant succeeded, then `cashier-terminal` called `signOut(scope: local)`; Supabase revoked the server session (logout 204), so the kiosk's subsequent session verification failed with `session_not_found` (403). This was not an owner-permission, invalid-code, or connectivity problem.
- Fixed the Edge Function to preserve the new session and register only after successful sign-in. Added localized session-establishment error mapping. QA-only Edge deployment is ACTIVE v3; kiosk web build v20 is served at `http://127.0.0.1:8897/` and HTTP 200 was verified.
- Focused test suite: 14 passed; targeted Flutter analyze, Deno check, and diff check passed. Checkpoint: `work/checkpoints/cashier-pairing-session-fix-after-20261121/`.
- QA DB read-only aggregate shows 5 active terminal rows without Auth sessions and 2 inactive rows. User approved revoking the five orphan records. The owner UI at 8895 now requires sign-in, so we have not revoked them through a bypass. User action needed: sign in/MFA on 8895, revoke the five orphan QA devices in the owner UI, issue one fresh code, then privately enter it into the already-open kiosk at 8897. Never send pairing code, PIN, OTP, or tokens in chat.
- Actual new pairing and transition to employee PIN are still unverified; do not mark complete until the visible PIN screen and matching active server session are confirmed. Production and payments untouched.

## 2026-11-21 — QA POS redesign v21

Standalone cashier v21 is served locally at `http://127.0.0.1:8897/` with Sabiha Hub navy/silver/gold styling, split desktop ticket/catalogue, narrow-screen Catalog/Current order tabs, larger catalogue touch targets, compact search/draft controls, and bottom navigation wired to existing customer, payment, reports, and shift screens. Employee PIN remains server-verified. Focused UI tests: 20 passed; affected analyzer clean; diff check clean. Browser reached the PIN screen; no PIN was entered, no payment or sale occurred. Thus post-login flow and end-to-end inventory/commission/loyalty/receipt behavior remain unverified in this review. The current open-draft screen does not implement Today/All order history tabs or cancellation; cashier clock-in/out is not wired to the device PIN identity. Checkpoint: `work/checkpoints/cashier-revel-layout-after-20261121/`. No production changes.

## 2026-11-21 — QA cashier visual follow-up v26

Built a fresh standalone QA cashier kiosk at `build/staging_web_cashier_kiosk_qa_v26` using the private QA dart defines plus `CASHIER_KIOSK_MODE=true`; local preview `http://127.0.0.1:8897/`. The new bundle visually opens to employee PIN, displays the selected QA employee clearly, includes QA/no-real-payments banners, and fixes Arabic PIN keypad position to 1–2–3 left-to-right. The authenticated cashier identity is shown in the order header. Added reason-required, version-checked cancellation for the current cashier's open drafts using the existing audited RPC. Checkpoint: `work/checkpoints/cashier-revel-layout-after-20261121-v26/`.

Verification: focused `flutter analyze` clean; 66 targeted tests passed, including draft cancellation reason/audit behavior, simulated checkout only, responsive/touch catalog and order, customer binding, and PIN keypad order; web release build passed. `git diff --check` passed. In prior already-signed-in v24 browser state, visually verified split RTL catalog/ticket and a Sedan service quote. The server calculated EGP 145, but owner-reviewed tax classification remained pending, so invoice and payment were blocked. This was not a sale; no invoice or payment was created. Reopening v26 returns to PIN, and user input is being requested privately for continuing visual QA.

Outstanding before calling the POS complete: Today/All historical orders; PIN-bound clock in/out; hands-on UI verification of the existing mixed-tender checkout (a lost-ack/retry path is covered by fake-gateway tests); owner-approved tax policy and actual invoice/QR/58/80/A4 print; return/void/reversal lifecycle; end-to-end inventory, commission, loyalty and report assertions; and hands-on verification after PIN on the latest v26 binary. QA v26 login is currently blocked because its terminal authorization is revoked. Owner must re-approve/re-pair the terminal in the owner flow and enter any one-time code privately. Real payment processing and production writes remain out of scope. No production changes or real payments occurred.

## 2026-11-21 — QA cashier layout follow-up v28

Continued the v26 work: reclaimed whitespace, adjusted the register pane ratio, enlarged/densified touch tiles, compacted ticket rows with unit price/quantity/line total/removal, and made New Order, Orders, Hold, permission-gated Discount, and Payment prominent. QA-only release build: `build/staging_web_cashier_kiosk_qa_v28`, locally served at `http://127.0.0.1:8897/`. User entered PIN privately; the logged-in screen was visually checked with one QA catalog product (EGP 35.00) in the current ticket. RTL ticket/catalog split and the pricing/tax review blocker were visible. Payment correctly remained disabled by the app guard; no checkout, invoice, receipt, or payment was produced. A save-draft action did not show a confirmation, so persistence is not claimed as live verified. Focused tests, analyzer, and diff check passed. QA project only; production untouched.

Acceptance gaps: pending owner tax/pricing classification blocks invoice flow, so Checkout, QR, and printer UI could not be exercised end to end. The current employee lacks discount permission. Today/All order history, live discount under an authorized role, shift close, receipt/QR and printer formats, and integrated return/cancel/audit, inventory, loyalty, and reports remain to be finished and visually verified. No real payment was attempted.

## QA v30 — simulated payment and PDF handoff (2026-11-21)

Completed one owner-authenticated QA-only simulation (not a canonical sale): synthetic service EGP 145, authorized simulation discount EGP 14.50, split tender EGP 50 cash + EGP 80.50 manual-card entry, total paid EGP 130.50, no change. The UI showed no-real-collection confirmation; read-only QA verification found one `paid_simulated` split tender and explicit false flags for real payment, canonical invoice, and canonical payment. No canonical business invoice was added.

Saved and visually opened the single-page A4 PDF: `/Users/user/Downloads/QA-SIM-20261121-000007-A4.pdf`. Branding, QA/non-tax labeling, reference, and totals are present; Arabic field alignment/spacing still needs refinement. Print A4 launches the system print dialog; only Save as PDF was exercised. QR is a simulation-scheme link, not a live secure invoice URL. 58/80 paper formats and physical printing have not been verified.

The regular cashier draft checkout remains blocked by owner-reviewed price/tax classification; the QA simulator does not create a normal sale receipt or write canonical sales/payment/inventory/commission data. Next work: implement and verify the ordinary non-ETA checkout/receipt on the authenticated QA cashier path while preserving owner tax configuration and legal classification safeguards; then test customer/vehicle details, live invoice QR resolution, reprint, 58/80, mixed tender and partial/refund states, permissions, shift close, and sales history. No production data or real payments were touched.

## 2026-11-21 — QA v31 owner report refresh and canonical sale recheck

- Read-only QA verification for `aspijgoujajgyfgvdcav` / branch `cdfebc95-f914-46a7-af66-25feb5e472ee`: owner-attested registration status remains `not_registered`; no open cashier shifts, canonical invoices, invoice postings, or canonical payment events; 23 persisted cashier drafts. Existing simulated sales remain in the separate QA simulation ledger. No customer, order, invoice, payment, inventory, loyalty, shift or production records were written.
- The visible v30 browser state remains the QA simulation screen, not the real POS. A full UI round trip needs the owner to restore valid QA MFA/terminal and cashier authorization and open a QA shift through the authorized UI.
- Reviewed the current server issuer: service invoices require a supported bound customer and owned vehicle, current vehicle-class price, configured service workers, and a future service appointment. Payment requires an authorized open shift; electronic/card collection requires terminal confirmation and duplicate-safe request IDs. The owner-attested non-registration quote remains quote-only (`can_issue=false`) until the ordinary-receipt path is finalized. These safeguards were not bypassed.
- Added quiet 20-second refresh for Admin Console overview/reports while those sections are visible. It reuses authenticated, scope-limited report RPCs, keeps the current report visible during refresh, ignores stale overlapping responses, and clears figures on authorization failure. This is timed polling, not a Supabase Realtime subscription.
- Validation: the new 20-second refresh regression test passed; focused Admin Console and owner report batch had 28 passing tests and two visual golden mismatches (Arabic and English no-live-data screenshots: 0.27% / 3944 pixels each). No golden was updated. `flutter analyze lib/admin_console.dart` and `git diff --check` passed. The checkout/draft/PDF/report export batch before this edit had 47 passing tests and 1 skipped.
- Canonical create-sale → payment → stored receipt → owner report was not completed. The A4 PDF verified in the prior pass is simulation-only; its QR is not a live invoice link. No production write or real payment occurred.
- Before acceptance: restore QA MFA/terminal and cashier session privately; owner-confirm tax/receipt treatment; prepare a synthetic customer/car, service worker and future slot; open a QA shift; then verify supported service issuance, cash/test-terminal payment, invoice QR/read/reprint and owner report read-after-write. Also test today/all order history, 58/80 hardware printing, refund/void, and release approvals. ETA may remain separate, while eligibility and receipt wording/content require review by the owner's Egyptian tax adviser or authorized accountant.

## QA approval-only PIN scope — 2026-11-22

- Found a mismatch in the isolated QA schema: the owner PIN workflow and explicit employee capability allowed `manager_discount_approval` without cashier authority, but `private.cashier_worker_pins_permissions_check` required `cashier=true`. Also, the owner form sends explicit `false` values for disabled capabilities, which the PIN allowlist rejected for an approval-only employee.
- Added and applied two additive DDL-only migrations to QA project `aspijgoujajgyfgvdcav`: `20261122150000_cashier_pin_approval_only_scope.sql` and `20261122153000_allow_approval_only_pin_settings.sql`. The PIN table now permits cashier, approver, or both with boolean validation. Approval-only PINs are filtered from cashier login roster/context and the server PIN-login function refuses them. The PIN owner RPC accepts `cashier:false` with an independently authorized manager-approval capability; it retains type checks and the separate profile/branch authorization gate.
- Staging read-back confirms the constraint, login guard, cashier-only roster filters, explicit-false acceptance, and boolean validation. Hosted PIN-row counts remained unchanged (2 total; 2 cashier-enabled; 0 manager-approval PINs); no PIN was issued or read, and no employee/account was created or modified.
- Added a local PGlite case that calls the owner PIN RPC with a synthetic approval-only worker, confirms cashier:false/manager_discount_approval:true can be stored, confirms the approver is absent from cashier login roster/context, refuses cashier PIN login, and confirms a cashier PIN still issues a session. The entire local integration replay passes **68 scenarios**. Focused POS/discount/loyalty/receipt/printing/report Flutter batch passes **113 tests**; targeted Flutter analysis and `git diff --check` pass.
- Full Flutter suite: **920 passed, 13 skipped, 2 failed**; the only failures are the Arabic/English no-live-data Admin Console golden-image comparisons. The current screenshots still show no demo figures; their chart axis/rendering differs slightly from stored images. The two goldens were left unchanged rather than masking the rendering delta. Full-repository `flutter analyze` is currently polluted by checkpoint copies under `work/checkpoints/**`; targeted analysis of current touched Dart files is clean.
- Remaining hosted acceptance: the QA Discount Approver account is still unconfirmed because email delivery is unavailable, and QA currently has no active PIN with manager approval. Therefore real server PIN acceptance/rejection, one-time discount approval consumption, approval audit trail, and the full owner/cashier UI flow cannot yet be tested under an authenticated manager identity. The QA migration is in place and ready for that test once the existing account can be verified. No sale, payment, loyalty mutation, production change, or deployment occurred.
- Wider readiness remains partial: no canonical Staging sale/payment/receipt has been created; tax/service eligibility remains under accountant review; mixed payment and points require eligible staged data; actual 58/80/A4 hardware printing and production network remain untested. Commercial multi-tenant packaging/data isolation is an architecture follow-up, not complete. Brevo delivery, tax/ETA and production release still require separate resolution/approval.

## Skipped export and document tests review — 2026-11-22

- Reviewed all 13 skipped cases in the full Flutter suite. Cases requiring authentic server-created zero-visit invoices, payment/refund records, issued/cancelled typed-reward documents, a real authenticated owner/customer loopback session, or a live owner-chat Edge response remain skipped. Synthetic substitutes would not prove those workflows, and no authentication was bypassed.
- Ran the export/render-only cases with explicitly labeled local synthetic fixtures in `/tmp/sabiha-local-only-fixtures/`: `phase4_pdf_artifact_test.dart` (1 pass), `five_offline_invoice_pdf_test.dart` (30 passes), and `report_exports_test.dart` (8 passes). These 39 local artifact/export assertions are not Staging transaction evidence. The PDFs were visually inspected in A4 and 58 mm formats; logo, Arabic text, totals, simulation-only notice, and QR image rendered. QR is synthetic and not a live secure receipt URL. Physical printer output is untested.
- The original full Flutter suite remains 920 passed, 13 skipped, 2 failures. The failures are Arabic and English Admin Console no-live-data golden comparisons (chart rendering differences); no golden files were updated. Running export tests separately does not change the full-suite skip count.
- No Staging or production data changed in this pass. No email, terminal authorization, owner/customer session, tax classification, or device requirement was circumvented.
- Local tests also cover code in employee administration, HR/payroll, inventory/purchasing, notifications, owner settings/reports, appointments, and customer/loyalty areas, but those do not establish authenticated hosted role access or end-to-end persistence/report propagation. Those workflows still need Staging evidence. Independent commercial multi-tenant packaging and tenant-isolation proof remain incomplete.

## Owner reward refund-review resolver verification — 2026-11-22

- Source review confirmed `resolve_reward_refund_review` already exists in the earlier reward migration and the owner UI calls that RPC. No replacement migration was retained; the earlier discovery that it was absent was incorrect.
- Added a local PGlite integration scenario for the existing RPC confirming employee, branch manager, and customer are denied, the owner cannot fabricate a missing review, and execute grants remain scoped to authenticated users. Full local database migration/integration replay: **69 scenarios passed**.
- The successful acknowledgment path, immutable ledger write, exact retry behavior, and downstream wallet/report changes still need a genuine refund-review fixture and authorized QA owner session. The local denial test is not evidence for those live behaviors. No Staging or production data changed.

## 2026-11-22 — private owner sales invalidation and refresh

- Replaced report-only reliance on the 20-second refresh interval with a private, branch-scoped Realtime invalidation channel for the owner overview/reports. The message contains only `{kind: sales_changed}`; the dashboard re-reads its numbers using the existing authenticated report RPC. Kept the 20-second fallback for reconnects/outages, debounced bursts, retried a hint received while a refresh is already running, re-authenticates Realtime from the active session, and removes the channel on sign-out/disposal. Auth-disabled test clients continue to use their existing report refresh path.
- Added `lib/owner_sales_live.dart` to reject all Realtime payloads that contain anything beyond the signal kind, plus a focused test.
- Added `supabase/migrations/20261122162113_owner_sales_private_live_hints.sql`. RLS permits only an active owner with a live staff session to join an existing branch topic or the owner-wide topic. Restrictive policies keep the namespace private, deny anonymous readers, and prevent client publishing. Invoice, payment-event, and expense triggers broadcast no business values; a Realtime failure is swallowed so it cannot undo a sale.
- Applied this additive migration only to Staging project `aspijgoujajgyfgvdcav`. Hosted read-back: migration version `20261122162113`; 3 triggers and 4 Realtime policies exist; `anon` cannot execute the authorization helper while `authenticated` can; invoice/payment row counts remain zero. No payment or financial row was inserted.
- Local validation: full PGlite migration replay and DB integration suite **70 scenarios passed**; invalidation payload unit test passed; focused owner-report refresh test passed; `flutter analyze lib/admin_console.dart lib/owner_sales_live.dart` passed. QA-targeted web release build succeeded at `build/staging_web_owner_sales_hints_qa`; bundle inspection found only the Staging Supabase host and includes the new channel/event names. `git diff --check` passed.
- Limits: PGlite's Realtime stub does not deliver messages. No active authenticated owner browser session was used to prove websocket subscription/delivery and real invoice/payment-to-report refresh on hosted Staging; the Staging ledger remains empty. A full Admin Console suite still reports the two previously recorded no-live-data goldens (Arabic/English, 0.32% diff), so these were not changed as part of this backend-sync work. No artifact was published or deployed and production was not touched.

## 2026-11-22 — cash tender and change evidence

- Completed the cashier cash-count step after invoice issuance: the cashier enters the amount physically handed over, sees the change due, and cannot confirm when the tender is below the balance. Arabic and Western digits plus Arabic/Western decimal separators are accepted. The amount collected in the sales ledger remains the payable amount; tender and change are recorded separately, so cash revenue is not overstated.
- Added Staging-only database support in migrations `20261122163007_cashier_cash_tender_change_receipt.sql` and `20261122163818_cashier_cash_tender_rpc_wrapper_security.sql`. The append-only private record binds tender, net collection, change, invoice, shift, actor and payment ID. Server checks the payable/credit version and exact cash sale evidence; retry with the same request and tender is idempotent, while changed tender or existing legacy payment without tender evidence is rejected. Private row access is not granted to `anon` or `authenticated`; PostgREST wrappers are authenticated-only and security definer, and the guarded readers re-check the active cashier/branch context.
- The checkout UI reads the recorded tender/change after payment. Legacy historical cash transactions without this evidence continue to show as paid with no invented tender/change figures. Card/terminal confirmation was not altered.
- Applied both additive migrations to QA project `aspijgoujajgyfgvdcav`. Hosted read-back confirmed migration version `20261122164149`, RLS enabled, private table SELECT denied to anon/authenticated, authenticated-only public RPCs, guarded wrapper security, and zero tender, invoice, or payment rows. No QA sale or payment was inserted and production was untouched.
- Verification: PGlite replay **71 scenarios passed**; cashier checkout widget suite **18 passed**, including Arabic digits/decimal, exact change, short-tender rejection, adjusted balance and stable retry; targeted Flutter analysis clean; QA release web build succeeded at `build/staging_web_cash_change_qa`. Static bundle inspection found only the QA Supabase host and both new RPC names. `git diff --check` passed.
- Limitation: no real authenticated cashier session submitted a QA sale, so persistence through the actual app session and invoice/owner-report display are not yet proven end to end. This additive functionality is ready for that normal QA session; no terminal, physical cash drawer, tax classification, receipt printer, or production release was exercised.

## 2026-11-22 — cash tender details on invoice/reprint

- Extended the existing authorized invoice-document reader so a persisted cash tender record is included in the receipt’s payment breakdown: amount handed over, net cash collected, and change. The immutable invoice snapshot and sale ledger amount are not changed; change therefore remains excluded from sales revenue. The canonical invoice resolver was recreated to bind to the new reader after PostgreSQL function rename.
- Receipt rendering validates arithmetic before displaying values: tendered cash = net cash + change, cash + card = collected amount, and collected amount = paid amount. A4, 58 mm, and 80 mm PDF rendering use the same data; the invoice detail/reprint screen also displays cash received, net cash collected, and change.
- Applied additive migration 20261122164736_invoice_cash_tender_receipt_display to QA/Staging project aspijgoujajgyfgvdcav. Read-back confirms the prior reader remains preserved, the active reader and resolver exist, direct execute on the private reader remains denied to anon and authenticated, and invoice/payment/tender row counts remain zero. No test sale/payment was created and production was untouched.
- Local evidence: 71 PGlite integration scenarios passed; 8 focused receipt/PDF tests passed, including cash and mixed arithmetic, invalid reconciliation, and rendering all three paper widths; targeted Dart analysis and git diff --check passed.
- Limitation: no authenticated Staging cash sale exists to prove this reader against a real persisted tender row or visually reprint that live invoice. Card and partial collections are not newly implemented or proven by this receipt enhancement; mixed arithmetic is covered as a presentation invariant only.

## 2026-11-22 — tender/change in shift and owner reports

- Extended the authorized shift totals reader and owner admin report with separately labeled tendered cash, net cash collected, and change. Added a count of cash sales lacking tender evidence so older sales are not silently treated as fully reconciled. Payment-event amount remains net collected; `expected_cash` remains opening cash + net cash payments/refunds + cash movements, so change is never counted as revenue or added to expected till cash.
- The cashier shift summary/PDF and owner report tables/CSV/PDF/XLSX now show tendered cash, change, missing tender details, and payment-event net amount separately.
- Applied additive migration `20261122170000_shift_cash_tender_reporting` only to Staging project `aspijgoujajgyfgvdcav`. Read-back confirms the active shift/report readers include the new fields, the public owner-report RPC is rebound, anon access is denied, authenticated access remains enabled, the renamed private report implementation is not directly executable, and invoice/payment/tender row counts remain zero.
- Local PGlite replay: **71 scenarios passed**. The shift scenario reconciles a synthetic EGP 120 tender, EGP 20 change and EGP 100 sale; then a full cash refund returns net shift cash to zero, while expected till cash stays correct after opening cash and movements. The same synthetic event appears in the owner report with the same tender/change/net amounts. The scenario also confirms idempotent sale recording and refund behavior.
- Focused Flutter exports/PDF/shift localization tests passed. Targeted analysis and `git diff --check` passed. The two existing Arabic/English no-live-data Admin Console golden comparisons still differ by 0.32% (4,606 pixels); goldens were not changed.
- This is local synthetic evidence plus hosted schema/grant verification, not an authenticated Staging sale. No sale, payment, loyalty mutation, real card collection, production change, or deployment occurred. Partial collections remain unsupported by the single-sale-per-invoice ledger; actual mixed payment and authorized cancel/refund workflows still need hosted test identities and eligible Staging data.

- Additional focused checkout/math/PDF run: **27 tests passed** for cash/change math, simulated split arithmetic and partial balance math, invalid/over-balance tender rejection, unpaid cancellation confirmation, refund preview/confirmation, exact retry identity after uncertain responses, and PDF output. This remains local UI/math evidence; it does not establish partial-payment or split-payment ledger support on Staging.

## 2026-11-22 — cash retry reconciliation regression

- Added a local checkout regression for a committed cash sale whose acknowledgement is lost. The retry sends the exact same request and tender, retains the EGP 114.00 invoice due, records EGP 150.00 tendered and EGP 36.00 change, and creates one simulated net ledger entry. A mismatched receipt response is rejected and reconciled via the same request before finalizing.
- Verification this turn: cashier checkout widget suite **20 passed**; local PGlite replay **71 scenarios passed**. Hosted read-only Staging check found the cash tender RPC and shift totals function present, intended anon/authenticated grants, and 0 invoices / 0 payment events / 0 cash-tender rows. No data writes, live payment, production change, or deploy occurred.
- Hosted read-after-write remains unproven because there is no authorized Staging cashier payment transaction. Partial/split payment is not supported by the current ledger; split math is simulation only. Cancellation/refund workflows still require an authorized Staging identity and appropriate fixture before they can be proven end to end.

## 2026-11-22 — direct cash tender RPC retry coverage

- Added a local PGlite scenario that seeds an isolated synthetic branch/invoice and invokes the authenticated cash-tender RPC: exact retry returns the same payment ID; a changed tender or request is rejected; only one sale event and tender proof exist; invoice total is unchanged; expected till cash includes collected EGP 100.00 and excludes EGP 20.00 change. Local database integration replay now passes **72 scenarios**.
- Read-only Staging remains at 0 invoices, 0 payment events, 0 cash-tender rows, and 3 shifts. The authenticated cash RPC exists while anon execution is denied. No hosted transaction, production change, real payment, or deployment occurred.
- Partial/mixed sale support remains unimplemented: Staging confirms the one-sale-event-per-invoice unique index is active. Safely changing this requires coordinated updates to collections, refunds, shift totals, invoice status/receipts, loyalty, and owner reports; it has not been changed or attempted here. A real authenticated QA sale remains unproven because no authorized session was available and tax/service review remains pending.
- Focused cashier/tender-math/PDF Flutter rerun: **29 passed**, including partial balance arithmetic in the QA simulator and receipt rendering. This remains UI/simulation evidence, not real partial/mixed collection support.

## 2026-11-22 — Partial and mixed cashier collections

- Added `20261122200000_cashier_installment_payments.sql` for an immutable, private installment ledger. Each tender part has its own idempotency request, actor, branch and shift; cash tender and change are separate from collected cash. A completed invoice still creates exactly one canonical sale event for the full invoice amount, so installments do not create duplicate sales.
- The cashier checkout now allows a cash installment and later balance collection, exposes the remaining balance, shows each payment part, and calculates change for each cash tender. Card installments require the existing merchant/terminal activation and external receipt attestation; the RPC never invokes a payment gateway or accepts card data. Receipt documents expose the payment breakdown, collected amount and outstanding balance. Shift and owner reports include collection parts and per-invoice balances while retaining one sale total.
- Settlement rejects changed retries, overpayment, a second card receipt, closed/foreign shifts, and payment against a settled invoice. A collected installment blocks unpaid cancellation until an eligible refund path is available. Loyalty commits remain bound to the existing authorized, consented full sale event; a partial collection alone does not spend points.
- Applied the additive schema to Supabase Staging `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) only. Read-back verified the ledger exists with RLS enabled; zero ledger rows, invoices and payment events; authenticated can execute the guarded RPC, anon cannot, and authenticated has no direct ledger read. No sale, refund, customer or loyalty record was created in hosted Staging. Production was not touched.
- Local verification: 25 focused Flutter checkout/receipt tests passed; the isolated PGlite replay passed 74 scenarios, including partial cash plus change and exact retry, cash + terminal-attested mixed settlement, no duplicate sale, invoice balance, shift and owner report totals, overpayment/changed retry rejection, and safe rejection of currently unsupported refund/cancellation cases. These are local synthetic fixtures, not hosted Staging evidence.
- **Not proven on hosted Staging:** cashier-authenticated end-to-end write/readback in the owner report and receipt, terminal card acceptance, loyalty on this new partial/mixed path, and shift close. No authenticated cashier session was used. Do not enable card collection until the merchant account/terminal are approved.
- **Remaining behavior:** partial or mixed refunds are not yet supported by the canonical refund workflow; collected partial invoices cannot be cancelled until refunded. Their attempts fail closed and were tested as such. This migration does not configure taxes, override pending classifications, or deploy the application.

## 2026-11-23 — mixed tender partial refunds and net owner/shift reporting

- Added `supabase/migrations/20261123100000_mixed_sale_partial_refunds.sql` plus `20261123103000_refund_report_scope_fix.sql`: mixed (`cash` + verified `card_terminal`) invoices can use the existing line-level partial refund ledger. Each refund request uses one return channel; cash refunds cannot exceed cash collected, and card refunds require a matching verified terminal refund receipt bound to invoice, shift, actor, amount, request and transaction. Existing immutable refund request keys prevent reuse. Original invoice totals remain unchanged; refunds remain separate payment events.
- Shift net cash/card totals and owner report installment tender/cash activity subtract refund movements for installment-backed invoices. Receipt documents now show net collected and partial/full refund status without counting installment payment parts as additional sales.
- Updated the cashier refund panel to expose a tender selector for mixed invoices. Card returns open the terminal receipt verification step and cannot be written until the cashier confirms the successful external refund receipt. Cash remains selectable as a distinct action.
- Local evidence: `node test/database/integration.mjs` passed **74 scenarios**, including a mixed 100 EGP invoice collected as 30 cash + 70 verified terminal; rejects cash refund of the 70 EGP card line; accepts a 30 EGP cash refund and 70 EGP verified card refund; asserts two distinct refund events, zero net collected, zero net cash/card for shift, expected cash unchanged except opening cash, one original sale event, and zero net owner collection. `flutter test test/cashier_checkout_test.dart test/invoice_payment_breakdown_test.dart` passed **26 tests**. `flutter analyze lib/cashier_checkout.dart test/cashier_checkout_test.dart` passed.
- Applied migrations `mixed_sale_partial_refunds` and `refund_report_scope_fix` only to QA project `aspijgoujajgyfgvdcav` (`sabiha-hub-qa`). Hosted verification: it is the latest migration; refund preview/execute and owner-report functions exist; invoice, payment-event, installment-part and refund ledgers all remain at **0 rows**. No QA sale/payment was made and production was not touched.
- Remaining Staging proof: an active authenticated cashier session is still required to create/settle/refund a real QA invoice through the app, validate owner report refresh and shift close against that session, and exercise employee permission enforcement. The available Chrome state had no open QA tabs; no login or PIN was bypassed. Terminal card refunds require an actual terminal refund receipt (the staged test suite uses explicit local synthetic proof only). Cancellation of an invoice with unpaid/partially paid balance remains subject to the existing guarded cancellation/credit workflow; this migration only extends refunds for fully settled mixed invoices.

## 2026-11-23 — refunds of open installment balances

- Added `supabase/migrations/20261123110000_outstanding_installment_refunds.sql`. It records returns against an unsettled invoice as a distinct `collection_refund` movement in the append-only private refund ledger, bound to invoice, original tender, cashier, open shift, reason and idempotency request. It rejects returns beyond the retained collected amount for that payment method. A return raises the balance due and does not create a negative sale or change the invoice's original amount.
- Added cashier UI for previewing and confirming a cash return from an open/partially paid invoice. Preview does not write money; confirmation requires an authorized refund action and active shift. Checkout/receipt and shift/owner report readers show returned collections, retained net collections and updated outstanding balance. Later installments net earlier returns so full settlement still posts exactly one original-value sale event.
- Card return safety: real card refunds remain fail-closed until a payment provider supplies a confirmed refund outcome. A separate server-controlled QA simulation flag defaults off and is not enabled in hosted Staging. Simulation is only a distinct test return event, never a real refund or sale. Settled line-level card refunds also fail closed in the app until provider confirmation exists; manual receipt attestation alone no longer marks them complete.
- Added `supabase/migrations/20261123120000_refund_receipt_net_tenders.sql` and updated receipt rendering/validation. Receipts reconcile net paid after installment returns and sale refunds while preserving gross cash-tender/change history, and display each collection return's reference, method, amount and reason. Local PDF rendering is tested with an open balance and prior cash return.
- Loyalty behavior: points redemption/earning remains attached to the completed canonical sale. Returning a collection from an unsettled invoice therefore does not alter customer points. Existing reversal logic applies to canonical sale refunds, but balance restoration across all settled/refund/partial-line combinations has not been newly proven in this turn. Dedicated local coverage and a real authenticated Staging customer transaction are still required before claiming the lifecycle end to end.
- Cancellation limitation: the canonical service-cancellation RPC still rejects invoices that have collection events, even after all collections are returned. It is intentionally not bypassed: cancellation and voiding the remaining invoice balance needs a dedicated transaction that updates invoice, service capacity, receipt, shift and audit consistently. A partially returned invoice stays active with the remaining due; do not treat it as cancelled.
- QA project `aspijgoujajgyfgvdcav` only: applied `outstanding_installment_refunds` (`20261123110000`) and `refund_receipt_net_tenders` (`20261123120000`). Read-only verification confirms the refund ledger exists with RLS enabled, QA card simulation is off, ledger/return-event/sale row counts are all zero, anon cannot call the confirmation RPC, authenticated can call its guarded wrapper, the wrapper is not `SECURITY DEFINER`, and receipt reader net/gross tender and return fields are installed. No sale, refund, customer/loyalty mutation or shift change was written to hosted Staging. Production was not modified.
- Local synthetic evidence: `node test/database/integration.mjs` passed **76 scenarios**, including a EGP 15 cash return from EGP 40 collected on a EGP 100 open invoice, idempotent retry, over-return rejection, audit record, EGP 25 net cash/EGP 75 due in checkout and shift, matching owner-report return row/totals, and later settlement producing one EGP 100 sale. It also verifies card return rejection while simulation is disabled, explicit local-only simulation, distinct event, exact retry and changed-payload rejection. Focused checkout/payment-breakdown/A4/thermal receipt tests passed **31**; targeted analysis of checkout and invoice rendering passed.
- Hosted Staging remains schema/grant evidence only: no authenticated cashier sale, partial return, receipt reprint, owner report read-after-write or shift reconciliation was performed. Tax classification remains pending; no authentication was bypassed, QA simulation policy was not enabled, and no production change, real card action or deployment occurred.

## 2026-11-23 — service cancellation after returned installment collections

- Added `supabase/migrations/20261123130000_cashier_cancel_after_full_collection_return.sql`. It extends the existing permission/PIN-protected service cancellation so an unsettled invoice may be voided only after every recorded installment has a matching canonical collection-return event, with no settled sale event and no Paymob intent. It does not issue a second refund. The operation retains the gross invoice and return history, cancels the service order and booking, releases service capacity when applicable, writes audit entries, sets net collected and amount due to zero, and idempotently releases any unspent points reservation bound to that invoice.
- A database guard still rejects direct invoice voids and permits this void only when the same transaction contains the authorized service-cancellation proof. Settled invoices continue through the canonical refund flow; this migration does not cancel a settled invoice or bypass card-provider confirmation.
- Applied to QA/Staging project `aspijgoujajgyfgvdcav`; hosted migration list records `cashier_cancel_after_full_collection_return` as version `20261123082611`. Read-only post-apply checks confirmed the private predicate exists, anonymous execution is denied, authenticated cancellation RPC execution remains available, and the Staging ledger contains 0 invoices, 0 money events, and 0 cancellation records. QA card-refund simulation remains disabled. No transaction data was written and production project `cujfeqsuanwxobtupxaz` was not changed.
- Local PGlite integration now passes **78 scenarios**, including an authorized synthetic service cancellation after a full cash-collection return, exact retry idempotency, invoice void, service and booking cancellation, no sale event, one return event, and one audit record. It also checks that direct void is rejected. These are local synthetic fixtures, not hosted transaction evidence.
- Remaining proof: no authenticated cashier session was used to execute the cancellation in hosted Staging; a real Staging sale/return/cancel/receipt/report/shift read-after-write is not established. End-to-end wallet reversal after a settled-sale refund, service-specific reward reversal, and physical/service-day reporting still need dedicated fixtures or authenticated QA data. Card refund remains blocked until provider confirmation; QA simulation is off. Tax classifications remain pending.

## 2026-11-23 — cancellation action visibility follow-up

- Added `supabase/migrations/20261123140000_cashier_show_returned_invoice_cancellation.sql` so the cashier reader exposes the cancel action after every unsettled installment has been returned, while checking the same owner/explicit cancellation permission or active PIN permission before advertising it. This avoids a button that remains hidden after the new backend flow becomes eligible.
- Applied to QA/Staging only; hosted migration version `20261123084347`. Read-only checks confirm the reader update is installed, anonymous cancellation remains denied, authenticated RPC access remains, hosted invoices/events/cancellations remain zero, and card simulation remains disabled.
- Local synthetic integration replay: **78 scenarios passed**, including the new read-model assertion before cancellation and cancelled/zero-net/zero-balance checkout state after it. No hosted sale or cancellation was run.

## 2026-11-23 — loyalty reservation release on verified service cancellation

- A new synthetic loyalty-bound cancellation test exposed a real guard conflict: an issued, unspent points reservation could not be released even after the canonical cancellation had validated a complete cash return. Added `supabase/migrations/20261123085356_release_bound_points_on_verified_cancellation.sql`. It allows release only when an immutable cancellation proof for the same invoice and transaction says all installment collections were returned; otherwise the existing outstanding-discount guard continues to reject release.
- Extended the local integration fixture with a bound wallet reservation. The same authorized cancellation writes exactly one reservation-release row; `mixed_points_hold_live` becomes false; repeating the cancellation does not create a second release. The full local PGlite suite passes **78 scenarios**.
- Applied to Staging `aspijgoujajgyfgvdcav`. Read-only checks show the function updated, anon cancellation denied, authenticated guarded RPC retained, QA card simulation disabled, and no hosted invoices, financial events, cancellations, or point releases. The hosted migration ledger has two identical-name entries from an idempotent repeat of this function-only migration; no transaction rows were written.
- This proves release of an unspent redemption hold on cancellation in local synthetic data. It does not prove earned-point reversal after a settled sale refund or the customer wallet’s hosted read-after-write; those remain to be tested with a real authenticated QA fixture.

## 2026-11-23 — cancelled installment balances in owner reports

- The cancellation integration scenario showed that the owner report still counted a voided invoice’s original due as an open receivable. Added `supabase/migrations/20261123160000_owner_report_voided_installment_balances.sql`: installment balances now net collection returns per invoice, and a void invoice remains visible with `cancelled`, zero net collected, and zero outstanding while its return history remains in the report.
- Local PGlite replay: **78 scenarios passed**. The service-cancellation case now checks invoice/order/booking state, cancellation audit, one point-hold release, zero net cash/collected installments, zero owner-report outstanding, and a visible collection-return history row.
- Applied to QA/Staging only (`aspijgoujajgyfgvdcav`, migration version `20261123090056`). Read-only verification confirms the updated report definition and intended report RPC grants; hosted invoices, money events, cancellations, and point releases remain zero. Production was not changed.
- Card refunds remain deliberately fail-closed because the configured Paymob integration is currently sandbox/payment-webhook scoped and there is no production refund API confirmation path or credential setup. The terminal-refund RPC rejects even a manual “verified” flag; a signed provider refund result must be wired before an actual card refund can be marked complete. The Deno Paymob unit suite could not be run in this workspace because Deno is not installed; database integration coverage does assert the card-refund rejection.

## 2026-11-23 — mixed-tender loyalty earn and refund reversal

- Added `supabase/migrations/20261123091845_mixed_points_mixed_tender_earning.sql`. A service now qualifies for points after a settled mixed cash/card sale only when tender parts equal the invoice payable, include both tender types, and the card part has matching immutable terminal evidence. The refund handler now recognizes both exact returned-unit lists and the canonical previous/cumulative quantity interval, then uses the existing unique lot key to reverse an earned lot once.
- Applied this function-only migration to QA/Staging `aspijgoujajgyfgvdcav` as version `20261123091845`. Read-only checks show mixed-tender earning and quantity-interval reversal predicates installed. Hosted invoices, payment events, earned lots, reservations and returned units remain at 0; earning/redemption runtime flags remain off. No sale, refund or wallet mutation occurred.
- Extended a local synthetic PGlite scenario: after mixed cash/terminal settlement and completed-service source facts, 3 points are earned exactly once; returning the service unit offsets that earned lot once, restores 2 previously spent points per the frozen cancellation rule, and a refund retry returns the same result without duplicate lot movements. `node test/database/integration.mjs` passes all **78 scenarios**. This fixture injects already-completed work facts and does not test the real guarded service-work or customer-consent UI flow.
- Migration review: 297 local SQL migrations have unique versions and unique names and replay in timestamp order. Hosted Staging contains two repeated names (`cashier_cash_tender_rpc_wrapper_security` at `20261122163941`/`20261122164149`, and `release_bound_points_on_verified_cancellation` at `20261123085356`/`20261123085446`); these are distinct version records for repeated idempotent function definitions, not duplicate version numbers. The local canonical files now use the first matching Staging versions, so the next migration follows the hosted latest version. The extra hosted history rows are retained; deleting migration history would risk replaying DDL.
- Follow-up architecture work adds a branch-scoped, default-off runtime for mixed-points earning and redemption in `20261123093826_branch_scoped_mixed_points_runtime.sql`, applied to isolated Staging under the same migration version. Existing global settings were not activated or copied as enabled. Functions now read the branch runtime, preventing cross-branch activation. No activation RPC/UI is added while tax classifications remain pending; activation remains an owner-controlled task after reviewed settings. Post-migration Staging counts remain 0 invoices, 0 payments, 0 earned lots, 0 reservations, 0 refund offsets and 0 restorations.
- Still unproven: a normal authenticated QA cashier/customer/owner flow from sale through consent, points commit, partial/full refund, wallet refresh and owner report. No authenticated cashier session was used and no Staging transaction was created. Cash/card refunds remain constrained by provider-confirmation policy; tax classification is pending. Production remains untouched.
- Focused Flutter loyalty UI/data-wiring, cashier points checkout, live-hint and owner-policy suites: **27 tests passed**, including Arabic/English layout sizes, stale state handling and checkout routing. They use fake RPC gateways, not authenticated Staging.

## 2026-11-23 — owner branch loyalty controls

- Added `lib/owner_points_policy.dart` controls for each selected branch: separate earn/redeem switches, a reasoned save recorded by the owner RPC, point value and thresholds, eligible items/channels, stacking rules, cancellation/refund behavior, and earning either points per completed service or a percentage of paid service value with a per-service cap. Policy edits preserve the separate live runtime state; they do not turn the program on.
- Added migration `20261123101340_owner_branch_loyalty_controls.sql`, applied only to Staging project `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`). Runtime commands are owner-only, branch-bound, idempotent and audited. Both checkout and customer balance RPCs recompute tax/classification/consent blockers on the server. Runtime changes queue per-customer private refresh hints; no branch setting or permission is copied to another branch. Policy save audit/results now reflect the actual runtime flags.
- Customer app loyalty balance now reads the redemption state of each branch bucket and refreshes after a branch setting change; it remains read-only and does not add a self-service spend action.
- Staging read-back confirms the latest migration is `20261123101340`, one branch remains with both runtime flags `false`, the new command table has RLS enabled and no direct authenticated read/write, and the authenticated-only owner RPC is denied to `anon`. The branch activation blockers include `eligible_tax_classifications_pending`; there are zero approved item classifications, invoices, earned lots, reservations, or loyalty invoice terms. No staging loyalty toggle was activated and no transaction data was added. Production was not queried or changed.
- Local checks: **78 PGlite database scenarios passed** after replaying migrations in timestamp order, plus **25 focused owner-policy/customer-points widget tests**, and targeted Dart analysis and `git diff --check`. The mixed-sale test uses an explicitly synthetic local-only tax review fixture to exercise the normal guarded earning path; it creates no hosted tax configuration. Owner policy and customer balance tests cover Arabic/English, tablet/mobile widths, runtime state saves separate from terms, percentage mode, branch IDs, tax-blocked controls, redemption status and customer refresh behavior. The real Staging owner UI write/readback and customer websocket refresh remain unproven because no authenticated owner/customer session was used.
- Other unfinished modules (customer bookings, inventory, staff and reports) remain in the project queue for subsequent implementation passes; this continuation did not re-run their prior successful suites. No production deployment, payment, tax assumption, or official release occurred.

## 2026-11-23 — service material costs and branch FIFO transfers

- Added `supabase/migrations/20261123210000_service_material_consumption_costs.sql`: branch/service recipes are owner-managed, frozen when work starts, and consumed atomically when the canonical service completion ledger is written. Each material use creates a branch-scoped inventory movement and FIFO cost allocation exactly once. Missing recipe, opening/count stock, or missing purchase cost is reported as unknown; no zero-cost profit is inferred.
- Added `supabase/migrations/20261123220000_fifo_cost_aware_branch_stock_transfers.sql`: stock transfers now move the exact source FIFO cost layers to the matching item in the receiving branch, preserve unknown-cost units as unknown, and write private append-only cost provenance. Transfer retries are idempotent; a retry with changed item/quantity/reason fails. Private transfer-cost rows have RLS and no direct API role grants. Product refunds only offset product-sale costs, not consumed service materials.
- Owner inventory UI now includes a bilingual branch/service recipe editor; movement history labels service use and branch transfer directions. Owner P&L/export shows known service-material COGS and unknown/unconfigured service units. Net profit remains unconfirmed while tax, cost, expense-period, payroll or commission coverage is incomplete.
- Local verification: PGlite migration replay and integration **82 scenarios passed**, including one-time FIFO service consumption at EGP 15 and a two-unit transfer at EGP 23.50 per unit with idempotent replay and private-table denial. Focused inventory/finance Flutter tests **17 passed** and targeted analysis is clean.
- Staging `aspijgoujajgyfgvdcav`: service-material schema was applied as hosted version `20261123134035`; transfer-cost migration applied as hosted version `20261123135206`. Read-only checks confirmed RLS/no direct access for the private cost table, guarded transfer RPC grants, and zero hosted transfer lines/transfers/invoices. No QA sale, payment, service completion, or transfer was performed; production untouched.
- Still required before operational approval: use a normally authenticated Staging owner to save a recipe, then complete a cashier service and verify stock, FIFO cost, receipt/report read-after-write; test a real purchase receipt and cross-branch transfer with approved test data; confirm accountant-approved tax setup and complete payroll/expense period data before publishing net profit. Continue next with remaining owner-report/booking/HR integration gaps; no new external dependency was created.

## 2026-11-23 — branch resource maintenance windows

- Added `supabase/migrations/20261123230000_branch_resource_maintenance_windows.sql` and `lib/owner_resource_maintenance.dart`, shown in the owner Schedules & Bookings screen. The owner can create and cancel a branch-local wash/polish bay maintenance window with a reason; each action is audited and request-idempotent. The timezone is captured with the block, and the server uses the same branch/resource/day locks used by booking admission.
- The booking slot reader hides blocked intervals. Booking insert/update and actual physical work start both reject the blocked interval. Creating a maintenance block rejects conflicts with an existing booking or active service so a schedule does not silently evict a customer. Only owner role and owner branch scope can create/cancel/list these windows.
- Local PGlite replay passed **83 scenarios**, including blocked-slot filtering, booking and work-admission rejection, cancellation and restored availability, exact retry, and role denial. Focused Flutter inventory/finance/maintenance tests passed **18** including Arabic owner UI; targeted analyzer is clean.
- Applied only to QA Staging `aspijgoujajgyfgvdcav` at hosted version `20261123141015`. Read-only verification: private maintenance table has RLS and no direct read grants (anon/authenticated/service_role); create/cancel/context are authenticated guarded wrappers and anon is denied; zero blocks/transfers/invoices. No hosted booking, maintenance change, sale or payment was created; production untouched.
- Remaining: test the owner screen and customer slot reader with an authenticated Staging owner/customer session; physical service admission and concurrency still need live authenticated evidence. The current owner form schedules within one branch-local day, while the server accepts up to a 30-day interval. This is the next booking increment; inventory cost reporting still must remain unconfirmed until underlying costs, tax and payroll/expense periods are complete.

## 2026-11-23 — safe pause checkpoint

- Work paused at the user's request after implementing branch/service FIFO material consumption, branch-to-branch FIFO cost transfer, and owner-managed resource maintenance windows. The maintenance section above is the latest implementation checkpoint; no new module was started after the pause request.
- Latest verified local evidence: 83 PGlite integration scenarios; 18 focused Flutter inventory/finance/maintenance tests; targeted Dart analysis clean; `git diff --check` clean. These are local checks, not authenticated Staging workflow evidence.
- Latest Staging state: migrations through `20261123141015` were applied only to isolated project `aspijgoujajgyfgvdcav`. Read-only checks showed protected maintenance/cost tables and no hosted transactions created by these features. No production changes, deployments, sales, payments or hardware actions occurred.
- No Flutter, Dart, web-dev, Supabase-local, or integration-test processes were running at pause. Working-tree changes remain in place, including untracked additions and intentional deletions; do not reset, clean, or replace files on resume.
- First action on resume: inspect this checkpoint and `docs/STAGING.md`, then continue with the authenticated QA booking-resource maintenance/slot-readback proof if a normal session is available; otherwise proceed to the next independent incomplete module without bypassing auth. Inventory next requires an authenticated owner recipe save and authorized QA purchase/service completion/transfer fixture. Keep unknown cost and net profit explicitly unconfirmed until cost, tax, payroll, commission and expense coverage is complete.
- A source snapshot was saved outside the repository as `sabiha-hub-checkpoint-2026-11-23.tar.gz`; the repository's existing Git history remains intact. Production was not queried or modified.

## 2026-11-23 — resumed work: profit assessment and report exports

- Resumed after reviewing this handoff, `docs/STAGING.md`, Git status, and the saved checkpoint archive. The existing broad dirty worktree was preserved; no reset, cleanup, or deletion was run. No test/server process was left running from the prior checkpoint.
- Added owner-only profit assessment migrations `20261123240000_owner_finance_profit_assessment.sql`, `20261123250000_owner_finance_operational_commission_profit.sql`, and `20261123260000_owner_finance_profit_commission_safety.sql`. They reconcile ex-tax invoice revenue, FIFO product and service-material COGS, exact-period approved payroll, and incurred expenses. Operational worker commissions from their separate ledger are deducted once; HR identity overlap, incomplete cost/tax/payroll/expense coverage, or invalid commission amounts withholds confirmed net profit.
- Connected the assessment to the owner finance dashboard. PDF and Excel exports now include assessment status/blockers and operational commission/payroll components so the exports retain the dashboard's fail-closed meaning.
- Continued booking work in `lib/owner_resource_maintenance.dart`: owners can select separate start and end dates for branch resource maintenance, up to the server's 30-day limit. The UI rejects reversed/invalid windows; branch timezone, resource locking, and booking/service conflict checks remain server-side.
- Additional files changed this phase: `lib/owner_finance_dashboard.dart`, `lib/owner_finance_pdf.dart`, `lib/owner_finance_excel.dart`, `lib/owner_resource_maintenance.dart`, `test/owner_finance_dashboard_test.dart`, `test/owner_finance_pdf_test.dart`, `test/database/integration.mjs`, `test/owner_resource_maintenance_test.dart`, plus the three migrations above.
- Local verification: full PGlite integration **84 scenarios passed** after migration replay, including a synthetic profit case (revenue 150, material cost 15, payroll 125, expenses 50, operational commission 15, net -55), commission overlap withholding, and missing-period withholding. Focused finance dashboard/PDF/Excel tests: **10 passed**; resource-maintenance widget test: **1 passed**. Targeted Dart analysis and `git diff --check` are clean after current edits.
- Staging `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) has hosted versions `20261123155446`, `20261123160203`, and `20261123160554`. Read-only checks confirm the assessment wrapper is stable with fixed `pg_catalog` search path, denies anon, and is available to authenticated users; its private helper is denied to API roles. No sales, payments, customers, or other business rows were written. A normal authenticated owner session was unavailable, so live owner RPC read-after-write remains unverified.
- Current Supabase advisors report project-wide findings: private tables with RLS/no policies (their API access is withheld), a generic authenticated `SECURITY DEFINER` advisory including the new owner/branch-guarded wrapper, disabled leaked-password protection, and performance items for RLS initplans, permissive policies, unindexed foreign keys, and unused indexes. These are recorded as launch-review items; no broad policy change was made here.
- Production remains unchanged; no real payment, release, or tax assumption occurred. Next: continue an independent booking/inventory/HR integration item while waiting for a normal authenticated Staging owner session to verify the assessment read. Do not bypass auth with service-role or impersonated identity.

## 2026-11-23 — recruitment interview scheduling UX

- Updated `lib/recruitment.dart`: owner interview scheduling now uses date/time pickers instead of asking staff to type a UTC timestamp. The selected device-local date and time are converted to an ISO UTC timestamp before the existing server-side future-time check. The visible control labels the time as local and displays the device timezone abbreviation after selection.
- Updated `test/recruitment_test.dart` with an injected deterministic picker and a regression assertion that the exact UTC instant sent to `recruitment_action` equals the local selection converted with `toUtc()`.
- Focused recruitment widget tests: **7 passed**; targeted Dart analysis: no issues; `git diff --check` passed. The first test attempt exposed an unsafe eager disposal of dialog-owned text controllers while the closing transition still referenced them; that disposal change was removed and the suite rerun cleanly.
- No database migration or Staging write was needed. Real owner review/interview read-after-write still requires the normal authenticated QA owner session. Optional CVs remain quarantined and explicitly unscanned. Production untouched.
- Recruitment is an existing implemented workflow, not a missing module; `docs/IMPLEMENTATION_STATUS.md` was corrected accordingly. Next: continue a separate customer app workflow gap; do not repeat the recruitment tests unless its code changes.

## 2026-11-23 — customer phone ownership guard

- Added `lib/customer_profile_gateway.dart` and routed customer profile edits through a verified phone-change flow. A replacement number must be international E.164, Supabase Auth must confirm it using the phone-change SMS OTP, and only then does the app save it to the customer row. Name/date-of-birth edits can proceed while an unverified replacement number remains unchanged.
- Added `supabase/migrations/20261123293000_customer_profile_verified_phone_guard.sql` and `20261123293100_customer_profile_phone_column_acl_fix.sql`. The RPC binds a changed phone to `auth.users.phone` plus `phone_confirmed_at`, checks the caller's own row, and uses a fixed `pg_catalog` search path. Staging inspection found a pre-existing table-level `UPDATE` grant that overrode the first column revoke; the follow-up removes that broad grant and restores only name/date-of-birth column grants.
- Applied both migrations to isolated Staging `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) only. Read-only verification after the ACL fix: table UPDATE false, direct phone UPDATE false, name and birth-date UPDATE true, anonymous RPC false, authenticated RPC true; the wrapper is invoker-security and the guarded private helper is definer-security with a fixed path. Customer row count remained 14. No phone, profile, Auth account, SMS, sale or payment was changed/sent. Production was not queried or modified.
- A code review caught and fixed a duplicate SMS request in the UI callback; the profile manager is the single caller of `updateUser(phone)`. Regression coverage now asserts one request.
- Local checks: customer profile gateway tests **4 passed**; recruitment regression tests **7 passed**; targeted Dart analysis clean; `git diff --check` clean. The PGlite database suite passed **87 scenarios** after adding direct-ACL and Auth-confirmation checks.
- Remaining proof: no normal authenticated Staging customer session or SMS delivery/provider verification was available. Therefore live OTP delivery and customer profile read-after-write are not claimed. First customer step when a normal QA account is available: change its own phone and verify the received SMS code; do not use owner/service-role impersonation. Keep production untouched.

## 2026-11-24 — replace SMS phone changes with owner-reviewed contact changes

- Supersedes the SMS path described in the preceding phone-guard checkpoint. `lib/customer_profile_gateway.dart` now requires a fresh email/password sign-in for the same confirmed account before it submits a contact-change request. No phone OTP, SMS call, paid verification provider, or update to `auth.users.phone` is used. Verified email/re-authentication authorizes the request only and is explicitly not treated as evidence of control of the proposed number.
- A request keeps the current `customers.phone` unchanged and creates a private seven-day owner-review request. The new `lib/owner_phone_change_requests.dart` screen is reachable from the owner settings hub. Approval requires a reason and a separate in-person owner attestation that the customer controls the new number; reject is also audited. Only after this independent check does the owner RPC update the contact number. It does not change the customer UUID, Auth identity, offline receipt-link records, visit history, or loyalty balance; these remain account-bound.
- Added Staging migrations `20261124011459_customer_phone_change_owner_review.sql` and `20261124012506_customer_phone_change_null_decision_guard.sql`. Private request/audit tables have RLS with no direct authenticated reads; anonymous RPC calls are denied; wrappers are invoker-security and guarded helpers check customer ownership or active owner role. The final decision guard rejects null actions and serializes conflicting requested numbers.
- Applied to isolated Staging `aspijgoujajgyfgvdcav` only. Read-only verification: 14 existing customer rows unchanged, 0 pending requests, 0 audit rows, private direct read denied, anon request/list/decision denied, invoker wrappers present, null-decision and in-person evidence guards installed. No request, owner decision, contact update, Auth change, or SMS was made in Staging. Production untouched.
- Local verification: profile gateway tests **4 passed**; owner review UI test **1 passed**; recruitment regression tests **7 passed**; PGlite integration **88 scenarios passed** including recent confirmed-email sign-in, request idempotency, current number retained until owner approval, owner-only review, mandatory independent evidence, reject leaves phone unchanged, duplicate/audit behavior, and no direct customer phone write. Targeted Dart analysis and `git diff --check` passed.
- Live end-to-end proof still requires a normal QA customer sign-in using that account's password and a normal QA owner session to submit and review a synthetic request. The account must have a verified email and an active password; passwordless-only accounts currently fail closed for this operation. The owner must perform the independent in-person number-control check; email is not a substitute. No paid SMS is needed. First follow-up: test that workflow in QA with authorized users, then continue customer app/marketing/AI/HR/printing work. Whole-project estimate remains approximately 156–309 hours; this focused security path does not materially change it.

## 2026-11-23 — owner purchase reporting and inventory acquisition visibility

- Added `supabase/migrations/20261123270000_owner_finance_inventory_purchase_summary.sql`. Owner reports now separate received purchase value and quantities by branch-local receipt date and supplier from draft, unreceived orders. The result explicitly classifies received stock as inventory acquisition rather than operating expense or evidence of supplier payment; drafts are not described as payables.
- Added the report to the owner finance dashboard drill-in, PDF export, and Excel summary plus a dedicated inventory-purchases sheet. Supplier names and received amounts are shown without exposing supplier contact/tax details. Purchase value is not added to net profit a second time; FIFO cost of sold products/material consumption remains the COGS path.
- Local proof: full PGlite migration replay and integration **85 scenarios passed**, including receipt of a three-unit purchase, a draft purchase, date/branch summary deltas, employee/anonymous denial, and private-helper execute denial. Focused dashboard/PDF/Excel tests: **11 passed**. Targeted Dart analysis reported no issues and `git diff --check` passed.
- Applied to isolated Staging `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) only. Read-only ACL check confirms the public wrapper is stable with fixed `pg_catalog` search path, unavailable to anon and executable by authenticated; the private helper is unavailable to both anon and authenticated. No owner-session report call or business-row write was made, because no normal authenticated owner session was available. Production remains unchanged.
- Current broad remaining estimate is adjusted to approximately **157–310 engineering/QA hours**; the change reduces the owner-report, purchase-summary and booking-clock portions only and does not claim live owner-dashboard or booking proof. Remaining blockers include authenticated QA owner/cashier flows and the legal tax review, real printer/device acceptance, and external credentials already listed below.
- Continued the booking increment with `supabase/migrations/20261123280000_branch_local_maintenance_clock.sql`: the owner maintenance-context RPC now returns the selected branch's timezone and current branch-local clock. The maintenance form initializes its next-date fields from that clock and labels all displayed/scheduled times with the branch timezone, avoiding tablet-timezone date drift around midnight.
- Booking proof: local integration remains **85 scenarios passed** and now asserts branch-local clock fields in the protected context; the Arabic owner maintenance widget test passed with a fixed Cairo clock crossing midnight and verified the displayed zone and chosen next day. Targeted analysis and whitespace checks are clean. The migration was applied to Staging only; read-only definition/grant checks confirm the branch-clock implementation is present, anon is denied, and the authenticated guarded wrapper remains available. No owner-context call or maintenance write was made.
- An initial Excel test failed because the new workbook sheet shifted numeric worksheet indexes. The test now locates the report content across worksheet files; the finance/dashboard/PDF/Excel group passes **12 tests**. This was a test expectation issue, not a data or export defect.
- Continued into the customer app: `lib/customer_booking_changes.dart` no longer derives the reschedule date bounds from the handset clock. Before opening the date picker it reads the signed-in branch's `get_booking_branch_clock` value, verifies the returned branch ID, uses branch-local today/tomorrow, and labels the picker with the branch timezone. If the clock cannot be verified, no date change is offered and no booking-change RPC is sent. The existing server still rechecks slot availability and ownership.
- Local customer booking-change suite: **6 passed**, including a simulated 23:50 branch clock where the next date crosses midnight while the handset date differs, and confirmation that the date picker is labelled `Africa/Cairo`. Existing server migration behavior was not changed. Staging read-only ACL check confirms `get_booking_branch_clock` denies anon and remains authenticated-only with a fixed `pg_catalog` search path; no customer session was available for a live slot or reschedule operation.
- This booking increment reduces the rough remaining estimate to about **156–309 engineering/QA hours**. It does not prove customer authentication, slot listing, or saved booking changes against hosted Staging.

## 2026-11-23 — campaign schedule uses the branch clock

- Continued from the prior customer-booking checkpoint without reworking the completed rescheduling logic. The customer app already contains guarded booking history, vehicles, shop orders, invoice/QR listing, profile, catalog, public offers and authenticated loyalty views; an authenticated customer session is still required for hosted read/write acceptance.
- Fixed owner campaign scheduling in `lib/owner_notifications.dart`: the editor now gets branch-local server time, displays that timezone, stores a timezone-free `scheduled_local` civil timestamp, checks the five-minute lead against a fresh branch clock, and leaves UTC canonicalization to the database. “Send now” remains queue-only and no notification provider is called.
- Added `supabase/migrations/20261123290000_branch_local_campaign_scheduling.sql`, `20261123291000_campaign_schedule_dispatch_safety.sql`, and `20261123292000_campaign_clock_volatile.sql`. The owner clock RPC rejects anonymous/non-owner access, validates an active branch, uses fixed `pg_catalog` search path, and is marked volatile to match `clock_timestamp()`. The database trigger canonicalizes schedules and preserves dispatch completion if a branch is later deactivated. No delivery/provider credentials or branch-wide permissions were widened.
- Changed `test/owner_notifications_test.dart` and `test/database/integration.mjs`. Full PGlite migration replay passed **86 scenarios**, focused campaign tests passed **8** across Arabic/English and phone/desktop widths, targeted analysis passed, and `git diff --check` passed.
- Applied only to Staging project `aspijgoujajgyfgvdcav`: hosted migration versions `20261123172033`, `20261123172602`, and `20261123172928`. Read-only check: one existing campaign, zero missing `scheduled_local` values, volatile RPC present with fixed search path, anon denied and authenticated allowed. No hosted campaign was created or dispatched. Production is untouched.
- Remaining broad project estimate stays about **156–309 engineering/QA hours**; this narrow scheduling repair does not justify reducing the whole-project estimate. Next: continue customer app data/interaction work where a concrete code gap exists, then HR/recruitment and AI/printer gaps. Keep live customer/owner flows explicitly unverified until normal authenticated sessions are available; printer acceptance still needs physical hardware.

## 2026-11-24 — no-SMS customer phone changes and branch-scoped owner evidence

- Preserved the no-SMS phone-change workflow: customer reauthenticates with the current verified email/password, requests review, and the existing phone, account identity, visit history and loyalty balance remain unchanged until an owner verifies control of the new number independently. Email verification is not treated as proof of phone ownership. No Auth phone mutation or paid verification provider is used.
- Continued an independent AI/reporting gap: `lib/free_owner_assistant.dart` now lets the owner choose an active branch (covered by an Arabic/English widget test); selected branch ID is sent to the existing free evidence Edge Function and checked against the returned evidence before it is shown. The bounded free answer templates, no-action rule, no-provider rule, period limits, and owner-review requirement remain.
- Added `supabase/migrations/20261124014500_branch_scoped_owner_evidence.sql` with an additive branch-parameter RPC. It validates authenticated active owner, valid bounded period, and that the selected branch exists and is active; execute is denied to anon and the private helper is not directly executable. Company-wide document-expiry counts remain explicitly labeled company-wide.
- Applied that migration to `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) only and deployed `owner-evidence-advisor` version 6 there with JWT verification still enabled. The staging ACL read confirmed the new public RPC is invoker, authenticated-only, and anon-denied; Staging has one active branch. No owner financial evidence call, sale, customer change, or production mutation was made. Production project `cujfeqsuanwxobtupxaz` was not touched.
- Verification: Flutter owner-assistant/chat targeted suites passed **22 tests** (one diagnostic-file-only case skipped); Deno Edge contract passed **17 tests**; targeted Flutter analysis has no issues; `git diff --check` passed. A normal authenticated owner session is still needed to visually exercise branch selection and confirm the live evidence payload end-to-end.
- Next: use an owner-authenticated QA session to select an active branch and run one read-only evidence question; then continue with the remaining app, marketing, HR and printer gaps. Do not enable paid phone verification, production changes, payments or release without explicit approval.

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

## 2026-11-24 — owner operational assistant continuation

- Implemented the next free, data-grounded owner-assistant module slice: aggregate refund review, privacy-suppressed customer cohorts, 14-day inventory cover review, booking peak and assignment coverage, and partial shift-till flow; extended the robust 12-week forecast to include a limited four-week till-flow estimate when sufficient data exists. The UI and templates are bilingual and explain uncertainty and missing inputs. No paid AI provider was added.
- Files changed for this slice: `supabase/migrations/20261124032016_owner_operational_assistant_analytics.sql`, `supabase/functions/owner-evidence-advisor/{free_assistant.ts,handler.ts}`, `supabase/functions/tests/free_owner_assistant_test.ts`, `supabase/functions/tests/owner_evidence_statistics_test.ts`, `lib/free_owner_assistant.dart`, `test/free_owner_assistant_test.dart`, and `test/database/integration.mjs`.
- Applied only to QA project `aspijgoujajgyfgvdcav`; Staging Edge `owner-evidence-advisor` version 12 remains JWT-verified. Readback confirms authenticated-only execute, anon denied, `SECURITY DEFINER`, and pinned `search_path=pg_catalog`. No authenticated owner data call, sale, payment or business-data mutation took place. Production project untouched.
- Tests this turn: **89** PGlite migration/database scenarios, **30** Deno assistant/statistics tests, **15** Flutter assistant/What-if tests; targeted Flutter analysis passed. Staging records prove schema/ACL/deployment metadata only, not the response with a normal owner JWT.
- Recruitment code was reviewed instead of duplicated: optional CV upload already uses a private quarantine bucket, bounded PDF validation, one-use upload capability, and 60-second owner-signed download, while explicitly remaining unscanned. Malware-scanning integration and live owner acceptance remain outstanding.
- Next starting point: use a normal owner QA session for a read-only assistant response and visual review; then continue the next actual module gap (customer app or notifications) without repeating these tests. AI estimate updated in `docs/IMPLEMENTATION_STATUS.md` to ~50% for the bounded assistant slice; whole-project scope remains open (rough overall engineering/QA remainder ~155–308 hours).

## 2026-11-24 — owner campaign audience preview

- Continued with the marketing module and added an aggregate-only preview of the opted-in audience before an owner saves a campaign. It handles all, selected, new, inactive, loyalty-threshold, and branch audiences, and shows both consented total and segment count without returning customer identities or contact data. Changing campaign input clears the preview. It never sends a notification.
- New files: `supabase/migrations/20261124160000_owner_marketing_audience_preview.sql`, `supabase/migrations/20261124161000_owner_marketing_preview_private_acl.sql`. Updated `lib/owner_notifications.dart`, `test/owner_notifications_test.dart`, and `test/database/integration.mjs`.
- QA Staging only (`aspijgoujajgyfgvdcav`): hosted migrations `20261124072218` and `20261124072332`. Readback confirmed anon is denied, authenticated can call only the public wrapper, authenticated direct call to the private implementation is denied, and both functions have fixed `search_path=pg_catalog`. No user/business rows changed; no campaign was saved or sent; production remained untouched.
- Local evidence: campaign Flutter widget tests **9 passed**; PGlite migration/database suite **94 passed**; `dart analyze lib/owner_notifications.dart` clean. Live Staging audience data still needs an owner-authenticated read and screen review. No customer email, push, or other dispatch provider was called.
- Next: continue the customer app / printing gap review. Maintain current estimates in `docs/IMPLEMENTATION_STATUS.md`; do not repeat already green local tests unless their code is affected.

## 2026-11-24 — owner assistant till-variance extension

- Extended the owner-only suspicious-activity review with a second aggregate: count and absolute total of sealed/awaiting-approval shifts whose recorded difference exceeds EGP 1. Open shifts and amounts at or below EGP 1 are excluded. The answer says to review recorded reasons/reconciliation, never labels these as fraud or names employees.
- Added migrations `supabase/migrations/20261124033830_owner_till_variance_review_analytics.sql` and `supabase/migrations/20261124034104_owner_till_variance_invoker_wrapper.sql`. Final public RPC is `SECURITY INVOKER`; private helper does active-owner/branch/date validation. QA ACL readback confirms authenticated public execution, anon denied, private implementation not directly executable, `search_path=pg_catalog`. The wrapper remains fixed-schema; authenticated security-definer advisor count is 23 and does not include this public function.
- `owner-evidence-advisor` deployed to Staging version 13 with JWT verification on. No authenticated owner data response was run; live values remain unverified. No production change or business data write.
- Tests: PGlite **90 scenarios passed**; Deno assistant/statistics **30 passed**; Flutter assistant/What-if **15 passed**, targeted analysis clean and formatting/diff checks clean. Next: owner QA read-only visual/functional acceptance, then customer-app/notifications gap review. Whole project remains in progress; AI status estimate remains ~50% because fraud determination, complete cashflow and evidence-rich workforce metrics remain out of scope for this increment.

## 2026-11-24 continuation — anonymous marketing cohorts in owner review

- Extended the bilingual loyalty/campaign review answer with branch-period counts for repeat completed-visit cohorts (2–4) and frequent cohorts (5+). It uses only the existing owner-only analytics RPC, preserves the privacy suppression threshold, returns no customer identifiers or audience, and explicitly says a cohort count does not establish eligibility or marketing consent. No campaign is created or sent.
- Deployed `owner-evidence-advisor` version **14** to isolated Staging project `aspijgoujajgyfgvdcav` with JWT verification still enabled. Function inventory confirmed active version 14; unauthenticated POST returned **401**. Production untouched.
- Verification: Deno assistant/statistics **30 passed**; Flutter assistant + What-if **16 passed**; focused Flutter analysis clean. This is local synthetic-contract testing plus Staging deployment/auth-gate evidence, not an authenticated owner data read.
- Remaining: owner-authenticated Staging acceptance of segment display with actual branch data, sufficient cohort volume for unsuppressed values, and any approval/consent-based campaign workflow. Never use cohort sizes as recipient targeting. The broader app remains unfinished.

## 2026-11-24 continuation — SKU-level inventory review recommendations

- Added a separate owner-only, active-branch read path that returns up to 12 specific products with current stock, recorded 28-day usage, a 14-day target, and units to review for replenishment. Per-item evidence needs at least five usage movements over three active days. The response is a review aid only: no PO is created, and supplier lead time, incoming orders, and reorder minimums are not included.
- New migration `20261124042000_owner_inventory_replenishment_recommendations.sql` was applied to isolated Staging `aspijgoujajgyfgvdcav`; hosted history records `20261124051514`. ACL readback: public wrapper `SECURITY INVOKER`, authenticated allowed, anon denied; private owner-checking implementation not directly executable. Edge `owner-evidence-advisor` Staging version **15**, JWT verification on; anonymous request returned **401**. Security advisor still shows 23 authenticated SECURITY DEFINER warnings, 292 private-table RLS INFO entries and one leaked-password-protection warning; this change added no public SECURITY DEFINER warning.
- Verification: PGlite **91 scenarios passed**, Deno **30 passed**, Flutter assistant/What-if **16 passed**, targeted Flutter analysis clean, and `git diff --check` clean. Fixtures are local only. No owner JWT or real Staging inventory read was available; no Staging inventory/business rows were created. Production remains untouched.
- AI status estimate moves to about **55%**. Staffing still reports booking pressure/assignment only; it does not calculate a dependable worker headcount without service labor requirements and roster/availability inputs. Suspicious activity remains manual review signals rather than a fraud verdict; cash flow remains partial till flow, not full bank/expense/payroll liquidity. Overall remaining project estimate stays about **155–308 h**.

## 2026-11-24 — QA recovery link scanner repair

- Supabase QA Auth logs confirmed the prior recovery email request returned 200, but `/verify` later failed with `One-time token not found`; likely email-scanner prefetch consumed the single-use token. The official Supabase checklist documents this known failure pattern.
- Deployed the scanner-safe interstitial to the existing QA-only Cloudflare Pages recovery project. Updated QA Recovery, Invite, and Confirm Signup templates to place `TokenHash` in the fragment; the page strips it from the address bar and verifies only after an explicit Continue tap. Production is unchanged.
- Sent a fresh password recovery request for the existing `QA Discount Approver` account at 09:29:50 UTC; Auth records `user_recovery_requested`, status 200. Email-provider final delivery is not observable in Auth logs. No password was set, no account or permission was changed, and no password/PIN was requested.
- Local simulation, JS syntax check, and focused diff check passed. Live page loaded the interstitial from a synthetic fragment and scrubbed it before any verification request. Mobile layout has viewport meta, fluid card width and 48px actions; actual Gmail-on-iPhone device acceptance remains pending.
- Next user action: open the newest reset email, follow the link, tap **متابعة آمنة / Continue securely**, then choose the password on the QA page. Keep credentials private.

## 2026-11-24 follow-up — verifier query parameter

- The new static-page flow initially sent `token_hash` to Auth GET `/verify`. The owner's tap produced `400 validation_failed`; logs confirmed the route received no recognized token field. Supabase's template documentation shows GET `/verify` expects the `TokenHash` value as `token`.
- Corrected the QA page to send `token=<TokenHash>` only after the explicit Continue tap. Local simulation and syntax/diff checks passed. A synthetic invalid-token click on the deployed QA page reached Auth and returned its expected invalid-token redirect (303), with no missing-token validation error. No valid token was consumed by this check.
- Sent a fresh reset request to the existing QA Discount Approver at **09:36:28 UTC**; Auth log shows request accepted (HTTP 200). Use only the newest email and tap **متابعة آمنة / Continue securely** after opening the link. No credential or permission was changed; production untouched.
- Actual valid-token password update and Gmail-on-iPhone acceptance remain pending the owner. Do not request another reset unless this newest link fails.

## 2026-11-24 — owner discount reporting follow-up

- Employee Dashboard design remains approved and untouched.
- Added `supabase/migrations/20261124184300_owner_loyalty_discount_reporting.sql` and `supabase/migrations/20261124184400_owner_loyalty_discount_report_rpc_binding.sql`; applied only to QA project `aspijgoujajgyfgvdcav` (hosted history includes versions `20261124125600` and `20261124130648`). The public owner report endpoint is explicitly SECURITY INVOKER, fixed `search_path=pg_catalog`, executable by `authenticated`, denied to `anon`. The private enrichment wrapper is fixed-search-path/authenticated-only, and the preserved prior reader has API execution revoked.
- Owner summary/details and PDF/XLSX exports separate manual discount, redeemed points, gross loyalty discount and payable loyalty reduction. Aggregate discount counts manual + payable loyalty once, without changing pre-discount basis or invoice total.
- Local proof: 98 PGlite scenarios passed, including synthetic calculation (EGP 10 manual + EGP 13 payable loyalty = EGP 23 once, EGP 14 gross loyalty, EGP 110 before discount, EGP 87 invoice total); Arabic/English widget tests 2/2; report/PDF/XLSX tests 10 passed, 1 skipped; `admin_console_test.dart` 30/30; targeted Flutter analysis and `git diff --check` passed.
- QA readback: 0 business invoices, 0 business payment events, 0 cashier invoice postings, 0 loyalty transactions. Four pre-existing QA simulation payment records remain untouched. No new QA sale/data or production write occurred.
- Still unverified: normal owner-authenticated report read/export with populated Staging business rows; no owner session was active. Loyalty redemption remains disabled pending owner/customer authorization and tax review.

## 2026-11-24 — sales report / loyalty discount checkpoint

- Approved employee dashboard design remains unchanged.
- Added additive migration `supabase/migrations/20261124184300_owner_loyalty_discount_reporting.sql`, applied only to QA. It wraps the existing owner/manager/branch-authorized reader and enriches only its returned invoice IDs from immutable cashier posting snapshots. The prior private function is revoked from API roles; the new function has fixed `search_path=pg_catalog`, authenticated execution, and anon denial.
- Owner summary/details and PDF/XLSX exports separate manual discount, points redeemed, gross loyalty discount, and payable loyalty reduction. Total discounts are manual + payable loyalty once; the prior-to-discount basis and invoice total are unchanged.
- Local proof: 98 PGlite integration scenarios passed, including synthetic values (10 manual + 13 payable loyalty = 23 total, 14 gross loyalty, 110 before discount, 87 invoice total). Focused Arabic/English UI tests 2/2 passed; report/finance export tests 10 passed, 1 skipped; targeted analysis and diff check clean.
- Full owner-console test file still has three failures: two sales-summary golden captures and one subtab test expecting no outlined buttons. Keep these separate for review; do not redesign the employee dashboard.
- QA readback: 0 invoices, 0 payment events, 0 cashier postings, 0 branches with loyalty redemption enabled. No QA transaction was added; no production change/query, real sale/payment, tax update or release occurred.
- A normal owner QA session is still needed to inspect the report and exports with authenticated business data. Current Staging evidence confirms migration, ACL and empty state only.
- Next: continue an independent incomplete unit. Keep redemption disabled pending normal owner/customer authorization and tax review.

## 2026-11-24 continuation — campaign coupon attribution

- Implemented optional single-branch coupon linkage in owner campaign authoring. The server rejects inactive coupons, branch mismatches and campaigns whose audience is not restricted to one matching branch. Campaign history now reports aggregate eligible coupon orders and recorded discounts after sending; it states that timing/recipient overlap is not proof of causality or payment.
- Added `20261124184500_owner_campaign_coupon_attribution.sql` and `20261124184600_owner_ai_campaign_coupon_outcomes.sql`; applied only to QA project `aspijgoujajgyfgvdcav`. Hosted readback confirmed the field/guard and authenticated-only wrapper ACLs. No campaign was created or sent, no sales/coupon rows were written, and production was untouched.
- Local evidence: PGlite integration **99 passed**; focused Flutter campaign/assistant tests **26 passed**; Deno assistant/contracts **37 passed**; Flutter analysis clean; Deno format and `git diff --check` clean.
- Hosted migration history has duplicate entries for the coupon attribution migration name at versions `20261124132928` and `20261124133733`, followed by AI outcomes at `20261124133745`. DDL readback is consistent and idempotent. Do not edit history ad hoc; reconcile duplicate lineage in a separately controlled review.
- Remaining: no populated QA campaign/redemption data or authenticated owner browser session, so end-to-end report display and real delivery are unverified. SMTP/Firebase/APNs setup remains separate. Metrics are descriptive coupon use/recorded discount only, not collected revenue or causal lift.
- At that checkpoint, the next task was a separate incomplete customer-app or employee workflow; the order/booking timeline work below has since completed. The estimate then was ~140–284 engineering/integration QA hours; see the following checkpoint for the updated estimate.

## 2026-11-24 continuation — customer order progress

- Customer shop-order and booking details now include a bilingual progress
  timeline for existing product/service/appointment lifecycles. Cancelled orders
  show only a cancellation terminal state; unknown order types/statuses show no
  invented timeline. It reads existing status and adds no schema or writes.
- Changed `lib/customer_order_presentation.dart`, integrated it into the order
  detail dialog in `lib/main.dart`, and added lifecycle/localization coverage in
  `test/customer_order_presentation_test.dart`.
- Verification: order presentation **5/5**, linked invoice route **3/3**,
  responsive booking-history UI **9/9**, targeted Flutter analysis clean, and
  `git diff --check` clean. No Staging or production data changed; real
  authenticated customer acceptance remains pending.
- Customer app estimate: 58%, roughly 25–52 engineering/integration QA hours
  remaining. Overall broad estimate now ~139–283 hours, excluding external
  credentials, devices/signing, tax/legal decisions and launch approval. Next:
  review an independent incomplete unit (employee/payroll or customer profile)
  without repeating the completed loyalty reporting or campaign linkage.


## 2026-11-24 continuation — customer delivery address book

- Added authenticated customer saved delivery addresses to the product-delivery
  checkout: add, choose, edit and delete, with international-phone and field
  validation. Choosing a saved address fills the existing checkout fields; server
  zone/fee quotes and final server validation remain authoritative. Account changes
  clear in-memory address data.
- Added `customer_delivery_addresses` migration with customer-owned RLS, staff
  exclusion, constraints and timestamp trigger. Local PGlite proves policy behavior;
  it is not hosted Staging acceptance.
- Verified 100 database integration scenarios, 18 focused Flutter tests, analyzer
  clean and `git diff --check` clean.
- Reconciled against the actual hosted Staging list: last previous entry was
  `20261124133745`, so the original local `20261124144020` version was forward-ordered.
  Applied through Supabase MCP as `20261124150137_customer_saved_delivery_addresses`;
  aligned the local filename to that version and preserved its original bytes in
  `work/migration-source-archive/`. No earlier history was edited. Readback confirms RLS, four customer-only policies,
  anon SELECT denied, trigger function API execution denied and zero address rows.
- Owner delivery settings code now selects a branch and stores minimum subtotal and
  enabled state on that branch; zones are read/created/updated/toggled with the same
  branch filter. Product quote remains server-calculated, branch-scoped and rejects
  service items. Online card payment is not offered; product orders remain pay on
  delivery or pickup.
- Local proof: **101** PGlite scenarios, **18** focused Flutter tests, targeted
  analyzer and `git diff --check` passed. A new owner-settings widget harness hung
  and was removed; no visual click-through is claimed. Staging CRUD with an actual
  customer session remains untested. No payment or production change occurred.
- Next independent gaps: warranty lifecycle and customer acceptance for checkout;
  mobile/device delivery and printing acceptance still require authenticated
  accounts/devices. Never represent local replay as hosted proof.

## Latest saved checkpoint — customer care and delivered product refunds (2026-11-24)

- New customer warranty-review request flow is linked to the customer's completed service and an active service receipt. It uses a unique/idempotent request, explicit owner/manager branch review states, private internal notes and audit logging. The interface calls it a review request and does not imply that warranty coverage is approved. Complaints and employee/service reviews already existed; they were retained.
- Customer product fulfillment refund gap is closed in code for cash: a delivered order must have one recorded full cash collection; owner/branch manager or an explicitly authorized refund-capable cashier must supply a reason and choose whether inspected goods return to stock. Refund/inventory/audit entries are idempotent, the owner report cash activity reconciles, and direct generic refunds on these fulfillment invoices are blocked. Card/electronic return is intentionally refused pending a provider-confirmed adapter.
- Files changed for this checkpoint: `lib/customer_care.dart`, `lib/cashier_shifts.dart`, `supabase/migrations/20261124184700_customer_warranty_review_requests.sql`, `supabase/migrations/20261124184800_product_fulfillment_cashier_refunds.sql`, `test/customer_care_test.dart`, `test/database/integration.mjs`, plus status/staging notes.
- Local proof: **103** PGlite integration scenarios; **5/5** focused customer-care and cashier-refund selector Flutter tests; targeted analyzer and whitespace checks clean.
- Staging proof: additive migrations hosted at `20261124155838` and `20261124161123`; RLS/ACL checks passed and new tables remain empty. No real sale/refund/case was entered. No production change.
- First follow-up: sign in through the normal authorized QA customer and cashier/owner sessions to test the warranty submit/review and delivered product cash-refund UI end-to-end. Then address electronic product refunds only via a verified provider return integration, not this cash path. Review remaining purchase receipts, customer ratings after completion, delivery cancellation before dispatch, print devices, and signed mobile packages without repeating the local scenarios above.
- Updated broad estimates in `docs/IMPLEMENTATION_STATUS.md`: customer app 60%, customer care/receipts 65%, Revel POS 76%, inventory/purchasing 78%; estimated engineering/integrated QA remaining about **133–275 hours**. These are scope estimates, not launch readiness.

### Follow-up review — ratings, inspections, delivery, printing and HR (2026-11-24)

- Reviewed existing implementation before making duplicates: employee/service reviews already bind to assigned staff on a completed booking and enforce one row per booking/employee/customer; intake and after-service inspection already require five views and a customer signature or documented inability before approval; product delivery cashier posting/refund and owner report linkage were covered by the immediately preceding integration work.
- No authenticated Staging customer/cashier/owner session or physical printer was used in this pass. No new Staging records, live payments, production changes or releases.
- Re-ran 48 focused Flutter tests across inspection UI, LAN bridge simulation, A4/58/80 receipt PDF generation, product delivery, employee dashboard, payroll and payroll export. All passed. Earlier in this checkpoint, the 103 PGlite integration scenarios, five care/refund-selector tests, targeted analyzer and diff checks also passed.
- Remaining proof: normal authenticated QA review submission/manager workflow, inspection photos/signature on a real device, owner/cashier product-order report acceptance, and physical printer output. Electronic refunds still require a confirmed provider adapter. Module percentages and broad remaining estimate are unchanged because this review verified existing coverage rather than adding a new module; current overall engineering/integrated QA estimate remains **133–275 hours**.
- Follow-on print fix: the QR was previously 76 mm on 58 mm paper. `lib/invoices.dart` now uses width-safe QR sizes (46 mm at 58, 70 mm at 80, 82 mm at A4). Receipt PDF + system/LAN adapter checks passed **20/20**; analyzer and `git diff --check` clean. Physical printer output remains unverified.

## Latest saved checkpoint — customer order-history realtime — 2026-11-24

- Customer order history now subscribes to booking, order, item, and invoice changes for authenticated users. It ignores event payloads, debounces events, and reloads through customer-scoped/RLS-protected queries; account switches clear cached rows and load the new identity, stale loads are dropped, and a 30-second screen-scoped fallback refresh handles socket interruption.
- Applied additive Staging migrations `customer_activity_realtime_publication` (`20261124165550`) and `customer_order_details_realtime` (`20261124170019`) only to `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`). Readback confirmed all four relations in Realtime publication with RLS and customer/branch policies still enabled. No business rows were written; production untouched.
- Verification: 104 PGlite scenarios, 21 focused customer history/presentation/account-switch cases, QA-configured Web build, `dart analyze`, and `git diff --check` passed. Health advisor had no findings; security/performance advisors returned no findings for the four customer-order tables.
- Still needed: an authenticated customer QA session plus a QA-owned booking/order mutation to observe websocket refresh. Module estimate remains 60% until live customer acceptance; whole-project remaining estimate remains 133–275 engineering/integrated-QA hours.
## Latest code stage — partial inventory receipts — 2026-11-25

- Implemented multiple append-only, idempotent receipts per purchase order.
  The UI records only the quantity actually received; stock and FIFO cost layers
  increase by that amount. Purchase status distinguishes partial from complete,
  and cancelling the remaining balance leaves received goods and their audit
  trail intact.
- Purchase summaries now value actual received units at their line cost and
  branch-local receipt time. Replenishment subtracts only confirmed quantities
  still outstanding, so partial deliveries cannot be counted as both stock and
  inbound supply.
- Files changed: `supabase/migrations/20261125063228_inventory_partial_purchase_receipts.sql`,
  `lib/inventory_purchasing.dart`, `test/inventory_purchasing_test.dart`,
  `test/database/integration.mjs`, `docs/IMPLEMENTATION_STATUS.md`,
  `docs/STAGING.md`, `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`, this handoff.
- Verification: inventory purchasing Flutter tests **10/10**; PGlite/database
  integration **111/111**; targeted Flutter analysis clean; `git diff --check`
  clean. The suite proves over-receipt rejection, idempotent replay,
  changed-payload rejection, FIFO movement, report valuation, recommendation
  balance, completion and cancellation of the outstanding portion.
- QA status: migration remains local and has not been applied. No hosted stock,
  purchase, sale or payment records were changed. Inventory software completion
  is now estimated at **82%**; the hosted authorized partial-receipt→sale/refund
  flow is still pending. POS remains **76%**; no new live POS acceptance was
  established.
- Updated broad planning range: **114–256 hours** remaining, split into
  **71–157 h** software/integration preparation and **43–99 h** authenticated,
  device/provider and other acceptance.

## Previous code stage — cashier shift close reconciliation preview — 2026-11-25

- `CashierShiftsScreen` now obtains `cashier_shift_totals` before presenting
  close. The dialog shows the server's expected cash and the separately
  recorded net cash, cash tender, change, tender-detail net cash, electronic
  net and cash movements. Missing legacy tender/change detail is flagged.
  Malformed totals or a failed read stop the close flow; the existing server
  RPC remains authoritative for the actual seal and approval.
- Modified `lib/cashier_shifts.dart`,
  `test/cashier_shift_localization_test.dart`,
  `docs/IMPLEMENTATION_STATUS.md`, `docs/STAGING.md`,
  `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`, and this handoff.
- Tests: cashier shift/localization + checkout + checkout sealing **28/28**;
  database integration **111/111**; targeted analysis and `git diff --check`
  pass. No schema or QA business row was changed. The UI is not yet verified
  with the signed-in QA cashier or a physical Android POS tablet; retain this
  in the consolidated acceptance list. Overall POS software estimate remains
  76% because this does not close the end-to-end sale/owner-report acceptance.

## Latest continuation — recruitment CV endpoint on QA — 2026-11-25
## Latest code stage — inventory receipt/count refresh — 2026-11-25

- Fixed stale inventory context after a successful physical count or purchase
  receipt: the selected branch inventory panel reloads its records before the
  wider catalogue refresh callback. Receipt request identity remains preserved
  across uncertain failure/retry.
- Files: `lib/inventory_purchasing.dart`,
  `test/inventory_purchasing_test.dart`, this handoff, and status/QA acceptance
  notes.
- Evidence: inventory purchasing UI **10/10**, focused analyzer clean, and
  `git diff --check` clean. This is local only; no Staging stock or receipt row
  was written. Authenticated purchase→sale→refund acceptance remains pending.

## Follow-on — visible stock recommendations and partial-remainder cancel — 2026-11-25

- Exposed the existing guarded, selected-branch SKU recommendation RPC in the
  owner assistant. Owners can review on-hand units, confirmed inbound,
  28-day recorded usage, supplier lead time, MOQ and suggested units; the
  control is read-only and does not create a purchase. Malformed quantities
  fail closed, and results from an old branch/owner identity are dropped.
- Added UI regression coverage for branch-switch stale responses and for
  cancelling only the unreceived remainder of a partial purchase with a reason.
  The dialog explicitly says previously received stock remains recorded.
- Verification: owner-assistant UI **20/20**; inventory purchasing UI **11/11**;
  focused analyzer clean. The immediately preceding local PGlite suite remains
  **111/111**; no DB logic changed in this follow-on. `git diff --check` is run
  after documentation cleanup.
- No Supabase project was queried or changed in this follow-on. The partial
  receipt migration is still local and not applied to QA; no production,
  payment, dispatch or release action occurred. Updated estimates: inventory
  **83%**, owner AI **66%**, approximately **114–256 hours** remaining
  (71–157 h software/integration preparation; 43–99 h authenticated, device,
  provider and other acceptance).
- Next: apply the additive receipt migration to isolated QA only after normal
  owner approval/session and verify partial receipt, identical retry, remainder
  receipt/cancel, owner report and replenishment. Then complete the cashier
  sale/receipt/shift/report run under authorized cashier and owner sessions.

## Follow-on — immutable receipt details in purchase history — 2026-11-25

- Extended the local inventory-context RPC response with one history entry per
  immutable purchase receipt: short receipt reference, timestamp, receiver
  name, delivered item quantities and captured unit costs. The matching PO UI
  renders these records beneath aggregate ordered/received/remaining quantities.
- Extended PGlite coverage to read one partial receipt and then two distinct
  receipts in chronological order. The widget case checks the receipt reference,
  receiver, item and quantity remain visible during remainder cancellation.
- Verification: database integration **111/111**, inventory Flutter tests
  **11/11**, owner-assistant UI **20/20** from the preceding stage, analyzer
  clean and `git diff --check` clean.
- The migration remains unapplied to QA; Staging and production were not queried
  or modified. No purchase, payment or sale records were created remotely.
  Inventory software estimate is **84%**; overall remaining planning estimate
  is **113–255 hours** (70–156 h development/integration preparation; 43–99 h
  authenticated, device, provider and acceptance checks).
## Loyalty read-consent and marketing/AI checkpoint — 2026-11-25

- Added a separate, read-only consent for an authenticated customer to view
  points earned on a linked offline reception profile. The server binds the
  immutable consent/revocation to the current customer, trusted link, and live
  session; phone or verified email alone never proves phone ownership. This
  does not enable redemption or change branch policy. QA migration
  `20261125102415` is applied; consent tables are empty and direct table access
  remains denied.
- Fixed campaign dispatch result accounting so a provider 2xx is recorded as
  accepted even if its optional message id is missing. Synthetic test only;
  dispatcher remains undeployed to QA and no notification was sent.
- Extended the free owner assistant's Arabic/English question aliases for
  common sales, collections, profit, and forecast phrasing. Deployed QA
  `owner-evidence-advisor` v25 with JWT still required; anonymous probe returned
  401.
- Verification: DB **113/113**, loyalty UI **14/14**, owner chat **14/14**,
  Deno Edge suites **43/43**, targeted analysis and whitespace check clean.
  No production change, campaign send, payment, or QA business data write.
- Next: authenticated customer acceptance for offline-profile view consent and
  revocation; cashier/customer/owner acceptance for earn after final payment
  and completed service; normal owner/cashier sessions for redemption rules.
  Separately, QA campaign dispatcher deployment/provider-send acceptance needs
  owner-authorized scheduler secret and Firebase setup; keep all sending gates
  closed until explicitly approved.

## 2026-11-25 — reward review isolation and customer booking retry durability

- Implemented branch/session-bound UI state for reward refund reviews. A delayed
  response from an old branch is ignored, and a manager/owner cannot submit an
  acknowledgement from a dialog left open after changing branch or account.
  The RPC still enforces owner/branch access on the server.
- Implemented restart-safe customer booking cancellation/reschedule requests.
  An exact payload and request UUID are saved before dispatch; retry after an
  uncertain result reuses that immutable payload through the server's existing
  idempotent request table. Returned booking/date/time is validated before the
  local receipt is cleared. A changed payload, account switch, malformed receipt
  or unrecoverable saved state does not silently start a second operation.
- Files: `lib/owner_reward_controls.dart`,
  `test/owner_reward_controls_test.dart`, `lib/customer_booking_changes.dart`,
  `test/customer_booking_changes_test.dart`,
  `docs/IMPLEMENTATION_STATUS.md`, `docs/STAGING.md`, and
  `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`.
- Verification: focused widget/controller suites **10/10 passed**; targeted
  analyzer clean. No Supabase migration, Staging business row, payment,
  campaign, or production change occurred.
- Loyalty booking pricing/quote, visit reservation and cancellation release,
  refund reversal/offset, and owner review logic were found already present in
  the canonical migrations. Reception-profile redemption remains intentionally
  unavailable behind existing server fences: offline independent customer
  financial assent/owner role-separation and tax/service policy approval are
  not all established. No gate was lifted. Acceptance steps for owner branch
  switching and customer restart/retry are in the integrated QA plan.

## 2026-11-25 — checkout concurrency reconciliation follow-on

- Corrected `CashierCheckoutPanel` installment receipt validation for concurrent
  collections. It formerly compared the immutable server receipt's remaining
  balance with the stale screen balance and could strand a successfully committed
  payment as uncertain. It now checks the exact invoice/request/method/amount,
  finite nonnegative previous/collected/remaining values, the EGP arithmetic
  against the payable total, settlement markers, and cash change; on success it
  reloads the server invoice. The server remains the only writer/authority.
- Files: `lib/cashier_checkout.dart`, `test/cashier_checkout_test.dart`, plus
  status, staging and acceptance notes. Local test adds a synthetic earlier
  concurrent collection, no actual payment.
- Verification: cashier UI **25/25**; customer booking and owner reward-review
  **11/11**; loyalty quote/issuer/policy **28/28**; PGlite migration/integration
  replay **113/113**; targeted analyzer and whitespace check clean. No Supabase
  Staging transaction, production access, real card, campaign or release.
- Remaining acceptance: repeat the two-cashier concurrent installment scenario
  on isolated QA with test-only cash and verify the owner report/shift after
  final settlement. No module percentage changed for local evidence alone.

## 2026-11-25 — latest bounded implementation checkpoint

- Reward quoting, reservation, consumption/release, refund effects and owner
  review were already present in the canonical server workflows. This increment
  added branch/session isolation to the owner review UI, immutable per-account
  and per-booking recovery for customer cancellation/rescheduling, and safe
  reconciliation of a valid cashier installment receipt after a concurrent
  collection. Reward redemption and reception-profile spend gates remain closed.
- Targeted evidence: customer booking plus owner reward-review **11/11**;
  cashier checkout **25/25**; local synthetic PGlite integration **113/113**;
  targeted analysis and whitespace checks clean. No hosted Staging transaction
  or production operation was made.
- Coverage remains POS **76%**, bookings **75%**, loyalty **66%**, HR/payroll
  **69%**, and multi-branch **76%**. Operational acceptance has no complete
  denominator; do not report a launch-readiness pass rate. Planning remains
  **110–252 hours** overall (**67–153** engineering/integration preparation;
  **43–99** authenticated/provider/device acceptance).
- Next acceptance set is consolidated in `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`:
  owner/customer reward and branch review, customer booking retry, two-cashier
  concurrency, populated payroll/cross-branch checks, and physical printer and
  mobile-device tests. Do not use live payment providers or production data.

## 2026-11-25 — backup/restore reporting correction

- `tools/local_backup.py` now emits explicit fields for database restore,
  archived-object checksum integrity, Storage metadata/database matching, and
  independent Storage-service readback. The broader complete-restore flag stays
  false without the independent service readback; the owner health panel does
  not infer health from archive integrity alone.
- Pure Python evidence tests **3/3** and Python compilation passed. Docker is
  unavailable here, so the service-level restore could not run. No backup,
  Staging data, production configuration, or scheduled task changed.
- Remaining: execute the drill against an isolated local DB plus independent
  Storage service, then decide schedule/retention/failure-alert behavior under
  an owner-approved backup policy. No paid provider was introduced.

## 2026-11-25 — financial transaction review and cash-flow forecast checkpoint

- Implemented local-QA financial review cases for discounts, recorded refunds, audited invoice cancellations, till differences, explicitly logged duplicate/denied actions, catalog price changes, loyalty movements, and commission ledger discrepancies. The feature is owner-only and branch/date bounded; results are review indicators, not proof. Owner decisions are audited, append-only in history, and protected by an idempotent request ID.
- Added the bilingual owner finance panel with transaction/event reference, employee, branch, time, amount, localized review reason, severity, and outcome recording. The owner assistant reports aggregate case counts only and points to Finance for individual cases.
- Tests: local synthetic database integration **114/114**; Flutter owner-finance and assistant **35/35**; Deno assistant **26/26**. Deno's synthetic 12-week test exercised revenue, cash collections, partial till flow and confirmed-profit gating; insufficient evidence remains unavailable rather than estimated. No hosted Staging migration, production query, live payment or deployment.
- Exact idempotent full-cash, terminal-attestation, installment-payment and refund replays are now audited without creating another payment/refund. Other denied-action detection requires an originating audit event; a failed RPC transaction cannot persist its own denial record before rollback. Cancellation and price-change detection depends on existing audit coverage. Card refund success is still determined only by provider confirmation. Cash/till projections are partial, not bank liquidity or full cash flow, and any operational forecast needs adequate complete real records.
- Next: review/apply the migration to isolated hosted Staging only, then test the owner flow using an authenticated QA owner and branch scope. Keep production unchanged.

## 2026-11-25 — isolated Staging review, comprehensive forecast, document clock and backup scheduler

- Applied the previously reviewed financial-review migration to isolated QA as
  hosted migration `20261125145647`; applied the comprehensive cash-flow
  migration as `20261125153335`. Readback confirms all three private review/
  balance tables have RLS on and no direct SELECT to `anon`, `authenticated`, or
  `service_role`. Public RPC wrappers deny `anon` and `service_role`; the
  authenticated path still enters owner/branch checks in the private functions.
  Existing broad security-advisor notices remain mostly baseline private-schema
  RLS-without-policy notices; the new tables intentionally have no direct policy
  or grants.
- Updated QA `owner-evidence-advisor` to v26 with the 7/30/90-day forecast topic
  and guarded cash/bank attested-balance facts. Deployed the date-corrected
  `dispatch-document-expiry-alerts` as QA v1; it uses the active default
  branch's configured timezone for date-only expiry deadlines. An unauthenticated
  QA probe returned 401 before database/FCM access. No alert was claimed or
  sent, and no Firebase secret was added.
- Added an OS-scheduler entry point for local encrypted backups plus a disabled
  example config and macOS LaunchAgent template. It accepts only local
  `127.0.0.1` Supabase, requires the local Unix-socket Docker context, stores
  state with mode 0600, writes no credentials to the report, checks archives
  created by this backup tool for retention review, and never deletes them.
  It is not installed or active. Docker is absent here; no backup, restore,
  remote data write, or recurring job was run.
- Local evidence: synthetic PGlite integration **115/115**; Deno statistics,
  free-assistant, advisor-policy and document-dispatch suites **59/59**;
  cash-flow panel **4/4**; Python backup/scheduler evidence **6/6**; targeted
  Flutter analysis, Deno type-check, plist lint and whitespace checks passed.
  No QA sale, payment, expense, payroll, review decision, or owner-attested
  balance was written.
- The forecast remains intentionally partial. Revenue/collections are shown
  separately; only cash collections affect projected liquidity; card settlement,
  payroll/commission timing, supplier payment terms, and legacy expense status
  remain unknown and displayed separately. With fewer than 8 active weeks/40
  payment events, no fresh owner-attested cash/bank snapshot, or missing
  categories, the related projection/alert is withheld or marked partial. A
  positive result is not called surplus; a deficit is a review warning.
- Working estimates for the touched scopes only: fraud-review code **85%**,
  cash-flow forecast code **85%**, document-expiry notices **90%**, local backup
  scheduler **70%**. Their authenticated/device/recurring-operation acceptance
  remains incomplete. Overall remaining estimate moves conservatively from
  **110–252 h** to **106–248 h**, with **63–149 h** engineering/integration
  preparation and **43–99 h** owner/provider/device acceptance. These are
  planning estimates, not measured durations.
- Next: obtain a normal QA owner session to validate the branch-filtered review
  queue and record one review decision; owner must enter real QA cash/bank
  opening balances before a liquidity figure can appear. Run expiry push only
  after approved QA Firebase credentials and an owner device exist. Backup
  scheduling remains inactive until the local Docker stack and secure local
  key/config paths are available. Production remains untouched.

## Latest continuation — security triage and emergency reception replay — 2026-11-25

- Security Advisor was re-read on isolated QA. Read-only ACL/catalog queries
  confirmed 300 RLS/no-policy notices correspond to 290 private and 10 public
  tables, with no effective table privileges for `anon` or `authenticated`
  and no effective `service_role` privileges on private tables. There are 48 public
  `SECURITY DEFINER` routines; all have fixed `search_path`, 28 are callable by
  authenticated users and none by `anon`. The authenticated wrappers were
  reviewed by intended owner/customer/cashier/staff authorization path; no
  blanket grants or policies were changed. QA leaked-password protection is
  still disabled and must be enabled by the authorized QA owner before launch.
- Implemented sequential emergency-reception draft sync: frozen ID/payload,
  durable pre-dispatch fence, authoritative receipt check, oldest-first replay,
  stop-on-uncertainty/conflict and preservation for manual review. This is not
  offline POS payment or invoice issuance.
- Recruitment remains safer-but-unscanned: optional PDFs stay private in
  quarantine, validated for framing/size/digest, never previewed or processed;
  candidate approval creates an inactive employee without permissions, and
  activation remains distinct. No malware scanner is configured.
- Verification: emergency-reception/recruitment Flutter suites **18/18**;
  recruitment CV Edge contract **5/5**; targeted analysis and diff check clean.
  No QA business row, payment, identity, notification or production setting was
  changed.
- The offline reception submodule is assessed at **90% programming readiness**.
  Overall planning remains **106–248 hours** (**63–149** engineering/integration
  and **43–99** acceptance); this bounded work does not close live QA/device
  acceptance. See `docs/STAGING.md`, `docs/IMPLEMENTATION_STATUS.md`, and
  `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md` for evidence and acceptance steps.
- Follow-up verification: hosted migration list returned both versions and the
  deployed functions list returned `owner-evidence-advisor` v26 and
  `dispatch-document-expiry-alerts` v1. Read-only ACL queries confirmed RLS on
  all three private tables, no direct SELECT for application roles, and
  authenticated-only execution of the new public RPC wrappers (owner checks
  remain server-side). The current project-level security advisor still reports
  legacy RLS-without-policy and authenticated `SECURITY DEFINER` notices, plus
  leaked-password protection disabled; these require scoped follow-up and were
  not changed with a blanket policy edit. Final local reruns: PGlite **115/115**,
  Deno **59/59** (with the test-required env permission), cash-flow Flutter
  **4/4**, local backup checks **6/6**, analyzer and diff checks clean.

## Latest continuation — queue health and recruitment audit bridge — 2026-11-25

- Added a read-only owner queue-health RPC and bilingual System Health panel for
  customer push, receipt printing, document expiry and campaign queue records.
  Only aggregate counts/timestamps are shown; no identifiers or provider error
  text. Auth login failures remain explicitly “not checked” because managed
  Supabase Auth logs are not connected.
- Added an audit trigger for owner recruitment review, employee preparation and
  activation. Hosted QA migrations: `20261125162302` and `20261125162921`.
  ACL readback shows authenticated-only queue RPC access, fixed search paths,
  and no `anon`/`service_role` execution. QA has no recruitment events or audit
  rows; no owner decision, candidate, financial record, or production change
  was created.
- Local evidence: PGlite **117/117**, health-panel tests **7/7**, CV contract
  **5/5**, offline/recruitment Flutter suites **18/18**, targeted analysis and
  diff check clean. The synthetic DB flow confirmed verified-account matching,
  branch and EGP employment linkage, inactive/no-permission preparation,
  separate activation, owner audit, and employee/anon denial of queue health.
- New scoped readiness: health/queue monitoring **75%**, recruitment transitions
  and audit **85%**, offline reception sync **90%**. Estimate is **101–244 hours**
  total (**58–145** engineering/integration, **43–99** acceptance). Remaining
  gates: QA Auth breached-password protection and managed Auth-log visibility,
  owner-session acceptance with synthetic queue records and recruitment
  identity, offline/reconnect device acceptance, plus prior hardware/provider
  acceptance. No campaign, payment, alert, release or production operation
  occurred.

## 2026-11-25 — Itemized owner sales report

- Added `supabase/migrations/20261125170635_owner_report_itemized_sales_mix.sql`
  and applied it only to isolated QA project `aspijgoujajgyfgvdcav` (hosted
  migration version `20261125172005`). The read-only QA catalog check confirms
  the fixed search path, invoker wrapper, authenticated execution and `anon`
  denial.
- The owner report now separates real cashier quote lines from legacy order
  lines and carries the detail through the bilingual UI, PDF and Excel. It
  subtracts line-linked refunds/credits where a source ledger exists, and
  leaves legacy invoice discount allocations unknown instead of inventing a
  split. No Staging business data was written; no production action occurred.
- Evidence: database synthetic integration **119/119**; targeted Flutter
  report/export tests **40 passed, 1 skipped**; targeted analyzer, formatting
  and `git diff --check` clean. Skip is the optional standalone artifact test.
- Programming for this report slice is complete; the entire report module is
  not. Overall estimate changes from 99–242 to **97–238 hours**, with
  engineering/integration **54–139 hours** and acceptance unchanged at
  **43–99 hours**. This deducts an estimated 2–4 hours only for this bounded
  feature. Next: perform the normal owner-authenticated QA visual/read-after-write
  review in `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`, then proceed to the next
  genuine unfinished module. Do not impersonate an owner or create QA sales.

### Full-refund visibility correction — 2026-11-25

- Fixed a report edge case found after QA application: fully refunded cashier
  invoices had been omitted from item rows. The new forward-only migration
  `20261125172649_owner_itemized_full_refund_visibility.sql` is applied on QA
  as hosted version `20261125173207`. Readback verifies the fixed paths and
  authenticated-only invoker wrapper; anon remains denied.
- Full-refund lines now retain sold/returned unit counts; invoice-level refund
  money and net value remain explicitly unallocated by item. Synthetic DB
  integration is 119/119; report/export Flutter tests are 40 passed, 1 skipped;
  analyzer and diff check are clean. No QA business data or production records
  changed. Owner-session review remains in the QA acceptance plan.

## 2026-11-25 — Customer reception-link workflow entry

- Exposed the existing secure reception receipt-claim workflow from the
  customer account screen with a bilingual, explicit owner-review boundary.
  Phone-only matching, direct account linking, history access and reward access
  are not granted by opening or submitting the request.
- Verification: `test/offline_customer_claim_test.dart` **12/12**;
  `node test/database/integration.mjs` **119/119**; targeted Flutter analysis
  and `git diff --check` clean. No schema change or QA business row was made.
- Customer-app software estimate moves **64%→65%**. Remaining project estimate
  moves to **96–236 hours** (**53–137** engineering/integration and **43–99**
  acceptance). The code change accounts for an estimated 1–2 engineering hours
  only. Normal QA customer submission plus owner review and any separate wallet
  read-consent acceptance remain pending.

## Latest continuation — cashier-to-customer loyalty refresh

Customer loyalty hints now refresh both the offers/legacy-balance view and the
canonical reward wallet. The reward wallet clears on sign-out/account switch and
rejects stale reads from a prior customer. Focused customer hint/scope/reward
tests passed **16/16** and targeted analysis/diff checks were clean. This is
local-code evidence; cashier-to-customer-to-owner read-after-write acceptance
with authenticated synthetic QA accounts remains outstanding. No QA business
rows or production data changed. See `docs/IMPLEMENTATION_STATUS.md` and
`docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md` for the full checkpoint and acceptance
steps.

## Latest continuation — customer booking slot response fence

Booking slot responses are discarded unless the signed-in customer, branch,
service and branch-local date still match both before showing the picker and
after it closes. Focused booking UI, change, clock and retry tests passed
**27/27**; analysis and diff checks are clean. No QA booking was created.
Authenticated capacity contention and cross-role visibility remain in the
acceptance plan. Updated estimates: customer app **67%**, booking flow **76%**;
remaining **94–232 h** (**51–133** engineering/integration; **43–99**
acceptance). Details are in `docs/IMPLEMENTATION_STATUS.md` and
`docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`.

## Latest continuation — owner cash-variance review thresholds

The owner can now set branch-specific cash-difference review and high-severity
limits in the bilingual finance panel, with a required reason, immutable
version, audit record and request-level idempotency. Existing defaults remain
EGP 50/200 until an owner saves a branch policy. The detector remains a review
aid and never blocks transactions or proves misconduct. The new migration is
installed only on isolated QA as hosted version `20261125181758`; its private
table has RLS and no direct app-role reads, and the settings table remains
empty. Local synthetic DB coverage passed **119/119**, the owner-finance Flutter
suite passed **15/15**, and targeted analyzer reported no issues. Authenticated
owner save/read and visual Staging acceptance are still pending. Estimated
remaining scope is **92–229 h** (**49–130 engineering/integration; 43–99
acceptance**). See `docs/STAGING.md`, `docs/IMPLEMENTATION_STATUS.md`, and
`docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`. Production was not modified.

## Latest continuation — owner employee evidence (2026-11-25)

Owner insights now include bilingual, default-branch employee service evidence:
assigned completed bookings and voluntary review counts, with averages
suppressed below three reviews and no customer details. It is explicitly not a
productivity score or proof of individual responsibility. QA migration
`20261125183710` is installed; catalog ACL/security readback is clean. Local DB
integration passed **120/120**, owner-insights UI tests **4/4**, targeted
analysis and diff check are clean. A normal owner-session read against populated
QA data remains pending. No production operation or hosted business write
occurred. Remaining effort is estimated at **90–227 h** total (**47–128 h**
engineering/integration; **43–99 h** acceptance), superseding the previous
checkpoint. Next coding priority: continue with a separate, non-duplicate gap in
the customer/marketing/printing modules; do not revisit cash variance absent a
material bug.

## Latest continuation — customer cart survives restart (2026-11-26)

The product cart is now persisted locally per authenticated customer so a
customer can leave and reopen the app without losing a pre-checkout basket. The
saved record contains catalog item UUIDs and integer quantities only. Prices,
addresses, coupons, customer details and order payloads are not written to this
record. On first sign-in, a guest basket merges only into the account signing
in. Durable server checkout recovery takes precedence over local state; an open
server draft or completed order replaces the basket, and confirmed completion
clears the local copy. Catalog refresh removes unavailable products and asks the
customer to review the basket.

Verification: customer-focused Flutter suite **113/113**, including
`test/customer_cart_store_test.dart` **4/4** and
`test/delivery_checkout_uncertainty_test.dart` **14/14**; targeted analyzer and
`git diff --check` clean. No schema change or hosted QA operation was needed; no
QA or production sale/payment was created. Signed-in device restart and
cross-account acceptance remains pending in
`docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`. Customer app software estimate moves
**67%→68%**; remaining project estimate is **88–225 h** (**45–126 h
engineering/integration; 43–99 h acceptance**). Continue with the next
documented customer/marketing/printing gap; do not repeat completed phases.

## Latest continuation — emergency reception foreground replay (2026-11-26)

Emergency reception drafts now reconcile automatically in original order when
the signed-in staff app returns to the foreground after a prior unavailable
probe. Reconciliation still uses the existing authenticated RPC, performs a
fresh probe, retains the exact UUID and frozen payload, and blocks on conflicts
or changed sessions. This does not enable offline sales, invoices, payments,
points or capacity reservations. Widget tests **12/12** and targeted Flutter
analysis passed. No migration, hosted QA write, payment or production change
occurred. QA staff reconnect and native lifecycle acceptance is listed in
`docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`. This feature reduced the estimate to
**82–222 h** (**39–123 h** engineering/integration; **43–99 h** acceptance) at
that checkpoint.

## Latest continuation — customer phone-change retry integrity (2026-11-26)

The customer profile form now reuses its original request UUID when a
phone-change RPC response is lost or a later profile write fails, so the
existing owner-review request remains idempotent during retries in that open
form. A different requested number receives a different UUID. The real phone,
visits, and points remain unchanged pending owner review; confirmed email is
not treated as proof of ownership of the new phone. Local customer-profile
tests passed **5/5**, targeted analysis and diff check are clean. No QA request,
production change, or migration was made. Authenticated QA readback remains in
the acceptance plan. Remaining work: **81–220 h** (**38–121 h**
engineering/integration; **43–99 h** acceptance).

## Latest continuation — campaign creation retry integrity (2026-11-26)

The owner campaign editor now reuses the campaign UUID after an uncertain
create response and blocks content edits until the unresolved saved row is
reviewed. The Supabase gateway accepts a primary-key retry only when the
existing owner-visible campaign exactly matches the original create fields; it
never updates on that path. Campaign tests passed **15/15**, analysis and diff
checks are clean. No Staging campaign was written and no provider or dispatcher
was called. Remaining work: **80–218 h** (**37–119 h** engineering/integration;
**43–99 h** acceptance).

## Latest continuation — customer phone-change status recovery (2026-11-26)

The account screen recovers the customer's latest phone-change request state
from an authenticated self-only RPC and offers a refresh button. The response
includes status, timestamps and only the requested number's final four digits;
it contains no full phone, owner note, email or audit details. The server checks
`auth.uid()` against the customer table and keeps the public wrapper invoker-
scoped. QA migrations `20261126053545` and `20261126053941` are applied to
`sabiha-hub-qa`; ACL readback denies anon and the security-advisor totals remain
unchanged. No QA request or business row was created. Local widget tests **2/2**,
profile tests **5/5**, DB integration **121/121**, analyzer and diff check pass.
Authenticated customer + owner read/reject acceptance is still pending.

Customer app readiness moves **68%→69%**. From the latest **80–218 h** estimate,
remaining work is **79–216 h** (**36–117 h** engineering/integration; **43–99 h**
acceptance). No acceptance hours were removed. Production was not accessed.

## 2026-11-26 — Existing customer booking in cashier

- Implemented an explicit branch-scoped cashier booking queue and service-start
  action that reuse the app's original booking, service order and `BOOKING-*`
  invoice. The cashier can see assigned staff names with the customer/car/service
  binding. Employees need both owner-granted cashier and booking-management
  permissions; Manager role alone is insufficient.
- Added cash-only settlement for the original positive active invoice, bound to
  a same-branch open shift. Server checks lock/re-read current booking and
  invoice state, exact expected total, existing sale state and branch. It stores
  tender/change in the payment ledger and idempotently returns the same payment
  for the same request. The UI never creates a second booking or invoice here.
- Files: `lib/service_work.dart`, `lib/cashier_invoice_draft.dart`,
  `supabase/migrations/20261126103000_cashier_existing_booking_work_queue.sql`,
  `test/cashier_invoice_draft_test.dart`, and
  `test/database/integration.mjs`.
- Verification: **123/123** local PGlite scenarios, **39/39** focused Flutter
  tests, targeted analyzer clean, `git diff --check` clean. Tests use synthetic
  fixtures only. Applied only to isolated QA `sabiha-hub-qa`
  (`aspijgoujajgyfgvdcav`) as `20261126071402`; readback confirms fixed
  `search_path`, anon denial and function guards. No QA business rows or
  payments were created and production was not changed. Authenticated
  cashier/customer/owner acceptance remains pending.
- Remaining within this path: atomic adoption into the cashier quote and
  posting pipeline for add-on services, authorized discount/PIN, rewards,
  partial/mixed/card tender, stock consumption, commissions, and loyalty earn or
  reversal. This adapter rejects reward-snapshot invoices; only confirmed
  bookings appear. Hosted QA, cashier/customer/owner cross-view and receipt
  acceptance remain in `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`.
- Planning baseline: POS **77%**, bookings **76%** code readiness. Estimate is
  **31–111 engineering/integration hours** plus **43–99 acceptance hours**
  (**74–210 total**). Other units unchanged. These are rough estimates and do
  not indicate launch readiness.

## 2026-11-26 — Existing booking installment collection and material deduction

- Extended the original-booking cashier queue with collected and remaining
  amounts. Cashier installments now post on the existing `BOOKING-*` invoice,
  retain its original face amount/order/booking, record each tender and change
  separately, and create exactly one sale event only on final net settlement.
  Exact retries return the same result; changed retries, over-collection,
  one-shot settlement after a partial part, wrong shift/branch, unauthorized
  employees, and reward-snapshot invoices fail closed. A prior collection
  return is netted when determining the due balance. Queue/read model and UI
  show remaining balance, and the receipt action remains tied to the same order.
- Service completion of an original app booking consumes only that branch's
  owner-configured service-material recipe, once under the durable service-work
  command. Opening stock with no receipt cost history is explicitly unknown,
  not silently treated as zero cost/profit.
- Files changed in this slice: `lib/service_work.dart`,
  `test/cashier_invoice_draft_test.dart`, `test/database/integration.mjs`,
  `supabase/migrations/20261126130000_customer_booking_service_material_consumption.sql`,
  `supabase/migrations/20261126140000_customer_booking_installment_collection.sql`,
  and `supabase/migrations/20261126150000_customer_booking_installment_return_balance.sql`.
- Verification: local PGlite replay and integration **127/127**; cashier
  booking UI tests **24/24**; `node --check` passed. Fixtures verify the
  original invoice remains singular, separate 50/100 cash installments settle
  once with correct over-tender/change, net sales increase once in the owner
  report, branch/staff controls remain enforced, and materials issue once. QA
  carries schema only; it has zero installment-part and sale-event rows.
- QA migrations `20261126082409_customer_booking_installment_collection` and
  `20261126082737_customer_booking_installment_return_balance` were applied only
  to `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`). Readback verifies hardened
  authenticated wrapper only, no direct private execution, payment-parts RLS,
  and no written business transactions. Production was not touched.
- Remaining on the original-booking lane: add-on services, discount/PIN quote
  and approval, loyalty redemption/earn/reversal, original-booking collection
  refund, booking commission snapshot, and a safe card-terminal UI. The current
  UI collects cash only; card remains gated by owner/merchant terminal setup.
  Reward snapshots and unresolved tax classification remain fail-closed. No
  full cashier-to-booking launch acceptance has been performed.
- Estimate update for the touched units only: POS **77%→79%**, booking
  integration **76%→78%**. Other percentages are unchanged. Remaining
  development/integration is estimated at **22–106 h**, plus **43–99 h** of
  acceptance (**65–205 h** total), reducing the former engineering range by
  approximately **5–9 h**. Owner/customer/cashier Staging acceptance, card device,
  refund evidence and tax review remain pending.

### 2026-11-26 continuation — booking cash closeout and card UI preparation

- Added the owner-controlled card-readiness field to the QA existing-booking
  queue and a disabled-by-default booking card receipt form. This form accepts
  terminal ID/reference only, never card details, and calls no gateway. QA flag
  remains false. Source migration `20261126160000_existing_booking_card_terminal_readiness`
  was applied to the isolated QA ref as hosted version `20261126084428`; readback found authenticated execute,
  anon denial, zero payment-part rows and zero sale events.
- Cash workflow local integration now includes partial payment through final
  cash payment on the original invoice, drawer reconciliation, shift close and
  owner approval, plus rejection of a later payment after sealing. The receipt
  button is retained on that original invoice. Local evidence: PGlite **127/127**,
  cashier booking widgets **26/26**, targeted analysis clean. No hosted QA
  transaction or real payment was created. Browser inspection found only the
  Supabase QA dashboard; no authenticated cashier app session was available.
- POS programming progress **80%**, booking integration **79%**; remaining
  development/integration estimate **20–104 h** and acceptance **43–99 h**
  (**63–203 h total**). Other modules unchanged.
- Still blocked as development, not acceptance: add services, apply invoice-bound
  discount/PIN, redeem rewards on the legacy booking invoice, and freeze/pay the
  worker commission. Legacy app bookings lack an owner-reviewed tax snapshot;
  current PIN approval and commission snapshots are scoped to different cashier
  invoice paths. Keep invoice repricing, reward redemption and payable
  commissions disabled until those contracts are added. Remaining QA acceptance
  includes owner/cashier/customer sessions, receipt print/device check, and
  terminal configuration/device testing once approved.

### 2026-11-26 continuation — terminal retry classification and final acceptance queue

- Cashier startup no longer treats every `cashier_terminal_context` error as a
  device revocation. Transient errors preserve the terminal session and show a
  retry action; authentication/terminal-context failures enter the existing
  owner-issued one-time re-pair flow. Pair success still goes directly to the
  locked six-digit PIN screen, with identity and permissions resolved by the
  server for the paired branch. No employee picker was introduced.
- Local tests: terminal recovery/pairing **7/7**; analyzer clean. A QA-configured
  release web bundle was built at
  `build/staging_web_cashier_kiosk_pin_empty_qa_20261126` and its embedded project
  reference was checked as `aspijgoujajgyfgvdcav`; no production reference was
  present. The preview remains at `http://127.0.0.1:8900/`.
- Manual owner re-pair and PIN checks are not being requested now; they are
  grouped in `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`. No hosted pairing code,
  employee PIN, business transaction, or production change was made.
- Current estimates remain POS **80%**, booking integration **79%**;
  **20–104 h** engineering/integration plus **43–99 h** acceptance (**63–203 h**
  total). The original-booking add-on/discount-PIN/reward/commission integration
  remains unimplemented until a reviewed tax snapshot and invoice-bound
  authorization/ledger path are available.

### Implementation checkpoint — booking collection returns (2026-11-26)

The status above predates the newest invoice/tax, discount/PIN, commission,
and return migrations. Current state: `20261126220000` is applied to QA only.
An unsettled original `BOOKING-*` invoice can use the guarded partial cash
installment-return path; each return retains the original invoice and reason,
is request-idempotent, and causes an append-only proportional reversal of the
earned booking commission. Owner/payroll views use the net amount, and completed
service material remains consumed. Local PGlite integration is **131/131**.
QA has schema changes only; no QA business transaction or user/PIN session was
used. RLS readback is fail-closed for direct ledger access.

Still to build: adding an additional service line to the existing booking
invoice and carrying it through its own completion/material/commission path;
redeeming monetary loyalty points against that invoice and restoring the points
correctly after cancellation/refund. The original-booking tax quote, discount
approval/PIN, initial completion commission and installment return routes exist
now; real-session QA acceptance remains outstanding. Current estimate: POS
**81%**, booking integration **80%**, employee/payroll **75%**; development and
integration **18–100 h**, acceptance **43–99 h** (combined **61–199 h**).

### Follow-up checkpoint — booking cash return in cashier queue (2026-11-26)

Migration `20261126230000_cashier_booking_return_balances` is applied to QA only.
The booking queue now reports net collected and due amounts after partial cash
returns and exposes the remaining cash-return limit; cashier UI previews the
same-invoice cash return with reason and requires confirmation before recording.
Card return remains disabled without processor proof. Existing server checks
branch/role, cashier shift, PIN/refund permission, exact quote, amount limit and
request idempotency. Existing settlement and terminal flags remain intact.

Local proof: **131/131** PGlite scenarios and **29/29** focused cashier widget
tests; analyzer clean. QA readback confirms migration, ACL and empty reversal
ledger; no QA transaction used. Still to implement: adding service items to the
original booking invoice with independent service/material/commission lifecycle,
and monetary loyalty redemption/restoration on that invoice. Current estimates:
POS **82%**, booking **82%**, employee/payroll **75%**; development/integration
**16–98 h**, acceptance **43–99 h** (total **59–197 h**).

### Latest local checkpoint — booking invoice add-ons, points and return guard

The current code now supports customer-consented service add-ons on the original
`BOOKING-*` invoice, each with its own booking/order/worker service lifecycle,
recipe consumption and commission. Customers can reserve, consent to and apply
loyalty points against the same invoice; the spend commits only on final cash
settlement. Unsettled cancellation releases only unspent holds after exact cash
returns. A full settled cash refund is owner-only and restricted to invoices
where every service is complete; it restores points and reverses base/add-on
commissions once. The generic refund endpoint cannot bypass completion proof.
Settled canceled/unfinished services remain a coding gap, and card refund still
requires processor confirmation.

Latest local evidence: migration replay and PGlite integration **133/133**;
booking widgets **12/12**; focused analyzer clean; `git diff --check` clean. New
migration `20261127003000_booking_points_collection_and_cancellation.sql` is a
development artifact only and is **not applied to QA/Staging or production**.
No hosted business transaction or real payment was performed. Acceptance steps
are in `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`. Touched-unit code estimates:
POS 84%, bookings 87%, loyalty 75%, booking commissions 80%; rough remaining
project estimate 13–94 engineering/integration hours plus 43–99 acceptance
hours. The next code gap is a coordinated owner return for paid service units
canceled before completion, preserving physical-clearance and refund proofs.

### 2026-11-27 — per-service return and QA status

This checkpoint supersedes the immediately preceding return notes. QA-only
migrations `20261127025158_customer_booking_service_returns` and
`20261127025538_service_return_reader_security_boundary` are applied to
`sabiha-hub-qa` (`aspijgoujajgyfgvdcav`). Local PGlite remains **133/133**.
The synthetic case now verifies separate returns of a canceled unfinished
service and a completed service on one original multi-service cash invoice,
line-specific tax, points restoration and commission reversal, single-sale
integrity, final invoice status, and idempotent replay after that status change.

The UI does not yet expose per-service return/review actions; this is the next
code task. Hosted authenticated cashier/owner acceptance, shift close/report
reconciliation and receipt inspection remain in the consolidated acceptance
plan. Card refunds are disabled pending provider confirmation. No QA business
row, real payment, PIN, or production setting was touched. The return reader is
public invoker-only with a checked private definer implementation; QA security
advisory count is back to 34 other authenticated public-definer warnings.
Working touched-unit readiness: POS 85%, booking 90%, loyalty 77%, commissions
82%. Current rough project estimates: 10–90 h software/integration plus 43–99 h
acceptance (53–189 h combined). The migration source file for reader hardening
is aligned to hosted version `20261127025538`.

### Latest checkpoint — service return history, invoice PDF and authorization audit

### Follow-up — owner coupon branch selector (2026-11-27)

Implemented a branch selector in the owner coupon screen. Initial load chooses
the default branch; changing branches clears stale rows and reloads the
selected branch's service catalogue and coupon list. Creation/edit remains
bound to that branch and existing owner RLS remains the server-side guard.
No migration or QA write was needed. `flutter test test/owner_coupons_test.dart`
passed **4/4** and focused `flutter analyze` passed. This is local source only,
not hosted QA evidence; campaign delivery and offer audience branch acceptance
remain open. No project-wide estimate was reduced for this bounded change.

The cashier service-return dialog, owner/manager return history, customer
booking/invoice history, and booking invoice PDF now share the canonical return
history. The PDF refreshes the exact invoice history and prints only customer-
safe fields (return number, service/status, amount, recorded tax, points); it
does not print internal reasons, employee identity, commission or inventory
notes. Exact recorded tax is not rounded to two decimals. The customer app and
invoice view likewise hide manager-only audit fields. Owner/manager screens
show the recorded permission basis and physical-clearance evidence.

QA has migrations `20261127033000`, `20261127035000`, and `20261127040000`
applied to `sabiha-hub-qa` only. Their public history API is an invoker,
anon-denied, and authenticated-gated to the private reader; customer output is
redacted, and managers without explicit booking/cancel/refund rights do not get
internal audit details. Local evidence: PGlite **133/133**, targeted cashier,
invoice and customer UI/PDF tests **54/54**, analyzer clean. QA schema/security
readback completed; no authenticated hosted transaction or physical printer
run is claimed. Security Advisor still lists the previously documented 34
authenticated public-definer warnings, 317 private RLS informational findings,
and one leaked-password-protection warning.

Updated touched-unit coding estimates: POS **87%**, bookings **92%**, customer
invoice/return display **76%**, loyalty **77%**, commissions **82%**. The
working project estimate is **9–89 h** engineering/integration plus **43–99 h**
hosted/device acceptance. See `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md` for the
single grouped owner, authorized manager/cashier and customer session run.

Follow-up local regression adds assertions for the intermediate partial-return
state: the owner cash report records the refund immediately, the shift net cash
falls once, and the original collection remains a single sale. PGlite remains
133/133 scenarios; no hosted authenticated business rows were created.


## 2026-11-27 — Customer-store payment intent and invoice history

Implemented a new customer-app integration: saved product checkout now restores
its recorded payment choice without suggesting that a card-terminal selection
was collected, and the customer order detail can fetch payment status from the
authenticated invoice document. Amounts and payment splits are shown only when
the returned values validate; account/session changes or an invoice mismatch
prevent the detail view from using that response.

QA-only migration `20261127110000_customer_store_checkout_payment_summary.sql`
was applied to `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) as hosted version
`20261127071324`. Local checks passed: focused Flutter tests **10/10**, focused
analyzer clean, PGlite migrations/integration **138/138**, and `git diff --check`.
No production change, real payment, card-provider activation, campaign dispatch,
or official release occurred. Live customer order/receipt review remains in
`docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`; the whole customer-app percentage and
broad remaining-hours range were not recalculated from this bounded subflow.

## 2026-11-27 — PDF fonts and local Deno validation

The PDF font warning fix is local source only: embedded licensed Roboto covers
Latin text, Arabic-capable fonts remain in use for Arabic, vector-only SVG QR
art avoids Courier, and mixed Arabic/Latin shift labels have a fallback. The
QA Android/iOS archives under `outputs/internal-qa-2026-11-27/` were preserved
without rebuild; they predate this source change. Rebuild the internal archives
after the remaining coding work is complete.

Deno 2.9.8 was installed under `/tmp/sabiha-deno` for this session only. The
isolated contracts, marketing/expiry, free assistant, statistics, document,
recruitment and sandbox-guard tests passed **89/89** with mocked HTTP and
synthetic fixtures. The local assistant, HR/payroll, marketing, recruitment
and PDF export Flutter suites also passed **125/125** (two optional PDF artifact
tests were skipped because no external destination was configured).
`free_only_ai_test.ts` was updated to send the now-required branch-scoped
request and match its scoped evidence RPC. No hosted Staging mutation or
production/provider action occurred. Targeted PDF tests passed **43** with 2
environment-dependent tests skipped, analyzer clean, and no font warnings in
captured output. Project estimates remain **9–89 h** engineering/integration
plus **43–99 h** acceptance; this bounded fix does not warrant a project-wide
percentage change.

## 2026-11-27 — Owner-controlled offline customer history access

- Implemented the missing owner control for making previously reviewed
  reception history available as a read-only customer feature. The server
  requires an active owner, expected version, 10–500 character reason and
  explicit acknowledgement; stable request IDs make retries idempotent and
  reject changed payloads. The private change ledger is immutable and each
  decision is recorded in the existing owner audit log.
- Added the bilingual v2 account-link notice. Exact v1 consent remains
  supported for previously prepared requests. Email confirmation is described
  as account identity only, not proof of phone or reception-profile ownership.
  Customer history and points history remain separate explicit consents, and
  a read grant never enables redemption.
- QA migration 20261127181158_owner_offline_history_runtime_controls is
  installed on sabiha-hub-qa only. The switch remains false at version 1;
  change events, claim requests and trusted links are all zero. No authenticated
  QA owner/customer action or operating data was used.
- Local verification: PGlite 146/146, focused customer-link/history/points
  Flutter tests 45/45, Dart analysis clean and git diff --check clean. This is
  a completed bounded coding slice, not a whole customer-app completion claim.
- Security Advisor reports 323 private RLS/no-policy informational findings,
  23 authenticated public SECURITY DEFINER warnings and one leaked-password
  protection warning. The count increase is the deliberately closed private
  history-change ledger; there is no new public-definer warning.
- Remaining acceptance: normal owner authentication, owner enable/disable with
  audit, approved customer claim and separate visit/points consent, revocation
  and no-redemption confirmation. Do not enable the switch before the owner
  acceptance.
- Backup/restore remains incomplete at the independent Storage-service
  readback boundary. The local tool now has a distinct loopback-only,
  non-overwriting Storage upload/readback path with archive prevalidation and
  final object-name/hash checks. Its mocked tests passed; Docker is unavailable
  so no real local target was run. Exact source owner/custom metadata parity
  and single-stack integrated recovery remain a **2–5 h provisional coding
  gap**, with **1–2 h** acceptance after an isolated local Storage stack exists.
  See docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md. No production or hosted backup
  action occurred.

## New code checkpoint — local backup Storage byte restore — 2026-11-27

- `tools/local_backup.py` now supports an optional second local Storage stack
  status file, only when `--restore-test` is selected. Both source and target
  must use direct loopback HTTP endpoints; the target status key must be
  private and distinct. Target buckets must be empty before writes. Restore
  validates all archived object references, lengths and SHA-256 values first,
  recreates bucket settings, uploads without upsert, reads each object back,
  and compares bucket settings plus object names/size/MIME/byte hashes. The
  archive fingerprints all source `storage.buckets` and `storage.objects` rows;
  a source change during object capture aborts publication, and the isolated
  restored database must match that fingerprint. A failed run leaves its local
  target evidence intact and never deletes/replaces data.
- `complete_storage_restore_verified` now stays false unless exact Storage
  object metadata parity is separately proven. This implementation verifies
  exact bucket/object DB rows in the restored database, and bucket settings,
  object names/size/MIME and bytes through the separate Storage service. It
  does not claim matching target object IDs, owner/custom metadata, or a
  runnable DB+Storage restoration in one target stack.
- Tests: local backup evidence **4/4**, scheduler **3/3**, Storage restore
  **8/8** mocked scenarios; Python compile and `git diff --check` clean. The
  earlier customer-link/history/points suite remains **45/45** Flutter and
  **146/146** local PGlite scenarios. No Docker service run, QA mutation,
  production change, campaign, payment or deployment occurred.
- Remaining estimate for exact Storage metadata/integrated recovery: **2–5 h
  coding** after the target stack layout is confirmed, then **1–2 h local
  acceptance**. The rest of the broad modules listed in the current status
  table remain only partially audited; these bounded changes do not imply full
  unit completion or justify a project-wide percentage increase.
- Whole customer-app percentage and project-wide hours were not reduced from
  this bounded slice. The old 76% customer invoice/return-display measure is a
  partial subscore only; full-module source audit and remaining-hours estimate
  still need separate evidence.
# 2026-11-28 — cashier installment authorization audit

Local code review found that the latest original-booking installment refund
and shift lookup paths still treated the `manager` role as blanket permission.
They now require the separate `refunds` and `shift_close` grants, respectively;
PIN-required branches read those grants only from the active signed PIN session.
The cross-shift permission is rechecked before idempotent replay and before the
locked write. Synthetic PGlite integration passes **151/151**, including
permission grant/revocation behavior. This is local-only and is not applied to
QA or production. Add manager/no-permission, refunds-only, shift-close,
owner and PIN-required cases to the existing final acceptance session.
No project-wide completion or time estimate changed from this bounded fix.

## 2026-11-28 — customer-session isolation source audit

Continued the route-to-database trace through customer login, profile, vehicle
management, booking slot selection, and store checkout recovery. Session-bound
guards now fail closed for stale profile reads/writes/status, delayed vehicle
listing, and guest-cart merge completion after an account switch. Vehicle
mutations use the customer ID captured by the verified session. Customer login
also checks that the session is still the one that was checked for staff/
customer status before it routes or signs out.

Evidence: focused customer profile/session, booking, cart, and checkout tests
**52/52**, analyzer clean, and `git diff --check` clean. No hosted QA or
production account, order, or financial data was touched. The account-switch
device check was added to the final acceptance plan. Signup/verification and
the whole customer account module remain unaudited; no project-wide completion
percentage or hour estimate is claimed.

## 2026-11-28 — product refund authorization and checkout controls

- Continued the code audit from the installment findings and found that the
  newer product-fulfillment refund path still treated manager rank as a refund
  grant. The low-level `record_shift_payment` refund event had the same gap.
  Cross-shift cash movements and shift closure were also available to managers
  with financial-report access alone; checkout metadata could expose controls
  more broadly than their command handlers allowed.
- Updated migration `20261128032704_cashier_installment_explicit_action_permissions.sql`
  to require explicit branch-scoped `refunds`, `shift_close` and `cancel`
  capabilities in those execution and display paths. Financial reports remain
  read-only; cross-cashier movement and close require `shift_close`. PIN
  branches still use active signed PIN claims. Refund permission is checked
  before idempotent replay, so revocation blocks reuse. No hosted migration was
  applied.
- Added synthetic manager tests for finance-only movement/close denial,
  separate grants, direct refund-RPC denial, full-collection prerequisites,
  exact refund/restock retry and denial after permission revocation. PGlite
  migration replay and database integration pass **151/151**.
  `git diff --check` is clean.
- Manual QA role/PIN and screen visibility checks are in
  `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`. No production, live QA, money,
  campaign or deployment action was performed.

## 2026-11-28 — direct booking cash authorization

The source audit found a direct original-booking cash RPC that lacked the
booking-management check enforced by the queue. A manager could also choose
another cashier's shift without `shift_close`. The queue and direct settlement
now use one branch-scoped booking capability, and another cashier's shift
requires the separate `shift_close` grant. PIN-required branches resolve
booking access from signed worker-session claims rather than the shared Auth
account role. The PIN settings UI offers the action only when the linked staff
profile already has owner-granted cashier and booking-management permissions;
the database validates branch access and the profile grant again. Each PIN
booking-management check also rechecks the current linked profile permissions
and branch membership, so revocation takes effect before the signed PIN
session expires.

Evidence: local synthetic PGlite **151/151** and focused employee/PIN Flutter
tests **16/16**. The new migration has not been applied to hosted QA or
production. Project-wide completion and time estimates remain unchanged.
Owner/manager/cashier/PIN acceptance for this route is listed in the final QA
plan.

## 2026-11-28 — grouped requirements audit register

Created `docs/REQUIREMENTS_CODE_AUDIT_MATRIX.md` as the current evidence-based
register. It contains **27 grouped requirements**: 9 bounded slices with local
code/test evidence, 6 awaiting acceptance or external setup, and 12 not audited
as whole requirements. It explicitly does not assert full project completion
or provide an unsupported aggregate hours estimate. The next source audit is
customer identity/booking/store checkout, followed by the broader POS, shift,
employee and remaining module traces.

This session also closed the UI mismatch for issuing a booking-management PIN:
the owner screen now requires the linked staff profile's membership in the
operational worker's branch, matching the server-side validator. Evidence:
employee-admin tests **17/17**, focused analyzer clean. Product delivery code
was source-checked for branch-bound zones/fees and product-only cart validation;
the existing delivery support tests passed **8/8**. A proposed full widget
test for the settings screen was discarded after its mock HTTP harness hung;
it changed no product code and is not represented as passing evidence.

### PIN booking-management UI branch check — 2026-11-28

The owner PIN screen now also checks that the linked employee profile has
access to the operational worker's branch before enabling the
`booking_management` PIN action. The server already rejected a PIN grant when
branch membership was missing; this closes the misleading enabled-control
case without changing authority or hosted configuration. A regression test
covers an active linked manager with both permissions but no access to the
worker branch.

Evidence: employee-admin Flutter tests **17/17**, focused Flutter analysis
clean, and `git diff --check` clean. QA acceptance now explicitly checks branch
membership removal and immediate server-side revocation; see
`docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`. No QA or production database was
changed.

## 2026-11-28 — employee dashboard session and role revalidation

Continued the source-to-route audit for the employee portal. The direct
`/staff-home` route previously checked the active employee profile only on
entry; changing accounts could leave the prior role/dashboard rendered until
the child dashboard's 45-second data refresh. The guard now reacts to Supabase
Auth changes, verifies that profile lookup still belongs to the same current
session, and refreshes active status/role/capabilities every 45 seconds so
owner-side revocation updates the route without an app update. Account or
capability fingerprint changes also discard nested staff pages and rebuild
from the guarded route.

Verification: staff-session binding and employee dashboard widget tests
**10/10**, focused analyzer and formatting clean, and `git diff --check` clean.
No hosted QA or production account was opened. Add two-employee account switch,
sign-out-on-dashboard, and owner-driven role/capability revocation to final
acceptance. This is one bounded session-isolation fix; the whole employee/HR
unit remains unaudited and project-wide programming hours remain unestimated.

## 2026-11-28 — inactive staff must not enter customer app

The source audit confirmed the Auth trigger provisions a `customers` row for
all Auth identities, including a prepared employee whose staff profile is
intentionally inactive. Customer login and direct customer-route validation
previously checked only for an active staff profile; an inactive staff account
could therefore fall through to the customer UI. Both paths now treat any
staff profile as staff identity and deny customer routing, with local-only
logout on the customer-login path. Customer first-run notification prompting
and push-token registration also fail closed for any staff identity, so a
prepared employee device cannot join the customer notification audience. This does not change backend access policy;
all customer RPC/RLS paths still require a separate full trace.

Verification: customer profile/session, booking, cart, delivery and guard tests
**53/53**, employee route/dashboard tests **10/10**, focused analyzer and
formatting clean, `git diff --check` clean. Final acceptance includes an
inactive prepared employee denial and normal customer login. The requirements
matrix remains at 27 grouped rows: 9 bounded code/test-evidence rows, 6 waiting
on acceptance/external setup and 12 not audited as whole requirements. Two
scoped session/role defects were fixed this turn; the aggregate programming
estimate remains unestimated pending those whole-module audits.

## Final review handoff — 2026-11-28

Latest evidence for the user-requested unified acceptance: isolated QA has 437
applied migrations; the nine local migrations newer than checkpoint
`20261127181158` were applied/read back on QA and none remain pending by name.
PGlite integration/migration suite: 153/153. Deno edge suite: 96/96. Flutter:
1,150 passed, 13 skipped, zero failed. `flutter analyze lib test`: zero errors,
three advisory style/info lints. QA web release, separate Cashier PIN kiosk
web/Android builds, Android debug, iOS simulator and unsigned iOS device
artifacts built locally; none was deployed or submitted. The iOS device app
requires team signing before installation. See
the dated checkpoint in `docs/STAGING.md` and the
ordered owner-led steps in `docs/QA_INTEGRATED_ACCEPTANCE_PLAN.md`.

Owner login was verified and the management dashboard loaded. Next action:
confirm the QA branch, then perform owner-approved terminal pairing after fresh
MFA. The cashier kiosk currently has no approved session; the owner must issue
its one-use code in the authenticated UI and enter it directly on the kiosk
screen, without sharing it in chat. The QA-only cashier simulation showed
EGP 180 before a 10% test discount and EGP 162 after, with VAT explicitly not
collected for the unregistered test establishment; no transaction was posted.
The review remains QA-only; no real payment, campaign, public release, or
production change has occurred.


## Cashier logo/language and receipt review — 2026-11-28

The cashier uses the approved full logo across pairing, PIN and workspace, and
a persistent Arabic/English toggle that switches RTL/LTR without logging out
or discarding the active draft. Safe pairing/PIN errors are localized. The
invoice uses the same logo and active receipt language. Web Release and Android
Release builds succeeded with QA-only defines; the Android Release APK is
unsigned for lack of an owner signing key, while the debug APK is signature-
verified. Cashier/POS tests passed **78/78**, receipt PDFs **6/6**, and local
PGlite **153/153**. Arabic/English 80 mm preview images and artifact checksums
are in `outputs/internal-qa-2026-11-28-cashier-brand-language/`. The local Web
Release pairing screen was visually checked and language toggled to English.

Acceptance still requires owner-authorized QA terminal pairing and valid cashier
PIN for the hosted synthetic sale/shift cycle, human translation review,
checking language persistence after reload/restart, Android device rendering,
physical 58/80 mm output and QR scanning. No printer was used and no QA sale was
posted. No production change, real payment or deployment occurred.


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


## Walk-in and scheduled cashier separation — 2026-11-29

Applied QA migration `cashier_walk_in_sales_no_appointment` and verified the
server function after applying. Direct service sales are a distinct
`walk_in_service` route: the server sets the service timestamp, uses the
`Africa/Cairo` branch zone, and only permits it when the branch owner enables
the fail-closed setting and the cashier has the authorized open branch shift.
Scheduled service purchases still use their chosen appointment and the existing
business-hours/capacity checks. Product sales and collection of an existing
invoice do not require an appointment. The payment modal was not changed.

Added an immutable service-appointment section to newly issued service invoice
snapshots and rendered it in Arabic/English receipts; it is separate from the
invoice issue timestamp. Previously issued snapshots are not rewritten.

Evidence: isolated local PGlite DB/migration integration **155 passed** and
receipt PDF suite **7 passed**; focused analyzer clean. The integration covers
the owner setting off/on, authorization/shift guard, duplicate-safe direct cash
retry, Cairo service time, a scheduled sale while Walk-in is disabled, scheduled
time in the immutable receipt snapshot, and branch-hours denial for an advance
booking.

Read-only QA state: the original EGP 180 draft is still version 7 and remains
unissued, with zero cashier postings, invoices or payment parts. The QA branch
Walk-in option remains disabled; it was not changed. No live QA cash collection
or shift closure was posted. To perform the remaining visual acceptance, the
owner must enable Walk-in service sales for this QA branch if that path should be
tested, use a valid cashier PIN/open shift, then personally confirm the final
cash collection. The local preview accessibility tree currently exposes only
the browser's accessibility-enable control, so no live checkout screen result
was claimed. Production, ETA and public deployment were untouched.


## Read-only reconciliation of QA sale SH-INV-000001 — 2026-11-29

The owner reported seeing the invoice, so I verified it by read-only queries against QA `aspijgoujajgyfgvdcav`. The sale is present: EGP 180.00, active, cash, zero discount, linked to saved draft `8a3155c5-88ab-40d5-b2ce-b3deca384317`. Exactly one posting, one cash payment part, one sale event, and one POS product stock movement exist. Tender/collection are EGP 180.00 with EGP 0.00 change. The one product fell from stock 1 to 0. No duplicate charge or posting exists.

Invoice snapshot stores the scheduled service appointment at 09:00 Cairo on 2026-11-29; issue time was 08:50 Cairo. The booking is still `confirmed` and service work `received`. Consequently, no commission earning rows or visit-loyalty rows exist yet; those are expected only after service start/completion. The linked cashier shift is open (opening float EGP 0) with one EGP 180 cash sale event; its final expected/actual cash remain unset until an owner closes/reconciles the shift. Financial ledgers record the sale, but the owner dashboard has not been visually rechecked in this expired cashier session.

No print job or physical print attempt exists for this payment. `onCashSaleCompleted` resets the cashier form before optional auto-print and opens the invoice screen; `autoPrintCommittedPayment` treats unavailable/disconnected print as non-fatal. The saved QA invoice snapshot and PDF generation behavior are covered by local tests, but download/reprint and new blank ticket were not visually verified: the 8768 browser currently shows the cashier PIN entry screen. The cashier must log in again before those UI checks. No new transaction or shift closure was performed; the reported sale remains the only QA charge checked. Production/ETA were untouched.

Tests during this review: database/migration integration 155/155; focused checkout + receipt PDF 44/44; invoice/PDF/printer 29/29; touched-file analyzer clean. Physical printer and QR scan remain device acceptance items.

Additional local cashier UI regression: `cashier_invoice_draft_test.dart` passed **42/42** after the QA readback. It covers the draft/payment-modal and reopening behavior, but is not evidence of the specific hosted post-payment screen because that browser is at PIN entry.

## QA manager invitation root-cause fix — 2026-12-03

QA Auth logs for the attempted manager invitation showed `unexpected_failure` / HTTP 500 in `staff-admin` at the Auth invitation step. The database cause was SQLSTATE 23505 on `customers_phone_key`: the Auth user trigger tried to create a customer profile for the invited staff identity using a phone already present on a customer. The failed attempt left no Auth account, staff profile, pending invitation, or confirmed email dispatch; this was not an SMTP failure.

QA-only migration `20261203103259_staff_invite_auth_flow_marker.sql` now skips customer auto-provisioning for invitations when either `invited_at` exists or the owner-only staff-admin invitation marker is present. The marker does not grant role or branch access; those remain created by the owner-checked `staff_admin_apply` RPC. The `staff-admin` Edge Function was deployed to QA as version 10 (`verify_jwt=true`) and adds that marker to invitation metadata. Anonymous/authenticated execution of the Auth trigger remains revoked.

Evidence: QA function-definition readback confirms the marker guard and closed execute ACL; the applied migration appears in QA history as version `20261203103259`. Local PGlite migration replay/integration passed **163/163**, including a simulated invitation arriving before `invited_at` while reusing a customer phone; ordinary customer profile creation still works and duplicate customer-phone signup remains rejected. Focused Deno invite-guard tests passed **2/2**, and `deno check` passed. No new manager account or invitation was sent after the repair. End-to-end activation, password setup, sign-in, and branch-permission acceptance still require the intended QA mailbox owner to receive and confirm the invitation; do not resend without checking the account list first. No production or ETA changes.

### Follow-up: fresh QA invite and acceptance-route verification

The previously delivered link belonged to the earlier Auth user removed by the old failure cleanup, so it is stale and must not be reused. After the owner reconfirmed the same recipient and restricted manager scope, the QA invitation was submitted once through `staff-admin` v11 (`verify_jwt=true`). The QA Auth/profile check found exactly one unconfirmed Auth user, one active manager profile, no customer profile, one branch access, and only `booking_management=true`; cashier, cancel, refunds, inventory, VIP, expenses, discounts, financial reports, quality override, manager discount approval, and loyalty approval remain false. The invitation flow marker is `staff_invite`. Do not resend or create a second account.

The dedicated QA page `/staff-invite` returned HTTP 200. Focused local checks passed: invite-flow contract, recovery-flow contract, Deno invitation guard (**3/3**), and Edge Function type-check. Invite and recovery emails are separate templates with bilingual content and two single-use invitation buttons (`{{ .ConfirmationURL }}`), and the Auth redirect allow-list contains the exact staff-invite URL. QA acceptance remains pending until the invite recipient opens the newest message and sets a password; this personal one-time link must not be requested or copied into chat. No production, ETA, payment, or printer changes.

### Manager login and permission acceptance — 2026-12-03

The recipient confirmed the fresh invitation and password setup. A sanitized QA readback now verifies exactly one confirmed Auth identity, one active `manager` profile, no customer profile, one access row for the default Main branch, and only `booking_management=true`; all cashier, financial, discount, inventory, refunds, VIP, and override permissions remain false.

Live UI review found that the manager was sent to the self-service employee dashboard, which exposed assigned product orders but did not expose the specifically granted booking-management screen. Added a manager-only dashboard action that appears only when the fresh self-profile RPC says `booking_management=true`; its callback rechecks role and grant, then opens `StaffOperationsScreen`, which obtains branch-scoped data/permissions from the server. The Flutter dashboard test now verifies the action is absent for a manager without the grant and opens only for a manager with the grant. Focused dashboard suite passed **10/10**; the employee dashboard/admin batch passed **27/27** before this UI addition; `staff-admin` Deno guards passed **3/3**, Edge Function type-check passed, invite/recovery synthetic flow checks passed, and the QA invite route returned HTTP 200.

The first live QA browser at `8769` retained an older service-worker-cached build after local replacement. A fresh isolated QA web release was therefore built with `tools/build_staging_web.sh`'s fail-closed guard, verified to include the QA Supabase host and exclude the production host, and is served locally at `http://127.0.0.1:8774/`. Auth CORS preflight for this loopback origin returned HTTP 200. The new staff login page is left open for the manager to sign in again there; the existing `8769` session was not changed. Next acceptance: verify the manager UI shows and opens booking management, test branch-limited read/update behavior using a QA fixture if available, and confirm direct entry to cashier, finance/reports, discounts, refunds, inventory, and owner settings remains denied. No business data was written; no production/ETA/payment/printer change.

### Follow-up live manager acceptance and branch-permission fix — 2026-12-03

The manager signed in on the rebuilt `8774` QA version. A page reload retained the manager session, and the dashboard continued to show only the employee workspace plus the explicitly granted booking/work-management entry. The manager opened the scoped operations screen, saw the QA booking and branch work queue, opened the staff assignment dialog, and saved the existing assignment unchanged. Readback confirms the booking remains `confirmed` with the same single assigned QA worker; no status, invoice, payment, or inventory data changed. The status menu offered only `Confirmed` and `In progress`; it did not offer `Cancelled`, which is not granted.

This acceptance found and fixed a backend permission gap: the prior permissive branch policies could not enforce an AND boundary, while generic manager update policies were broader than the explicit permission record. QA migration `20261203121047_manager_booking_branch_scope.sql` now adds restrictive branch fences for bookings/orders, requires the explicit booking-management permission for manager updates, returns the separate `cancel` capability to the scoped RPC, and adds a server-side guard requiring both booking-management and cancel permission for manager cancellation. The QA manager remains limited to one branch and `booking_management=true`; cancel, cashier, refunds, inventory, VIP, and financial reports are false. `supabase_list_migrations` confirms the QA migration version/name is recorded; do not reapply it.

The QA database test `supabase/tests/staff_operations_scoped_reader.sql` passed after the migration. It asserts manager branch scope, employee assignment scope, owner scope, no contact leakage, customer/anonymous denial, unchanged direct-table ACLs, rejection of a no-op update against an inaccessible branch, and rejection of a manager cancellation without the explicit grant. All fixtures and attempted mutations are within `BEGIN/ROLLBACK`; no persistent business data changed. Flutter tests `employee_dashboard_test.dart`, `employee_admin_test.dart`, and `local_configuration_test.dart` passed (**36 tests**); `flutter analyze` on the touched Dart files reported no issues. The QA release was rebuilt locally and the updated UI was verified live. Direct unauthorized owner pages are still excluded from the manager navigation and backend owner-only data is not returned by the self-service dashboard; broader all-role acceptance remains pending separate account sessions. No production, ETA, live payment, or physical-print action occurred.

### Unified QA acceptance follow-up — 2026-12-03

After the live manager permission acceptance, the remaining safe non-interactive regression suites were run without repeating physical printing or creating real payments: the full Flutter suite passed **1,251 tests with 13 skipped**; local database integration passed **163 scenarios** against disposable PGlite fixtures; Deno Edge Function tests passed **101 tests** with the required environment-read permission; and local backup/restore unit checks passed **22 tests**. `git diff --check` passed. The database scenarios exercise isolated cashier sale/refund, inventory, loyalty, reports/AI evidence, branch fences, and offline flows; those local results are not evidence of live hosted cashier/customer acceptance.

No cashier payment, refund, campaign, printer job, production write, or ETA change was performed in this follow-up. Manager QA acceptance remains verified as described above. Remaining operational acceptance requires the owner/cashier/customer QA sessions to be opened by their account holders: cashier sale and refund/loyalty/stock/shift reconciliation; customer bookings, wallet/rewards and invoice access; owner financial/AI/report screens; and offline reconnect in the live app. Physical printer acceptance is deferred until hardware is available; prior successful Arabic/English QR printing remains recorded and was not repeated. Docker/ClamAV runtime and hosted backup restoration also require the configured local/server services; this session only verified their local automated guards and backup unit tests. Estimated interactive acceptance time: **about 2–4 hours** once QA connectivity and role sessions are available; additional fixes, if discovered, are not included in that estimate. No production, ETA, real-payment, or physical-print action occurred.

### Follow-up operational acceptance and local scanner check — 2026-12-03

Confirmed project identity before testing: hosted `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`) is `ACTIVE_HEALTHY`; production (`cujfeqsuanwxobtupxaz`) is a different project and currently `INACTIVE`. This session performed read-only SQL/log inspection on QA only. In the last 24-hour log window there were zero `PGRST003` matches and zero timeout matches in both PostgREST and PgBouncer logs. The three previously reported QA invoices still each have exactly one sale payment event matching the invoice total: SH-INV-000001 EGP 180, SH-INV-000002 EGP 35, SH-INV-000003 EGP 35. No reprocessing, payment, or printer job was submitted.

QA's isolated POS simulator already contains 13 historical test records (9 `paid_simulated`, 4 `void`), including discount and loyalty/reversal fixtures. Current request keys have no duplicate simulated payments, stock-line events, commissions, or loyalty events. Three older `paid_simulated` records from before the separate tender ledger was introduced have no tender-ledger row; their snapshots are explicitly simulation-only and no matching canonical invoices/payment rows were created. They remain legacy fixtures and were not rewritten. The sandbox redemption API intentionally blocks redemption; live customer-consented redemption must be accepted through the owner/cashier flow, not by forcing the simulator's identity flag. No QA business data was mutated in this follow-up.

Docker 29.10.1 was running. A temporary loopback-only Deno ClamAV bridge using the official `clamav/clamav:stable` image passed actual requests: a synthetic clean PDF returned `clean`, and a valid synthetic PDF with an embedded EICAR test attachment returned `infected` (HTTP 200). Engine/signatures reported ClamAV 1.5.5 / DB 28196. Containers used no network and read-only mounts; the bridge, temporary token, and fixtures were stopped/removed afterward. No hosted QA scanner URL or secrets were configured, so recruitment uploads remain quarantined/unscanned by design.

Attempted a fresh local Supabase stack to perform the integrated Docker restore drill. The free CLI started initialization but stopped when the first checked-in migration (`20261112150028_shared_catalog_loyalty_documents.sql`) referenced `public.business_orders`, which is not created by any earlier migration in this checkout. This confirms the repository lacks a replayable base-schema migration for a fresh local stack; therefore an integrated database-plus-Storage restore was **not** claimed. Existing local backup/restore unit tests remain passing (**22**); the full Docker restore requires a reconciled baseline schema plus distinct local source/target stacks and an available QA backup archive. No hosted project was restored or changed.

The manager acceptance and prior automated results remain as recorded above (Flutter **1,251 passed / 13 skipped**, local DB integration **163 passed**, Deno **101 passed**). Current remaining live tests are cashier/coupon/return/loyalty redemption/shift reconciliation, customer wallet and invoice permissions, owner reports/AI, and offline reconnect, requiring the corresponding owner, cashier, and customer sessions. The replayable migration baseline is an additional code/setup blocker for full-stack restore. Security advisors still report the previously noted 29 `SECURITY DEFINER` warnings and disabled leaked-password protection; this session did not apply blanket privilege/config changes. No production, ETA, real payment, campaign, or physical-print action occurred.
