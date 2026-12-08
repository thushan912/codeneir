# Codeneir Mail Inbox Architecture

## 0. Status

Direction approved: deploy **Cypht 2.x** at `https://inbox.codeneir.com`.

Architecture corrections applied:

- Pinned official Cypht 2.x release and Docker image digests.
- Environment-based Cypht configuration, not legacy `hm3.ini`.
- Cloudflare Tunnel plus Cloudflare Access with MFA and JWT validation.
- No public origin ports for the inbox.
- MariaDB private with persistent storage and health checks.
- Staged rollout: inspect VPS, verify outbound mail, deploy privately, test one mailbox, then add the rest.
- No custom React webmail application.

## 1. Goal

Provide a self-hosted, multi-account webmail client at `https://inbox.codeneir.com` that:

- Uses one central Cypht login to manage several mailboxes.
- Shows a unified inbox across all connected accounts.
- Provides individual inbox access for each email address.
- Switches between accounts and domains without logging out.
- Sends mail from the correct identity per account.
- Keeps the existing shared-hosting mail infrastructure unchanged.
- Requires no MX, SPF, DKIM, or DMARC changes.

Out of scope:

- Running our own SMTP or IMAP mail server.
- Migrating existing mailboxes or DNS mail records.
- Building a custom email client UI.

## 2. Locked decisions

| Decision | Value |
| --- | --- |
| Webmail | Cypht 2.x, latest verified stable from official repository |
| Image policy | Pin tag and digest for every image |
| Cypht config | Official environment-based configuration |
| Orchestration | Docker Compose, dedicated project |
| Database | MariaDB, private, persistent volume |
| Edge access | Cloudflare Tunnel and Cloudflare Access MFA |
| Origin validation | JWT guard validating `Cf-Access-Jwt-Assertion` |
| Public origin ports | None for the inbox |
| Existing site | Untouched: PM2, Nginx, Docker services, mail DNS |

## 3. System context

```mermaid
flowchart LR
    U[You on browser or mobile] -->|HTTPS| CF[Cloudflare edge plus Access MFA]
    CF -->|Tunnel| TUN[cloudflared container]
    TUN -->|Internal HTTP| JWT[JWT guard container]
    JWT -->|Internal HTTP| CY[Cypht container]
    CY -->|MariaDB 3306 internal| DB[MariaDB container]
    CY -->|IMAP 993 TLS| MH[Shared hosting mail server]
    CY -->|SMTP 465 or 587 TLS| MH
    MH -->|Inbound mail unchanged| MB[Existing mailboxes]
```

Inbound mail never touches the VPS. The shared hosting keeps receiving mail exactly as it does today. The VPS is only a client.

## 4. Deployment topology

```mermaid
flowchart TB
    subgraph VPS[Contabo VPS Ubuntu 24.04]
        subgraph NET[Docker Compose project codeneir-inbox]
            TUN[cloudflared egress only]
            JWT[JWT guard internal]
            CY[Cypht internal]
            DB[MariaDB internal]
            TUN --> JWT
            JWT --> CY
            CY --> DB
        end
    end
    CF[Cloudflare DNS plus Access] --> TUN
    CY --> OUT[Outbound IMAP and SMTP to shared hosting]
```

Public surface:

- No inbound ports are opened for the inbox.
- `cloudflared` makes outbound-only connections to Cloudflare.
- Cypht and MariaDB have no published ports.
- Cypht may optionally bind to `127.0.0.1:8080:80` for local debugging only, never exposed externally and never used by the tunnel.
- The existing Nginx sites and PM2 processes for `codeneir.com` are not modified.

## 5. Components

| Component | Role | Notes |
| --- | --- | --- |
| Cloudflare DNS | Resolve `inbox.codeneir.com` | CNAME to the tunnel, proxied |
| Cloudflare Access | Identity gate with MFA | Allow only named users |
| cloudflared | Outbound tunnel | Egress only, no inbound ports |
| JWT guard | Validate Access JWT at origin | Small auth proxy, not a webmail UI |
| Cypht | Webmail UI and IMAP/SMTP client | Multi-account, unified inbox |
| MariaDB | Cypht users, sessions, settings | Private, persistent volume, health check |
| Shared hosting | Real mail store | Unchanged |

