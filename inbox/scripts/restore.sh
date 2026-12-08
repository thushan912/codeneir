#!/usr/bin/env bash
# Restore one encrypted backup produced by backup.sh.
# Usage: scripts/restore.sh backups/db-YYYYMMDDTHHMMSSZ.sql.enc
#        scripts/restore.sh backups/cypht-data-YYYYMMDDTHHMMSSZ.tar.gz.enc
set -euo pipefail

cd "$(dirname "$0")/.."
# shellcheck disable=SC1091
source .env

if [ "$#" -ne 1 ]; then
  echo "Usage: $0 <backup-file.enc>" >&2
  exit 1
fi

BACKUP_FILE="$1"
KEY_FILE="${BACKUP_KEY_FILE:-/root/.codeneir-inbox-backup.key}"

[ -f "$BACKUP_FILE" ] || { echo "Missing backup file: $BACKUP_FILE" >&2; exit 1; }
[ -f "$KEY_FILE" ] || { echo "Missing key file: $KEY_FILE" >&2; exit 1; }

TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT

openssl enc -d -aes-256-cbc -pbkdf2 -in "$BACKUP_FILE" -out "$TMP" -pass file:"$KEY_FILE"

echo "This will overwrite the current inbox database or data volume."
read -r -p "Type RESTORE to continue: " confirm
[ "$confirm" = "RESTORE" ] || { echo "Aborted."; exit 1; }

if file "$TMP" | grep -q 'gzip compressed'; then
  echo "=== Restoring /var/lib/hm3 ==="
  docker compose exec -T cypht tar xzf - -C /var/lib/hm3 < "$TMP"
else
  echo "=== Restoring database ==="
  docker compose exec -T db mariadb -u root -p"$DB_ROOT_PASSWORD" "$DB_NAME" < "$TMP"
fi

echo "=== Restarting Cypht ==="
docker compose restart cypht
echo "Restore complete."
