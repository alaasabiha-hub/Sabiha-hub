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
