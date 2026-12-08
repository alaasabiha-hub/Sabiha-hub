# QA final readiness notes — updated 2026-12-08

This note records the final local/QA checks for the current Sabiha Hub work. It
does not authorize a production change, ETA activation, paid service, or public
release.

The report is chronological: dated follow-ups supersede earlier status
statements. The latest five-role session result, security findings, and remaining
acceptance blockers are recorded at the end.

## Supabase QA findings

- The QA-only RLS optimization migration is
  `20261206133908_optimize_auth_rls_initplan.sql`.
- The migration was first replayed in a local Postgres transaction and rolled
  back, then applied to the isolated hosted QA project. It preserves the prior
  row predicates while wrapping row-independent Auth expressions and combining
  equivalent permissive policies.
- After application, Supabase reported no warning-level performance findings:
  the 8 Auth RLS init-plan findings and 14 multiple-permissive-policy findings
  were cleared. Local migration replay and the 164-scenario database
  integration suite both passed.
- As of the 2026-12-06 review, Supabase reported 30 authenticated-callable
  `SECURITY DEFINER` RPCs. The 2026-12-08 recheck below identifies the current
  set of 31.
  Review found all 30 have a pinned `search_path`, none are executable by
  `anon`, and each references authenticated identity or an internal
  authorization helper. They remain callable by `authenticated` because the
  application uses these server-checked RPCs. Do not revoke them as a batch;
  change an individual grant only after reviewing its call sites and role
  contract.
- Leaked-password protection remains disabled. The QA dashboard says this
  setting is available on Pro and above. No paid plan was enabled. This is an
  external plan requirement, not a database-policy defect.

## Verification evidence

- Integration-branch full Flutter run after the vault-test deadline adjustment:
  1,277 passed, 13 skipped, no failures. The first run had 5 failures in the
  encrypted emergency-reception vault tests; the isolated vault suite passed
  11/11 with a five-minute deadline, so the affected test-only deadlines were
  raised and the full suite was rerun. PBKDF2 remains at 600,000 iterations;
  production cryptography was not weakened.
- `flutter analyze lib test --no-pub`: no issues found on this integration
  snapshot.
- Follow-up auth-isolation verification on 2026-12-07: the tab-lease and
  configuration tests passed 16/16, and the vendored GoTrue per-tab broadcast
  key tests passed 2/2. These verify unique storage slots and fail-closed
  cross-tab channel scoping; they do not replace a 60-minute live run with four
  independently authenticated roles.
- Session fallback fix on 2026-12-07: when Web Locks is unavailable or throws,
  a tab now probes a retained per-tab BroadcastChannel before reusing its
  sessionStorage namespace. Duplicate tabs rotate before Auth initialization;
  if neither lock nor channel can be established, the fallback remains
  memory-only and fails closed. Targeted verification passed: 16/16 lease and
  configuration tests, 2/2 GoTrue channel-scope tests, and 1/1 Chrome browser
  test for a cloned live tab. The 60-minute multi-role operational run remains
  unverified because each role session and the cashier PIN must be entered in
  the UI.
- Local database migration/integration suite: 164 scenarios passed.
- Local backup, schedule, and storage-archive tests: 22 passed.
- Integrated restore drill completed against a separate local Supabase Docker
  stack. The encrypted database backup was restored into the empty target;
  12 Storage buckets and 22 objects were read back through the target Storage
  API and verified by content checksum, object identity, owner/custom metadata,
  and metadata digest. The archive tamper check also rejected a modified copy.
  The encrypted archive is
  `~/Documents/SabihaHub-Encrypted-Backups/sabiha-local-20261206T145834Z-faf98c.enc`;
  its 32-byte key is stored separately at
  `~/.config/sabiha-hub/local-backup.key` with mode 0600. The archive contains
  local QA data only. SHA-256:
  `d317fd415b8e108d3a4623547ca5a9d306e788fd2444f1d7a6bb7cb0def5a6fa`.
- Actual QA invoice PDF checks passed in Arabic/English on A4, 58 mm, and 80 mm.
  Earlier export-code checks passed, but the current live owner-report PDF/Excel
  artifact was not captured from the UI; it remains an open acceptance item.
  Invoice test artifacts remain in local temporary directories and are not
  committed.
- The active local cashier and staff/owner QA pages responded. A new empty
  cashier order was visible. No sale, refund, or paper-print task was run in
  this final security/build pass.
- QA web, Android Debug/Release APK, and iOS Debug/Release app builds succeeded
  with the QA-only config. Android Release is 113.9 MB and has no APK signing
  entries; iOS Release is 42.1 MB and has no code signature. Debug APK is 192
  MB; iOS Debug is unsigned. Local artifacts:
  `build/qa-cashier-acceptance-20261206/`,
  `build/app/outputs/flutter-apk/app-debug.apk`,
  `build/app/outputs/flutter-apk/app-release.apk`,
  `build/ios/iphoneos/Runner.app` (Debug), and
  `build/ios/Release-iphoneos/Runner.app` (Release). No build was uploaded,
  signed for distribution, or published. Android signing keystore and Apple
  provisioning/signing remain owner-controlled prerequisites.

