#!/usr/bin/env bash
set -euo pipefail

project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$project_root"

temp_dir="$(mktemp -d)"
chmod 700 "$temp_dir"
trap 'rm -rf "$temp_dir"' EXIT
defines_file="$temp_dir/staging-defines.json"
invoice_origin="${QA_INVOICE_PORTAL_ORIGIN:-https://sabiha-hub-qa-invoices.pages.dev}"
output_dir="${STAGING_WEB_OUTPUT_DIR:-build/staging_web}"

case "$output_dir" in
  build/*) ;;
  *) echo "Refusing staging build: output must stay under build/." >&2; exit 2 ;;
esac
if [[ -L "$output_dir" ]]; then
  echo "Refusing staging build: output directory is a symlink. Choose a real QA output directory." >&2
  exit 2
fi

python3 - "$invoice_origin" <<'PY'
import sys
from urllib.parse import urlsplit
u=urlsplit(sys.argv[1])
if u.scheme!='https' or u.hostname!='sabiha-hub-qa-invoices.pages.dev' or u.path not in ('','/') or u.query or u.fragment or u.username or u.password or u.port:
    raise SystemExit('Refusing staging build: invoice portal must be the approved HTTPS QA Pages host.')
PY
curl -fsS --max-time 10 "$invoice_origin/portal.js" -o "$temp_dir/invoice-portal.js"
rg -q 'resolve_invoice_document' "$temp_dir/invoice-portal.js"

python3 tools/staging_web_guard.py --output "$defines_file"
mkdir -p "$output_dir"
flutter_args=(build web --release
  --dart-define-from-file="$defines_file" \
  --dart-define="INVOICE_PORTAL_ORIGIN=$invoice_origin")
if [[ "${CASHIER_KIOSK_MODE:-false}" == "true" ]]; then
  flutter_args+=(--dart-define=CASHIER_KIOSK_MODE=true)
fi
flutter "${flutter_args[@]}" --output="$output_dir"

test -s "$output_dir/index.html"
test -s "$output_dir/flutter_bootstrap.js"
test -s "$output_dir/main.dart.js" || test -s "$output_dir/main.dart.mjs"
echo "Staging web artifact built at $output_dir. It has not been uploaded or deployed."
