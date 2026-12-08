#!/usr/bin/env bash
# Start or update the Codeneir Mail stack. This only touches the
# codeneir-inbox Compose project and never PM2, Nginx, or other containers.
set -euo pipefail

cd "$(dirname "$0")/.."

if [ ! -f .env ]; then
  echo "inbox/.env is missing. Run scripts/init-env.sh first." >&2
  exit 1
fi

echo "=== Pulling pinned images ==="
docker compose pull

echo "=== Building JWT guard ==="
docker compose build guard

echo "=== Starting stack ==="
docker compose up -d --wait --remove-orphans

echo "=== Status ==="
docker compose ps
