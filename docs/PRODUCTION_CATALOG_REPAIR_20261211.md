# Production catalog repair — 11 December 2026

## Live deployments

- Customer and owner web: https://sabiha-hub.pages.dev/
- Standalone cashier: https://sabiha-hub-cashier.pages.dev/

Both existing Cloudflare Pages projects were deployed on the `main` deployment branch using Production builds for the existing Production Supabase project. The standalone cashier build uses the exact Production host and leaves QA POS simulation disabled. No QA cloud project, new Pages project, Production payment, ETA activation, or main-branch Git merge was performed.

## Repair details

- Catalog image selection now supports selecting a JPG/PNG from a phone or computer before the catalog item is saved, shows a preview, and allows changing or clearing the staged image. The external image URL is optional.
- Images are sanitized to PNG before upload to the existing private `catalog-images` bucket. Uploads are create-only and restricted by existing owner/branch authorization. The image is attached only after the catalog save succeeds, avoiding orphan objects on a failed item save.
- Image removal is represented by an immutable audited version-detach operation. It does not delete the private Storage object or historical record. The new Production migration adds this capability without broadening Storage grants or RLS.
- Vehicle-class prices and customer-publication state continue through the audited owner catalog RPC; pricing fields remain independent per active vehicle class. Text input labels now use persistent floating placement and spacing for narrow/mobile layouts.
- The Production cashier build now accepts the exact Production Supabase host in kiosk mode while continuing to reject QA or arbitrary hosts in a Production build.

## Verification evidence

- Flutter owner-catalog/image tests and Production/local configuration tests passed; static analysis reported no issues in the touched files; `git diff --check` passed.
- Production logs contained a successful `save_owner_catalog_item_with_vehicle_prices` request (`POST 200`) from the owner surface.
- A metadata-only Production query found one recently updated active service with two vehicle-class price rows. Its customer-publication flag is currently `false`. It is therefore intentionally not presented as a public customer service until the owner turns on **Published to customers** and saves.
- Both official URLs returned HTTP 200. The deployed `flutter_bootstrap.js` and `main.dart.js` match the corresponding production build files byte-for-byte. The UI loaded on the official customer site.
- The Production catalog-images bucket remains private (2 MB, PNG). No upload or deletion policy was relaxed.
- The temporary Pages-only token was removed after deployment; the Cloudflare token list showed no remaining API tokens, and the system clipboard was cleared.

## Not claimed as completed

The owner UI save/publish/photo workflow was not replayed in an authenticated Production session because it requires the owner's current login/recovery code. No fake item was inserted or published in Production. The saved service's public flag is off, so an owner must use the catalog screen to publish it. Actual upload from a physical iPhone/Android device and the printer were not physically tested. No real payment or ETA action was performed.

## Source record

The six implementation, test, and migration files in `source-overlay/` are the versions saved on GitHub branch `codex/qa-final-readiness-20261206`. Production deployment URLs above point to Cloudflare Pages; the preview deployment IDs are `f566ee83` (web) and `209c66a7` (cashier).

## Production deployment follow-up — 11 December 2026

- Root cause of the disabled owner controls: the catalog gateway treated any access-token rotation as a changed login. Supabase token refresh therefore marked the editor invalid even when the same owner remained authenticated. The gateway now keeps the screen current while the same Auth user still has a session; it still invalidates on sign-out or a different user. Server-side authorization was not changed.
- Published the fixed Production web build to the existing Cloudflare Pages site. Deployment: https://20a76ec4.sabiha-hub.pages.dev/; official URL: https://sabiha-hub.pages.dev/. The standalone cashier deployment was not changed.
- After a hard reload, the official customer site rendered the Sabiha Hub home/offer screen. The downloaded Production main.dart.js SHA-256 equals the local build (963ab3ef7803c5e14a720c2986aeb810f68d60c36217348ba7c75b05b98c92bb). The deployed Flutter service worker also matches (a131df5ca46154cc4eb79044f7f5a14029c2f8bfccf8cef34e3ec3b5a9f5a88c). The index, worker, version manifest, and bootstrap use Cache-Control: public, max-age=0, must-revalidate.
- Production is ACTIVE_HEALTHY. A read-only database check found the active service “غسيل داخلي” is still is_public=false, with sedan=80 and suv=100. These are the two active vehicle classes in Production, and the service has a price row for each. No SQL or publication setting was changed. The customer-visible publication toggle still needs the owner's authenticated save.
- The existing catalog-images bucket is private, PNG-only, and limited to 2 MB. Its owner authorization policies were inspected and not broadened. Local widget tests cover image selection/preview before save and is_public=true in the save payload; the actual Production upload and publish transaction could not be exercised because the owner browser is still at password-recovery verification step 2 of 3 and requires the owner's one-time code.
- Temporary Cloudflare Pages credentials were removed after deployment; the token list showed no remaining API tokens and the clipboard was cleared. No database migration, real payment, ETA action, or cashier deployment was performed during this follow-up.
