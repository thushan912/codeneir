#!/usr/bin/env bash
# Encrypted backup of the Cypht database and /var/lib/hm3 data volume.
set -euo pipefail

cd "$(dirname "$0")/.."
# shellcheck disable=SC1091
source .env

BACKUP_DIR="${BACKUP_DIR:-./backups}"
KEY_FILE="${BACKUP_KEY_FILE:-/root/.codeneir-inbox-backup.key}"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"

mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"

if [ ! -f "$KEY_FILE" ]; then
  umask 077
  openssl rand -hex 48 > "$KEY_FILE"
  chmod 600 "$KEY_FILE"
  echo "Generated backup encryption key: $KEY_FILE"
  echo "Store a copy offline. Backups cannot be restored without it."
fi

DB_FILE="$BACKUP_DIR/db-$STAMP.sql"
DATA_FILE="$BACKUP_DIR/cypht-data-$STAMP.tar.gz"

echo "=== Dumping database ==="
docker compose exec -T db mariadb-dump -u root -p"$DB_ROOT_PASSWORD" \
  --single-transaction --routines --triggers "$DB_NAME" > "$DB_FILE"

echo "=== Archiving /var/lib/hm3 ==="
docker compose exec -T cypht tar czf - -C /var/lib/hm3 . > "$DATA_FILE"

echo "=== Encrypting ==="
openssl enc -aes-256-cbc -pbkdf2 -salt -in "$DB_FILE" -out "$DB_FILE.enc" -pass file:"$KEY_FILE"
openssl enc -aes-256-cbc -pbkdf2 -salt -in "$DATA_FILE" -out "$DATA_FILE.enc" -pass file:"$KEY_FILE"

if command -v shred >/dev/null 2>&1; then
  shred -u "$DB_FILE" "$DATA_FILE"
else
  rm -f "$DB_FILE" "$DATA_FILE"
fi

echo "Encrypted backups written:"
echo "  $DB_FILE.enc"
echo "  $DATA_FILE.enc"
