#!/usr/bin/env bash
# Logical backup to ./backups (pg_dump custom format). Cron: 15 2 * * * cd /srv/app && scripts/backup.sh >> backups/backup.log 2>&1
# Dumps hold personal data: keep ./backups private and copy off-host. Keys/.env are NOT included: store them apart.
set -euo pipefail
cd "$(dirname "$0")/.."
KEEP_DAYS="${BACKUP_KEEP_DAYS:-14}"
DIR=backups
mkdir -p "$DIR"; chmod 700 "$DIR"; umask 077
out="$DIR/app-$(date -u +%Y%m%dT%H%M%SZ).dump"; tmp="$out.partial"
trap 'rm -f "$tmp"' EXIT
# </dev/null: exec -T would otherwise swallow the caller's stdin.
docker compose exec -T postgres sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc -Z 6 --no-owner --no-acl' < /dev/null > "$tmp"
docker compose exec -T postgres pg_restore --list < "$tmp" > /dev/null   # truncated dump fails here
mv "$tmp" "$out"
sha256sum "$out" | sed "s|$DIR/||" > "$out.sha256"
find "$DIR" -maxdepth 1 -name 'app-*.dump*' -mtime +"$KEEP_DAYS" -delete
echo "$(date -u +%FT%TZ) backup ok: $out ($(du -h "$out" | cut -f1))"
