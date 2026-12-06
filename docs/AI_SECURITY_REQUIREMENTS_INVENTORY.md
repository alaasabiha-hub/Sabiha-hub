# Latest scoped evidence — 15 November 2026

## Superseding update — service delay/complaint analysis and action boundary — 27 November 2026

The assistant now includes an owner-only, branch-selected comparison of
recorded appointment start delay and complaint rate per completed service, with
equal windows, minimum-five sample gating, bilingual UI, and non-personal
schedule/team/feedback recommendations. It reads no complaint narrative and
does not rank employees or infer causation. The data function is deployed to
isolated QA behind authenticated owner checks, and the client cannot execute
the private calculation directly.

The supported "automatic" behavior for this slice is deterministic analysis
and presentation of safe review suggestions. No assistant action executor
exists. Financial decisions, prices, payroll, discounts, permissions, and
campaign dispatch remain unavailable to AI automation and continue through
their existing explicit owner-approved workflows. Local checks are PGlite
143/143, Deno 96/96, Flutter 26/26, and focused analysis clean; authenticated
owner acceptance over sufficiently populated QA records remains pending. QA
Security Advisor counts are 322 private RLS informational findings, 23 public
authenticated-definer warnings, and one password-protection warning; none
references the new function. This update does not claim overall AI-module
completion or a project-wide hours estimate.

## Superseding implementation update — 27 November 2026

The approved requirements and mapping below remain the source of scope, but
their November 15 implementation labels are historical. Current code evidence
now includes branch-scoped transaction risk review (discount/refund/till and
other recorded anomaly signals), evidence-gated 7/30/90-day cash-flow views,
What-if, daily owner report, SKU-level replenishment suggestions, staffing
demand review, customer lifecycle segments, and bilingual evidence-based owner
assistant flows. These are deterministic summaries and review prompts, not a
general-purpose or causal AI model; sparse/incomplete data must remain
unavailable. No new paid AI service was introduced. Local synthetic tests cover
the supported calculations; authenticated owner review against populated QA
records remains acceptance work. See the current checkpoint in
`docs/IMPLEMENTATION_STATUS.md`; do not use the older rows below as the current
implementation state where they conflict.

Security Advisor on isolated QA after the latest offline-loyalty migration
reports 320 private-schema RLS/no-policy informational findings, 23 public
`SECURITY DEFINER` functions callable by authenticated users, and one disabled
Auth leaked-password-protection setting. The two new private loyalty tables
intentionally have no direct grants. The 23 public functions all deny `anon`
and use the fixed `search_path=pg_catalog`; reviewed actor-bound customer and
cashier paths use `auth.uid()` or the active paired cashier/PIN context. No
blanket privilege revocation is justified by this advisory alone. Enable leaked
password protection through the authorized Supabase Auth settings workflow;
the connected Supabase tools do not expose that setting, and production settings
were not changed.

This supersedes stale statuses below only for these exact scopes. Core actual AR/EN work/queue/capacity/history PDF/QR journeys, two-session offline earning/refund/reservations, and recovery request/review/notification journeys have accepted named proofs in PROJECT_HANDOFF.md. Do not repeat them without affected source changes.

All three known legacy AI provider paths are free-only. Nine bounded evidence topics, owner Flutter integration and actual local Edge authorization passed; no general chat, prediction or causal-analysis claim. Owner health screen observes actual loyalty worker execution and reports nine other areas as not checked; it is not an all-system security/financial approval.

Private in-app realtime hints and fresh authorized reads passed actual backend WebSocket and Flutter UI tests: owner badge 489ms, customer visible decision 1537ms. Metadata-only hint, private own-actor topics, live session RPCs, no SMS/Push/paid service. Retry does not append a second durable event. Proofs: private-inbox-ws-attempt2-proof.json, live-inbox-ui-accepted-scopes.json, live-inbox-ui-customer-remaining-proof.json. Earlier failed automation proofs remain retained; manual visual context acceptance is explicitly distinguished.

