#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
QA_DEFINES="$ROOT_DIR/local-config/firebase-qa-dart-defines.json"
OUTPUT_DIR="${1:-$ROOT_DIR/build/qa-cashier-acceptance-$(date +%Y%m%d)}"
if [[ "$OUTPUT_DIR" != /* ]]; then
  OUTPUT_DIR="$ROOT_DIR/$OUTPUT_DIR"
fi
INVOICE_ORIGIN="${QA_INVOICE_PORTAL_ORIGIN:-https://sabiha-hub-qa-invoices.pages.dev}"

if [[ ! -f "$QA_DEFINES" ]]; then
  echo "QA config missing: $QA_DEFINES" >&2
  exit 2
fi
python3 - "$QA_DEFINES" "$INVOICE_ORIGIN" <<'PY'
import json, sys
from urllib.parse import urlparse
cfg=json.load(open(sys.argv[1], encoding='utf-8'))
url=urlparse(cfg.get('SUPABASE_URL',''))
project=cfg.get('SUPABASE_URL','').split('//')[-1].split('.')[0]
if cfg.get('APP_ENV')!='staging' or cfg.get('ALLOW_REMOTE_STAGING')!='true':
    raise SystemExit('Refusing cashier build: QA staging flags are missing.')
if url.scheme!='https' or url.hostname!='aspijgoujajgyfgvdcav.supabase.co':
    raise SystemExit('Refusing cashier build: configured Supabase project is not the approved QA project.')
key=cfg.get('SUPABASE_PUBLISHABLE_KEY','')
if not key.startswith('sb_publishable_'):
    raise SystemExit('Refusing cashier build: publishable QA key is missing.')
invoice=urlparse(sys.argv[2])
if invoice.scheme!='https' or invoice.hostname!='sabiha-hub-qa-invoices.pages.dev' or invoice.path not in ('','/') or invoice.query or invoice.fragment or invoice.username or invoice.password or invoice.port:
    raise SystemExit('Refusing cashier build: invoice portal is not the approved HTTPS QA Pages host.')
print('Building isolated QA cashier kiosk only.')
PY
curl -fsS --max-time 10 "$INVOICE_ORIGIN/portal.js" | rg -q 'resolve_invoice_document'
cd "$ROOT_DIR"
flutter build web --release --no-wasm-dry-run \
  --dart-define-from-file="$QA_DEFINES" \
  --dart-define=CASHIER_KIOSK_MODE=true \
  --dart-define="INVOICE_PORTAL_ORIGIN=$INVOICE_ORIGIN" \
  --output="$OUTPUT_DIR"

# Keep the QA cashier URL stable across dated release builds. The local QA
# server serves build/qa-cashier-current; move the symlink only after a
# successful build so a failed build cannot replace the last working version.
case "$OUTPUT_DIR" in
  "$ROOT_DIR"/build/qa-cashier-*) ;;
  *)
    echo "Refusing stable QA alias: output must be a dated directory under build/qa-cashier-*" >&2
    exit 2
    ;;
esac
CURRENT_LINK="$ROOT_DIR/build/qa-cashier-current"
NEXT_LINK="$ROOT_DIR/build/.qa-cashier-current.next"
rm -f "$NEXT_LINK"
ln -s "$OUTPUT_DIR" "$NEXT_LINK"
python3 - "$NEXT_LINK" "$CURRENT_LINK" "$OUTPUT_DIR" <<'PY'
import os, sys
next_link, current_link, expected = sys.argv[1:]
if not os.path.islink(next_link) or os.readlink(next_link) != expected:
    raise SystemExit('Refusing to replace the stable QA cashier link: staged target mismatch.')
os.replace(next_link, current_link)
if os.path.realpath(current_link) != os.path.realpath(expected):
    raise SystemExit('Stable QA cashier link does not resolve to the newly built release.')
PY
echo "Stable QA cashier build updated: $CURRENT_LINK -> $OUTPUT_DIR"
