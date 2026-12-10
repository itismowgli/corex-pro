# CLAUDE.md: CoreX Pro Development Guide

This file is the authoritative context document for AI assistants working on
CoreX Pro. Read this before touching any file in the repo. Update it when you
discover something important that is not documented here. A new gotcha goes in
full into `docs/gotchas.md`, with one line added to the index below.

---

## Project Overview and Mission

CoreX Pro is a production-grade homelab orchestration system. Its single-sentence
mission: give any technically curious person a fully sovereign self-hosted
infrastructure with a single command, with no cloud dependency.

The philosophy is expressed in the tagline **"Brains on System. Muscle on SSD."**
The OS and Docker engine live on the fast local disk. All persistent data lives
on an external SSD. The separation makes the system easy to migrate, restore,
and reason about.

**Target user:** A developer, privacy-conscious individual, or technically
adventurous person who can follow instructions but does not want to spend weeks
learning nginx, SSL, Docker networking, or Linux hardening.

**Core design constraints:**
- One-command install: `curl -fsSL .../corex.sh | sudo bash`
- All services are user's choice, nothing forced except core infrastructure
- Adding a new service = drop one file in `lib/services/` (auto-discovered)
- Re-run on existing server = health-check + repair broken services only
- No live server required for testing (Docker-in-Docker + bats)