Owner case-scoped investigation applied locally after SQL/static/rollback tests, with all preexisting public/private/Auth rows unchanged. It is restricted discovery, not proof or linking. No-receipt proposal/consent integration remains under development. Public offline earning/read/spending gates remain false; consumption/issuer/debt/public redemption is incomplete. Companies/fleets/ETA, outage drafts, broad anomaly workflows, scheduled reports and native device acceptance remain incomplete or external as detailed below. No production changes/deployment/paid AI/live payments.

---

# Current acceptance addendum — 15 November 2026

The original inventory below is historical. Root accepted the shared work/queue actual AR/EN browser journeys, and history PDF/QR AR390/EN1440 in `offline-history-browser-proof-attempt3.json`; these are no longer source-only. Offline earning/refund two-session races and cleanup now pass (`offline-loyalty-kernel-concurrency-proof.json`), while spending/consent/debt/issuer integration remains incomplete and disabled.

Free AI: two paid paths were removed, nine deterministic evidence question topics implemented,13 focused tests accepted, and real local HTTP plus Supabase Edge gateway accepted (`free-owner-assistant-proof.json`, `free-assistant-real-http-proof.json`, `free-assistant-supabase-edge-http-proof.json`). This is bounded evidence templating, not general model chat, causal recommendations, forecasts, documents or autonomous execution. Flutter wiring remains pending at this entry. A third legacy paid path in analyze-business-document was discovered; its free-only source replacement/affected tests are underway. No paid endpoint was invoked. Do not read the old two-path cost lock as all-project closure.

Financial evidence now requires a live, actual owner Auth session through additive225330; old aggregation body/payload is preserved and the old private client bypass revoked. New SQL/static plus actual local Edge positive test accepted (`live-owner-evidence-review-proof.json`, `free-assistant-live-owner-http-proof.json`). This does not assert all other legacy owner endpoints have undergone the same session audit.

Inbox transport and independent wallet READ consent components are local-tested/applied; wallet read/earning/spending remain locked, no recovery case notices exist yet, no automatic linking or credit transfer is authorized. Candidate planner is private read-only and not a reservation. Root handoff and named proofs override earlier inventory statuses only for these exact scopes.

---

# Approved AI/security requirements — source and evidence inventory

2026-11-15. Read-only review of `work/requirements/SABIHA_AI_SECURITY_APPROVED_20261115.txt`, `PROJECT_HANDOFF.md`, current source and saved LOCAL proofs. No DB query/write, API/provider call, test rerun, build or deployment performed for this inventory. Current history/Walk-in/queue work remains first. Older handoff paragraphs are historical; later named proofs supersede their status only for the tested scope.

**Labels:** Tested = named local evidence for the stated slice; Partial = useful implemented/tested components but the full requirement is incomplete; Unimplemented = no corresponding implementation/evidence found in reviewed source; External = configuration, actual business inputs or infrastructure required, never authorization to purchase/activate. No label asserts hosted or production readiness.

## Requirement mapping