## 6. Data flows

### Login and read mail

```mermaid
sequenceDiagram
    participant B as Browser
    participant CF as Cloudflare Access
    participant TUN as cloudflared
    participant JWT as JWT guard
    participant CY as Cypht
    participant DB as MariaDB
    participant IMAP as Shared hosting IMAP
    B->>CF: GET inbox.codeneir.com
    CF->>B: MFA challenge and allow decision
    B->>TUN: Request with Access cookie
    TUN->>JWT: Forward with Cf-Access-Jwt-Assertion
    JWT->>JWT: Verify signature audience and expiry
    JWT->>CY: Proxy without Access header
    CY->>DB: Load session and account settings
    CY->>IMAP: Fetch messages over IMAP TLS 993
    IMAP-->>CY: Message data
    CY-->>B: Rendered inbox with no-store cache
```

### Send mail

```mermaid
sequenceDiagram
    participant B as Browser
    participant CY as Cypht
    participant DB as MariaDB
    participant SMTP as Shared hosting SMTP
    B->>CY: Compose and send
    CY->>DB: Read account credentials and identity
    CY->>SMTP: SMTP TLS 465 or 587 with auth
    SMTP-->>CY: Accepted
    CY-->>B: Sent confirmation
```

## 7. Network and port matrix

| Direction | Port | Purpose | Exposure |
| --- | --- | --- | --- |
| Inbound | 443 | Webmail HTTPS | Cloudflare edge only, no origin listen |
| Outbound | 7844 | cloudflared to Cloudflare | Egress only |
| Internal | 8080 | JWT guard to Cypht | Docker network only |
| Local | 8080 | Optional Cypht debug bind | `127.0.0.1` only |
| Internal | 3306 | Cypht to MariaDB | Docker network only |
| Outbound | 993 | IMAP TLS | Shared hosting |
| Outbound | 465 or 587 | SMTP TLS | Shared hosting |

## 8. DNS, TLS, and Access

### Cloudflare Tunnel

- Create a named tunnel for the inbox.
- Route `inbox.codeneir.com` to the JWT guard service inside the Compose network.
- Store the tunnel token in `.env` only, never in git.

### DNS

| Setting | Value |
| --- | --- |
| Type | CNAME |
| Name | inbox |
| Target | `TUNNEL_ID.cfargotunnel.com` |
| Proxy status | Proxied |
| TTL | Auto |

Leave existing MX, SPF, DKIM, DMARC, and mail records untouched.

### TLS

- TLS terminates at the Cloudflare edge.
- The tunnel is encrypted in transit.
- No origin certificate and no public origin listener are required.
- Origin is not reachable directly, which prevents direct-origin bypass.

### Cloudflare Access

- Create an Access application for `inbox.codeneir.com`.
- Policy: allow only explicit team emails.
- Require MFA.
- Session duration set to a short working window.
- The JWT guard validates the `Cf-Access-Jwt-Assertion` header against the team JWKS and audience.

## 9. Repository layout

All deployable assets are version-controlled in a new `inbox/` directory, then synced to `/opt/codeneir-inbox` on the VPS.

```text
inbox/
  docker-compose.yml
  .env.example
  cloudflared/
    config.yml
  jwt-guard/
    Dockerfile
    package.json
    server.mjs
  scripts/
    deploy.sh
    backup.sh
    restore.sh
    verify.sh
  README.md
```

There is no `hm3.ini`; Cypht is configured through official environment variables. There is no host Nginx configuration for the inbox.

## 10. Configuration templates

### Docker Compose outline