## Fixture-gated Flutter skips (13)

The full local Flutter run still reports 13 skipped test cases. That count is a
test-harness result and is not the same as the operational acceptance-group
count: later dated UI follow-ups below document actual acceptance checks completed
from the live QA application. The skips remain skips in that local run; no mock
fixture was used to rewrite the result. They require authenticated system-created
records or output paths, not fabricated invoice JSON:

1. Actual zero-value visit PDF.
2. Live Sabiha AI evidence response saved through authenticated QA Edge.
3. QA document fixtures required by the five-offline-invoice artifact test.
4. Report-export acceptance case requiring QA document paths.
5. Mixed-visit invoice PDF from an isolated server record.
6. Cashier refund PDF from an isolated refund record.
7. Unpaid service-credit invoice PDF from an isolated invoice.
8. Issued typed reward document.
9. Cancelled typed reward document.
10. Zero-value returned-goods PDF in Arabic from an isolated record.
11. Zero-value returned-goods PDF in English from an isolated record.
12. Cashier loyalty local-HTTP flow with independent authenticated owner and
    customer sessions.
13. Phase-four PDF artifact from an isolated invoice fixture.

The previously validated physical printer/QR result is retained. No further
paper job should be sent while the printer is unavailable.

## Deployment and recovery outline

1. Keep this branch QA-only. Do not merge to the production branch or enable
   ETA until the owner signs off on the final acceptance list.
2. Before a production rollout, create and checksum a database backup and a
   separate Storage archive; restore both into an isolated environment and
   verify representative objects through the Storage API. The current automated
   drill documented above verifies database restoration and Storage API
   readback for the local QA archive; repeat this procedure against the final
   pre-release backup when one is created.
3. Review/apply migrations in order and take a pre-change backup. Keep schema
   changes backward-compatible with the currently deployed app where possible.
4. Deploy the web artifact to a separate staging route first; run role, branch,
   cashier, invoice/PDF, and auth smoke checks before changing any production
   route. Keep mobile builds unsigned until the owner approves signing and
   distribution.
5. For rollback, restore the prior immutable app artifact and route. Do not
   reverse data-bearing migrations automatically; retain additive schema and
   use a forward fix unless a separately approved restore is required. Verify
   the backup in isolation before any recovery against production.

## Git integration branch

- The GitHub `main` snapshot available for this task had five tracked files
  and no shared Git ancestor with the complete QA application branch. A normal
  merge therefore could not preserve the branch history safely. The integration
  branch starts from the fetched `origin/main` snapshot and overlays the full QA
  source tree; all five `main` paths remain present. No force-push or change to
  `main` was made.
- Integration branch: `codex/qa-integration-20261206`. Push it for review only;
  do not merge it into `main` until the owner approves final acceptance.
- The five overlapping paths from `main` were byte-identical in the QA source
  snapshot; no `main`-only content was overwritten.
- Individual grant, identity, branch-scope, PIN-session, and idempotency review
  for the 30 authenticated-callable `SECURITY DEFINER` functions is in
  `QA_SECURITY_DEFINER_REVIEW_20261206.md`.

## Integration and regression-count reconciliation

- A file-by-file comparison found the same 242 Dart test files in the source
  QA checkout and this integration checkout. No test file or application
  function was dropped by the snapshot integration. At that comparison point,
  the only test-source change was the vault test's timeout allowance; two SQL
  migrations and two SQL test files differed only in whitespace/newline
  formatting. The 2026-12-07 follow-up adds a branch-local invoice-search
  regression assertion and makes synthetic booking fixtures independent of
  the host's UTC/Cairo clock boundary. The separate `supabase/.temp/cli-latest`
  difference is CLI metadata, not application code.
- The older `1,309 passed / 10 skipped` figure is not backed by a preserved
  command/environment log and is not reproducible from the current clean
  integration checkout. Current full-run evidence is `1,277 passed / 13
  skipped / 0 failed`; the earlier full run in this work sequence was `1,272
  passed / 13 skipped / 5 failed`, with the five failures limited to vault
  test deadlines under full-suite load. Raising only those test deadlines and
  rerunning produced the current result. Existing historical notes also record
  other suite sizes, so the 1,309 figure must not be used as a comparable
  baseline without its original invocation and fixtures.
- The current 13 skips are fixture/session gated: no private QA document paths
  or independent owner/customer loopback sessions were supplied to the test
  runner. The prior ignored `tmp/qa_acceptance` files are simulation fixtures
  (for example, `QA-ACCEPT-RECEIPT-*` with `qa_simulation: true` and
  `sandbox_succeeded`), not proof that the required documents were issued by
  the current QA system workflows. They were not used to claim acceptance.
- The original QA checkout also contained two tracked documentation files
  omitted from the first snapshot overlay (`PROJECT_HANDOFF.md` and
  `docs/STAGING.md`) and current owner edits to `docs/IMPLEMENTATION_STATUS.md`.
  They have been restored to this integration branch. The report and security
  review above were retained alongside them. No untracked work/output or
  temporary secrets were copied.