| Approved sections | Classification and existing reusable work | Actual evidence / missing scope |
|---|---|---|
| 2: no paid AI | **Partial; existing provider paths conflict with the new constraint.** `owner_business_insights` is free deterministic SQL. Existing optional `owner-evidence-advisor` and `ask-business-documents` handlers call OpenAI when credentials/configuration permit; do not enable either for this requirement. | `supabase/migrations/20261114120014_owner_business_insights.sql`; provider code in both Edge handlers. `runtime/resume-ai-advisor-http-proof.json`: all_passed, provider_network_allowed:false, quota unchanged. This proves disabled/auth behavior, not free model capability. No provider keys, billing or local model resource purchase authorized. |
| 3: automatic analysis / owner chat / proposals | **Partial dashboard; automatic modes and free chat/action workflow unimplemented.** Existing manually selected-period evidence view and fixed stock/sample warnings can be reused. | `lib/owner_business_insights.dart`; `runtime/owner-business-insights-ui-tests.log` four passes, SQL log explicitly proves provenance/PII/role denial and no profit/forecast. No scheduled analytical consumer/daily report or bounded bilingual question router found. |
| 4 + 15: financial monitor / manipulation and error detection | **Partial; deterministic transaction safeguards tested.** Existing cashier expected-vs-actual cash, confirmed cash vs unverified electronic distinctions, refund matching, idempotent payments, immutable issued terms, payroll snapshots and per-worker pre-discount commissions are reusable. | `20261113052039_cashier_shifts_and_payments.sql`, `20261114101954_canonical_hr_payroll.sql`, typed Walk-in migration172315. `runtime/hr-payroll-e2e.log` explicit PASS and old-row hash preservation; `runtime/walkin-financial-concurrency-proof.json` all_passed, payment/cancel races and exact counter changes. No integrated unusual-discount/refund/expense/payroll-change rule alerts, thresholds, periodic comparison or neutral owner case-review inbox found. Guarding a transaction is not anomaly detection. |
| 5: congestion/staffing forecasting | **Partial, evidence-based operational staffing review.** The free owner assistant compares branch service concurrency requirements against scheduled shifts or recorded attendance and reports time windows with shortage/surplus; it is not a predictive model. | Owner-only branch RPC and assistant rendering are locally tested. No forecast-vs-actual backtest/confidence, all-day workload profile, or automatic shift recommendation is established. Employee identity is not exposed. |
| 6: cash/profit forecast 7/30/90 days | **Partial, bounded 4-week statistical estimates; full 7/30/90-day cash forecast remains unavailable.** Theil–Sen projection uses 12 complete weekly aggregates with minimum history/activity gates; confirmed profit run rate is shown only with complete finance coverage. Till forecast excludes bank and non-shift cash/disbursements. | `owner-evidence-advisor/statistics.ts`, protected finance assessment and `owner_what_if.dart`. Estimates are withheld for insufficient history or incomplete costs. Do not treat the 4-week run rate as a profit trend forecast or invent cash coverage. |
| 7: stock and purchasing intelligence | **Partial, usable SKU-level review recommendations.** Branch-scoped suggestions account for recorded usage, current stock, confirmed incoming orders, supplier lead time and MOQ when evidence is available; no automatic purchase order is created. | Owner RPC and free assistant panel are local-test covered. Stale branch responses are discarded. No populated authenticated owner read against QA inventory is proven; unknown cost and missing supplier inputs remain unknown. |
| 8: marketing intelligence | **Partial campaign authoring, consent-aware audience preview, schedule and aggregate run metrics.** | Audience counts stay aggregate and preview never sends. Campaign attribution/causal profit analysis remains unavailable; the QA dispatcher/provider delivery is not accepted and no real campaign was sent. Keep sender and scheduler gates closed without explicit approval. |
| 9: quality analytics | **Partial aggregate quality facts and matched-period comparisons.** | Service/step pass-rate comparisons use equal windows and show a group only if both sides have at least five checks. They are descriptive, not causal or employee scores. Recurring delay/complaint-specific trends and corrective-action recommendations remain unimplemented. No discipline is inferred or automated. |
| 10: documents/licences | **Partial private company-document catalog and idempotent expiry-alert workflow.** | `claim_due_business_document_alerts`, owner notification inbox and `dispatch-document-expiry-alerts` code exist. Actual scheduled claim/send, Firebase delivery and signed-in owner receipt require configured QA credentials and acceptance; no message was sent. Legal/tax validity is not inferred. |
| 11: daily smart report / PDF | **Partial bilingual, selected-branch, single-day evidence report; a scheduled consolidated daily PDF package remains incomplete.** | Report separates invoices, collections, expenses, profit coverage and operating evidence, marking missing values. It does not infer profit, rank employees, or generate scheduled daily alerts. Authenticated owner read/render against populated QA data is pending. |
| 12: what-if simulator | **Partial read-only What-if for sales and variable-cost assumptions.** | `lib/owner_what_if.dart` requires protected confirmed net profit and ex-tax revenue, shows assumptions and changes no records. Price/discount/hiring/material/demand/branch scenarios and tax/service-mix recalculation are not implemented. |
| 13: free owner chat | **Partial bounded bilingual owner assistant.** | Supported intents route only to fixed, owner-authorized and branch-scoped evidence RPCs; unsupported questions are rejected and no paid model is called. This is not unrestricted chat or proof of populated authenticated QA rendering. |
| 14: suggestion centre and approvals | **Partial persisted manual review workflow; execution and edit-in-place are unavailable.** | `lib/owner_evidence_tasks.dart` persists proposal, approval, dismissal, manual completion and now deferral with immutable evidence, expected-version checks and idempotent requests. Deferral is terminal; a fresh proposal is required to use current evidence. There is no action executor or authorization to mutate money, prices, payroll, stock or campaigns. |
| 16: internet outage emergency mode | **Partial encrypted emergency reception journal.** | Local drafts are encrypted and retry/claim safeguards exist, but offline intake does not issue invoices, accept payment, redeem/earn points, reserve capacity or finalize a booking. Full conflict-sync/network-state UX and physical Web/iOS/Android outage acceptance remain open. |
| 17: protected staff audit | **Partial broad audit/event records.** Owner-readable business audit, branch/booking changes, cashier operations, inventory, offer changes, private HR and immutable identity decisions exist. | Audit schema/policies in045438; cashier052039, inventory203302, payment policy095311, HR101954, claim165702. Actual claim/financial concurrency proofs preserve audit and prior rows. No end-to-end coverage matrix proving immutable role snapshot + before/after/reason/outcome for every listed action, or complete owner search/filter UI found. Do not duplicate the ledger; fill verified coverage gaps. |
| 18: backup/restore | **Partial local encrypted database/object archive and isolated database restore.** | `tools/local_backup.py` separates a 0600 key, authenticates tampering and verifies DB/object archive checksums plus Storage metadata. The report now distinguishes this from reading restored objects through an independent Storage service; full service restore, periodic schedule, retention, offsite replica and failure notification are not proven. No paid service is assumed. |
| 19: editable wash quality checklists | **Per-service checklist/override code is complete for this bounded slice; live/device acceptance remains.** | Service-versioned steps, per-step worker/recorder/server-time evidence, typed booked and Walk-in snapshots, explicit owner/manager non-safety override, safety completion block and identity-free >=5 matched-period comparisons are implemented. Template changes apply as future versions; prior inspection history remains immutable. Authenticated owner/manager/worker and physical photo/signature tests remain pending. |
| 20: owner system-health centre | **Partial truthful owner health screen.** | `lib/owner_system_health.dart` verifies the current authenticated DB round trip and observes actual loyalty worker/queue execution. Other integration/device/PDF/backup/security/financial checks intentionally remain “not checked” until authoritative probes exist. It is not an uptime guarantee or full monitoring suite; no paid monitor is configured. |
| 21–22: authorization and deterministic financial accuracy | **Partial integration requirement with tested critical slices.** Current DB roles/private RPCs, restricted files, EGP configured payroll and pre-discount commissions, versioned invoices/reward facts and typed identity readers are reusable. | `offline-history-http-concurrency-proof.json` all_passed: current sessions/contact/link checks, both revoke/read commit orders,20s bound, old rows/Auth/contracts preserved, gate restored disabled. `offline-claim-browser-proof-static-resolved.json` AR390/EN1440 all_passed. No all-project permission or full financial/profit/tax completeness claim; unrecorded tax remains unknown. Existing evidence RPC scopes active default branch, not an invented cross-branch consolidated model. |
| 23–24: acceptance / delivery | **Partial, scoped local proofs only; external device/distribution prerequisites remain.** | Existing scoped SQL/HTTP/concurrency/widget/PDF proofs must be reused. Current history/PDF/QR actual browser harness is SOURCE ONLY awaiting routing build/release; Walk-in browser acceptance is ongoing. Root reports11 focused shared-work tests and scoped-context SQL rollback passed; those are scoped work proofs, not AI/forecast or completed browser acceptance. Full17-category free-AI/security acceptance and final device/release review remain incomplete. No production deployment, real Paymob/ETA activation or paid provider approval. |

