#!/usr/bin/env bash
# Read-only verification of the Codeneir Mail stack and public endpoint.
set -euo pipefail

cd "$(dirname "$0")/.."
# shellcheck disable=SC1091
source .env

echo "=== Compose status ==="
docker compose ps

echo "=== Cypht internal health ==="
if docker compose exec -T cypht curl -fsS http://127.0.0.1/ >/dev/null 2>&1; then
  echo "OK"
else
  echo "FAIL"
fi

echo "=== JWT guard internal health ==="
docker compose exec -T guard wget -qO- http://127.0.0.1:8080/__guard_health || echo "FAIL"

echo "=== cloudflared recent logs ==="
docker compose logs --tail=20 cloudflared || true

echo "=== DNS for inbox.codeneir.com ==="
dig +short inbox.codeneir.com || true

echo "=== Public endpoint status ==="
curl -s -o /dev/null -w '%{http_code}\n' https://inbox.codeneir.com/ || true

echo "=== Direct origin check (should be unreachable) ==="
HOST_IP="$(hostname -I 2>/dev/null | awk '{print $1}')"
if [ -n "$HOST_IP" ]; then
  curl -s -m 3 -o /dev/null -w '%{http_code}\n' "http://${HOST_IP}:8080/" || echo "unreachable (expected)"
fi

echo "=== Done ==="