- Current UI observation shows the local QA cashier with an empty order and a
  separate staff/owner dashboard page. It does not prove simultaneous active
  owner, customer, manager, and cashier sessions. The document-producing
  acceptance cases still require authenticated QA identities and actual
  records; no payment or refund was created in this pass.
- Additional live cashier UI check on QA port 8768: a 35 EGP product was added
  to an open draft without selecting a customer or vehicle; the open-invoice
  list showed “customer not selected.” The draft was cancelled from that list;
  the UI then showed no saved drafts and an audit-confirmed cancellation. A
  page reload returned the kiosk to PIN, so the post-reload list could not be
  rechecked without a fresh PIN entry. The observed draft total was 70 EGP
  after two taps on the product tile; this was not a payment, was cancelled,
  and does not prove the zero-stock path because stock status was not inspected.
  No manager PIN, discount, refund, or printer failure was exercised in this
  UI pass.
- Follow-up local QA owner-page observation: the evidence-based Sabiha AI view
  displayed a real snapshot for the main branch (snapshot time 2026-12-06
  21:04 UTC): 5 invoice evidence rows totaling 320 EGP, 5 payment-event rows
  totaling 320 EGP, no expense rows, one booking, and zero completed bookings.
  The page labeled the figures as descriptive rules over actual records and
  stated that optional AI recommendations require approval. This verifies the
  live evidence dashboard, not an external model response or the separately
  skipped Edge chat diagnostic test.
- Opening a second local QA browser tab on port 8775 initially showed the
  staff login screen; a later refresh of the same tab showed the owner
  dashboard without any credentials being entered there. The observed state
  was inconsistent, so this does not prove session isolation or reliable
  session inheritance. Independent owner/customer/manager/cashier sessions
  and their concurrent-session duration remain unverified.

## Follow-up — 2026-12-07

- Fixed the cashier invoice-search result so it returns the same server-derived
  branch-local issue timestamp and validated IANA timezone as the invoice list.
  The authorization and live-session filters, search cap, and function grants
  are unchanged. The cashier presentation now prefers that branch timestamp
  and keeps the previous Cairo field as a compatibility fallback.
- Verification: targeted Flutter analysis passed; cashier checkout/invoice
  tests passed 4/4. All SQL migrations replayed in the isolated PGlite harness,
  including the new migration. The full database integration run now passes
  164/164 scenarios. It includes branch-local invoice search matching the
  stored issue instant, printer-outbox retries, coupon/loyalty/refund tests,
  branch isolation, and inventory/finance reconciliation. PGlite uses an
  in-memory database and does not prove hosted Supabase or real UI operation.
- To make the integration run deterministic without weakening product rules,
  the synthetic booking fixtures now use distinct vehicles and non-overlapping
  local slots; report fixtures use the selected branch business date instead
  of assuming the host's UTC date equals Cairo business date.
- The separate `supabase-local` container is identified by its local project
  config and migration history; it trails the integration branch, so this
  follow-up was not applied out of order there. No production change, ETA
  action, physical print, paid service, or official release was performed.

## Follow-up — cashier invoice search on hosted QA

- The cashier invoice list showed `UTC` because its search RPC did not return
  the branch-local timestamp that the list RPC already returned. Confirmed the
  target Supabase project is `sabiha-hub-qa` (`aspijgoujajgyfgvdcav`,
  `eu-central-1`) and verified the migration followed the recorded QA history.
- Applied the forward-only `private.search_invoice_documents(text)` replacement
  to QA. It returns branch-local time and the validated branch timezone while
  keeping the live-session check, per-invoice authorization, result limit, and
  existing `authenticated`-only execute grant. Readback confirmed
  `SECURITY DEFINER`, pinned `search_path=pg_catalog`, and the grant unchanged.
- This changes QA only. No production or ETA change, payment, print job, or
  release action was performed. The cashier app still needs authenticated UI
  confirmation before calling the displayed time fixed.

## Follow-up — QA build handoff (2026-12-07)

- The rebuilt QA web cashier is served at `http://127.0.0.1:8768/` and returned
  HTTP 200 after the stable `qa-cashier-current` alias was atomically repointed
  to the latest integration build. A fresh browser load displayed the PIN
  screen as expected. The cashier UI is not authenticated, so no checkout was
  attempted in this build pass.
- Android arm64 QA Release and iOS QA Release builds completed. Both are
  unsigned by design; no signing keys, Apple identity, or provisioning profile
  were used. The Android package is `com.sabihahub.app`, version `1.0.0`,
  minimum SDK 24 and target SDK 36. The iOS `.app` has no code signature.
- A QA-only handoff bundle was created under
  `/tmp/sabiha-qa-release-build-20261207/build/qa-distribution-20261207/`:
  unsigned Android APK, unsigned iOS `.app` ZIP, dedicated cashier web ZIP,
  and general owner/customer web ZIP. The owner/customer web server at
  `http://127.0.0.1:8776/` returned HTTP 200, but browser-control became
  unavailable before visual confirmation of its sign-in page. SHA-256:
  - Android APK: `b13dbfd214a3e856ed7f3be40abe767a34477aea809de549595a3885815fbe65`
  - iOS ZIP: `c1d710a6a7253003de3fb42977b8f6f39f9b98033661592dd006dc9117d0d0`
  - Owner/customer web ZIP: `826f2e8303bf4c51c144fc87a3270be847ff410499eefccb2cbf29af0261636e`
  - Web ZIP: `4986abf0e72e73b6769904be8c894f11c761450d073dd8ce1aca3c9a4d54d687`