## Boundaries and next work after current acceptance

1. Keep both OpenAI-backed paths disabled. A daily quota limits requests, not cost to zero: `owner_evidence_ai_budget-stage-proof.json` proves its bound, not compliance with the new free-only requirement. No model endpoint was called for this inventory.
2. Reuse the owner evidence RPC, actual transaction/audit ledgers and approved documents for a deterministic AR/EN intent router, explicit supported questions, neutral rule-based alerts and source-labelled summaries. Build a provider interface only as optional future architecture, with no provider activation.
3. Add necessary rule/approval/health coverage and minimal safe outage drafts only after current typed history, queue/capacity, loyalty and recovery/notification tasks complete. Forecasts need data sufficiency/backtests and owner-configured actual inputs; unsupported outputs must remain unknown.
4. Reuse encrypted backups; separately verify a complete isolated DB + served Storage recovery and choose a cost-reviewed schedule. Account-level hosted backup capabilities/cost are not established by local success.

This inventory records gaps; it does not claim implementation, new tests, new scheduled consumers, provider activation or production changes.

## Scoped QA update — 18 November 2026

This supplement supersedes only the related older status statements above. `lib/free_owner_assistant.dart` is wired to the bounded evidence endpoint and its nine-topic QA UI/browser proof is recorded in `PROJECT_HANDOFF.md`; it is not general-purpose chat or predictive AI. The exact endpoint origin fallback now permits only `http://127.0.0.1:8790` and `http://localhost:8790`, rejects other origins, and is deployed in the QA project `aspijgoujajgyfgvdcav` with JWT verification enabled. The new focused Edge test passes 10/10. Live QA checks accepted the local CORS preflight (204), rejected an untrusted origin (403), and rejected a request with no authenticated session (401). No positive owner data request was made because the owner login issue is deferred to the owner tomorrow. QA currently has zero recent invoice, expense, booking, and active catalog rows; profit, forecasting, marketing attribution, and other data-dependent conclusions remain unavailable.