**Current version:** v3.59.0
**Current service modules:** 22 (Traefik, AdGuard, Portainer, Nextcloud,
Immich, Vaultwarden, Stalwart Mail, Coolify, n8n, Cal.com, Time Machine,
Uptime Kuma + Grafana + Prometheus (monitoring), Ollama + OpenWebUI +
Browserless (ai), CrowdSec, Cloudflared, Dashboard, UPS, Authelia, Keeper,
Jellyfin, It's a Plan, and the internal Sablier wake controller)

Note the count is service *modules* in `lib/services/`, not containers, a
single module can deploy several containers (`monitoring` and `ai` each deploy
three), so a full install runs considerably more than 16 containers.

---

## Writing Rules (apply to every commit, document, and release)

These are not style preferences. Follow them on anything that leaves this
machine.

### 1. Run the humanizer skill before you write, commit, or publish

Every piece of prose gets the `humanizer` skill applied **before** it is
written to a file, committed, pushed, tagged, or published. That covers
`README.md`, `CLAUDE.md`, `CHANGELOG.md`, commit messages, release notes, PR
descriptions, and any new documentation.

The rules that get broken most often here:

| Rule | What it means for this repo |
|---|---|
| No em or en dashes | Use a comma, colon, period, or parentheses in prose. Existing `SERVICE_LABEL` strings and dashboard UI labels keep their dashes, so the two stay consistent |
| No curly quotes | Straight `"` only |
| Sentence case headings | `## Outbound email`, not `## Outbound Email` |
| No emoji in headings or lists | Anywhere |
| No bold mini-heading lists | Write the sentence instead |
| Say what is, not what was | Code comments describe current behaviour. Version history belongs in `CHANGELOG.md`. The exception is a comment recording a trap that will otherwise be reintroduced, which this repo uses deliberately |

Check before committing:

```bash
grep -rn $'\u2014\|\u2013' README.md CLAUDE.md CHANGELOG.md   # em and en dashes
grep -rn $'\u201c\|\u201d' README.md CLAUDE.md CHANGELOG.md   # curly quotes
```

### 2. No AI attribution anywhere, ever

Nothing in this repository, its git history, or its releases may reference
Claude, Claude Code, Anthropic, or any AI assistant. Specifically:

- No `Co-Authored-By` trailer
- No "Generated with" line
- No AI mention in a commit message, tag message, release note, PR body, or
  code comment
- No AI name in `git config user.name` or `user.email` for any commit

Verify before pushing. Match attribution patterns, not the word itself, or
every mention of the `CLAUDE.md` filename counts as a hit:

```bash
git log --format='%an <%ae>%n%s%n%b' -30 \
  | grep -inE '^co-authored-by:|generated with \[|assisted by|claude (code|opus|sonnet)|anthropic'
# must print nothing
```

`Co-Authored-By` is anchored to the start of a line and followed by a colon so
that prose describing this rule does not register as a violation.

A commit that already carries attribution has to be amended or rebased out
before it is pushed.

---

### 3. Releases: tag and title are exactly `vX.Y.Z`

Every version gets a git tag, a GitHub release, and a `CHANGELOG.md` section,
and the release body is that section verbatim. The changelog stays the single
source of truth; nothing is written twice.

Titles had drifted through three styles at once, `CoreX Pro v3.1.0 - Resilience`,
`v3.4.0 - credentials, Stalwart visibility`, and a bare `2.0.0`, which makes the
release list unreadable. The title is now the tag and nothing else.

```bash
python3 tools/release-notes.py v3.12.0 > /tmp/notes.md
git tag -a v3.12.0 -m "v3.12.0 - short summary"
git push origin v3.12.0
gh release create v3.12.0 --repo itismowgli/corex-pro \
  --title v3.12.0 --notes-file /tmp/notes.md --latest
```

Every release also updates `README.md`: the version badge, the "current
release" line in Version history, and the section for every user-visible
change. `test/unit/test_docs.bats` fails when the badge or that line disagrees
with `corex.sh`, and when a `corex-manage.sh` command is missing from the
README, because the README is the file a release forgets.

`tools/release-notes.py` refuses to print notes containing em dashes, an IP
address, an email address, a bot token or a credential, because a release body
cannot be quietly fixed later: it is what people receive in notifications.

Two things to watch. **Pass `--latest` explicitly**, since `gh release create`
awards the badge to whatever was created most recently, so backfilling an old
version silently moves "Latest" onto it. And a release's sort key is the
tagged **commit** date, not the publish time, so a backfilled release lands in
its correct historical position on the page.

`v0.1.0` and `v1.0.0` have no tag and cannot get one: they predate the first
commit in this repository. They exist only as changelog history.

---

## Repository Layout

```
corex-pro/
├── corex.sh                  # CLI entry point. Routes to specialized scripts.
├── install-corex-master.sh   # Main installer. 1865 lines, 7 phases. (v1 monolith)
├── nuke-corex.sh             # Uninstall/rollback. 10 phases.
├── migrate-domain.sh         # Change domain across all services at once.
├── corex-manage.sh           # [v2] Post-install service manager.
├── CLAUDE.md                 # This file.
├── CHANGELOG.md              # Version history.
├── NUKE.md                   # Nuke script user documentation.
├── README.md                 # Public-facing docs and quickstart.
├── lib/                      # [v2] Modular library (sourced by installer)
│   ├── common.sh             # Colors, logging helpers
│   ├── state.sh              # Read/write /etc/corex/state.json
│   ├── wizard.sh             # Interactive config wizard (whiptail + fallback)
│   ├── preflight.sh          # Phase 0 extracted
│   ├── drive.sh              # Phase 1 extracted
│   ├── security.sh           # Phase 2 extracted
│   ├── docker.sh             # Phase 3 extracted
│   ├── directories.sh        # Phase 4, service-aware
│   ├── backup.sh             # Phase 6 extracted
│   ├── summary.sh            # Phase 7 extracted
│   ├── thermal.sh            # Thermal guardian — sheds load before TjMax (#17)
│   ├── maintenance.sh        # Hourly timer: backup, cleanup, checks (#43)
│   ├── power.sh              # Wake-on-LAN, and what CoreX cannot do (#42)
│   ├── watchdog.sh           # Resource alerting via Kuma push monitors (#29)
│   ├── kuma.sh               # Seeds Kuma HTTP checks from SERVICE_MONITORS
│   ├── agent.sh              # Privileged action agent + Telegram bot (#30)
│   ├── selfheal.sh           # Boot self-repair: dpkg + unclean shutdown (#16)
│   ├── io_guard.sh           # Reboot when the system disk stops answering (#87)
│   ├── heartbeat.sh          # Beats to an outside service, so a dead box is noticed (#88)
│   ├── rescue_boot.sh        # Boot entry on the data disk that retries a missing system disk (#88)
│   └── services/             # One file per service (auto-discovered)
│       ├── traefik.sh
│       ├── adguard.sh
│       └── ...               # Drop new service files here
├── docs/
│   └── gotchas.md            # Every gotcha in full; CLAUDE.md holds the index
├── tools/
│   └── release-notes.py     # Extracts a CHANGELOG section as a release body
├── agent/                    # Action agent and Telegram bot (Python, stdlib only)
│   ├── corex-agent.py        # Privileged action server on a unix socket
│   ├── corex-telegram.py     # Long-polling control bot, runs as corex-bot
│   ├── corex-agentctl.py     # CLI client, used by corex manage agent test
│   ├── corex-usersctl.py     # Dashboard accounts, behind corex manage dashboard-user
│   ├── corex_users.py        # Dashboard user store: hashing, reset mail, access log
│   ├── corex_metrics.py      # Host vitals, disks, series, Kuma states, as data
│   ├── corex_ledger.py       # events.log, the findings ledger, job history
│   ├── corex-io-guard.py     # Memory-locked stuck-disk watcher, reboots via sysrq
│   └── corex_common.py       # Shared helpers, installed to /usr/local/lib/corex
└── test/
    ├── Dockerfile.test       # Ubuntu 24.04 test container
    ├── run-tests.sh          # Test runner
    ├── unit/                 # bats unit tests (no root/Docker needed)
    └── smoke/                # Compose file generation tests
```

### Key paths on the installed server

| Path | Purpose |
|------|---------|
| `/mnt/corex-data/` | Root of the external SSD data partition |
| `/mnt/corex-data/docker-configs/<service>/` | docker-compose.yml per service |
| `/mnt/corex-data/service-data/<service>/` | Persistent app data (DBs, uploads) |
| `/mnt/corex-data/backups/restic-repo/` | Restic encrypted backup repo |
| `/mnt/timemachine/` | Dedicated Time Machine partition (legacy) |
| `/mnt/corex-data/timemachine-data/` | Time Machine data (current, shared pool) |
| `/root/corex-credentials.txt` | Auto-generated service passwords (chmod 600) |
| `/root/CoreX_Dashboard_Credentials.md` | Full dashboard and post-install guide |
| `/etc/corex/state.json` | [v2] Tracks installed services and configuration |
| `/etc/corex/watchdog.conf` | Watchdog thresholds and Kuma push tokens (0640) |
| `/etc/corex/maintenance.conf` | Maintenance schedule and temperature limit (0640) |
| `/etc/corex/authelia.conf` | Which routers sit behind the shared login (0644) |
| `/etc/corex/power.conf` | CPU clock ceiling and energy preference (0644) |
| `/etc/corex/io-guard.conf` | Stuck-disk guard: enabled, action, limits (0644) |
| `/run/corex/io-guard.json` | Guard status, rewritten every 5s (memory) |
| `/mnt/corex-data/io-guard.log` | Every time the guard started, alerted, acted or came back |
| `/etc/corex/heartbeat.conf` | Outside heartbeat URL, a secret (0600 root) |
| `/var/lib/corex/heartbeat.last` | Time of the last beat the outside service accepted |
| `${DOCKER_ROOT}/authelia/.secrets` | Authelia JWT, session and storage keys (0600) |
| `${DOCKER_ROOT}/authelia/.admin-password` | Portal password, stable across re-runs (0600) |
| `/var/lib/corex/maintenance.json` | What each scheduled task last did (0644) |
| `/var/log/corex-maintenance.log` | Maintenance runner log |
| `/usr/local/bin/corex-maintenance.sh` | Runs whatever is due, hourly by timer |
| `/etc/systemd/system/corex-wol.service` | Re-arms wake-on-LAN at every boot |
| `/etc/corex/agent.conf` | Action agent config (0640 root:corex-agent) |
| `/etc/corex/agent.token` | Agent bearer token (0640 root:corex-agent) |
| `/etc/corex/dashboard-users.json` | Dashboard accounts, PBKDF2 hashes, passkeys (0600 root) |
| `/var/log/corex-dashboard-auth.log` | Append-only dashboard access log (0640 root) |
| `/etc/corex/telegram.conf` | Bot token and authorised chat id (0640 root:corex-bot) |
| `/run/corex/agent.sock` | Agent socket (0660 root:corex-agent) |
| `/var/log/corex/events.log` | One JSON line per job, setting, power request and finding, with its actor |
| `/var/lib/corex/findings.json` | Problems open now and when each started, folded every minute |
| `/var/lib/corex/jobs.jsonl` | The last 200 finished jobs, so a restart keeps them |
| `/usr/local/bin/corex-watchdog.sh` | Resource watchdog, run every 60s by timer |
| `/var/log/corex-watchdog.log` | Watchdog findings (DOWN beats and push failures) |
| `/usr/local/bin/corex-backup.sh` | Daily Restic backup script |
| `/usr/local/bin/corex-restore.sh` | Interactive restore script |
| `/var/log/corex-backup.log` | Backup log |
| `/etc/fail2ban/jail.local` | Fail2ban SSH jail config |
| `/etc/sysctl.d/99-corex.conf` | Kernel hardening parameters |

---

## Architecture Decisions

### Why heredocs for docker-compose files?

The docker-compose files are generated at runtime via bash heredocs because
they embed variables (SERVER_IP, DOMAIN, passwords). This avoids maintaining
separate template files and keeps the installer self-contained.

**Convention:** When adding a service, write its docker-compose content as a
heredoc inside the service's `_deploy()` function in `lib/services/<name>.sh`.

### Why Cloudflare Tunnel and not port forwarding?

Cloudflare Tunnel requires zero router configuration. The tunnel is established
from inside the Docker network outbound to Cloudflare. Works on any internet
connection (apartment, office, hotel) without touching router settings.

**Critical implication:** In CF Dashboard "Public Hostnames" config, use Docker
container names as the service URL, not "localhost". The cloudflared container
is on proxy-net alongside other containers. `n8n:5678` resolves via Docker DNS.

### Why Traefik v3.6 when Cloudflare Tunnel handles external access?

They are complementary:
- Cloudflare Tunnel: encrypted path from internet to server
- Traefik: internal routing, LAN HTTPS, auto-discovery via Docker labels

Local clients (with AdGuard DNS rewrites pointing `*.domain → SERVER_IP`) hit
Traefik directly at HTTPS without going through Cloudflare. Traefik also handles
HTTP→HTTPS redirects and Let's Encrypt certificate issuance.

### Why four Docker networks?

| Network | Members | Reason |
|---------|---------|--------|
| `proxy-net` | Traefik, Cloudflared, web-facing services | Web-facing; reachable from Traefik and tunnel |
| `backend-net` | Databases and caches, plus the one app that owns each | A database on proxy-net is reachable by every web service and by cloudflared |
| `monitoring-net` | Prometheus, Grafana, Node Exporter, cAdvisor | Metrics isolated; Prometheus not web-accessible |
| `ai-net` | Ollama, Open WebUI, Browserless | AI sandboxed from web services; extra isolation for code execution |

A service that needs two of these is on both, deliberately. Grafana and Open
WebUI need web access and metrics. An application needs Traefik on proxy-net
and its own database on backend-net; the database gets only the second, so it
is reachable by its own application and by nothing else.

`backend-net` is a normal bridge rather than `internal: true`, because
`immich-ml` downloads its models on first use and a database that cannot reach
the internet also cannot be told to fetch anything, so the isolation that
matters here is inbound.

### Why `set -e`, `set -u`, `set -o pipefail`?

Defense against silent failures. Non-negotiable in install scripts. If a command
is expected to fail, use `|| true` explicitly. Do not remove these flags.

**Exception:** `corex.sh` and `nuke-corex.sh` use `set -uo pipefail` (no `-e`)
because they have intentional fallthrough patterns (checking container status,
etc.). Do NOT add `set -e` to these files.

### Why plugin-style service modules (v2)?

Adding a new self-hosted service should require no changes to core scripts.
The wizard, doctor, and manage commands auto-discover services by reading all
files in `lib/services/`. Drop a new file → it appears everywhere automatically.

---

## Service Dependency Map

```
Traefik         <- no dependencies; must deploy first
AdGuard         <- no dependencies
Portainer       <- Docker socket access only
Cloudflared     <- requires CLOUDFLARE_TUNNEL_TOKEN; skipped if not set

Nextcloud       <- depends on nextcloud-db (MariaDB) + nextcloud-redis
Immich          <- depends on immich-db (PostgreSQL) + immich-redis + immich-ml

Vaultwarden     <- standalone (SQLite internal)
Authelia        <- standalone (SQLite, sessions in memory, no Redis); needs a
                   domain, because the session cookie is scoped to one. The
                   routers it protects depend on it: a Traefik router naming a
                   middleware that is not defined answers 404, so
                   /etc/corex/authelia.conf and a running container are both
                   checked before the label is written
Stalwart Mail   <- standalone; requires domain
n8n             <- standalone (SQLite internal)
Cal.com         <- depends on calcom-db (PostgreSQL 16) + calcom-helper, which
                   supplies the cron Vercel would run and turns booking
                   webhooks into Telegram messages; prebuilt image, never
                   built; needs a domain, and an SMTP relay to send anything
Keeper          <- standalone bundle with web, API, cron, worker, MCP,
                   PostgreSQL and Redis; needs a domain
It's a Plan     <- depends on itsaplan-db (PostgreSQL 17) + itsaplan-files
                   (RustFS); a one-shot migrate container runs before the app
                   starts. Needs a domain. Its api is routed by path (/api,
                   prefix stripped) on plan.DOMAIN, so a per-container tunnel
                   entry would bypass that routing; it needs the wildcard to
                   Traefik (gotcha #27)
Coolify         <- standalone; MANUAL install only (port conflict)

Uptime Kuma     <- standalone
Grafana         <- depends on Prometheus for metrics (but runs independently)
Prometheus      <- depends on Node Exporter, cAdvisor for scrape targets
CrowdSec        <- depends on /var/log access (host bind mount)

Ollama          <- standalone (model downloads on first use)
Open WebUI      <- depends on Ollama (OLLAMA_BASE_URL env var)
Browserless     <- standalone; shares WEBUI_SECRET_KEY for auth token

Jellyfin        <- standalone; reads the Nextcloud data directory read-only, so
                   it is more useful with Nextcloud and works without it. Needs
                   a domain. Never behind Authelia: native clients cannot
                   follow a browser redirect
Time Machine    <- host networking; depends on avahi-daemon on host
Sablier         <- internal wake controller; needs the Docker socket and the
                   Traefik plugin; installed only when cold mode is enabled
```

### Network membership

| Service | proxy-net | backend-net | monitoring-net | ai-net |
|---------|:---------:|:-----------:|:-------------:|:------:|
| Traefik | YES | - | - | - |
| Cloudflared | YES | - | - | - |
| AdGuard | YES | - | - | - |
| Portainer | YES | - | - | - |
| Nextcloud (app) | YES | YES | - | - |
| nextcloud-db, nextcloud-redis | - | YES | - | - |
| nextcloud-cron | - | YES | - | - |
| nextcloud-whiteboard | YES | - | - | - |
| Immich (server) | YES | YES | - | - |
| immich-db, immich-redis, immich-ml | - | YES | - | - |
| Vaultwarden | YES | - | - | - |
| Authelia | YES | - | - | - |
| n8n | YES | - | - | - |
| Cal.com (web) | YES | YES | - | - |
| calcom-db, calcom-helper | - | YES | - | - |
| Keeper | YES | - | - | - |
| itsaplan-api, -worker, -bot | YES | YES | - | - |
| itsaplan-web | YES | - | - | - |
| itsaplan-db, itsaplan-files | - | YES | - | - |
| Jellyfin | YES | - | - | - |
| Stalwart | YES | - | - | - |
| Uptime Kuma | YES | - | YES | - |
| Grafana | YES | - | YES | - |
| Prometheus | - | - | YES | - |
| Node Exporter | - | - | YES | - |
| cAdvisor | - | - | YES | - |
| CrowdSec | YES | - | - | - |
| Ollama | YES | - | - | YES |
| Open WebUI | YES | - | - | YES |
| Browserless | - | - | - | YES |
| Sablier | YES | - | - | - |

`nextcloud-whiteboard` stays on proxy-net and not backend-net on purpose: it
has a Traefik router of its own, and it reaches Nextcloud by container name
over proxy-net, which the app is still on. `keeper` bundles its PostgreSQL and
Redis inside the application container, so it has nothing to move.

---

## Traefik Label Pattern

Every web-facing service needs these labels:

```yaml
labels:
  - "traefik.enable=true"
  - "traefik.http.routers.<name>.rule=Host(`<subdomain>.${DOMAIN}`)"
  - "traefik.http.routers.<name>.entrypoints=websecure"
  - "traefik.http.routers.<name>.tls.certresolver=myresolver"
  - "traefik.http.services.<name>.loadbalancer.server.port=<CONTAINER_PORT>"
```

**Critical:** `loadbalancer.server.port` is the CONTAINER'S internal port, not
the host-mapped port. Example: Grafana maps `3002:3000` on host, but Traefik
label must say port `3000`.

For services using HTTPS internally (Portainer on 9443), add:
```yaml
  - "traefik.http.services.portainer.loadbalancer.server.scheme=https"
```

The router name `<name>` must be unique across all services.

---

## Storage Architecture

```
Local Disk (OS drive)
├── Ubuntu 24.04 OS
└── /var/lib/docker/     <- Docker engine, image layers, build cache

External SSD
├── Partition 1 (TM_SIZE, default 500GB)
│   └── /mnt/timemachine   <- Legacy dedicated TM partition
└── Partition 2 (remainder)
    └── /mnt/corex-data
        ├── docker-configs/           <- Generated docker-compose.yml files
        │   ├── traefik/
        │   │   ├── docker-compose.yml
        │   │   ├── traefik.yml       <- Static config (entrypoints, providers)
        │   │   ├── dynamic.yml       <- Dynamic config (default wildcard cert)
        │   │   ├── acme.json         <- Let's Encrypt certs (chmod 600!)
        │   │   └── certs/            <- Self-signed CA + wildcard cert
        │   │       ├── ca.crt        <- CoreX Pro CA (distribute to clients)
        │   │       ├── ca.key        <- CA private key (chmod 600!)
        │   │       ├── wildcard.crt  <- *.DOMAIN wildcard certificate
        │   │       └── wildcard.key  <- Wildcard private key (chmod 600!)
        │   ├── nextcloud/docker-compose.yml
        │   └── ... (one dir per service)
        ├── service-data/             <- All persistent state
        │   ├── nextcloud-db/         <- MariaDB data files
        │   ├── nextcloud-html/       <- Nextcloud PHP files (uid 33)
        │   ├── immich-db/            <- PostgreSQL data
        │   ├── immich-upload/        <- Uploaded photos
        │   ├── vaultwarden/          <- SQLite vault DB
        │   ├── stalwart-data/        <- Email data
        │   ├── n8n/                  <- Workflow DB
        │   ├── ollama/               <- Downloaded LLM models (large!)
        │   ├── open-webui/           <- Chat history
        │   ├── adguard-work/         <- AdGuard runtime data
        │   ├── adguard-conf/         <- AdGuard config (AdGuardHome.yaml)
        │   ├── uptime-kuma/
        │   ├── grafana/              <- Dashboards (uid 472)
        │   ├── prometheus/           <- Time-series DB (uid 65534)
        │   ├── portainer/
        │   ├── crowdsec-db/
        │   └── crowdsec-config/
        ├── timemachine-data/         <- Time Machine SMB share (current)
        └── backups/
            └── restic-repo/          <- Encrypted Restic repository
```

### File ownership requirements (critical)

Violating these causes "permission denied" on container startup:

| Directory | UID:GID | Service |
|-----------|---------|---------|
| `nextcloud-html/` | 33:33 | www-data (Nextcloud PHP) |
| `grafana/` | 472:472 | Grafana default |
| `prometheus/` | 65534:65534 | nobody/nogroup |
| Everything else | 1000:1000 | Standard user |

---

## Bash Coding Conventions

### Shebang and strict mode

```bash
#!/bin/bash
set -e
set -u
set -o pipefail
```

Exception: `corex.sh` and `nuke-corex.sh` use `set -uo pipefail` only.

### Logging functions (from installer: copy into each new script)

```bash
RED='\033[0;31m'; GREEN='\033[0;32m'; BLUE='\033[0;34m'
YELLOW='\033[1;33m'; CYAN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'

log_info()    { echo -e "${BLUE}[INFO]${NC} $1"; }
log_step()    { echo -e "${CYAN}${BOLD}[STEP]${NC} $1"; }
log_success() { echo -e "${GREEN}[  OK]${NC} $1"; }
log_warning() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error()   { echo -e "${RED}[FAIL]${NC} $1"; exit 1; }
```

Do NOT use raw `echo` for status output. Do NOT import log functions between
scripts, each script defines its own identical set.

### Variable naming

- `SCREAMING_SNAKE_CASE` for all variables
- Configuration vars at top of script in a clearly marked block
- Local function variables: `local VAR_NAME`

### Heredoc markers convention

Use unique end markers per heredoc to prevent nesting confusion:
- `DCEOF`: docker-compose files
- `TEOF`: Traefik config
- `PEOF`: Prometheus config
- `CREDEOF`: credential files
- `DOCSEOF`: documentation files
- Use `'ENDMARKER'` (single-quoted) to suppress variable substitution
- An unquoted heredoc still runs command substitution, so a backtick in a YAML
  comment inside one is executed. A comment reading ``# no `build:` block``
  produced `line 205: build:: command not found` and bash blamed the line the
  redirect was on, not the line the backtick was on. Escape them (`` \` ``) or
  write the word plainly

### Error handling pattern

```bash
some_command || log_error "Description of what failed"      # Fatal
some_command || log_warning "Non-fatal, continuing..."       # Non-fatal
some_command 2>/dev/null || true                            # Silently ignore
```

Avoid verbose `if ! command; then log_error; fi`, use `|| log_error` instead.

### Idempotency pattern

```bash
docker network create proxy-net 2>/dev/null || true  # Safe to re-run
docker compose up -d                                  # Naturally idempotent
```

All install operations must be safe to re-run on an existing setup.

---

## Common pitfalls and gotchas

Each one is written up in full in `docs/gotchas.md`. Only the titles are here,
because this file is loaded on every session. Read the full entry before
changing the area it covers. Code comments and tests cite them by number.

- #1 AdGuard port detection
- #2 Portainer over HTTPS to Traefik
- #3 Stalwart admin password: pin it, never scrape the log
- #4 Nextcloud behind proxy (3 required env vars)
- #5 n8n webhook URLs (2 required env vars)
- #6 Time Machine host networking
- #7 resolv.conf is locked
- #8 Prometheus uid 65534 ownership
- #9 Credential file loading on re-runs (CRITICAL)
- #10 OpenClaw setup (not auto-installed)
- #11 LAN fast-path requires solving 5 browser bypass layers
- #12 Nextcloud max_chunk_size for Cloudflare compatibility
- #13 Traefik self-signed CA and wildcard cert
- #14 Secondary DNS servers defeat the LAN fast-path
- #15 UFW must allow 10.0.0.0/8, not just 172.16.0.0/12
- #16 Unclean shutdowns leave no journal evidence: use the blackbox log
- #17 Mini servers thermal-trip: shed load, never let TjMax decide
- #18 "Security-only" unattended-upgrades still upgrades the kernel
- #19 Do not track moving major-version image tags
- #20 Nextcloud gets stuck in maintenance mode, serving HTTP 503
- #21 TLS-ALPN-01 cannot work behind a residential ISP: use DNS-01
- #22 Generated config files must be regenerated on repair, not "if missing"
- #23 Stalwart bans the reverse proxy, not the scanner
- #24 state.json must never hold a credential
- #25 Thermal recovery must be reachable, and must be gradual
- #26 A moving tag can stop moving, which is worse than moving too fast
- #27 The tunnel bypasses Traefik, so Traefik cannot protect external traffic
- #28 An entrypoint default TLS domain does not override a router's resolver
- #29 A config mounted at a path the image does not read is worse than none
- #30 One privileged process beats sprinkling privilege around
- #31 Compiling from source is the hottest thing this project does
- #32 When a container will not say why it died, read its bundle
- #33 An app built for a platform leaves out what the platform supplied
- #34 A warning can be the branch that keeps the behaviour correct
- #35 A CDN in a sovereign dashboard, and the hash that disabled every button
- #36 A control panel's own login is a lockout waiting to happen
- #37 A dashboard that renders reports is not a dashboard
- #38 Parse a log line against real logs, or not at all
- #39 Count failures, not attempts, and know who the caller is
- #40 A notification is read on a lock screen, so write it for one
- #41 Poll the slow half, stream the fast half
- #42 A panel that can switch the machine off needs a second gate, and the way back on is not code
- #43 A scheduler is only as honest as the history it shows
- #44 A router that names a missing middleware returns 404, it does not fall back
- #45 There were no backups, and the log said there were
- #46 A thermal shutdown was a one-way trip for every service
- #47 A pre-flight temperature check is not a thermal budget
- #48 Rewriting a generated script in place breaks the copy that is running
- #49 An idle box at 86C was a boost clock, not a cooling problem alone
- #50 A button that offers a number must run the command that delivers it
- #51 Two handlers, one command, twice per page load
- #52 The backup restores, and here is what that cost to find out
- #53 Probe for a binary in every place it might be, not the first one
- #54 The one file the backup cannot hold, and why it is circular
- #55 Prometheus retention counts the WAL, so a corrupt segment deletes all history
- #56 A published port bypasses UFW, so ufw status is not the exposure list
- #57 A database on proxy-net is reachable by every web service on it
- #58 Deny by default means an unlisted hostname is refused, not unprotected
- #59 The other half of the restore, and two probes that lied
- #60 Authelia challenges Basic, and a browser answers with a dialog forever
- #61 The same prune filter, in the one place it was not removed
- #62 A liveness probe that dials and closes reads as an unauthorised request
- #63 A refactor took the feature and left the documentation behind
- #64 Command substitution strips the newline your heredoc was relying on
- #65 A backslash in single quotes is the one character that is not literal enough
- #66 A bootstrap value that nothing ever replaces is the final value
- #67 A deploy that downloads cannot be a deploy that repairs
- #68 The container is not the codec, and the size is never the problem
- #69 The tunnel refuses any upload over 100MB, and the app calls it a failure
- #70 A plugin fetched at startup makes routing depend on DNS, and no container shows it
- #71 A list that grew in one place, and two tests that could not fail
- #72 Swap in use is not memory pressure, and a percentage of 2GB is not news
- #73 grep without -a on the one file that survives a crash
- #74 One resolver on the LAN is one resolver too few
- #75 grep -q kills the producer, and pipefail turns that into a false answer
- #76 A resource limit has to hold the peak, and the kernel names the process
- #77 A prop that can never match is a feature that never ran
- #78 The pin is in the module, the pull reads the compose file
- #79 Newest is not the right version when something else is paired to it
- #80 A design system nobody checks is a style guide, and it decays
- #81 Uniform cards are not a layout, they are the absence of one
- #82 A card per object is only right while the actions are worth the room
- #83 The accent was greyscale, so every control was a white slab
- #84 A watchdog setting with no watchdog device, and a test line that cannot fail
- #85 A stale restic lock stopped every prune and check for ten nights
- #86 A watchdog cannot reset a platform that froze with it
- #87 A disk that stops answering leaves PID 1 alive, so nothing on the box recovers
- #88 A recovery proved on a healthy disk is not proved
- #89 A reboot is a warm reset, and this hardware does not come back from one
- #90 Record what you are about to stop, not what you saw stop

---

## What NOT to Do

These are firm constraints. Violating them breaks existing installations.

1. **DO NOT change mount paths** `/mnt/timemachine` or `/mnt/corex-data`.
   Hardcoded in `nuke-corex.sh` and `migrate-domain.sh`.

2. **DO NOT rename `/root/corex-credentials.txt`** or change its format.
   `phase0_precheck()` uses exact `grep` patterns to load fields. If you add
   a new credential, add it with a new unique label and update both save
   (phase7) and load (phase0) blocks.

3. **DO NOT add `set -e` to `corex.sh` or `nuke-corex.sh`**. These scripts
   have intentional fallthrough patterns where commands may fail.

4. **DO NOT auto-deploy Coolify**. It installs its own Traefik on ports 80/443,
   conflicting with CoreX Traefik. Always generate a manual install helper script.

5. **DO NOT add `network_mode: host` to any service other than Time Machine**.
   Host networking bypasses Docker network isolation.

6. **DO NOT commit real credentials, tokens, or IP addresses**. Config block in
   `install-corex-master.sh` must always have placeholder values.

7. **DO NOT change the Restic password** after initial setup. It invalidates the
   existing repository and all backups.

8. **DO NOT use `docker volume prune`**, it destroys ALL unnamed volumes
   including potentially active service data. Always be explicit: `docker volume rm <name>`.

---

## How to Test Changes Safely

Production is live and cannot be used for testing. Use these strategies:

### 1. Syntax validation (fastest, no setup)
```bash
bash -n install-corex-master.sh        # Parse-only, no execution
bash -n corex.sh
shellcheck install-corex-master.sh     # Static analysis (apt install shellcheck)
```

### 2. Unit tests with bats (no root/Docker needed)
```bash
bats test/unit/      # Pure bash function tests
```

### 3. Compose smoke tests (validates heredoc generation)
```bash
docker build -f test/Dockerfile.test -t corex-test .
docker run corex-test bats test/smoke/
```
Each test: sets env vars, sources service module, calls `_deploy()` with docker
mocked, validates generated `docker-compose.yml` has correct values and passes
`docker compose config` validation.

### 4. Frontend checks that run in the build
```bash
cd dashboard/web && npm run build
```
`tsc`, then `vite build`, then four checks. `logline-check.mjs` parses log
lines taken off a running box. `responsive-check.mjs` holds six small-screen
rules, each one a mistake that was in the tree; two of them cover the
navigation, which is a fixed left column on a wide screen and a drawer below
that, so they check that the column is hidden on a phone, that the drawer and
the control opening it both exist, and that nothing renders above that
control. `poll-check.mjs` verifies overlapping requests, loading state and
stale-response handling. `render-check.mjs` mounts every section three times, against
fixtures, with every fetch failing, and at 360px, then opens the command
palette with a synthetic Cmd+K. That last one matters because a dialog renders
nothing until it is opened, so the palette is invisible to every other check,
which is gotcha #37's lesson one interaction further in. The checks were added
after a bug they should have caught, which is the only honest reason to add a
check: see gotchas #37 and #38.

### 5. Dashboard login, end to end (needs Docker)
```bash
./test/e2e/dashboard-auth.sh
```
Runs the real Go binary against a stand-in agent and drives every path that has
to refuse: a wrong password, an unknown user, a half-completed second factor, a
spent recovery code, a replayed reset code, and an unreachable user store. A
login that is subtly wrong looks exactly like one that works, so this is the
check that has to exist.

### 6. Full integration test (Docker-in-Docker)
```bash
docker run --privileged \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -e COREX_NON_INTERACTIVE=1 \
  -e TEST_DOMAIN=test.example.com \
  -e TEST_IP=192.168.1.100 \
  corex-test bash install-corex-master.sh
```

### 7. Compose validation on live server (read-only, safe)
```bash
cd /mnt/corex-data/docker-configs/<service>
docker compose config   # Validates and prints resolved compose file
```

### 8. Dry-run mode
`nuke-corex.sh --dry-run` and `migrate-domain.sh --dry-run` show changes
without applying them. Add `--dry-run` to `install-corex-master.sh` as well
(planned for v2).

---

## Interactive UI Design Principles

When adding interactive prompts:

1. **Show what and why.** Before every `read` or whiptail box, print a clear
   description of what the question is asking and why it matters.
   ```bash
   # BAD:  read -p "Domain: " DOMAIN
   # GOOD: Show multi-line explanation, then ask with example
   ```

2. **Show defaults.** Format: `[default: 192.168.1.100]`. Users press Enter to
   accept. Never leave a field blank without explaining what happens.

3. **Validate immediately.** If input is invalid, explain why and re-ask.
   Never proceed with bad input and fail later.

4. **Confirm destructive actions.** Any deletion or format requires explicit
   confirmation. Catastrophic actions (formatting a drive) require typing a
   specific word like "DESTROY".

5. **Detect terminal before using interactive prompts.**
   ```bash
   if [[ ! -t 0 ]]; then
       log_warning "Non-interactive mode detected. Set env vars and re-run."
       exit 1
   fi
   ```

6. **Use `whiptail` for complex UIs** (checkbox lists, menus). It is pre-installed
   on Ubuntu. Fall back to plain `read` if unavailable:
   ```bash
   command -v whiptail &>/dev/null || USE_PLAIN_UI=true
   ```

---

## Plugin-Style Extensibility (v2)

### Service module contract

Every `lib/services/<name>.sh` must export:

```bash
# Metadata (auto-discovered by wizard)
SERVICE_NAME="gitea"
SERVICE_LABEL="Gitea — Self-hosted Git (replaces GitHub)"
SERVICE_CATEGORY="productivity"    # core|storage|security|productivity|ai|monitoring|communication|backup
                                   # NOTE: also drives thermal shed order — see gotcha #17
SERVICE_REQUIRED=false             # true = always installed, not user-selectable
SERVICE_NEEDS_DOMAIN=true          # false = works in local-only mode too.
                                   # Read by the wizard: true keeps the module
                                   # off a LAN-only install and out of the
                                   # LAN-only preset. Get it wrong and the
                                   # module either deploys where it cannot
                                   # answer, or is unreachable where it could
SERVICE_NEEDS_EMAIL=false
SERVICE_UPDATE_POLICY="auto"       # auto: the nightly run updates it and rolls back on failure.
                                   # backup-first: a Restic snapshot, then as auto.
                                   # manual: only a person updates it; a finding is opened
                                   # when a new version exists. Undeclared means manual.
                                   # Anything with a paired database version, or an image
                                   # that runs a migration that cannot be undone, is not auto
SERVICE_RAM_MB=512
SERVICE_DISK_GB=5
SERVICE_DESCRIPTION="Run your own Git server. Push code, manage repos, CI/CD — fully private."

# Uptime Kuma reachability checks this module wants, one per line, tab
# separated as name, url, accepted status codes. Seeded by lib/kuma.sh and
# matched by NAME, so renaming one later creates a second monitor and orphans
# the first. Omit it and the module is simply not checked over HTTP.
SERVICE_MONITORS="Gitea\thttps://git.${DOMAIN:-}\t[\"200-299\"]"

# Functions (auto-called by installer and manage commands)
gitea_dirs()        { ... }    # Create dirs with correct ownership
gitea_firewall()    { ... }    # Add UFW rules if needed
gitea_deploy()      { ... }    # Write compose heredoc + docker compose up -d
gitea_destroy()     { ... }    # docker compose down + optional rm -rf data
gitea_status()      { ... }    # Return: HEALTHY | UNHEALTHY | MISSING
gitea_repair()      { ... }    # docker compose up -d --force-recreate (no data loss)
gitea_credentials() { ... }    # Print credential lines for summary doc
```

Drop this file in `lib/services/`, it automatically appears in wizard,
`corex-manage list`, `corex doctor`, and `corex-manage update`.

### Auto-discovery mechanism

```bash
# wizard.sh iterates all service modules dynamically
for svc_file in "${SCRIPT_DIR}/lib/services/"*.sh; do
    source "$svc_file"
    AVAILABLE_SERVICES+=("$SERVICE_NAME" "$SERVICE_LABEL" "$SERVICE_CATEGORY")
done
```

No hardcoded service lists anywhere in core scripts. The wizard's install
presets are the one place that names services by hand, because a preset is an
opinion and "minimal" should not acquire a 4GB language model because a module
was added. Two of them are still derived: `full` is every module in the
directory and `nodomain` is every module with `SERVICE_NEEDS_DOMAIN=false`, so
neither can go stale. A unit test fails when a module is offered by no preset
at all, which is how the dashboard, Authelia and the UPS monitor went missing
from every one of them.

Selection order is not deploy order. `order_services_for_deploy` sorts what
was chosen into Traefik, AdGuard, Portainer, then by `SERVICE_CATEGORY`, since
the installer deploys in array order: Traefik creates `proxy-net`, and
Authelia has to exist before a router names its middleware (gotcha #44).

---

## Adding a New Service (Checklist)

Follow this checklist when adding a service to the project:

1. Create `lib/services/<name>.sh` with all metadata vars and all 7 functions
2. Write a smoke test in `test/smoke/` before implementing (TDD)
3. Implement `_dirs()`, create directories with correct ownership
4. Implement `_firewall()`, add UFW rules if needed
5. Implement `_deploy()`, write compose heredoc + `docker compose up -d` + `state_service_installed`
6. Implement `_status()` and `_repair()` for doctor command support
7. Implement `_credentials()` for the summary doc
8. Declare `SERVICE_MONITORS` if it answers on a hostname, so it is checked
9. Run smoke test to validate compose generation
10. Update this `CLAUDE.md`, add service to dependency map and network table
11. Update `CHANGELOG.md` with the new service under the next version

**Do NOT update any other core files.** Auto-discovery handles the rest.

---

## State File Structure (v2)

`/etc/corex/state.json` tracks installation state for `corex-manage` and `corex doctor`:

```json
{
  "version": "2.0.0",
  "installed_at": "2026-02-21T12:00:00Z",
  "mode": "with-domain",
  "domain": "example.com",
  "server_ip": "192.168.1.100",
  "email": "admin@example.com",
  "timezone": "UTC",
  "ssh_port": "2222",
  "cloudflare_tunnel_configured": true,
  "email_server_configured": false,
  "services": {
    "traefik":     { "installed": true,  "enabled": true, "installed_at": "2026-02-21T12:00:00Z" },
    "stalwart":    { "installed": false, "enabled": false, "installed_at": null }
  }
}
```

Key functions in `lib/state.sh`:
- `state_init`: create fresh state file
- `state_get "field"`: read a value
- `state_set "field" "value"`: write a value
- `state_service_installed "name"`: mark service installed
- `state_service_is_installed "name"`: returns 0 if installed
- `state_list_installed`: list all installed service names

---

## Version History Notes

- **v0.1.0** (2026-02-09): Proof of concept
- **v1.0.0** (2026-02-10): Initial release. Monolithic single-file installer. 14 services + Restic backups.
- **v1.1.0** (2026-02-11): Fixed Time Machine env var (PASSWORD not TM_PASSWORD), moved TM data to shared pool, added `corex.sh` CLI, `nuke-corex.sh`, `migrate-domain.sh`, curl-pipe detection, BASH_SOURCE detection.
- **v2.0.0** (2026-02-21): Modular lib/ structure, wizard, state.json, corex-manage, corex doctor, plugin extensibility. 1,865-line monolith replaced by ~200-line orchestrator + lib/ modules.
- **v2.0.1** (2026-02-22): Fixed `corex doctor` on v1 installs, auto-migrates state from `docker ps` when `state.json` is missing.
- **v2.1.0** (2026-03-01): Added `corex manage lan-setup`, automates AdGuard DNS wildcard rewrite via REST API; prints router/device DNS instructions. Eliminates the manual post-install AdGuard step.
- **v2.1.1** (2026-03-02): Fixed `lan-setup` HTTP 400, v1 migration regex captured YAML quotes around email field, storing domain with embedded quotes in state.json. Fixed at root (migration strips quotes) and defensively in `_load_config()` via `tr -d '"'`.
- **v2.2.0** (2026-03-06): Network performance tuning + security hardening. Added `corex manage network-tune` command. Kernel params expanded from 14 to 50+ (BBR, 64MB TCP buffers, TCP Fast Open, MTU probing). Time Machine rebuilt with high-performance SMB3 (multichannel, 8MB chunks, async I/O, sendfile). SSH hardened with modern ciphers only (ChaCha20/AES-GCM, curve25519 KEX). Fail2ban upgraded to 3-jail system (standard + aggressive + recidive for 30-day repeat-offender bans).
- **v2.3.0** (2026-03-07): Traefik upgraded v3.0→v3.6 (Docker Engine 29+ broke API v1.24 negotiation, v3.6 adds auto-negotiation). Nextcloud LAN transfer performance fix (KB/s → MB/s). PHP output_buffering=Off, OPcache+JIT, APCu local cache, Apache mod_deflate bypass for binary files, mod_reqtimeout unlimited body, MariaDB innodb tuning (256M buffer pool, O_DIRECT), Traefik unlimited read/write timeouts, CalDAV/CardDAV middleware, HSTS headers. Repair command regenerates perf configs.
- **v2.4.0** (2026-03-07): LAN fast-path hardened against 5 browser bypass layers. Self-signed CA + wildcard cert auto-generated by Traefik (file provider + dynamic.yml). SVCB/HTTPS DNS record blocking via AdGuard filtering rules. `lan-setup` expanded with browser config (Chrome QUIC/DNS policies), IPv6 disable instructions, CA trust instructions per platform. Nextcloud max_chunk_size set to 10MB for Cloudflare compatibility. Secondary DNS warnings added.
- **v2.4.1** (2026-03-07): Fixed Nextcloud "Unknown error during upload", APACHE_BODY_LIMIT=0, .htaccess patching, gosu for occ commands, JIT disabled. Added MariaDB/Redis health checks, cron container, security headers.
- **v2.4.2** (2026-03-09): Added HEVC video streaming via Memories app (internal go-vod + ffmpeg). iPhone .mov files now play in Chrome/Firefox via on-demand HLS transcoding. Memories v7+ ships its own go-vod binary, no external container needed. Fixed CalDAV `$$1` interpolation bug. Extracted `_nextcloud_write_compose()` helper so repair regenerates compose files.