```yaml
services:
  cypht:
    image: PINNED_CYPHT_IMAGE_DIGEST
    restart: unless-stopped
    env_file: .env
    expose:
      - "80"
    depends_on:
      db:
        condition: service_healthy
    healthcheck:
      test: ["CMD", "wget", "-qO-", "http://127.0.0.1/health"]
      interval: 30s
      timeout: 5s
      retries: 5

  db:
    image: mariadb:11.4.4@sha256:PINNED_DIGEST
    restart: unless-stopped
    environment:
      MARIADB_ROOT_PASSWORD: ${DB_ROOT_PASSWORD}
      MARIADB_DATABASE: ${DB_NAME}
      MARIADB_USER: ${DB_USER}
      MARIADB_PASSWORD: ${DB_PASSWORD}
    volumes:
      - db-data:/var/lib/mysql
    healthcheck:
      test: ["CMD", "healthcheck.sh", "--connect", "--innodb_initialized"]
      interval: 30s
      timeout: 5s
      retries: 5

  guard:
    build: ./jwt-guard
    restart: unless-stopped
    env_file: .env
    environment:
      UPSTREAM_URL: http://cypht:80
    expose:
      - "8080"
    depends_on:
      - cypht

  cloudflared:
    image: cloudflare/cloudflared:PINNED_VERSION@sha256:PINNED_DIGEST
    restart: unless-stopped
    command: tunnel --no-autoupdate run
    environment:
      TUNNEL_TOKEN: ${TUNNEL_TOKEN}
    depends_on:
      - guard

volumes:
  db-data:
  # cypht data volume if the image persists uploads or cache
```

### Environment keys

`inbox/.env.example` documents placeholders only:

- `DB_ROOT_PASSWORD`
- `DB_NAME`
- `DB_USER`
- `DB_PASSWORD`
- `CYPHT_ADMIN_USER`
- `CYPHT_ADMIN_PASSWORD`
- `CYPHT_SESSION_SECRET`
- `CYPHT_DEFAULT_TIMEZONE`
- `CF_ACCESS_TEAM_DOMAIN`
- `CF_ACCESS_AUD`
- `TUNNEL_TOKEN`

Exact Cypht 2.x variable names must be verified against the official 2.x documentation before writing the files.

### JWT guard behavior

The guard is a small Node service, not a webmail UI. It:

- Reads `Cf-Access-Jwt-Assertion` from each request.
- Fetches the team JWKS and verifies signature, audience, and expiry.
- Rejects invalid or missing tokens with `401`.
- Strips the Access header before proxying.
- Adds `Cache-Control: no-store` and `Pragma: no-cache` to authenticated responses.
- Exposes an internal health endpoint.
- Proxies to Cypht over the private Docker network.

## 11. Security model

- **No public origin:** tunnel-only ingress, no published ports, firewall blocks direct access.
- **Defense in depth:** Access MFA at the edge plus JWT verification at the origin.
- **Registration:** disabled after creating the single admin user.
- **Credentials:** strong randomly generated values, `.env` mode `600`, secrets never committed.
- **Mailbox password storage (verified):** with `SINGLE_SERVER_MODE=false` and `AUTH_TYPE=DB`, Cypht encrypts the entire user-settings record, including IMAP/SMTP passwords, with `Hm_Crypt` (AES-256-CBC + HMAC-SHA512, PBKDF2) before storing it in `hm_user_settings`. The key is derived from the central Cypht login password, so the database alone cannot decrypt it. Sessions are also encrypted.
- **Caching:** authenticated pages set `no-store`.
- **TLS:** Cloudflare edge TLS, encrypted tunnel, HSTS at the edge.
- **Firewall:** only existing required ports remain open; no new inbound ports.
- **Brute-force protection:** rate limiting via Cloudflare and fail2ban where applicable.
- **Backups:** encrypted dumps of MariaDB and Cypht data, stored offsite, with a tested restore procedure.
- **Updates:** pinned digests, deliberate upgrade process, changelog review.
- **Reversibility:** dedicated Compose project, tunnel, and directory; removing them reverts the change without touching the existing site.

## 12. Required functionality acceptance criteria

- One central Cypht account manages multiple email accounts.
- Unified inbox displays messages from all connected accounts.
- Individual inbox access for each email address.
- Multiple domains and hosting providers supported.
- Add, edit, and remove email accounts through the UI without redeployment.
- Each message shows its receiving email address.
- Replying automatically selects the correct sending identity.
- Unread counts, attachments, search, sent, drafts, spam, and trash work.
- Accounts persist after logout, login, and container restart.
- Mobile and desktop usability verified.

## 13. Existing infrastructure constraints