Notifications remain incomplete: campaign authoring/scheduling UI and the visit-recovery-only private inbox exist, while generalized role-scoped operational inbox events and owner switches do not. No customer push/SMS/WhatsApp was sent and no dispatcher/FCM configuration was deployed or activated. See `PROJECT_HANDOFF.md` and `docs/STAGING.md` for exact current scope and next steps.

## Scoped implementation update — 27 November 2026

The historical entries for requirements 12 and 19 are superseded only for the
following implementation slices:

- **Service quality (requirement 19):** per-service immutable checklist
  versions, visit-start snapshots, per-step worker/recorder/server-time
  evidence, an owner aggregate reader and matched-period service/step comparison, an explicit owner/manager
  override for failed non-safety steps, and typed Walk-in service snapshots are
  implemented and applied to isolated QA. The override binds an exact failed
  check and preserves failed status; no safety check can be bypassed. The
  aggregates suppress groups below five in each compared period and never
  expose employee/customer identity. The panel is wired into the owner
  assistant. Delay/complaint-specific recurrence modelling and authenticated
  hosted UI acceptance remain separate gaps.
- **Owner review queue (requirement 14):** reasoned approve/dismiss/manual
  completion and terminal deferral are persisted with immutable evidence,
  expected version, current-owner session checks and idempotent requests.
  Deferral does not refresh the snapshot; new proposals capture current server
  evidence. No agent action executor or edit-in-place function exists.
- **What-if (requirement 12):** the existing confirmed-profit/ex-tax-revenue
  panel now models explicit volume, price and discount assumptions and
  owner-entered hiring/material/fixed-cost and hypothetical branch inputs.
  Demand elasticity remains a separate manual volume assumption; this is a
  scenario calculation, not a forecast or an execution path. Tax, fee and
  service-mix recalculation stays unavailable until those inputs are approved
  and authoritative.
- Local evidence for these bounded changes: database integration **142/142**;
  focused owner-evidence/quality-pattern/service-quality/employee-admin Flutter
  suites **38/38**; targeted analyzer, `node --check` and `git diff --check`
  clean. QA migration versions are recorded in `docs/STAGING.md`. The empty QA
  sample means there is no live analytics result yet. Older whole-project percentages and hours
  are not superseded by these feature-level completions.
