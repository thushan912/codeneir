#!/usr/bin/env bash
# Generate inbox/.env with strong random credentials and the Cloudflare values
# already provisioned on this host. Run as root so it can read /root/.cf_* files.
set -euo pipefail

cd "$(dirname "$0")/.."

if [ -f .env ]; then
  echo "inbox/.env already exists. Refusing to overwrite." >&2
  exit 1
fi

TUNNEL_TOKEN="$(cat /root/.cf_tunnel_token 2>/dev/null || true)"
TEAM_DOMAIN="$(cat /root/.cf_access_team 2>/dev/null || echo 'codeneir-inbox.cloudflareaccess.com')"
AUD="$(cat /root/.cf_access_aud 2>/dev/null || true)"

if [ -z "$TUNNEL_TOKEN" ] || [ -z "$AUD" ]; then
  echo "Missing Cloudflare tunnel token or Access AUD." >&2
  echo "Expected /root/.cf_tunnel_token and /root/.cf_access_aud." >&2
  exit 1
fi

ADMIN_PASSWORD="$(openssl rand -hex 24)"
DB_ROOT_PASSWORD="$(openssl rand -hex 32)"
DB_PASSWORD="$(openssl rand -hex 32)"

umask 077
cat > .env <<EOF
APP_NAME="Codeneir Mail"
ENABLE_DEBUG=false
LOG_LEVEL=WARNING
LOG_FILE=

DB_ROOT_PASSWORD=${DB_ROOT_PASSWORD}
DB_NAME=cypht
DB_USER=cypht
DB_PASSWORD=${DB_PASSWORD}

SESSION_TYPE=DB
AUTH_TYPE=DB
USER_CONFIG_TYPE=DB
USER_SETTINGS_DIR=/var/lib/hm3/users
ATTACHMENT_DIR=/var/lib/hm3/attachments

AUTH_USERNAME=admin
AUTH_PASSWORD=${ADMIN_PASSWORD}
ADMIN_USERS=admin

DEFAULT_SETTING_TIMEZONE=Europe/Rome
DEFAULT_SETTING_LANGUAGE=en
DEFAULT_SETTING_NO_PASSWORD_SAVE=false

DISABLE_IP_CHECK=false
DISABLE_ORIGIN_CHECK=false
ALLOW_EXTERNAL_IMAGE_SOURCES=false
SINGLE_SERVER_MODE=false

ENABLE_REDIS=false
ENABLE_MEMCACHED=false
ALLOW_SESSION_CACHE=false
CACHE_CLASS=

COOKIE_DOMAIN=inbox.codeneir.com
COOKIE_PATH=/

CYPHT_MODULES=core,contacts,local_contacts,ldap_contacts,gmail_contacts,feeds,jmap,imap,smtp,account,idle_timer,desktop_notifications,calendar,themes,nux,developer,profiles,imap_folders,sievefilters,tags,history,scheduled_sends

CF_ACCESS_TEAM_DOMAIN=${TEAM_DOMAIN}
CF_ACCESS_AUD=${AUD}
GUARD_DISABLED=false

TUNNEL_TOKEN=${TUNNEL_TOKEN}

CYPHT_ADMIN_USER=admin
CYPHT_BASE_URL=https://inbox.codeneir.com
EOF

chmod 600 .env

echo "Wrote inbox/.env with mode 600."
echo "Central Cypht user: admin"
echo "Admin password: stored in inbox/.env as AUTH_PASSWORD (not printed)."
echo "Cloudflare team domain: ${TEAM_DOMAIN}"
echo "Tunnel token and Access AUD imported from root-only files."