- Do not modify MX, SPF, DKIM, or DMARC records.
- Do not migrate mailboxes from shared hosting.
- Do not install a separate SMTP or IMAP server.
- Do not interfere with the existing `codeneir.com` website, PM2 processes, Nginx sites, or Docker services.
- Keep the deployment independently maintainable and reversible.

## 14. Implementation phases

1. Inspect the VPS: Docker and Compose versions, ports, CPU, memory, disk, and existing services.
2. Verify outbound IMAP and SMTP connectivity to the shared hosting mail hosts.
3. Verify the latest stable Cypht 2.x release, image digests, and official environment variable names.
4. Update this plan with verified details.
5. Create the `inbox/` deployment bundle and documentation.
6. Deploy privately with one mailbox.
7. Add remaining mailboxes after initial tests pass.
8. Run security, functionality, and regression tests.
9. Write the operations runbook and commit assets excluding secrets.

## 15. Verification checklist

- `https://inbox.codeneir.com` prompts Cloudflare Access MFA.
- An unauthorized identity is denied.
- A valid JWT reaches Cypht; a missing or forged JWT is rejected with `401`.
- The origin has no public listener and is unreachable directly.
- Authenticated responses carry `no-store`.
- Cypht login works with the admin user.
- Unified inbox shows messages from all added accounts.
- Account switcher changes identity without logout.
- Sending from each account uses the correct from address.
- Replying selects the correct identity automatically.
- Sent, drafts, spam, and trash sync with IMAP.
- Unread counts and search work.
- Attachments upload and download within limits.
- Mobile browser layout is usable.
- MariaDB and Cypht ports are unreachable from the internet.
- Accounts persist after container restart.
- Encrypted backups run and restore into a test database.
- Existing `codeneir.com` site and PM2 process are unaffected.

## 16. Risks and mitigations

| Risk | Impact | Mitigation |
| --- | --- | --- |
| Cypht 2.x config differs from assumptions | Deployment delays | Verify official docs and image before writing config |
| JWT guard defects | Bypass or lockout | Keep guard minimal, test valid and invalid tokens |
| Shared hosting blocks VPS IP | Accounts fail | Verify outbound, whitelist VPS IP if needed |
| Mailbox passwords stored reversibly | Credential exposure | Verified: settings and credentials are encrypted with a key derived from the central login password |
| Tunnel token leakage | Unauthorized tunnel | Token only in `.env`, rotate if exposed |
| Cloudflare Access misconfiguration | Lockout or open access | Pilot identity before enforcing policy |
| Image tag drift | Supply-chain risk | Pin tag and digest, review upgrades |
| Attachment size mismatch | Upload failures | Align Cloudflare and Cypht limits |
| No monitoring | Silent downtime | Uptime checks, container health checks, alerts |

## 17. Verified environment and blockers

Verified on 2026-12-08:

- Ubuntu 24.04.3, 6 vCPU, 11 GiB RAM, 56 GB free disk.
- Docker 29.1.3 and Docker Compose v5.0.1 are installed and active.
- Port `8080` is free.
- Existing services remain untouched: PM2 `codeneir`, Nginx sites, and all existing Docker containers.
- Outbound IMAP/SMTP is open on `993`, `465`, and `587`. The shared-hosting certificate is `*.web-hosting.com`, so strict TLS verification passes against `business135-1.web-hosting.com` but fails against `mail.codeneir.com`.
- Cypht `v2.15.0` is the latest stable release; official image digest pinned.
- Cloudflare Access was enabled via API with team domain `codeneir-inbox.cloudflareaccess.com`.

Blockers and required manual actions:

- `difesaspam.it` and `statopermesso.it` have no MX records; confirm the correct mail host or DNS.
- `voicerepcounter.com` MX hosts block `993`, `465`, and `587` from the VPS IP; request a whitelist or provide the correct mail host.
- Cloudflare One-time PIN is configured and the Access login page works. IdP-based MFA such as Google, GitHub, or Okta remains a manual enhancement; the API rejected a direct `mfa` require rule.
- Provide mailbox hostnames, ports, and credentials for each account before onboarding.
- Confirm the final allow-list of email addresses for the Access policy.