- Focused PIN/admin verification on the integration branch passed 26/26 tests:
  PIN entry/keypad, employee administration, invite validation, branch-scoped
  worker configuration, PIN reset/disable behavior, discount approval
  permission separation, and all idle-lock choices including Never. These are
  widget tests and do not replace authenticated hosted-UI or session-duration
  verification.
- The app builds are prepared for QA testing only, not signed for store or
  public distribution. Owner-controlled Android upload signing and Apple
  signing/provisioning remain required for installable distribution artifacts.
- On the currently open owner QA page, the employee/device management screen
  reports that a recent MFA check is required before PIN setup and device
  approval, and the approval control is disabled. I did not create PINs or
  alter MFA/device security through another path. The latest cashier web app
  is at the PIN screen; no cashier PIN was entered in this pass. These
  authenticated UI steps therefore remain open, along with the 60-minute
  multi-role session run and the 13 document-backed acceptance cases.
- Git integration branch remains `codex/qa-integration-20261206`. The branch
  is clean after the QA migration filename reconciliation; no production
  branch was changed. Release bundle files and local Firebase configuration
  were kept outside the Git checkout.

## Follow-up — QA session and local loyalty bridge (2026-12-07)

- Restored the local-only loyalty test bridge at `127.0.0.1:54391` with
  `tools/qa_local_rest_bridge.py`. It runs in the existing isolated Supabase
  Docker network and forwards only the two loyalty RPC paths to local
  PostgREST. Host publishing is bound to loopback, request bodies/headers are
  not logged, and all other paths/methods are rejected. Smoke checks returned
  401/42501 for an unauthenticated protected RPC, 405 for GET, and 404 for a
  non-allowlisted RPC. No session token, record, or payment was used.
- Owner QA and customer QA browser sessions remained open concurrently for
  more than 60 minutes without a visible logout or browser error. The owner
  page was reloaded once and returned to the authenticated dashboard, still
  showing the existing 70 EGP / two-payment summary. This does not cover the
  manager, employee, or cashier sessions; the cashier remained at PIN.
- The report export controls were exercised from the authenticated owner UI.
  The downloaded sales summary PDF is a valid three-page PDF, and the Excel
  workbook passed ZIP integrity validation. They are local user artifacts,
  not checked into the repository.
- The isolated owner-side cashier simulator accepted and removed the active
  QA product priced at 35 EGP while its stock quantity was zero. The simulator
  explicitly records no invoice, payment, stock movement, or commission; this
  is only cart/UI evidence, not a completed checkout or a pass of the real
  zero-stock sale case.
- The remaining 13 acceptance skips are still not passes. The authenticated
  local loyalty test cannot run until valid independent local owner/customer
  sessions are available; the current browser has hosted-QA sessions and the
  cashier PIN page, not local Auth sessions. No document fixtures were
  fabricated. No real checkout, refund, or printer task was sent.
- Current owner UI describes MFA as optional for ordinary employee/PIN/device
  administration; that differs from an earlier handoff observation that the
  approval control required recent MFA. No device/PIN/security setting was
  changed in this follow-up. Confirm the exact policy in the final admin
  acceptance session before release.

## Final handoff preparation — 2026-12-08

- This section supersedes outdated repository-topology notes above. A fresh
  fetch of `origin/main` resolved the earlier misleading result from the stale
  local `main` pointer: `codex/qa-integration-20261206` shares ancestry with
  `origin/main`, is 25 commits ahead and 0 behind, and no force-push or write to
  `main` was made. Every path tracked by the current remote `main` has a
  matching file in the integration tree. The branch is ready for a normal PR
  review; it has not been merged.
- Two of the 13 previously skipped document-artifact gates were executable
  from actual QA invoice documents already stored in the private QA runtime.
  With the previously approved invoice HTTPS origin, the phase-four artifact
  check and all 30 five-invoice PDF combinations passed (five invoices × two
  languages × three paper sizes). The PDFs are local QA build artifacts and
  were not committed. The 11 other skip groups remain gated by actual
  transaction records, independent local Auth sessions, or authenticated
  evidence that is not present; no records were fabricated to mark them green.
- PDF generation initially failed because older QA invoice rows and the local
  Dart-define file lacked `INVOICE_PORTAL_ORIGIN`. The origin already present
  in the project’s QA invitation template, `https://sabiha-hub-qa-invoices.pages.dev`,
  responded successfully over HTTPS (HTTP 200); the logo resource also
  returned HTTP 200. Supplying this approved origin for local PDF/build tests
  generated working artifacts without changing invoice rows or the hosted QA
  project. The personal invoice links/tokens remain only in ignored local QA
  fixtures and were not copied into this report.
