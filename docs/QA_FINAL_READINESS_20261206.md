# QA final readiness notes — 2026-12-06

This note records the final local/QA checks for the current Sabiha Hub work. It
does not authorize a production change, ETA activation, paid service, or public
release.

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
- Supabase still reports 30 authenticated-callable `SECURITY DEFINER` RPCs.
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

- Flutter suite with actual QA invoice/report fixtures: 1,309 passed; 10
  intentionally skipped; no failures.
- Local database migration/integration suite: 164 scenarios passed.
- Local backup, schedule, and storage-archive tests: 22 passed. These validate
  database restore and archive integrity/metadata checks; they do not claim a
  complete Storage service readback restore.
- Actual QA invoice PDF checks passed in Arabic/English on A4, 58 mm, and 80 mm.
  Report PDF/Excel export checks passed. Test artifacts remain in local
  temporary directories and are not committed.
- The active local cashier and staff/owner QA pages responded. A new empty
  cashier order was visible. No sale, refund, or paper-print task was run in
  this final security/build pass.
- QA web cashier, Android debug APK, and iOS debug app builds succeeded with
  the QA-only config. The iOS app is unsigned. None of these artifacts was
  uploaded, signed for distribution, or published.

## Acceptance cases still requiring real QA records/sessions

The ten skips are not passes. They require documents created through the
application's authenticated QA flows, not fabricated invoice JSON:

1. Issued typed reward document.
2. Cancelled typed reward document.
3. Zero-cash reward-covered visit document.
4. Mixed-visit invoice document.
5. Unpaid service-credit invoice document.
6. Refund receipt document.
7. Zero-value returned-goods receipt in Arabic.
8. Zero-value returned-goods receipt in English.
9. Live Sabiha AI evidence response saved from the authenticated QA Edge path.
10. Cashier loyalty local-HTTP scenario with independent authenticated owner and
    customer sessions.

The previously validated physical printer/QR result is retained. No further
paper job should be sent while the printer is unavailable.

## Deployment and recovery outline

1. Keep this branch QA-only. Do not merge to the production branch or enable
   ETA until the owner signs off on the final acceptance list.
2. Before a production rollout, create and checksum a database backup and a
   separate Storage archive; restore both into an isolated environment and
   verify representative objects through the Storage API. The current automated
   checks do not establish that final Storage API readback step.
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
