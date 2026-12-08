# Codeneir Mail (inbox.codeneir.com)

Self-hosted, multi-account webmail built on **Cypht 2.15.0** with **MariaDB**, exposed only through a **Cloudflare Tunnel** and protected by **Cloudflare Access** plus a small **JWT guard**.

The existing `codeneir.com` site, PM2 process, Nginx sites, and other Docker containers are not modified. This stack lives in its own Compose project named `codeneir-inbox`.

## Architecture

```text
Browser -> Cloudflare Access (One-time PIN) -> Tunnel codeneir-inbox
        -> JWT guard :8080 -> Cypht :80 -> MariaDB (private)
Cypht  -> shared hosting IMAP 993 / SMTP 465 or 587 -> existing mailboxes
```

- No public origin ports are opened for the inbox.
- Cypht and MariaDB have no published ports.
- The JWT guard validates `Cf-Access-Jwt-Assertion` and adds `no-store` to authenticated HTML/JSON responses.
- Inbound mail and MX/SPF/DKIM/DMARC records are untouched.

## Verified Cloudflare resources

| Resource | Value |
| --- | --- |
| Tunnel | `4ab1db77-1baf-4a56-ad7b-fdcd5d8f05f8` (`codeneir-inbox`) |
| Tunnel ingress | `inbox.codeneir.com` -> `http://guard:8080` |
| DNS | `inbox.codeneir.com` CNAME to the tunnel, proxied |
| Access team domain | `codeneir-inbox.cloudflareaccess.com` |
| Access app ID | `ee1bcec3-65e4-4296-bfa2-47d92ac16625` |
| Access AUD | `e161c64b6c8a72de91e5d4a48556984aebd27831328917614a5bcf93fef4ae8e` |
| Access policy | Allow `Dimuthuthushan@gmail.com` and `contact@codeneir.com` |
| Existing tunnel | `codeneir-test` untouched (routes `dev.codeneir.com`) |
| Access IdP | One-time PIN `8ad9f3e9-1206-4a5f-b194-d98cd5a8e783` |

Root-only local files created during provisioning:

- `/root/.cf_api_token` — Cloudflare API token used for setup. Rotate after handover.
- `/root/.cf_tunnel_token` — connector token for the `codeneir-inbox` tunnel.
- `/root/.cf_access_team` — team domain.
- `/root/.cf_access_aud` — JWT audience.
- `/root/.cf_access_app_id` — Access application ID.
- `/root/.codeneir-inbox-backup.key` — generated on first backup; store offline.

## Files

```text
inbox/
  docker-compose.yml          production stack, no published ports
  docker-compose.local.yml    publishes Cypht on 127.0.0.1:8080 for private testing
  .env.example                template, no secrets
  cloudflared/
    config.example.yml        reference only; tunnel uses remote config
  jwt-guard/
    Dockerfile
    package.json
    server.mjs
  scripts/
    init-env.sh
    deploy.sh
    backup.sh
    restore.sh
    verify.sh
  README.md
```

## Prerequisites

- Docker 29.x and Docker Compose v5.x (verified on this VPS).
- Root or `sudo` to read `/root/.cf_*` and write root-only secrets.
- Outbound access from the VPS to the mail host on `993`, `465`, or `587`.
- Cloudflare Tunnel and Access already provisioned (done via API).

## First-time setup

1. Generate the environment file:

   ```bash
   cd /root/codeneir/inbox
   sudo bash scripts/init-env.sh
   ```

   This writes `inbox/.env` with mode `600`, random admin and database passwords, and imports the tunnel token and Access audience from the root-only files. The admin password is **not printed**; read it from `.env` when needed.

2. Run a private test with one mailbox:

   ```bash
   sudo docker compose -f docker-compose.yml -f docker-compose.local.yml up -d db cypht
   sudo docker compose -f docker-compose.yml -f docker-compose.local.yml ps
   ```

   Forward port `8080` through VS Code or SSH and open `http://127.0.0.1:8080`.

   - Username: `admin`
   - Password: value of `AUTH_PASSWORD` in `inbox/.env`

