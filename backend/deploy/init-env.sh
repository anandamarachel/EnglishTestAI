#!/usr/bin/env bash
# Create the server's .env from env.production.example with random secrets.
# Usage (in the backend folder): deploy/init-env.sh your-domain.example.com
set -euo pipefail
cd "$(dirname "$0")/.."

domain="${1:?Usage: deploy/init-env.sh <domain>}"
if [ -e .env ]; then
  echo ".env already exists; not touching it." >&2
  exit 1
fi

umask 077
sed -e "s|replace-with-your-domain|${domain}|g" \
    -e "s|^POSTGRES_PASSWORD=.*|POSTGRES_PASSWORD=$(openssl rand -hex 32)|" \
    -e "s|^JWT_SECRET=.*|JWT_SECRET=$(openssl rand -hex 48)|" \
    deploy/env.production.example > .env
echo "Created .env for ${domain}. Now add ROUTER_API_KEY: nano .env"