- Current release candidate source: commit `085b1ee` on
  `codex/qa-integration-20261206`; current `origin/main` tip at review was
  `ff89210`. QA Web Release passed and returned local HTTP 200 for the app
  shell and compiled JavaScript. The bundle contains only the QA Supabase host
  and the approved QA invoice origin. Android arm64 Release passed (53.7 MB)
  and is unsigned. iOS Release passed using Xcode 16.4 with code signing
  disabled; the 40 MB `.app` is unsigned and is not an installable IPA. A
  local QA handoff bundle with SHA-256 values is at
  `build/release-candidate-qa-20261208/README.txt`. Store signing/provisioning
  were not supplied, so neither mobile artifact is store-ready.
- No production deployment, `main` merge, ETA activation, real payment,
  physical print job, paid service, or live campaign was performed.
- Final blockers still needing owner-controlled or operational acceptance:
  the refund workflow is correctly denied to the current test cashier by
  server permission checks; do not widen the role outside the approved
  branch-scoped process. Remaining skipped cases need their source records and
  authenticated sessions generated through real QA workflows. The 60-minute
  cross-role session exercise and physical Star printer check remain separate
  operational validations. Android/iOS store signing requires owner-managed
  credentials and profiles.

## Follow-up — discounted cashier checkout on hosted QA (2026-12-08)

- Root cause: the hosted QA request returned SQLSTATE `42501` because the cash
  checkout revalidated the saved discounted quote after the short-lived PIN
  challenge had expired. The one-time manager approval had been consumed and
  was audited against the saved quote, but checkout did not restore that exact
  approval context before issuing the invoice. The rejected request produced
  no invoice or payment.
- Added `20261208114500_cashier_checkout_preserve_manager_discount.sql` to
  restore the consumed approval only when the authenticated cashier, branch,
  draft/version, approval audit, manager, discount fields/reason, and item hash
  match. The function clears any prior transaction context first and retains
  the existing PIN, role, and one-time approval checks. Applied this migration
  to the isolated hosted QA project only.
- The cashier now distinguishes an explicit discount rejection from an
  uncertain request result. For an uncertain result, it directs the operator
  to check the invoice/payment status before retrying instead of claiming no
  payment was recorded. The kiosk was rebuilt as `r5` and the stable QA URL on
  port 8768 was switched to that build.
- The owner-confirmed QA invoice `SH-INV-000008` was read back: exactly one
  active product invoice for 34 EGP with a 1 EGP discount, one cash sale event
  totaling 34 EGP, one cashier posting, one manager-approved discount audit,
  and one stock movement. It was a product sale without a customer, vehicle,
  or assigned service workers. Stock was already at -2 and became -3; this
  confirms the configured negative-stock sale path, but is not an isolated
  zero-stock checkout. Exactly one automatic print job exists (`submitted`, one
  attempt, not a reprint); this records queueing only and does not prove physical
  output. The cashier UI showed the invoice summary and a new empty order.
- A separate local database integration case starts a product at exactly zero,
  then verifies sale to -1, one cash event, one stock movement, one owner
  shortage notification, and same-request retry idempotency. This is isolated
  integration evidence, not a hosted QA UI zero-balance sale.
- Final targeted verification: database integration **164/164**; cashier
  Flutter tests **97/97**; targeted Flutter analysis clean; QA web build passed
  and HTTP 200 readback confirmed the new bundle. No additional payment,
  physical print, production change, ETA call, `main` merge, or release was
  performed as part of this follow-up.
- The other 11 previously skipped operational acceptance groups and the
  simultaneous 60-minute session run are still open. They require real QA
  source documents or independently authenticated owner/manager/employee/
  customer sessions. Device printing and Android/iOS signing remain external
  prerequisites; do not mark them passed based on this checkout.

## Follow-up — QA app bundle refreshed (2026-12-08)

- Rebuilt Web Release r5 after the checkout fix, then rebuilt Android arm64
  Release and iOS Release from the same QA source state. The packaged artifacts
  and SHA-256 values are in the local, untracked
  `build/release-candidate-qa-20261208-r5/README.txt` handoff bundle. Archive
  integrity passed for Web, APK, and iOS app ZIP; the Web ZIP contains only the
  isolated QA Supabase host. No service-role key or service-role JWT is present
  in the public client bundle.
- Android and iOS remain unsigned; their package/store signing and provisioning
  still require owner-controlled credentials. These are QA review artifacts,
  not distribution-ready or deployed builds.
- The later 2026-12-08 follow-up below supersedes this earlier browser-state
  note: all five QA role tabs are now authenticated and the concurrent 60-minute
  check is in progress.


## Follow-up — five-role session observation in progress (2026-12-08)

- The existing QA customer account was retained; no second customer account or
  email was created. A read-only Auth identity comparison confirmed its UID is
  distinct from the QA Manager. The prior matching “QA Manager” customer display
  name was cosmetic; the customer changed only the full name to “QA Customer”
  through the customer profile UI, preserving the login email and other profile
  fields. The updated name remained visible after the profile save.
- Separate QA tabs now show the owner dashboard, QA Manager dashboard, QA
  Discount Approver dashboard, authenticated QA Customer profile, and cashier
  product catalog/POS. No tab was logged out to establish the other roles.
