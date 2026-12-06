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

- Integration-branch full Flutter run after the vault-test deadline adjustment:
  1,277 passed, 13 skipped, no failures. The first run had 5 failures in the
  encrypted emergency-reception vault tests; the isolated vault suite passed
  11/11 with a five-minute deadline, so the affected test-only deadlines were
  raised and the full suite was rerun. PBKDF2 remains at 600,000 iterations;
  production cryptography was not weakened.
- `flutter analyze lib test --no-pub`: no issues found on this integration
  snapshot.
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
  Report PDF/Excel export checks passed. Test artifacts remain in local
  temporary directories and are not committed.
- The active local cashier and staff/owner QA pages responded. A new empty
  cashier order was visible. No sale, refund, or paper-print task was run in
  this final security/build pass.
- QA web cashier, Android debug APK, and iOS debug app builds succeeded with
  the QA-only config. The iOS app is unsigned. None of these artifacts was
  uploaded, signed for distribution, or published. Local artifacts:
  `build/qa-cashier-acceptance-20261206/`,
  `build/app/outputs/flutter-apk/app-debug.apk`, and
  `build/ios/iphoneos/Runner.app`.

## Acceptance cases still requiring real QA records/sessions

The 13 skips are not passes. They require documents created through the
application's authenticated QA flows, not fabricated invoice JSON:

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
