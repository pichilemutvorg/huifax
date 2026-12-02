#!/usr/bin/env bash
#
# Backs up what a HUIFAX installation cannot rebuild from the repository:
# the SQLite database, the uploaded images and .env.
#
#   bash /srv/huifax/deploy/backup.sh
#
# Settings (environment variables):
#   HUIFAX_BACKUP_DIR    Where archives are written. Default: /var/backups/huifax.
#   HUIFAX_BACKUP_KEEP   Days to keep old archives. Default: 14.

set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="${HUIFAX_BACKUP_DIR:-/var/backups/huifax}"
KEEP="${HUIFAX_BACKUP_KEEP:-14}"

[ "$(id -u)" -eq 0 ] || { echo 'Error: run this script as root.' >&2; exit 1; }

umask 077
install -d -m 0700 "$DEST"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# A consistent copy even while the application is writing (WAL mode).
sqlite3 "$APP_DIR/database/database.sqlite" ".backup '$work/database.sqlite'"
cp "$APP_DIR/.env" "$work/env"

archive="$DEST/huifax-$(date +%Y%m%d-%H%M%S).tar.gz"
tar -czf "$archive" -C "$work" database.sqlite env -C "$APP_DIR/storage/app" public

find "$DEST" -name 'huifax-*.tar.gz' -mtime "+$KEEP" -delete

echo "Backup written to $archive"