- The concurrent five-role timer began at 2026-12-08 15:34:21 UTC. It remains
  **in progress** until a direct check at or after 16:34:21 UTC confirms every
  role is still present. The customer profile was reloaded and visibly returned
  to the saved QA Customer identity. No payment, refund, physical print, or
  account creation was performed for this session check.
- The owner tab was reloaded during the concurrent run; after the normal app
  startup screen it returned to the authenticated owner dashboard without a new
  login. The customer tab had likewise been reloaded after the profile rename and
  returned to QA Customer.
- Read-only hosted QA inventory at 2026-12-08 15:45 UTC showed 9 active invoices
  (2 mixed and 7 product), no zero-total or refund-status invoice, one open
  two-line draft for 220 EGP, three confirmed bookings with no zero-value
  quote, nine sale payment events with no refund event, and no active invoice
  lacking a sale event. There are also two pre-existing Star TSP100III print jobs
  (one automatic pending
  attempt 0; one manual processing attempt 1). The draft
  and both print jobs were left untouched; no retry, redirect, or paper output
  was initiated.
- One owner reports-screen PDF click and one existing-invoice PDF click were
  observed; controls briefly disabled and returned, but no new file appeared in
  Downloads. These attempts are **not counted as successful exports** and do not
  close the artifact acceptance cases.


## Follow-up — authenticated owner evidence Edge response (2026-12-08)

- While the five-role timer was running, the authenticated owner opened Sabiha AI
  → Owner evidence overview and requested the supported “Business summary”
  response. The UI returned bounded facts from the QA `business_invoices`,
  `business_payment_events`, `bookings`, `business_catalog_items`,
  `employee_service_reviews`, `business_loyalty_transactions`,
  `business_coupon_redemptions`, and `business_offers` sources. Source names,
  evidence counts, period, and current-snapshot caveats were displayed in the
  response. This is a positive authenticated Edge path check.
- Source review of `owner-evidence-advisor/free_assistant.ts` confirms the answer
  is produced by fixed evidence templates; the handler has no model/provider
  call. No paid service was invoked, and no QA business data was changed. This
  closes the corresponding live Sabiha AI evidence-response acceptance group.
- Operational acceptance groups remaining: **10**, excluding the 60-minute
  session observation still in progress. The local Flutter suite remains
  **1,277 passed / 13 skipped / 0 failed**; the live UI check does not change
  that test-run count.

## Follow-up — five-role session observation complete (2026-12-08)

- At 2026-12-08 16:34:27 UTC, the owner, manager, employee, customer, and cashier
  QA tabs were all still authenticated in their expected role views. This was
  more than 60 minutes after the concurrent observation began at 15:34:21 UTC.
- Read-only UI checks confirmed the owner evidence overview, QA Manager
  dashboard, QA Discount Approver dashboard, QA Customer profile, and QA
  cashier POS. The cashier still showed an empty new ticket; no sale, payment,
  refund, or print was initiated. The customer profile showed the retained QA
  Customer name. The earlier read-only identity comparison had confirmed its
  Auth UID differs from the manager's.
- The owner and customer tabs had been reloaded during the hour and returned to
  their authenticated views. The manager and employee were navigated within
  their respective dashboards; the cashier was navigated to invoice and print
  queue views and returned to the empty POS. No logout or cross-role identity
  change was observed. This confirms the hour-long concurrent UI session
  observation; it does not exercise network loss or every token-refresh edge.
- Live Sabiha AI evidence response remains passed as recorded above. The local
  Flutter result remains **1,277 passed / 13 skipped / 0 failed**. Ten
  document/session-gated operational acceptance groups remain open; see the
  categories listed in the transfer readiness record. Physical printer testing
  and external mobile signing prerequisites remain outstanding.

## Final QA security and health check (2026-12-08)

- Confirmed project identity before checks: isolated `sabiha-hub-qa`
  (`aspijgoujajgyfgvdcav`), status `ACTIVE_HEALTHY`.
- Supabase's current security advisor reports 31 authenticated-callable public
  `SECURITY DEFINER` RPCs. Read-only catalog verification confirms all 31 have
  fixed search paths, none is executable by `anon`, and the caller checks are
  documented individually in `QA_SECURITY_DEFINER_REVIEW_20261206.md`. The
  cashier session-resume RPC added after the prior 30-function review is scoped
  to a live Auth/device/branch/PIN session and returns identity/expiry only; it
  does not create or extend a PIN session. The 31-count advisory is retained as
  a review warning; no broad grant change was applied.
- The security advisor also reports 343 informational RLS-enabled/no-policy
  findings on `private`-schema tables, and one warning that leaked-password
  protection is disabled. No policy was added to internal tables without
  matching access needs. Password protection requires a plan feature; no paid
  upgrade was made.
- Performance advisor findings are informational: 644 unindexed foreign-key
  constraints and 76 indexes unused in the observed stats window. No bulk index
  changes were applied because usage evidence and query plans are required to
  choose safe candidates. Health advisor returned no findings.
- These checks target QA only. No production setting, ETA integration, or
  printer configuration was changed.

## Remaining ten operational acceptance groups — current blockers (2026-12-08)