## 18. Verified Cloudflare resources

| Resource | Value |
| --- | --- |
| Account ID | `7e70992c4b39c55ebb475267c343140e` |
| Zone `codeneir.com` | `2628f9ec7847f57316494aa70d591a87` |
| Tunnel | `4ab1db77-1baf-4a56-ad7b-fdcd5d8f05f8` (`codeneir-inbox`) |
| Tunnel ingress | `inbox.codeneir.com` -> `http://guard:8080` |
| DNS record | `inbox.codeneir.com` CNAME `4ab1db77-1baf-4a56-ad7b-fdcd5d8f05f8.cfargotunnel.com`, proxied |
| Access team domain | `codeneir-inbox.cloudflareaccess.com` |
| Access app ID | `ee1bcec3-65e4-4296-bfa2-47d92ac16625` |
| Access AUD | `e161c64b6c8a72de91e5d4a48556984aebd27831328917614a5bcf93fef4ae8e` |
| Access policy | Allow `Dimuthuthushan@gmail.com` and `contact@codeneir.com` |
| Access IdP | One-time PIN `8ad9f3e9-1206-4a5f-b194-d98cd5a8e783` |
| Existing tunnel | `codeneir-test` untouched; routes `dev.codeneir.com` to `localhost:8000` |

## 19. Pinned images and verified configuration

| Component | Pinned reference |
| --- | --- |
| Cypht | `cypht/cypht:2.15.0@sha256:3ba9247d42aa2906ab94eb49cf72bcef5914fe1b89e833d5a95b2644a9677c18` |
| MariaDB | `mariadb:11.4.4@sha256:d21c7a73ce3b907ce41f9aefc4f6689de36ac477d3ed12b9c552ef39f8caeac0` |
| Node guard base | `node:20-alpine@sha256:fb4cd12c85ee03686f6af5362a0b0d56d50c58a04632e6c0fb8363f609372293` |
| cloudflared | `cloudflare/cloudflared:2026.12.0@sha256:cfe98613e211b393c5dd7dfd7adc4d302a16d87d7601b5f193edf343cc1e0254` |
| JWT library | `jose@6.3.0` |

Verified Cypht behavior:

- `AUTH_USERNAME` and `AUTH_PASSWORD` bootstrap the central DB user; `create_account.php` skips creation when the user already exists, so restarts are safe.
- `SESSION_TYPE=DB` stores encrypted sessions in MariaDB.
- `USER_CONFIG_TYPE=DB` stores encrypted settings in MariaDB.
- `SINGLE_SERVER_MODE=false` keeps multi-account mode and ensures `crypt_state()` returns true, so settings are encrypted.
- `ADMIN_USERS` should include the central username.
- `ENCRYPT_LOCAL_STORAGE` and `ENCRYPT_AJAX_REQUESTS` are browser-side options, not the server-side credential encryption.
- Mail TLS: use `business135-1.web-hosting.com` for IMAP 993 and SMTP 465 to keep strict certificate verification enabled. Cypht's per-server "Accept an invalid certificate" option is the fallback for `mail.codeneir.com`.

Verified test results:

- Cypht login page, MariaDB schema, and central admin bootstrap pass.
- Cypht admin login returns 303 to home with a Logout link.
- Strict TLS works to `business135-1.web-hosting.com` on IMAP 993 and SMTP 465.
- JWT guard returns 401 without a token and with a forged token; health reports `jwt=enabled` and `configured=true`.
- Cloudflare Tunnel is healthy with four connections.
- Cloudflare Access serves the One-time PIN login page.
- No host listener exists on `8080`; direct origin access is blocked.
- Encrypted backup, decryption, restore into a temporary database, and restart persistence pass.
- Existing `codeneir.com`, `/portfolio`, and the PM2 `codeneir` process remain healthy.

## 20. Remaining open questions

1. Final list of mailboxes and hostnames for the domains that currently fail or lack MX.
2. Mailbox password for `contact@codeneir.com` to complete the first end-to-end account test.
3. Which identity provider to use for IdP-based MFA.
4. Whether to enable Cypht's built-in app-level 2FA in addition to Cloudflare Access.
