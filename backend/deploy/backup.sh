#!/usr/bin/env bash
# Back up the database and the private audio into backend/backups/, keeping 14 days.
# Run it in the backend folder: deploy/backup.sh  (make prod-backup does the same).
set -euo pipefail
cd "$(dirname "$0")/.."

umask 077
mkdir -p backups
stamp="$(date +%Y%m%d-%H%M%S)"

docker compose exec -T db sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" --no-owner' \
  | gzip > "backups/db-${stamp}.sql.gz.tmp"
mv "backups/db-${stamp}.sql.gz.tmp" "backups/db-${stamp}.sql.gz"

docker run --rm -v "${COMPOSE_PROJECT_NAME:-english-practice}_media_data":/media:ro -v "$PWD/backups":/out \
  alpine:3.22 tar czf "/out/media-${stamp}.tar.gz" -C /media .

find backups -name 'db-*.sql.gz' -mtime +14 -delete
find backups -name 'media-*.tar.gz' -mtime +14 -delete
echo "Saved backups/db-${stamp}.sql.gz and backups/media-${stamp}.tar.gz"
