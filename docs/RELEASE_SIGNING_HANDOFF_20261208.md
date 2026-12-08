# Sabiha Hub release-signing handoff — 2026-12-08

## Current safe state

- Current integration branch: `codex/qa-integration-20261206` (see the GitHub branch for its current exact tip). The QA app binaries were built from `65ea1df`; the later integration commits changed only handoff/readiness documentation.
- The r5 bundle in `build/release-candidate-qa-20261208-r5/` targets QA only.
- It contains a QA Web ZIP, an unsigned Android arm64 APK, and an unsigned iOS
  `.app` ZIP. It is a review bundle, not an installable store release.
- No production endpoint or production key was available in the workspace, and
  no production-configured application was built. Do not repurpose a QA binary
  for production.
- `android/key.properties` is absent. The iOS artifact has no distribution
  signature or provisioning profile. No signing secrets were found in or added
  to the repository.

## Owner-controlled signing material

Keep these items in the owner's password manager or operating-system key store;
do not send them in chat or commit them:

1. Android upload keystore, alias, and passwords; preserve a second encrypted
   backup. Put a temporary, ignored `android/key.properties` on the build
   machine only, using the property names read by `android/app/build.gradle.kts`.
2. Apple Developer Team, distribution certificate/private key in Keychain, and
   App Store provisioning profile for `com.sabihahub.app`. An App Store IPA and
   distribution archive require the owner's Apple signing account and profile.
3. Approved production `SUPABASE_URL` and publishable client key, plus the
   approved production invoice portal origin. Supply these only through a
   protected local build-define file after production-readiness approval. Never
   put a service-role or secret key in a client build.

## Release build sequence after final approval

1. Confirm the reviewed integration commit and approved production endpoints;
   build into a clean output directory. Keep QA and production define files
   separate and verify the resulting client bundle contains only the approved
   production host.
2. With the owner-managed Android keystore configured locally, build both APK
   and AAB from the same source/configuration, then verify APK and bundle
   signatures with Android build tools. Record hashes and keep the signed
   outputs outside Git.
3. In Xcode, select the production Release configuration, the owner’s Team,
   automatic or explicitly selected distribution provisioning, and the
   approved bundle ID. Archive `Runner`; validate the archive, export an IPA
   using the owner's export options, then verify its signature and entitlements.
4. Make a checksum-verified database backup and Storage inventory before any
   approved production rollout. Retain the prior signed binaries and database
   restore point. Roll back by restoring the last known-good app artifact and
   the matching database snapshot only under the approved recovery procedure.
5. Upload to neither store nor production until the owner gives the separate
   final deployment approval.

## Remaining non-code prerequisites

- Owner, manager, employee, and an independent customer Auth identity remained
  open in separate QA tabs; the customer Auth UID was verified distinct from the
  manager and its display name was changed to “QA Customer” through the customer
  profile UI. The cashier POS was also open. The simultaneous observation ran
  from 2026-12-08 15:34:21 UTC to a direct five-tab check at 16:34:27 UTC. All
  five tabs remained in their expected authenticated role views with no observed
  logout or cross-role identity change. Owner and customer were reloaded during
  the hour; the other roles were navigated within the apps. Network-loss recovery
  was not part of this duration check.
- Actual system-created source records and authenticated sessions for the ten
  remaining document/session-gated acceptance groups listed in
  `QA_FINAL_READINESS_20261206.md`.
- Owner-managed Android and Apple signing credentials/profiles, and an explicit
  final production build/release approval.
- Physical Star printer availability for paper/diagnostic confirmation.
