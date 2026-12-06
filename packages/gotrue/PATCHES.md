# Local GoTrue patch

This is a vendored copy of `gotrue` 2.27.3 from the Supabase Flutter SDK.

`lib/src/broadcast_web.dart` scopes Auth `BroadcastChannel` events with the
collision-checked `sabiha-hub-auth-tab-id` stored in `sessionStorage`. The
upstream key is project-wide, so a staff login or token refresh can otherwise
replace the Auth identity in a customer tab even when the persisted session
keys differ. If the tab scope cannot be read, this patch fails closed by
disabling cross-tab Auth broadcasts.

When upgrading GoTrue, reapply and re-test this patch before changing the
dependency override in the application `pubspec.yaml`.
