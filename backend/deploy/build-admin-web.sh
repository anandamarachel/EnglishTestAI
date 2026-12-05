#!/usr/bin/env bash
# Build the web admin for the server, on a computer with Flutter (not on the server).
# Usage (from the repository root or anywhere):
#   backend/deploy/build-admin-web.sh englishday.koreacentral.cloudapp.azure.com
# Output: admin/build/web, then upload it (deploy/README.md, "Web admin").
set -euo pipefail
domain="${1:?Usage: build-admin-web.sh <domain>}"
cd "$(dirname "$0")/../../admin"

if command -v fvm >/dev/null 2>&1; then
  flutter=(fvm spawn 3.41.9)
else
  flutter=(flutter)
fi

"${flutter[@]}" pub get
# Served at https://<domain>/admin/ ; the API is on the same domain, so no CORS is needed.
"${flutter[@]}" build web --release --base-href /admin/ \
  --dart-define=API_BASE_URL="https://${domain}/api/v1"
echo "Built admin/build/web for https://${domain}/admin/"