3. Add the verified mailbox in Cypht:

   | Setting | Value |
   | --- | --- |
   | Email | `contact@codeneir.com` |
   | IMAP host | `business135-1.web-hosting.com` |
   | IMAP port | `993`, SSL/TLS |
   | SMTP host | `business135-1.web-hosting.com` |
   | SMTP port | `465` SSL/TLS or `587` STARTTLS |
   | Username | `contact@codeneir.com` |
   | Password | mailbox password from the hosting panel |

   Use `business135-1.web-hosting.com` rather than `mail.codeneir.com` so strict certificate verification passes. The shared-hosting certificate is issued for `*.web-hosting.com`. If `mail.codeneir.com` must be used, enable Cypht's "Accept an invalid certificate" option for that server.

   Verify the unified inbox, individual inbox, sending, and reply identity.

4. Stop the local-only test (keeps data volumes):

   ```bash
   sudo docker compose -f docker-compose.yml -f docker-compose.local.yml down
   ```

5. Start production, including the guard and tunnel:

   ```bash
   sudo bash scripts/deploy.sh
   sudo bash scripts/verify.sh
   ```

6. Open `https://inbox.codeneir.com`, complete the Cloudflare Access One-time PIN, then sign in to Cypht.

## Adding more accounts

Inside Cypht, use the account/server settings to add each mailbox:

- IMAP host, port, and TLS mode.
- SMTP host, port, and TLS mode.
- Username and password.
- Display name and sending identity.

Cypht stores the account configuration encrypted in MariaDB. Added accounts survive logout, login, and container restart. Replying automatically uses the account that received the message; verify after each addition.

### Mailbox readiness

- `contact@codeneir.com` — verified: `business135-1.web-hosting.com` on `993` and `465` passes strict TLS certificate verification. `mail.codeneir.com` also connects but fails hostname verification because the certificate is `*.web-hosting.com`.
- `difesaspam.it` and `statopermesso.it` — no MX records found. Confirm the correct mail host before onboarding.
- `voicerepcounter.com` — MX hosts `mx1/2/3-hosting.jellyfish.systems` block `993`, `465`, and `587` from this VPS IP. Request a whitelist or provide the correct host.
- Do not modify MX, SPF, DKIM, or DMARC records.

## Security model

- **No public origin:** tunnel-only ingress; no ports are published in production.
- **JWT validation:** the guard verifies signature, issuer, audience, and expiry using the Access team JWKS, then strips the Access header before proxying.
- **No-store:** authenticated HTML/JSON responses carry `Cache-Control: no-store`.
- **Access policy:** only the named emails are allowed; Cloudflare Access provides the login gate.
- **MFA caveat:** the current policy uses Cloudflare's built-in One-time PIN (email OTP). True IdP-based MFA requires configuring an identity provider such as Google, GitHub, or Okta in Cloudflare Zero Trust.
- **Credential encryption:** Cypht encrypts the full user-settings record, including IMAP/SMTP passwords, with `Hm_Crypt` (AES-256-CBC + HMAC-SHA512, PBKDF2). The key derives from the central Cypht login password. Sessions are encrypted too.
- **Secrets:** `.env` is mode `600` and gitignored. Never commit it.
- **Existing services:** PM2, Nginx, and all other Docker containers are untouched.

## Backup and restore

Create an encrypted backup:

```bash
cd /root/codeneir/inbox
sudo bash scripts/backup.sh
```

This dumps MariaDB, archives `/var/lib/hm3`, encrypts both with AES-256-CBC using `/root/.codeneir-inbox-backup.key`, and stores them in `inbox/backups/`.

Restore one file:

```bash
sudo bash scripts/restore.sh backups/db-YYYYMMDDTHHMMSSZ.sql.enc
sudo bash scripts/restore.sh backups/cypht-data-YYYYMMDDTHHMMSSZ.tar.gz.enc
```

Store the backup key offline. Without it, encrypted backups cannot be restored.

## Reversibility

Stop the stack without deleting data:

```bash
sudo docker compose down
```

Remove the stack and its volumes (destroys data):

```bash
sudo docker compose down -v
```

To fully decommission, delete the `inbox` DNS CNAME, the `codeneir-inbox` tunnel, and the `Codeneir Mail` Access application. Do **not** remove the existing `codeneir-test` tunnel or any other site.

## Verified test results (2026-12-08)

