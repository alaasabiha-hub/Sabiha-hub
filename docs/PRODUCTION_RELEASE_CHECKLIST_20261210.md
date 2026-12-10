# Production Build Preparation — 10 Dec 2026

Production builds are intentionally not produced from QA credentials. The app has a separate `APP_ENV=production` validation path that requires:

- A real Production Supabase project reference, exactly matching `https://<ref>.supabase.co`.
- A public/publishable client key. `service_role` and `sb_secret_` keys are rejected. The app validates the project URL/reference but cannot prove that an opaque publishable key belongs to that project; obtain both values together from the same Supabase Production project and verify them in the owner dashboard.
- Production project reference different from the isolated QA project reference.
- QA POS simulation explicitly disabled.

`production-build.template.json` is a placeholder only. The owner-controlled Production URL/ref and public key were read from protected temporary configuration files outside Git and the delivery package for the Web build below. The actual values and files were not copied into source or the delivery package. Never put service-role keys, database passwords, SMTP secrets, or Edge secrets into a Flutter build or repository. The client app only receives the public/publishable key; server secrets remain in Supabase secret storage.

Example build commands after the owner supplies the Production values:

```sh
flutter build web --release --dart-define-from-file=/private/path/production.json
flutter build appbundle --release --dart-define-from-file=/private/path/production.json
flutter build ipa --release --dart-define-from-file=/private/path/production.json
```

The Production Web artifact has now been built as a candidate, but no official publish occurred. Android/iOS artifacts in the delivery package remain QA or unsigned artifacts and must not be presented as Production releases. This branch has not been merged to `main`; no production route, database, ETA, or payment provider has been changed.

Android: the delivery package contains a Production-configured APK/AAB candidate from source commit `858183f`. APK verification passed and reported certificate subject `CN=Sabiha Hub Production Upload`, SHA-256 `d109a7c7521fbeab440b1338033d24d44cc758a2a09a465609599ebac3d3950d`. The AAB passed `jarsigner -verify`; the signer is self-signed, as expected for a private upload certificate. Neither artifact was uploaded to Google Play. The owner must match this fingerprint against the intended Play Console upload certificate before release. Separate QA APK/AAB files remain in `apps/android/`.

iOS: Xcode 16.4 and a connected iPhone are available, but `security find-identity -v -p codesigning` returned zero signing identities. The packaged QA archive is unsigned. The owner must sign into Xcode with the Apple ID and choose Personal Team for device testing; free signing is not App Store distribution. App Store release requires Apple Developer Program membership, which was not purchased.

Before release, also obtain owner approval, run the complete release acceptance matrix, create and restore a pre-release backup, review the Production Supabase project/ref and RLS, and stage the immutable Web artifact with a rollback target. Do not enable ETA or publish mobile apps in this preparation step.

## Read-only Production compatibility check — 10 Dec 2026

- Supabase project `cujfeqsuanwxobtupxaz` is `ACTIVE_HEALTHY` on PostgreSQL 17.11. Read-only schema metadata confirms `public.business_settings`, `public.business_orders`, and `public.business_invoices` exist.
- The Production auth settings endpoint returned HTTP 200 using the client publishable key. A zero-row PostgREST read of `business_settings` returned HTTP 401 / permission denied for the anonymous role. No row data was read; no grants or RLS policies were changed. This is not an authenticated owner-flow test.
- Supabase currently lists **zero Production Edge Functions**. The source includes 13 function directories and the isolated QA project has 7 deployed functions. Core application flows invoke functions such as staff administration, cashier PIN/device, and the owner evidence assistant. This missing Production runtime is a release blocker; no functions were deployed because that would modify Production.
- The app requires authenticated Edge/API behavior for business data. An anonymous table-read denial is not treated as a successful application integration test. Production owner login and role-authorized read paths were not tested in this check.

## Production Flutter Web build and free hosting preparation — 10 Dec 2026

- Built the Flutter Web release from the current integration source using the owner-controlled Production URL/ref and public publishable key file outside the repository. The temporary config file was not copied into the source or delivery package.
- Static output: 62 files, 56,604,721 bytes total, largest file 9,596,363 bytes. The output fits Cloudflare Pages Free limits (20,000 files and 25 MiB per file). Local preview returned HTTP 200 for the app shell, Flutter bootstrap and referenced assets, and loaded the Flutter app shell. This is not an online deployment or authenticated feature test.
- Added `wrangler.toml`, Cloudflare Pages setup instructions, and `web/_headers` with cache revalidation for the index, bootstrap, service worker, and un-hashed `main.dart.js` entry files plus basic response headers. The startup copy now avoids labelling a Production build as QA. No Pages project, DNS, Cloudflare setting, or production route was changed.
- Cloudflare Pages remains a prepared free static-hosting target, not a created/deployed site. Production deployment still waits on the missing Edge Functions, authenticated release verification, acceptance cases, owner approval, and a rollback-ready release procedure.