The local suite still has 13 skipped test cases; that is separate from the
operational acceptance count. The live Sabiha AI response and two document
artifact gates (five-invoice PDF matrix and phase-four artifact) are already
closed by the dated evidence above. The ten remaining groups are:

1. Zero-value visit PDF — QA has no actual reward-covered visit invoice. The
   owner mixed-visit screen states that issuance still needs completion, and
   the reward issuer says public spending/new issuance is disabled.
2. Report PDF/Excel export artifact — the owner report was visible and export
   was invoked from the UI, but no downloaded file appeared, so no artifact
   pass is claimed.
3. Mixed-visit invoice PDF — current mixed invoices are not linked to a
   completed booking/visit source.
4. Cashier refund PDF — no refund events exist; the current cashier account is
   denied the refund permission by the server. Permissions were not widened.
5. Unpaid service-credit invoice PDF — QA has no eligible unpaid service
   invoice. This workflow is management-gated; no invoice was fabricated or
   converted from a paid sale.
6–7. Issued and cancelled typed-reward documents — no actual issue/cancel
   receipt exists; this cannot be generated while the reward-issuance flow is
   disabled in the owner UI.
8–9. Zero-value returned-goods PDF in Arabic and English — no qualifying
   return/refund source event exists, and no zero-value receipt was fabricated.
10. Local-HTTP loyalty flow — the local Supabase stack is healthy, but the
   current authenticated owner/customer tabs are connected to hosted QA, not
   local Auth. No local Auth session was supplied or created in this pass.

Read-only hosted-QA integrity snapshot: **9 active invoices / 749.00 EGP**, **9
sale events / 749.00 EGP**, one discounted invoice with **1.00 EGP** discount,
zero active invoices without exactly one sale event, and zero payment-total
mismatches. Nine `pos_sale` stock movements reconcile to current item balances;
the movement chain has no breaks and no current-stock mismatch items. There are
no current refund events, loyalty transactions, or coupon redemptions. These
counts show current ledger consistency; they do not substitute for the ten
missing source-document workflows.

## Follow-up — final acceptance and reconciliation (2026-12-08 17:16 UTC)

- Rechecked the hosted QA project identity and state: `sabiha-hub-qa`
  (`aspijgoujajgyfgvdcav`), `ACTIVE_HEALTHY`.
- Reconciled the owner report for its selected Cairo-local period
  (2026-12-01 through 2026-12-09) against read-only database aggregates. The UI
  shows 6 invoices, 500.00 EGP gross, 499.00 EGP net/collected, and 1.00 EGP
  discount. The database shows those six period invoices have 499.00 EGP net
  totals plus the 1.00 EGP discount (500.00 EGP gross), exactly 6 sale events
  totaling 499.00 EGP. The remaining 3 invoices are dated 2026-11-29/30 and
  total 250.00 EGP; adding them reconciles the all-date QA totals of 9 active
  invoices and 749.00 EGP net sales/payment events. Across all 9 invoices each
  has exactly one sale event, with no amount mismatch. This explains the
  dashboard-versus-all-date difference; it is not evidence of missing or
  duplicate payment.
- Re-read the existing print-job queue without retrying, redirecting, deleting,
  or sending output. It contains 1 automatic pending job (attempt 0), 6
  automatic submitted jobs (attempt 1), and 34 manual jobs (1 processing, 1
  submitted non-reprint, and 32 submitted reprints). This acceptance pass
  created no print job. `submitted` is a queue state, not proof of physical
  printing; no physical printer was available, so the queue remains untouched.
- Reopened the owner loyalty page: its current explanatory notice says that
  editing policy does not enable the spending path; the owner reward issuer
  states public spending/new issuance is disabled. No policy, runtime flag,
  customer balance, or ledger was changed. Therefore the zero-value visit and
  typed-reward document groups cannot be completed through the present UI.
- Reopened the owner report page and invoked PDF export once. The control
  returned to its normal enabled state, but no report file appeared in the
  user's Downloads and no artifact was available to inspect. The browser plugin
  triggers a download and returns no file path by design; the current UI run
  therefore cannot prove that a saved artifact reached the user. Report PDF/
  Excel artifact acceptance remains open; do not mark it passed.
- The other nine document/session-gated groups remain open for the source-record,
  permission, reward-runtime, or local-auth prerequisites enumerated above.
  No sale, payment, refund, return, reward issuance, permission change, or print
  retry was used to manufacture source data during this follow-up.
- No application code or binary changed in this pass; this acceptance evidence
  was added as documentation-only commit `71770d3` on the integration branch.
  Flutter analysis and the 1,277 passed / 13 skipped / 0 failed full-suite
  evidence remain from the previously documented run; no code was changed, so
  the suite was not rerun. Production, `main`, ETA, printer configuration, and
  app signing were untouched.

## Follow-up — cashier connectivity incident (2026-12-08 17:47 UTC)

- On the active QA cashier page at `127.0.0.1:8768`, the UI displayed its
  temporary server-connection warning. The cashier session and empty order
  remained present. Selecting the UI's read-only Retry cleared the warning and
  displayed “Server connection restored.” The paid-invoices view then loaded
  existing QA invoices; the cashier was returned to the empty order. No sale,
  payment, refund, or print action was taken.
