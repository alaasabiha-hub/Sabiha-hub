# Production Build Preparation — 10 Dec 2026

Production builds are intentionally not produced from QA credentials. The app now has a separate `APP_ENV=production` validation path that requires:

- A real Production Supabase project reference, exactly matching `https://<ref>.supabase.co`.
- A public/publishable client key. `service_role` and `sb_secret_` keys are rejected. The app validates the project URL/reference but cannot prove that an opaque publishable key belongs to that project; obtain both values together from the same Supabase Production project and verify them in the owner dashboard.
- Production project reference different from the isolated QA project reference.
- QA POS simulation explicitly disabled.

`production-build.template.json` is a placeholder only. Copy it to an owner-controlled file outside Git and the delivery package, fill in the actual Production project reference and its public key, and build from that private file. Never put service-role keys, database passwords, SMTP secrets, or Edge secrets into a Flutter build or repository. The client app only receives the public/publishable key; server secrets remain in Supabase secret storage.

Example build commands after the owner supplies the Production values:

```sh
flutter build web --release --dart-define-from-file=/private/path/production.json
flutter build appbundle --release --dart-define-from-file=/private/path/production.json
flutter build ipa --release --dart-define-from-file=/private/path/production.json
```

The Production URL/key are not present on this machine, so no Production binary has been generated. The current Web/Android/iOS artifacts are QA builds and must not be deployed as Production. This branch has not been merged to `main`; no production route, database, ETA, or payment provider has been changed.

Android: an owner-controlled Play upload key exists outside the project and ZIP, but a Production artifact was not signed with it because the Production app configuration is unavailable. Existing signed APK/AAB artifacts are QA-signed with a separate self-signed QA identity. Verify the certificate fingerprint against the owner’s secure record before any future use.

iOS: Xcode 16.4 and a connected iPhone are available, but `security find-identity -v -p codesigning` returned zero signing identities. The packaged QA archive is unsigned. The owner must sign into Xcode with the Apple ID and choose Personal Team for device testing; free signing is not App Store distribution. App Store release requires Apple Developer Program membership, which was not purchased.

Before release, also obtain owner approval, run the complete release acceptance matrix, create and restore a pre-release backup, review the Production Supabase project/ref and RLS, and stage the immutable Web artifact with a rollback target. Do not enable ETA or publish mobile apps in this preparation step.
