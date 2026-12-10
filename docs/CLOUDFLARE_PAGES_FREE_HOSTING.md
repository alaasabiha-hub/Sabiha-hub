# Free Flutter Web hosting preparation — 10 Dec 2026

## Prepared target

Cloudflare Pages static hosting is prepared under the project name `sabiha-hub-web`. This is a deployment configuration only; no Cloudflare project, account setting, DNS record, or public site was changed. The paid-free account decision and final production approval remain with the owner.

The app is a Flutter single-page application that uses hash-based routes. Pages serves `index.html` as its SPA fallback when no `404.html` is present. The Flutter build is output to `build/web`; `wrangler.toml` points Pages to that directory. The `web/_headers` file is copied into the release output to prevent browsers from pinning stale index, bootstrap, service-worker, and un-hashed `main.dart.js` entry files; it also adds basic response hardening while leaving camera access available for QR scanning.

## Build and local verification

From the repository root, use an owner-controlled production configuration file outside Git and the delivery package:

```sh
flutter build web --release --dart-define-from-file=/private/path/production.json
```

For Pages static upload after owner approval and account login:

```sh
npx wrangler pages deploy build/web --project-name=sabiha-hub-web
```

Do not run the deployment command until the owner explicitly approves publishing. The browser bundle contains only the public Supabase publishable key. Never set `service_role`, database passwords, email-provider secrets, or payment-provider secrets as Flutter build variables.

The production bundle must target the Production project ref and URL together. Keep QA/local test credentials out of this build. The preflight below used a zero-row, read-only REST request. It does not create test data or prove write paths, Auth roles, invoice policies, or financial acceptance behavior.

## Free-plan limits to verify before upload

Current Cloudflare Pages Free documentation states up to 20,000 site files, maximum individual asset size of 25 MiB, and 500 builds per month. Keep the Flutter output under those limits. Pages functions incur Workers quota; this static deployment does not require a Pages Function.

## Production integration status

The Production project is healthy and its core public table definitions exist, but the anonymous REST check was correctly denied by table permissions. No authenticated owner session was used. Supabase currently reports zero deployed Production Edge Functions, while this source contains 13 function directories and QA reports 7 active functions. Therefore the static hosting target and Web build are prepared, but a full Production login/operation cannot be certified until the Production server functions are deployed/reviewed and authenticated read-only verification is completed. No Production function or database change was made.

## Sources

- Flutter release build and hosting: <https://docs.flutter.dev/deployment/web>
- Cloudflare Pages limits: <https://developers.cloudflare.com/pages/platform/limits/>
- Cloudflare Pages headers: <https://developers.cloudflare.com/pages/configuration/headers/>
- Cloudflare Pages SPA behavior: <https://developers.cloudflare.com/pages/configuration/serving-pages/>