| Test | Result |
| --- | --- |
| Cypht login page on 127.0.0.1:8080 | Pass |
| MariaDB schema and central admin bootstrap | Pass; `admin` user created |
| Cypht admin login | Pass; 303 to home with Logout link |
| Container IMAP/SMTP reachability | Pass; strict TLS to `business135-1.web-hosting.com` on 993 and 465; 587 open |
| JWT guard without or with a forged JWT | Pass; both return 401 |
| JWT guard health | Pass; `jwt=enabled`, `configured=true` |
| Cloudflare Tunnel | Pass; healthy with four connections |
| Cloudflare Access login page | Pass; One-time PIN email form with "Send login code" |
| Direct origin on VPS IP:8080 | Blocked as intended; no host listener |
| Encrypted backup and decrypt | Pass |
| Restore into temporary database | Pass; one user, `admin` |
| Restart persistence | Pass; `admin` remains after restart |
| Existing codeneir.com and portfolio | Pass; HTTP 200 |
| PM2 codeneir process | Pass; online |

Not yet tested end-to-end: the actual mailbox login, because the mailbox password was not supplied. Add `contact@codeneir.com` in the Cypht UI using `business135-1.web-hosting.com` and the mailbox password.

## Host hardening notes

- No new inbound ports were opened. Only Nginx `80`/`443` and the existing loopback MariaDB `3306` are listening.
- All inbox containers run with `no-new-privileges:true`.
- `inbox/.env` is mode `600`, owned by root.
- UFW is inactive. It was intentionally not enabled to avoid disrupting existing Docker-published services. If enabling UFW, allow SSH plus `80`/`443` first and verify all existing sites.
- Cloudflare Access and One-time PIN protect the edge. Fail2ban is optional.

## Manual actions

1. Add `contact@codeneir.com` in Cypht with `business135-1.web-hosting.com`, ports `993`/`465`, and the mailbox password. Test unified inbox, individual inbox, sending, and reply identity.
2. Confirm MX and mail host settings for `difesaspam.it`, `statopermesso.it`, and `voicerepcounter.com`.
3. For IdP-based MFA instead of email One-time PIN, configure Google, GitHub, or Okta in Cloudflare Zero Trust and attach it to the `Codeneir Mail` app.
4. Rotate `/root/.cf_api_token` after setup.
5. Copy `/root/.codeneir-inbox-backup.key` to an offline secure location.

## Troubleshooting

- Container logs: `sudo docker compose logs -f cypht guard cloudflared`
- Health: `sudo bash scripts/verify.sh`
- Guard returns `401`: confirm `CF_ACCESS_TEAM_DOMAIN` and `CF_ACCESS_AUD` match the Access app.
- Tunnel returns `1033` or `502`: check `cloudflared` logs and confirm the guard is healthy.
- Login loops or origin errors: set `DISABLE_ORIGIN_CHECK=true` in `.env`, run `sudo docker compose up -d`, and retest. Document the change.
- Cookie problems: confirm `COOKIE_DOMAIN=inbox.codeneir.com` and `COOKIE_PATH=/`.
- TLS hostname mismatch: use `business135-1.web-hosting.com` for IMAP/SMTP, or enable "Accept an invalid certificate" in the server settings when only `mail.codeneir.com` is available.
- "Authentication failed / Could not save server" with `SMTP connection failed to codeneir.com:465`: the server address is wrong. Use `business135-1.web-hosting.com`; `codeneir.com` points to the website/CDN and times out on mail ports.
- Database shell: `sudo docker compose exec db mariadb -u root -p` (use `DB_ROOT_PASSWORD`).

## Pinned versions

| Component | Reference |
| --- | --- |
| Cypht | `cypht/cypht:2.15.0@sha256:3ba9247d42aa2906ab94eb49cf72bcef5914fe1b89e833d5a95b2644a9677c18` |
| MariaDB | `mariadb:11.4.4@sha256:d21c7a73ce3b907ce41f9aefc4f6689de36ac477d3ed12b9c552ef39f8caeac0` |
| Node guard base | `node:20-alpine@sha256:fb4cd12c85ee03686f6af5362a0b0d56d50c58a04632e6c0fb8363f609372293` |
| cloudflared | `cloudflare/cloudflared:2026.12.0@sha256:cfe98613e211b393c5dd7dfd7adc4d302a16d87d7601b5f193edf343cc1e0254` |
| jose | `6.3.0` |