- The local UI server returned HTTP 200 in 17 ms. The hosted QA project remained
  `ACTIVE_HEALTHY`. A read-only Postgres snapshot showed 18 of 60 configured
  connections, 2 active, 15 idle, and 0 idle-in-transaction. For the 32-minute
  log window around the observation, the available gateway/Edge entries were
  successful (no 5xx), and the 76 Postgres entries were `LOG` / SQLSTATE 00000.
  The unified log result did not include a distinct PostgREST log source, so it
  cannot establish whether an individual client request briefly timed out at
  PostgREST.
- The cashier's device-health check has a 12-second client timeout and preserves
  the order and device approval for a transient error. The UI Retry succeeded
  without a server restart or configuration change. Evidence points to a
  transient client-side request/transport failure rather than persistent API
  downtime or connection-pool exhaustion; the exact failed request and client
  exception were not captured, so a more specific root cause is not proven.
  No app code or database setting was changed in response to this single
  recovered event. If it recurs, collect the failing request ID and sanitized
  client error before changing retry policy or connection settings.
- A fresh owner login page is prepared at local QA port 8777 (tab 75) for the
  owner-only report/reward checks. The cashier remains at the empty POS. The ten
  document/source-gated acceptance groups listed above remain open; no attempt
  was made to bypass owner authentication, widen refund rights, enable public
  reward spending, or manufacture a payment/return record.


## Follow-up — customer QA preparation (2026-12-08)

- In the authenticated QA customer interface, the loyalty page showed 0 current
  points, 0 eligible service visits, and no server-side reward program balance
  available for redemption. It displayed the synthetic “QA acceptance coupon”
  (10%, minimum 0 EGP, discount cap 20 EGP, expires 2026-12-31); the page states
  that final eligibility is checked by the server at submission. No coupon was
  redeemed and no loyalty balance or program setting was changed.
- Created one clearly synthetic vehicle through the customer app's “My cars”
  flow: QA Test Motors / QA Sedan, year 2022, blue, plate QA0001. The customer
  booking flow then loaded the sedan service “غسل داخلي” at 100 EGP, branch
  دمياط الجديدة, with an available slot on 2026-12-09 at 10:00 Africa/Cairo. The
  booking was not submitted, so no appointment or notification was created.
- This prepares a legitimate QA fixture for booking-related follow-up, but it
  does not close any of the ten remaining document/report/reward/refund/return
  acceptance groups. No sale, payment, refund, loyalty redemption, or print
  action was performed in this customer check.
- The report-export acceptance status is explicitly **unverified**: no PDF or
  Excel artifact from the live owner UI was captured and inspected.

## Follow-up — QA loyalty rules and final export check (2026-12-08 20:10 UTC)

- In the authenticated QA owner UI, saved future visit-redemption terms version
  2 for the existing QA policy. The UI and server response show the saved terms
  as valid, but redemption remains disabled until its separate explicit
  activation. The choices are: visits grouped within the same policy version;
  no visit expiry; restore visits when a reward booking is cancelled; and honor
  an issued reward while offsetting a refunded contributing visit against
  future visits. Saving the terms did not issue a reward, reserve/consume a
  visit, change an invoice, or create a financial event.
- The current owner UI still reports 0 earned/reversed/pending visits. It says
  it could not load mixed-invoice reward conditions, could not load cashier
  reward delegations, and there is no cashier eligible for this branch. The UI
  also identifies tax treatment for mixed invoices as requiring owner review.
  No cashier permission was expanded and no reward-redemption activation was
  attempted. These are concrete blockers to a live reward-spend acceptance.
- The customer’s synthetic QA vehicle `QA0001` remains visible in the signed-in
  customer UI. A service and appointment slot were available, but the booking
  was not submitted; consequently this pass created no booking, visit,
  notification, invoice, refund, return, or reward document.
- The report PDF/Excel buttons were invoked once in the owner UI, but no
  downloadable artifact was captured for inspection. The owner session later
  returned to the employee-login screen, so no second export attempt or further
  owner-only workflow was made. PDF/Excel export acceptance remains open.
- The live Sabiha AI evidence page displayed 9 QA invoices totaling 749 EGP,
  9 cash collection events totaling 749 EGP, 0 expense rows, 3 bookings, and 0
  completed bookings. This verifies the evidence-backed dashboard response;
  it is not an external-model response. No paid provider was called.
- No application code, schema, hosted data row, user role, cashier PIN,
  production setting, ETA setting, printer job, or source invoice was changed
  in this follow-up. The policy-term save was QA-only and performed through the
  owner UI. Because the changes in this pass were operational/documentation
  only, no code test suite was rerun.
- The remaining ten operational acceptance groups are not closed by this
  follow-up. In particular, live booking/visit documents, rewards and refunds
  require owner-authenticated prerequisites; the cashier now shows the PIN
  screen, and the owner session returned to the login screen. The combined
  owner reauthentication and cashier PIN entry must be completed in the UI
  before those workflows can be resumed. No credentials or PINs should be sent
  in chat.
