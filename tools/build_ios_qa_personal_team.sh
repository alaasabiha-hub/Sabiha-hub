#!/bin/zsh
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
QA_DEFINES="$PROJECT_ROOT/local-config/firebase-qa-dart-defines.json"
INVOICE_ORIGIN="${QA_INVOICE_PORTAL_ORIGIN:-https://sabiha-hub-qa-invoices.pages.dev}"
if [[ ! -f "$QA_DEFINES" ]]; then
  echo "Missing local QA defines. Restore Firebase QA config and Supabase QA publishable config first."
  exit 2
fi
python3 - "$INVOICE_ORIGIN" <<'PY'
import sys
from urllib.parse import urlparse
u=urlparse(sys.argv[1])
if u.scheme!='https' or u.hostname!='sabiha-hub-qa-invoices.pages.dev' or u.path not in ('','/') or u.query or u.fragment or u.username or u.password or u.port:
    raise SystemExit('Refusing QA iOS build: invoice portal is not the approved HTTPS QA Pages host.')
PY
curl -fsS --max-time 10 "$INVOICE_ORIGIN/portal.js" | grep -q 'resolve_invoice_document'
cd "$PROJECT_ROOT"
flutter build ios --debug --flavor qa-free --no-codesign \
  --dart-define-from-file="$QA_DEFINES" \
  --dart-define=IOS_QA_DISABLE_PUSH=true \
  --dart-define="INVOICE_PORTAL_ORIGIN=$INVOICE_ORIGIN"
open "$PROJECT_ROOT/ios/Runner.xcworkspace"
echo "QA iOS app built without code signing; select the qa-free scheme and your Personal Team in Xcode to install on iPhone."
