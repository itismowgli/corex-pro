<div align="center">
  <img src="https://img.shields.io/badge/CoreX_Pro-v3.60.0-blue?style=for-the-badge&logo=ubuntu&logoColor=white" alt="Version">
  <img src="https://img.shields.io/badge/Ubuntu-24.04_LTS-E95420?style=for-the-badge&logo=ubuntu&logoColor=white" alt="Ubuntu">
  <img src="https://img.shields.io/badge/License-MIT-green?style=for-the-badge" alt="License">
  <br>
  <img src="https://img.shields.io/badge/Services-22_modules-6f42c1?style=for-the-badge&logo=docker&logoColor=white" alt="22 service modules">
  <img src="https://img.shields.io/badge/Dashboard-Go_+_React-00ADD8?style=for-the-badge&logo=go&logoColor=white" alt="Dashboard in Go and React">
  <img src="https://img.shields.io/badge/Backups-Restic-2e7d32?style=for-the-badge" alt="Restic backups">
  <img src="https://img.shields.io/badge/Cloud_dependency-none-lightgrey?style=for-the-badge" alt="No cloud dependency">
  <br>
  <a href="https://github.com/itismowgli/corex-pro/releases/latest"><img src="https://img.shields.io/github/v/release/itismowgli/corex-pro?style=flat-square&label=latest%20release" alt="Latest release"></a>
  <a href="https://github.com/itismowgli/corex-pro/commits/main"><img src="https://img.shields.io/github/last-commit/itismowgli/corex-pro?style=flat-square" alt="Last commit"></a>
  <img src="https://img.shields.io/badge/tests-bats_+_Go_+_Python-brightgreen?style=flat-square" alt="Tests: bats, Go and Python">
</div>

# CoreX Pro

Self-hosted infrastructure for one machine at home. One command installs Docker,
a reverse proxy with HTTPS, a firewall, encrypted backups, and whichever
services you want.

The design splits storage in two. Ubuntu and the Docker engine live on the
internal disk. Everything you care about keeping lives on an external SSD at
`/mnt/corex-data`. Moving to new hardware means moving one drive.

```bash
curl -fsSL https://raw.githubusercontent.com/itismowgli/corex-pro/main/corex.sh | sudo bash
```

## Contents

- [Who this is for](#who-this-is-for)
- [Requirements](#requirements)
- [Quickstart](#quickstart)
- [Services](#services)
- [Commands](#commands)
- [Service reference](#service-reference)
- [The CoreX Dashboard](#the-corex-dashboard)
- [HTTPS and certificates](#https-and-certificates)
- [Cloudflare Tunnel](#cloudflare-tunnel)
- [LAN fast path](#lan-fast-path)
- [Outbound email](#outbound-email)
- [Monitoring and alerting](#monitoring-and-alerting)
- [Control from Telegram](#control-from-telegram)
- [Scheduled maintenance](#scheduled-maintenance)
- [Powering the machine](#powering-the-machine)
- [Keeping a panel off the internet](#keeping-a-panel-off-the-internet)
- [Thermal protection](#thermal-protection)
- [UPS monitoring](#ups-monitoring)
- [Backups](#backups)
- [Security](#security)
- [Architecture](#architecture)
- [Troubleshooting](#troubleshooting)
- [Ports](#ports)
- [Uninstall](#uninstall)
- [Adding a service](#adding-a-service)

## Who this is for

You can follow instructions and use a terminal, but you do not want to spend
weeks learning nginx, ACME, Docker networking, and Linux hardening before your
photos sync.

You do not need a public IP, a static IP, or access to your router. Cloudflare
Tunnel handles external access with an outbound connection, so CoreX works
behind CGNAT, in a rented flat, or on a phone hotspot.

## Requirements

- A machine running Ubuntu 24.04 LTS with at least 8GB RAM. 16GB or more if you
  want Immich or the AI stack.
- An external SSD. 500GB works; 1TB or more is better if you plan to store
  photos.
- A domain with DNS on Cloudflare. The free plan is enough. You can also run in
  local-only mode without a domain.
- Root access.

Mail is the one thing a home connection usually cannot do. See
[Outbound email](#outbound-email) for how to check yours and what to do
instead.

## Quickstart

```bash
git clone https://github.com/itismowgli/corex-pro.git
cd corex-pro
sudo bash corex.sh install
```

The installer asks for your domain, your email, a timezone, and which services
you want, then generates every password itself. Nothing is left at a default.

For the service question there are five presets and a manual checklist:

| Preset | What it installs |
|---|---|
| `minimal` | The core, the dashboard, the vault and monitoring |
| `full` | Every module CoreX has |
| `privacy` | Nextcloud, Immich, the vault, mail and the shared login |
| `dev` | n8n, Coolify, monitoring and the local AI stack |
| `nodomain` | Only the modules that work without a domain |
| `custom` | Pick from the list |

The menu shows how much RAM each one adds up to, summed from the modules
themselves rather than written down, and `full` is read from `lib/services/`,
so a module added tomorrow is in it without anyone editing a list.

On a LAN-only install, anything that needs a hostname is neither offered nor
installed, and the installer names what it left out. Add those later with
`corex manage add <service>` once a domain is configured.

When it finishes, read `/root/CoreX_Dashboard_Credentials.md`. It lists every
URL and login. Passwords are also in `/root/corex-credentials.txt`, mode 600.

Re-running the installer on an existing machine is safe. It checks what is
already there, repairs what is broken, and leaves your data alone. Passwords
are loaded from the credentials file rather than regenerated, so you will not
get locked out of your own databases.

## Services

Nineteen service modules are offered in the wizard. Traefik, AdGuard and
Portainer form the required core; the rest are optional. A module can deploy
more than one container: `monitoring`, `ai` and `calcom` each start three.

| Module | What it gives you | Replaces |
|---|---|---|
| `traefik` | Reverse proxy, automatic HTTPS, routing by Docker label | nginx plus certbot |
| `adguard` | Network-wide DNS with ad and tracker blocking | Pi-hole |
| `nextcloud` | Files, calendar, contacts, photo albums, collaborative docs | Dropbox, Google Drive |
| `immich` | Photo and video library with search and face grouping | Google Photos |
| `jellyfin` | Watch your own video library, remembers where each person stopped | Plex, Netflix |
| `vaultwarden` | Password manager, works with every Bitwarden client | 1Password, LastPass |
| `stalwart` | Mail server with SMTP, IMAP, and JMAP | see the email section first |
| `n8n` | Workflow automation with several hundred integrations | Zapier |
| `calcom` | Booking links with availability rules and calendar sync | Calendly |
| `keeper` | Sync personal, work, Nextcloud and other CalDAV calendars | manual calendar copying |
| `itsaplan` | Projects, issues, cycles and roadmaps, with AI agents that can take issues | Linear, Jira |
| `coolify` | Deploy apps from Git, installed manually, routed by address | Heroku, Vercel |
| `timemachine` | Time Machine target over SMB for Macs | Time Capsule |
| `monitoring` | Uptime Kuma, Grafana, and Prometheus | Datadog |
| `ai` | Ollama, Open WebUI, and Browserless | ChatGPT subscription |
| `crowdsec` | Intrusion detection that blocks attackers via iptables | Fail2ban, extended |
| `portainer` | Container management in a browser | docker CLI |
| `authelia` | One sign-in, with two-factor, for the panels that lack a real login | Cloudflare Access |
| `cloudflared` | Cloudflare Tunnel connector | port forwarding |
| `dashboard` | CoreX web GUI for daily operations | SSH |
| `ups` | Graceful shutdown on power loss, using NUT | nothing, usually |

Add or remove any of them later:

```bash
sudo bash corex-manage.sh add immich
sudo bash corex-manage.sh remove n8n
```

### Where each service answers

Only the addresses below exist. Anything else, `immich.yourdomain.com` or
`adguard.yourdomain.com` for instance, resolves to nothing, because a hostname
only works if a Traefik Host rule declares it. The rules live in
`lib/services/*.sh` and are the source of truth for this table.

| Service | Address | Certificate |
|---|---|---|
| `nextcloud` | `https://nextcloud.DOMAIN` | Let's Encrypt |
| `immich` | `https://photos.DOMAIN` | Let's Encrypt |
| `jellyfin` | `https://jellyfin.DOMAIN` | Let's Encrypt |
| `vaultwarden` | `https://vault.DOMAIN` | Let's Encrypt |
| `stalwart` | `https://mail.DOMAIN` | Let's Encrypt |
| `n8n` | `https://n8n.DOMAIN` | Let's Encrypt |
| `calcom` | `https://cal.DOMAIN` | Let's Encrypt |
| `keeper` | `https://keeper.DOMAIN` | Let's Encrypt |
| `itsaplan` | `https://plan.DOMAIN`, with its api at `/api` | Let's Encrypt |
| `ai` | `https://ai.DOMAIN` | Let's Encrypt |
| `monitoring` | `https://grafana.DOMAIN` and `https://status.DOMAIN` | Let's Encrypt |
| `portainer` | `https://portainer.DOMAIN` | Let's Encrypt |
| `dashboard` | `https://dashboard.DOMAIN` | Let's Encrypt |
| `nextcloud` whiteboard | `https://whiteboard.DOMAIN` | Let's Encrypt |
| `authelia` | `https://auth.DOMAIN` | Let's Encrypt |
| `adguard` | `https://adguard.DOMAIN`, and `http://SERVER_IP:3000` | Let's Encrypt, and none on the port |
| `coolify` | `https://coolify.DOMAIN`, and `http://SERVER_IP:8000` | Let's Encrypt |
| `traefik` | `http://127.0.0.1:8080`, reachable only through an SSH tunnel | none |
| `timemachine` | `smb://SERVER_IP/CoreX_Backup` | not applicable |
| `crowdsec`, `cloudflared`, `ups` | no browsable address | not applicable |

Coolify is the one exception to how routes are declared. It installs its own
stack on its own Docker network with no interface on `proxy-net`, so
`coolify:8080` does not resolve from Traefik and a Docker label cannot describe
the backend. Traefik reaches it by address instead, through a rule written into
its file-provider directory at
`docker-configs/traefik/dynamic/coolify.yml`. That file lives outside
Coolify's own compose, which Coolify rewrites on upgrade. Set the same URL as
Coolify's Instance FQDN in its settings, or it keeps generating links back to
port 8000.

Every Traefik router uses the same entrypoint and the same resolver
(`websecure` and `myresolver`), so all twelve hostnames present a Let's Encrypt
certificate. If one of them shows a certificate warning while the others do
not, the router exists but ACME has not issued for that name yet. Check
`docker logs traefik 2>&1 | grep -i acme`.

The CoreX Dashboard builds its links from this same list, so a link it shows is
a name that resolves.

## Commands

```bash
sudo bash corex.sh install              # interactive installer
sudo bash corex.sh doctor               # health check, then repair what is broken
sudo bash corex.sh update               # pull the latest CoreX Pro
sudo bash corex.sh migrate              # change domain across every service
sudo bash corex.sh nuke                 # uninstall

sudo bash corex-manage.sh status        # what is running, and how it is doing
sudo bash corex-manage.sh list          # every available service
sudo bash corex-manage.sh add <svc>     # install one
sudo bash corex-manage.sh remove <svc>  # remove one, asks about the data; --yes skips the questions, --delete-data also deletes the data (needs a backup from the last 26 hours)
sudo bash corex-manage.sh update --all  # pull new images for everything
sudo bash corex-manage.sh repair <svc>  # regenerate config and recreate
sudo bash corex-manage.sh health        # host hardware: temperature, SMART, dpkg
sudo bash corex-manage.sh security      # audit host hardening, or apply it
sudo bash corex-manage.sh storage       # disk usage by service
sudo bash corex-manage.sh auto-update    # apply new images where the module allows it, roll back on failure
sudo bash corex-manage.sh cleanup       # reclaim space safely
sudo bash corex-manage.sh os-upgrade    # supervised OS upgrade with safety gates
sudo bash corex-manage.sh mail-setup    # configure Nextcloud outbound email
sudo bash corex-manage.sh lan-setup     # route LAN traffic locally, not via Cloudflare
sudo bash corex-manage.sh network-tune  # kernel tuning for gigabit transfers
sudo bash corex-manage.sh network-check # test HTTPS, certificate expiry, and DNS
sudo bash corex-manage.sh watchdog      # resource alerting: what is degrading the box
sudo bash corex-manage.sh restart <svc> # restart its containers, nothing else
sudo bash corex-manage.sh disable <svc> # stop it, or one container with <svc>:<part>
sudo bash corex-manage.sh enable <svc>  # start it again, restoring its restart policy
sudo bash corex-manage.sh replace <old> <new> # remove one service, install another
sudo bash corex-manage.sh doctor        # status, health and the security audit, then repair
sudo bash corex-manage.sh self-heal     # install the service healer and crash recovery
sudo bash corex-manage.sh video-fix     # rewrap QuickTime video as MP4, no re-encode
sudo bash corex-manage.sh credentials export # encrypted credentials bundle, kept off the box
sudo bash corex-manage.sh agent         # the agent behind the buttons and the bot
sudo bash corex-manage.sh maintenance   # the schedule, and what each task last did
sudo bash corex-manage.sh power         # wake-on-LAN, and the CPU clock ceiling
sudo bash corex-manage.sh lan-only      # stop publishing a hostname, or publish it
sudo bash corex-manage.sh dashboard-user # accounts for the dashboard's own login
sudo bash corex-manage.sh kuma-seed     # register the checks each module declares
sudo bash corex-manage.sh route         # route a hostname Traefik cannot discover
```

`repair` regenerates a service's compose file before recreating the container,
so a CoreX fix to an environment variable, a resource limit, or a Traefik label
reaches an install that was set up months ago. `doctor` runs `repair` on
anything unhealthy, which makes it the command to run after an update.

### Updating

```bash
sudo bash corex-manage.sh update <svc>        # one service
sudo bash corex-manage.sh update --all        # every installed service
sudo bash corex-manage.sh update-everything   # CoreX itself, then every service
```

Pulling and unpacking images is one of the hottest things this machine does,
so an update runs inside a thermal budget. It refuses to start within 2C of
the thermal guardian's warning threshold, which is 78C by default, and also
when it cannot read the temperature at all. While it runs, every CPU is capped
at the guardian's lowest clock (1600 MHz by default), Compose pulls one image
at a time, and the update pauses if it reaches the limit and resumes at 70C.
The previous clock ceilings come back when it finishes, whether it succeeded
or not. Only one update runs at a time, from the command line or the
dashboard.

Before Compose replaces a service's containers, CoreX writes a marker to
`/var/lib/corex/update-in-progress/`. If the machine loses power part way
through, `corex-update-recover.timer` finishes the job after the next boot,
once Docker is up and the CPU is under the update limit. It does that only for
a service that is still installed and enabled, and it never starts a component
you disabled.

A disabled service stays stopped. Its new images are downloaded, no container
is touched, and the first update after you enable it applies them. Coolify
updates itself from its own interface, and NUT, behind the UPS module, is a
host package that unattended-upgrades keeps current.

### Cleaning up disk space

```bash
sudo bash corex-manage.sh cleanup --dry-run --docker-only   # preview
sudo bash corex-manage.sh cleanup --docker-only             # Docker only
sudo bash corex-manage.sh cleanup                           # Docker and host
```

`--docker-only` removes unreferenced images, build cache and unused networks,
and leaves host journals, package caches and temporary files alone. Docker
volumes and containers are never removed. An unknown argument fails before
anything is deleted, and `--help` lists the options.

## Service reference

One entry per module, whether or not you have it installed. Each says what the
thing is, where to reach it, what it needs before it will work, and what to do
on first run.

Paths are relative to the SSD, `/mnt/corex-data`. `DOMAIN` is whatever you gave
the installer. Every command assumes you are in the CoreX directory on the
server.

Install, remove or fix any of them:

```bash
sudo bash corex-manage.sh add immich
sudo bash corex-manage.sh remove n8n
sudo bash corex-manage.sh repair nextcloud    # regenerate config, recreate
sudo bash corex-manage.sh disable monitoring  # stop, keep the data
```

### traefik

The reverse proxy every other web service sits behind. It watches Docker for
containers carrying `traefik.*` labels and creates routes for them
automatically, which is why adding a service needs no proxy configuration. It
also terminates HTTPS, so nothing else has to think about certificates.

| | |
|---|---|
| Reach it | no public page. Its dashboard is on `127.0.0.1:8080`, reachable through an SSH tunnel |
| Containers | `traefik` |
| Ports opened | 80, 443 |
| Data | `docker-configs/traefik/` including `acme.json` and `certs/` |
| Required | yes, nothing else routes without it |

Certificates come from Let's Encrypt over DNS-01, which needs a Cloudflare API
token. Set `CLOUDFLARE_DNS_API_TOKEN` before installing, or put it in
`docker-configs/traefik/.cf-dns-token` afterwards and run
`corex manage repair traefik`. Without it Traefik falls back to a self-signed
CoreX certificate, which works but makes browsers warn.

DNS-01 rather than the more common HTTP challenge, because the HTTP challenge
needs Let's Encrypt to reach port 443 from the internet, and most home
connections block that. DNS-01 proves ownership by writing a DNS record
instead, so it works behind any connection.

### adguard

Network-wide DNS with ad and tracker blocking, the same idea as Pi-hole. Point
your router at it and every device on the network gets filtering, including
ones you cannot install software on. It also holds the DNS rewrites that make
`*.DOMAIN` resolve to your server on the LAN, which is what keeps local traffic
off the internet.

| | |
|---|---|
| Reach it | `http://SERVER_IP:3000` |
| Containers | `adguard` |
| Ports opened | 3000, 5353/udp, and 53 for DNS |
| Data | `service-data/adguard-conf/`, `service-data/adguard-work/` |
| Required | yes |

On first visit it runs a setup wizard where you choose an admin username and
password. Do that before anything else, because the admin port moves from 3000
to 80 once the wizard finishes, and CoreX detects the change by reading
`AdGuardHome.yaml` rather than assuming.

After that, run `sudo bash corex-manage.sh lan-setup`. It adds the wildcard DNS
rewrite automatically and prints what to change on your router.

On the first repair after the setup wizard, CoreX also enables a stronger,
maintained filter baseline. HaGeZi Multi PRO covers ads, trackers and
telemetry, and the size-optimized HaGeZi TIF Mini list covers phishing and
malware. The Apple, Microsoft, Samsung and Amazon native tracker lists cover
telemetry built into those devices. A device that has its own encrypted DNS
set up, such as a NextDNS profile or iCloud Private Relay, is left alone: an
Apple device with a DNS profile does not fall back to the network's DNS when
its own is blocked, it stops resolving altogether.

Repair also sets AdGuard's rate limit per device, at 100 lookups a second,
because the default of 20 a second per /24 is shared by every device on a home
network. It replaces AdGuard's single default upstream, which blocks no
malware, with Quad9 and Cloudflare's malware-blocking resolvers asked in
parallel, with plain fallbacks for when both are unreachable, and turns on
optimistic caching. An upstream list you have edited is left alone. Port 853
is refused rather than dropped, so a phone trying DNS over TLS falls back to
port 53 at once. Existing custom filters, allow rules and DNS rewrites are preserved,
and a list switched off in the AdGuard UI stays off. Apply it to an existing
installation with:

```bash
sudo corex manage repair adguard
```

DNS blocking removes ads only when the ad is served from a domain that can be
blocked without also blocking the content. YouTube serves video ads through
the same infrastructure as videos, so AdGuard Home cannot reliably remove
YouTube in-stream ads on every device. Use a browser content blocker, a
TV-specific client, or YouTube Premium for that final layer; adding guessed
YouTube domains to DNS filters commonly breaks playback instead.

One thing to avoid: do not set a second DNS server alongside AdGuard on your
devices. Queries race, some go to the fallback, and those come back with
internet addresses instead of your server's, so local traffic silently starts
going out and back again. Also disable per-device Private DNS / Secure DNS /
DNS-over-HTTPS when it points somewhere other than this AdGuard instance,
because encrypted DNS bypasses the router setting completely.

### cloudflared

Cloudflare Tunnel connector. It makes an outbound connection to Cloudflare and
serves your sites through it, so nothing has to be forwarded on your router and
your home address is never published. This is how CoreX gets a service on the
internet without touching port forwarding.

| | |
|---|---|
| Reach it | no page of its own; it carries the others |
| Containers | `cloudflared` |
| Ports opened | none, the connection is outbound |
| Data | token in `docker-configs/cloudflared/.tunnel-token` (0600) |

You need a tunnel token from `one.dash.cloudflare.com`, under Networks then
Tunnels. Paste it during install, or add it later with
`sudo bash corex-manage.sh add cloudflared`.

Configure one public hostname, not one per service:

| Hostname | Service | Setting |
|---|---|---|
| `*.DOMAIN` | `https://traefik:443` | turn on No TLS Verify |

Pointing the tunnel at Traefik rather than at individual containers matters
more than it looks. Traefik then decides every route, so a new service needs no
Cloudflare work at all, a container port change cannot break the tunnel, and
anything Traefik adds to a request applies to internet visitors too. With
per-service entries it does not, because the tunnel reaches the app directly
and skips the proxy entirely.

No TLS Verify is needed because Traefik presents a certificate for your public
hostname while cloudflared connects to it by the name `traefik`. The names do
not match, and the hop is inside Docker anyway.

### nextcloud

Files, calendar, contacts, photo albums and collaborative documents, in place
of Google Drive or Dropbox. Desktop and mobile clients sync to it the same way
they would to a commercial service. This is usually the service people install
CoreX for.

| | |
|---|---|
| Reach it | `https://nextcloud.DOMAIN`, whiteboard at `https://whiteboard.DOMAIN` |
| Containers | `nextcloud`, `nextcloud-db` (MariaDB), `nextcloud-redis`, `nextcloud-cron`, `nextcloud-whiteboard` |
| Data | `service-data/nextcloud-html/` for files, `nextcloud-db/` for the database |
| Needs | a domain |

The app container is limited to four CPUs. Without a limit, uploading a few
hundred photos makes previews on every core and can overheat a small machine.

Create the admin account on first visit. Then install the desktop or mobile
client and point it at your domain.

For email, run `sudo bash corex-manage.sh mail-setup`. Without a relay
Nextcloud cannot send password resets or share notifications, and it does not
warn you.

The `nextcloud-cron` container is not optional decoration. Nextcloud needs a
scheduled job every five minutes for file scans, notifications and cleanup, and
it fails quietly when that stops, so it has its own monitor in the resource
watchdog rather than relying on the web container looking healthy.

Two things worth knowing. Uploads are chunked at 10MB because Cloudflare
rejects request bodies over 100MB, and the default 100MB chunk therefore fails
on exactly the large files you most want to upload. And after any image update
Nextcloud needs `occ upgrade` before it will accept configuration changes; a
plain image pull leaves it in a state where every setting silently fails to
apply. `corex manage repair nextcloud` handles the sequence.

### immich

Photo and video library with search, face grouping and phone backup, in place
of Google Photos or iCloud. The mobile app uploads in the background, which is
the part that makes it a real replacement rather than a viewer.

| | |
|---|---|
| Reach it | `https://photos.DOMAIN` |
| Containers | `immich-server`, `immich-ml` (machine learning), `immich-redis`, `immich-db` (PostgreSQL with vector search) |
| Ports opened | 2283 |
| Data | `service-data/immich-upload/` for originals, `immich-db/` for the index |
| Needs | a domain |

Create the first account on the web page, then install the Immich app and point
it at `https://photos.DOMAIN`. Turn on background backup in the app.

`immich-ml` is what does face and object recognition. It is the heaviest thing
in the stack and the first thing worth disabling on a small machine:
`sudo bash corex-manage.sh disable immich:immich-ml`. Search keeps working,
faces stop being detected in new photos.

The database image is pinned deliberately. Immich changes its vector extension
between major versions and the wrong image leaves a database the server cannot
read, so this is not a place to track a moving tag.

### jellyfin

A library for video you already have, at `https://jellyfin.DOMAIN`. It reads
the Nextcloud data directory read-only and in place, so nothing is copied or
moved, and a file uploaded through Nextcloud shows up in the library on the
next scan.

The reason to run it is not playback, which Nextcloud does correctly on its
own. It is everything around playback: where each person stopped, separate
progress per account, scrub previews, playback speed, and offline download in
the phone apps. On a three hour recording, resume is the whole feature.

Nothing transcodes, and that is a design target rather than a happy accident.
iPhone, iPad, Safari and Swiftfin hardware-decode H.264 at 1080p with AAC
audio, which is what phone cameras and screen recorders already produce, so
the server reads bytes off the disk and sends them. Converting video is the
one workload that can overheat this class of hardware badly enough to cut the
power (see the thermal section), so the module caps Jellyfin at a quarter of
the machine and passes `/dev/dri` through when the host has it, which puts any
conversion that does happen on the integrated GPU rather than on the cores.

Check whether a file will play as it is before adding it, because this is the
difference between no CPU and all of it:

```bash
docker run --rm -v /path/to/folder:/m:ro --entrypoint ffprobe \
  jellyfin/jellyfin:12.0 -v error \
  -show_entries stream=codec_name,width,height,pix_fmt \
  -show_entries format=duration,bit_rate \
  -of default=noprint_wrappers=1 "/m/file.mp4"
```

`h264` with `yuv420p` and `aac` plays everywhere untouched. `hevc` plays on
Apple devices and not in Chrome or Firefox. `yuv420p10le` is 10-bit and will
be converted for most clients. A `.mov` or `.mp4` whose `moov` atom sits at the
end of the file starts slowly no matter what else is true, because the player
cannot find the index without reading to the end; `ffmpeg -c copy -movflags
+faststart` moves it to the front without re-encoding anything.

**Claim the server before it is reachable from outside.** The first visit to a
new install is a setup wizard with no password on it, and whoever completes it
becomes the administrator. Issuing the certificate also publishes the hostname
to the public Certificate Transparency logs, so an unclaimed wizard is
discoverable within minutes of deploying. Keep it on the LAN until an account
exists:

```bash
sudo corex manage lan-only add jellyfin
sudo corex manage repair jellyfin
# claim it from home at https://jellyfin.DOMAIN, then open it up if you want to
sudo corex manage lan-only remove jellyfin
sudo corex manage repair jellyfin
```

Libraries point at `/media/nextcloud/<account>/files/<folder>`. Give each
person their own account under Dashboard, Users, and untick the libraries they
should not see; that per-library tick is the only thing separating one
account's files from another's inside Jellyfin, so set it when you create the
user rather than later.

It is deliberately not behind the shared login. Authelia answers with a browser
redirect, and Swiftfin, Infuse and the Apple TV app cannot follow one, so the
middleware would break every native client while adding nothing: Jellyfin has
its own accounts.

On iPhone and iPad, install Swiftfin and give it `https://jellyfin.DOMAIN`.
The browser works too, and Swiftfin is better for long video because it
downloads for offline viewing and keeps playing with the screen locked.

### vaultwarden

Password manager that speaks the Bitwarden protocol, so every official
Bitwarden client works with it: browser extensions, phone apps, desktop. Your
vault lives on your disk instead of someone else's.

| | |
|---|---|
| Reach it | `https://vault.DOMAIN` |
| Containers | `vaultwarden` |
| Data | `service-data/vaultwarden/` |
| Needs | a domain |

Create your account, then in each Bitwarden client choose self-hosted and enter
`https://vault.DOMAIN` before logging in.

Public signup is turned off after the first account, so nobody who finds the
page can create one. To add a family member, use the admin page with the token
from `/root/corex-credentials.txt`.

Back this one up before anything else. A password vault you cannot restore is
worse than no password manager, because you will have moved everything into it.

### n8n

Workflow automation with several hundred integrations, in place of Zapier or
Make. Useful for anything that connects two services on a schedule or a
webhook, and it runs unlimited workflows because you are paying in electricity
rather than per task.

| | |
|---|---|
| Reach it | `https://n8n.DOMAIN`, and any extra name in `n8n_subdomain` |
| Containers | `n8n` |
| Ports opened | 5678 |
| Data | `service-data/n8n/` |
| Needs | a domain |

Create the owner account on first visit.

n8n can answer on more than one hostname, which exists for a specific problem:
Google Safe Browsing sometimes flags the literal name `n8n` on a domain, and a
browser warning is not something you can fix from your side quickly. Setting a
second name in `state.json` gives you a working address while the first is
under review.

Webhook URLs are built from the domain rather than the container's own idea of
its address, so workflows triggered from outside get a working HTTPS callback
rather than an internal one that nothing can reach.

### calcom

Booking links, in place of Calendly. You publish an address, someone picks a
slot from your real availability, and both of you get a confirmation. It reads
and writes your calendar if you connect one, and works without one.

| | |
|---|---|
| Reach it | `https://cal.DOMAIN` |
| Containers | `calcom`, `calcom-db` (PostgreSQL 16), `calcom-helper` |
| Ports opened | none, Traefik reaches it over the Docker network |
| Data | `service-data/calcom-db/`, secrets in `docker-configs/calcom/.secrets.env` |
| Needs | a domain, and a mail relay to send confirmations |

Install it, open the page, and create your account. Then run
`sudo bash corex-manage.sh repair calcom`, which does two things worth having:
it closes public signup now that an account exists, and it turns on Telegram
alerts for new bookings.

Signup is open until that first account exists, because it has to be: closing
it earlier would lock you out of your own instance. Leaving it open on a
published hostname lets anyone create an account, so closing it is the point of
that second step. If other people need their own logins, set
`"calcom_allow_signup": "true"` in `/etc/corex/state.json` and it stays open.

First start takes several minutes and looks like a hang. The container applies
several hundred database migrations before it listens, so the page returns 502
until it finishes. Watch it with `docker logs -f calcom`. Install waits for it
and says when it is ready.

Google and Stripe are both optional, however often Cal.com's own documentation
mentions them: the Stripe settings exist for its hosted paid plans. Cal.com
sends confirmation mail through the relay the installer collected, and a Google
account is only needed if you want your Google Calendar kept in sync.
Without a relay it starts and runs and cannot send a single confirmation, which
is a booking tool that does not really book, so the install says so plainly.

Two things Cal.com expects its hosting platform to provide, which
`calcom-helper` provides instead:

Scheduled work. Cal.com's own cron endpoints exist in the image but nothing
calls them outside Vercel. Without them, reminder mail for unconfirmed bookings
never goes out, "meeting starting now" webhooks never fire, and a connected
Google calendar's watch subscription expires and quietly stops delivering
changes. The helper calls each endpoint on upstream's own schedule.

Notifications. Cal.com sends webhooks; it does not send you a message. The
helper receives those webhooks and posts a plain summary to the same Telegram
chat as your Uptime Kuma alerts:

```
Cal.com: New booking
30 Min Meeting between you and Alex
When:  Fri 04 Sep 2026, 15:00 (UTC+05:30)
Who:   Alex (alex@example.com)
Link:  https://cal.DOMAIN/video/abc123
https://cal.DOMAIN/booking/abc123
```

New bookings, requests awaiting confirmation, reschedules, cancellations and
meeting starts all arrive. The wiring is one webhook row per account, which you
can see and edit in the app under Settings, Developer, Webhooks. Repair
recreates it, so to switch the alerts off for good set
`"calcom_telegram_hook": "off"` in `state.json` rather than deleting the row.
The payload is signed, and the helper checks the signature before sending
anything, so nothing else on the Docker network can make it message you. It has
no route and no published port.

The known trap is the image. Cal.com's Docker image takes
`NEXT_PUBLIC_WEBAPP_URL` as a build argument, so every guide says you must
rebuild it for your own domain. You do not: its entrypoint compares the
built-in URL with the one you set and rewrites the compiled assets on boot.
That matters because compiling a Next.js application is the hottest thing this
project can do, hot enough to trip a small machine's thermal cutout, so CoreX
pulls the published image and never builds it. The tag is pinned to `v6.2.0`
for the same reason `nextcloud` is pinned to a major version: a moving tag
carries a schema upgrade in unannounced.

To use a different name than `cal`, set `"calcom_subdomain": "book"` in
`state.json` and run repair.

### timemachine

A Time Machine target for Macs over SMB, in place of buying a Time Capsule.
Your Mac sees it as a normal backup disk and backs up on its usual schedule.

| | |
|---|---|
| Reach it | `smb://SERVER_IP/CoreX_Backup` in Finder, or System Settings then Time Machine |
| Containers | `timemachine` |
| Ports opened | 445 for SMB, 5353/udp for discovery |
| Data | `timemachine-data/` on the SSD |
| Needs | nothing, works without a domain |

The password is in `/root/corex-credentials.txt` under the Time Machine entry.
The username is `timemachine`.

It is the one service that uses host networking, because SMB and the Bonjour
discovery that makes it appear in Finder both need it. That also means Traefik
cannot route to it and there is no web page: you always reach it by local
address.

If it does not appear in Finder, connect manually with Cmd-K in Finder and the
`smb://` address above, then select it in Time Machine settings.

### monitoring

Three tools that answer different questions. Uptime Kuma checks whether your
services respond and messages you when one stops. Grafana draws graphs.
Prometheus collects the numbers Grafana draws.

| | |
|---|---|
| Reach it | Kuma at `https://status.DOMAIN`, Grafana at `https://grafana.DOMAIN` |
| Containers | `uptime-kuma`, `grafana`, `prometheus`, `node-exporter`, `cadvisor` |
| Ports opened | 3001, 3002, 9090 |
| Data | `service-data/uptime-kuma/`, `grafana/`, `prometheus/` |
| Needs | a domain |

Create the admin account in Kuma on first visit, then add a notification
channel under Settings before adding monitors, because a monitor with no
channel is just a coloured dot on a page you will not be looking at.

You can run parts of this and not others. Kuma alone is enough for most people:

```bash
sudo bash corex-manage.sh disable monitoring:prometheus
sudo bash corex-manage.sh disable monitoring:grafana
sudo bash corex-manage.sh disable monitoring:cadvisor
sudo bash corex-manage.sh disable monitoring:node-exporter
```

That is worth considering on a small machine. Prometheus stores every sample it
collects and grows steadily, and on constrained hardware it can use a
noticeable share of a core just recording how busy the machine is.

When you add monitors, set the accepted status codes per service rather than
leaving the default of 200 to 299. Nextcloud and AdGuard redirect to a login
page and return 302, and the CoreX dashboard returns 401 because it sits behind
basic auth. Left at the default those three report permanently down, which
teaches you to ignore the alerts.

### dashboard

A web page for daily operations, so routine work does not need SSH. Nine
sections behind a collapsible sidebar, from an overview of the whole box to
per service start, stop, restart, repair and update. Cmd+K searches all of it.
Log streaming is built in.

| | |
|---|---|
| Reach it | `https://dashboard.DOMAIN` |
| Containers | `corex-dashboard` |
| Data | none of its own, it reads `state.json` and the Docker socket |
| Needs | a domain |

Out of the box the username is `admin` and the password is in
`/root/corex-credentials.txt`, checked by Traefik rather than by the app. Give
the dashboard accounts of its own and the app takes over the login; see
[Signing in](#signing-in).

The buttons work through the CoreX action agent rather than directly, because
the container runs as `nobody` and the management script needs root. Rather
than making a web-facing container root, one privileged process accepts a fixed
list of reversible actions over a unix socket. Removing services, changing the
domain and uninstalling are deliberately not reachable from it.

It is built from source on first install rather than pulled, so expect a minute
or two of compiling. That is why the image is small afterwards.

### portainer

Container management in a browser: what is running, logs, shells into
containers, resource usage. Useful when you want to look at something Docker is
doing without learning the CLI first.

| | |
|---|---|
| Reach it | `https://portainer.DOMAIN` |
| Containers | `portainer` |
| Ports opened | 9443 |
| Data | `service-data/portainer/` |
| Required | yes |

Set the admin password within a few minutes of first start. Portainer locks
itself if you do not, and unlocking means restarting the container.

Portainer speaks HTTPS internally with a certificate for `0.0.0.0`, which is
valid for nothing. Traefik is told to skip verification on that hop
specifically, which is safe because it is inside Docker, and is why the page
loads at all rather than failing a handshake.

Chrome sometimes shows a Safe Browsing warning on admin panels like this one.
It is a false positive on the hostname pattern, not a sign of compromise.

### authelia

One sign-in page, with two-factor, in front of the admin panels that have no
login worth relying on. Portainer has a password and no second factor, AdGuard
has a password, Grafana has one you probably left at the default, and Prometheus
has none at all. Authelia puts a single door in front of them.

| | |
|---|---|
| Reach it | `https://auth.DOMAIN` |
| Containers | `authelia` |
| Ports opened | none, Traefik fronts it |
| Data | `docker-configs/authelia/`, including a SQLite database |
| Required | no |

It is Authelia rather than Authentik, and on small hardware that is the whole
argument: one Go binary in one container with a file backend and no Redis,
against Python plus PostgreSQL plus Redis plus a worker. Sessions live in
memory, so a restart signs you out and costs nothing else.

Which hostnames sit behind it is `AUTHELIA_PROTECT` in
`/etc/corex/authelia.conf`, and it defaults to Portainer, Grafana and AdGuard.
Change the list and repair the services concerned:

```bash
sudo nano /etc/corex/authelia.conf
sudo bash corex-manage.sh repair portainer
```

The account is `admin`, and its password is written once to
`docker-configs/authelia/.admin-password` at mode 0600. That file is the record:
the password is never regenerated on a repair, because a repair that silently
rotates a password to a value nothing recorded is the same as losing it.

#### What is deliberately not behind it

Portainer, Vaultwarden, Nextcloud, Immich, Cal.com and the CoreX dashboard all have real
logins of their own, so fronting them means two prompts for one door. The
dashboard is excluded for a second reason: its login is tied to the action
agent, the access log and the passkey store, and it is the page you open when
the box is already in trouble.

n8n is excluded for a third reason, and it is worth understanding before you
add anything to the list. n8n is published so that other systems can call it. A
sign-in page in front of `/webhook/<id>` answers every incoming call with a
redirect, so every integration fails and nothing reaches n8n to be logged. Its
interface is also a single-page app, and Authelia answers an XHR with 401
rather than a redirect, which no XHR can recover from: the result is a browser
sign-in box floating over a workspace that has already loaded.

The general rule, learned the hard way: before putting a login in front of a
service, ask what calls it that is not a browser, and what watches it.

#### Two factors need somewhere to send the link

Authelia emails the registration link for a second factor, so the policy
follows what the box can deliver. With the shared relay configured it is
`two_factor`; without one, asking for a second factor would lock you out with
no way to enrol a device, so it drops to `one_factor` and notifications are
written to `docker-configs/authelia/notification.txt` instead.

The account email matters more than it looks. It must be an address that can
actually receive, which on a residential line is not an address at your own
domain: no mail server can receive there. CoreX uses the relay account, since
that is a mailbox the machine demonstrably reaches, and warns if it ends up
with anything at your own domain.

#### Three secrets that are not interchangeable

`docker-configs/authelia/.secrets` holds a JWT secret, a session secret and a
storage encryption key, generated once and never rotated. The storage key is
the one to be careful with: replacing it does not reset a password, it makes
every enrolled second factor unreadable. Treat it the way you treat the Restic
password.

#### If the portal itself is the problem

Set `AUTHELIA_ENABLED=false` in `/etc/corex/authelia.conf` and repair the
services. That takes the middleware off without removing anything, and is the
way out if you cannot sign in.

There is one structural trap worth knowing. The middleware is defined by a
label on the Authelia container, so it exists only while that container does.
A Traefik router naming a middleware Traefik cannot find does not fall back to
serving the site: the router goes into an error state and the hostname returns
404. CoreX checks the config, the router list and that the container is running
before it writes the label, and removing Authelia turns the middleware off
before the container goes. If you ever see four hostnames answer 404 at once,
look at whether `authelia` is running before you look at anything else.

### crowdsec

Intrusion detection that reads your logs, recognises attack patterns, and
blocks the addresses responsible using a shared community list. Fail2ban with a
wider view.

| | |
|---|---|
| Reach it | no web page, it works in the background |
| Containers | `crowdsec` |
| Data | `service-data/crowdsec-db/`, `crowdsec-config/` |
| Needs | nothing |

Nothing to configure. Check what it has caught:

```bash
docker exec crowdsec cscli decisions list
docker exec crowdsec cscli metrics
```

CoreX installs the iptables bouncer alongside it, which is the part that
actually drops traffic. Without a bouncer CrowdSec only writes down what it
noticed, which is a surprisingly easy thing to get wrong and not notice.

### coolify

A self-hosted platform for deploying applications from Git, in place of Heroku
or Vercel. Push a repository, it builds and runs it.

| | |
|---|---|
| Reach it | `https://coolify.DOMAIN`, and `http://SERVER_IP:8000` on the LAN |
| Containers | its own set, managed by Coolify rather than CoreX |
| Ports opened | 8000 |
| Needs | manual installation, see below |

This is the one service CoreX will not install for you. Coolify installs its
own reverse proxy on ports 80 and 443, which are already taken by Traefik, and
letting them fight would take every other service down. `corex manage add
coolify` writes a helper script and tells you where it is.

Once Coolify is running, CoreX routes to it through a Traefik file rule rather
than a Docker label, because Coolify's containers are on their own network and
are not CoreX's to label.

Applications you deploy through Coolify get their own hostnames. Those need a
route adding, since Traefik does not know about them:

```bash
sudo bash corex-manage.sh route add myapp.DOMAIN http://SERVER_IP:3000
```

One trap worth knowing: Coolify uses Docker Swarm, which allocates its networks
from a different address range than plain Docker. A firewall that only allows
the usual range drops every packet on those networks and logs each one, which
buries real security events in noise. CoreX allows both ranges for this reason.

### ai

A local AI stack: Ollama runs language models, Open WebUI is the chat interface
in front of them, and Browserless gives models a browser for fetching pages.
Nothing leaves the machine.

| | |
|---|---|
| Reach it | `https://ai.DOMAIN` |
| Containers | `ollama`, `open-webui`, `browserless` |
| Data | `service-data/ollama/` for models, `open-webui/` for chat history |
| Needs | a domain, and real hardware |

Ollama has no login, so it listens on the server itself only. Open WebUI and
other containers reach it as `http://ollama:11434`.

Create an account in Open WebUI, then pull a model before it can answer
anything:

```bash
docker exec -it ollama ollama pull qwen3-coder
docker exec -it ollama ollama pull llama3.2      # smaller, faster
```

Be realistic about the hardware. Models are several GB each and
`service-data/ollama/` grows quickly. Inference on a CPU without a discrete GPU
is slow, and on a small machine it is the single heaviest thing you can run:
the thermal guardian sheds this stack first for exactly that reason.

If your machine has a mobile processor and integrated graphics, stay under
about 14 billion parameters or the answers arrive too slowly to be useful.

Ollama unloads a model after two minutes without a request, so an idle model
does not hold memory. The first answer after that takes longer while it loads.

### stalwart

A full mail server: SMTP, IMAP and JMAP, in place of Gmail or Fastmail.

| | |
|---|---|
| Reach it | `https://mail.DOMAIN` for administration |
| Containers | `stalwart` |
| Ports opened | 25, 587, 465, 143, 993 |
| Data | `service-data/stalwart-data/` |
| Needs | a domain, and a connection that can actually run a mail server |

Read this before installing it. Running your own mail server at home usually
does not work, and the reason has nothing to do with Stalwart. Most home
providers block port 25 in both directions, so other servers cannot deliver to
you and you cannot deliver to them. Home address ranges are also on blocklists
by default, so what does get out often lands in spam. None of that is fixable
from the server.

Install it if you have a static address with port 25 open in both directions
and reverse DNS you control. Otherwise use a relay for sending, and Cloudflare
Email Routing or a hosted inbox for receiving.

If you do run it, the admin password comes from `STALWART_RECOVERY_ADMIN` in
`user:password` form, and is kept in `docker-configs/stalwart/.admin-password`.
Do not expect to find it in a log: earlier versions of this module set
variables the image ignores, so Stalwart generated its own password, printed it
once, and left a mail server nobody could log into.

Two settings need applying after initial setup, and only through the admin
interface, because they live in the database rather than in environment
variables:

| Setting | Value | Why |
|---|---|---|
| `proxyTrustedNetworks` | `172.16.0.0/12` | trust the Docker network |
| `useXForwarded` | `true` | ban the real client, not the proxy |

Without them, one bot probing a common path gets the reverse proxy banned
rather than itself, and every request from the internet is refused while the
LAN keeps working, which is a genuinely confusing way to lose a service.

### keeper

Calendar sync between Nextcloud, Google and Microsoft calendars. Install it
with `sudo bash corex-manage.sh add keeper` or from the setup wizard.
Deploying it does not connect any calendar accounts. [Keeper setup](docs/keeper.md)
covers Nextcloud CalDAV, the Google and Microsoft OAuth applications, and what
the backup needs.

Before moving Keeper to a new release, dump its database. Releases that
change the schema migrate it on first start, and a dump is the way back:

```bash
sudo sh -c 'umask 077; docker exec keeper su postgres -c "pg_dump -d keeper" \
  | gzip > /mnt/corex-data/backups/keeper-$(date +%Y%m%d).sql.gz'
```

The dump holds the calendar accounts' OAuth tokens, which is why it is
written readable by root only.

### itsaplan

[It's a Plan](https://github.com/croffasia/itsaplan) is project planning and
issue tracking in the style of Linear. Install it with
`sudo bash corex-manage.sh add itsaplan` and open `https://plan.DOMAIN`.

The first account registered becomes the instance admin, so register straight
away and then set registration to invite only or closed under Authentication
in the admin settings. Mail for invites and password resets is configured
there too, under Integrations.

It runs six containers: Postgres and a RustFS store for attachments, both on
`backend-net` only, then the api, a background worker, a Telegram bot and the
web app. The api answers under `/api` on the same hostname, so it needs no
second hostname and its session cookie stays on `plan.DOMAIN`. Upstream sends
a daily usage report by default, and CoreX turns it off.

The version is pinned. Upstream migrates the database on most releases and
dumps it first into `/mnt/corex-data/service-data/itsaplan-predumps`. The
nightly backup dumps it as well, as `itsaplan-db`. Keep
`/mnt/corex-data/docker-configs/itsaplan/.secrets.env` with your backups: it
holds the encryption key, and stored integration credentials cannot be read
without it.

### ups

Graceful shutdown when the power goes out, using NUT. Your machine notices the
battery is running down and shuts itself down cleanly instead of being cut off
mid-write.

| | |
|---|---|
| Reach it | no web page |
| Containers | none, it runs as host services |
| Data | `service-data/ups-config/` |
| Needs | a UPS connected by USB |

Plug the UPS in by USB before installing, then check it was found:

```bash
upsc corexups
```

Worth more than it looks on a machine that stores anything. An unclean shutdown
can corrupt a database or leave the package manager half-finished, and the
second one can stop the machine booting at all. If you have a UPS and are not
using this, you are getting none of its benefit beyond a few minutes of
uptime.

## The CoreX Dashboard

A web GUI for the things you do often, so you do not need SSH for them.

CoreX builds the image on your server from `dashboard/`, so there is no
registry to depend on. The build has two compilers in it, npm for the interface
and Go for the server, so the first install spends a few minutes on it, at the
lowest priority and refusing to start above 85C.

Nothing is fetched when the page loads. The stylesheet, the JavaScript and the
icons are all compiled into the binary, because the dashboard is what you open
when the box is in trouble and that is the worst moment to depend on a CDN.

```bash
sudo bash corex-manage.sh add dashboard
```

### Signing in

A fresh install puts Traefik Basic auth in front of the page, with the username
`admin` and a password generated once and kept:

```bash
sudo cat /mnt/corex-data/docker-configs/dashboard/.dashboard-password
```

```bash
sudo DASHBOARD_PASS='your-new-password' bash corex-manage.sh repair dashboard
```

The password survives repairs. It is stored in that file, mode 600, rather than
regenerated each run.

That is a starting point, not the destination. Basic auth cannot change its own
password, cannot recover one, and has no idea who is signed in. Give the
dashboard accounts of its own instead:

```bash
sudo bash corex-manage.sh dashboard-user add admin --email you@example.com
sudo bash corex-manage.sh dashboard-user enable-auth
```

You then get a login page, a password you can change from the Account tab, a
display name, a forgotten-password code sent through the relay you configured
with `mail-setup`, and two-factor with an authenticator app. Enrolment shows a
QR code drawn in the page itself and ten single-use recovery codes; save them,
because they are hashed the moment they are stored and cannot be shown again.

You can also add a passkey, which is your fingerprint, face or a security key
and replaces the password and the code in one step. A passkey cannot be
phished: the browser will only sign for the address the key was made on, so a
convincing copy of this page on another hostname gets nothing. Signing in with
one asks for no username at all.

Adding a passkey does not remove the password, on purpose. A passkey lives in
one authenticator, and being locked out because a phone was lost is the failure
this design exists to avoid.

The Account tab also lists the devices holding a session, with the address each
signed in from and when it was last active, and can sign the others out. Below
that is the account's own history: sign-ins, refusals, lockouts, password
changes and passkey changes. The first sign that an account is not yours any
more is a sign-in you do not recognise.

Accounts live in `/etc/corex/dashboard-users.json`, mode 600 root. Passwords,
recovery codes and reset codes are PBKDF2-HMAC-SHA256 with a per-account salt.
Sessions are held in the dashboard's memory, so restarting the container signs
everyone out.

#### Confirming again, before something that cannot be undone

Being signed in is enough to start, stop, repair and update a service. All of
those come back. It is not enough to power the machine off, and the reason is
structural rather than a matter of degree: this page runs on the machine it
would be switching off, and the tunnel goes down with it. A stolen laptop with
a live cookie must not be able to do that.

So the dangerous actions ask again, and the answer is good for five minutes. A
password, a current six-digit code, or a passkey will all do it. The passkey is
the one worth preferring, and the dialog says so: it makes the authenticator
check a fingerprint, a face or a PIN just then, which proves somebody is
present, whereas a password proves only that the browser still remembers one.
A password is still accepted even on an account with two-factor enrolled,
because losing a phone must not lock you out of your own power button.

The confirmation belongs to one browser rather than to the account, so
confirming on a laptop does not arm a phone, and changing the password closes
the window the old one opened. Every confirmation and every refusal is written
to the access log.

### When the login itself goes wrong

Every account is reachable from SSH, and none of it depends on the dashboard
running:

```bash
sudo bash corex-manage.sh dashboard-user list
sudo bash corex-manage.sh dashboard-user passwd admin
sudo bash corex-manage.sh dashboard-user totp-reset admin     # lost the phone
sudo bash corex-manage.sh dashboard-user email admin you@example.com
```

And if the application login is broken outright, put Basic auth back. The
accounts are left untouched:

```bash
sudo bash corex-manage.sh dashboard-user disable-auth
```

### Getting around

The dashboard opens on five places: Home, Services, Activity, Machine and
Settings. On a wide screen they are a sidebar; on a phone they are a bar along
the bottom, with Settings in the menu behind the header button. Every view has its own
link, such as `#v4/services/immich` or `#v4/machine`, so a bookmark or a
Telegram message can open the exact page.

Home answers whether anything needs you: "All fine", or a count of open
problems, each with when it started, what reported it and one button to deal
with it. Four readings sit under that, each against its limit, then the last
few things that happened.

Services is one list with CPU, memory, uptime and the last change for every
service, filtered by what needs attention, what has an update, what is asleep,
what is off and what is not installed. Selecting a service opens a pane with
its actions, its containers, two hours of CPU and memory under Metrics, and its
own history. A service that is not installed has an Install button. Remove
keeps the service's data and asks you to confirm who you are first. J and K
move through the list, R restarts the selected service, and slash searches.

Activity is every recorded action with who started it: a dashboard user,
Telegram, or the box itself. Any job opens to its full output.

Machine opens on Now: two hours of CPU temperature with dashed lines at the
warning and shed temperatures and shading where the clock was held down, load
per core on the same time axis, the disks with a cleanup preview, and short
lists for memory, hardware and network. The detailed sections described below
are tabs beside it.

Settings holds maintenance, where each task's schedule can be changed in place,
and Power, with restart, shutdown, wake-on-LAN and the stuck-disk guard. Both
ask for a second factor before they change anything.

The classic layout, ten sections in a collapsible sidebar, is one click away
at the foot of the sidebar, and "Try the new layout" brings you back.

Cmd+K, or Ctrl+K, opens a search over everything: the sections, the box-wide
commands, and every service by name with restart, logs and its own address.
Words match in any order, so typing "restart next" finds Nextcloud. It is the
fastest way through once there are more services than fit on a screen.

Every section opens with its own heading, and headline numbers read as a value
against the capacity they are measured in: 71.6C of the 85C shed threshold,
4.6 of 30.8 GB, 22 of 39 containers. A bare number needs you to know the
machine before it means anything, and a load of 4.0 is idle on sixteen cores
and a queue on two.

### What each section does

Nine sections, covering what you would otherwise SSH for.

Overview is the one it opens on, because the question you have when you open a
control panel is whether anything is wrong. Temperature, load, memory and
container count across the top, each with two hours of history behind it; both
disks with how much is purgeable; the containers using the most; every uptime
check; and what the resource watchdog has logged. Anything already wrong is
collected into a banner at the top so it cannot be scrolled past.

Those top numbers are live, pushed every five seconds rather than polled, and
the page tells you when the feed is connected. Each one is also a button: click
the temperature or the load and you get the containers burning processor, click
memory and you get them by size against their own limits, click disk and you
get both volumes and then space per service. A number tells you there is a
problem, not whose it is.

The graphs cost nothing to collect. `blackbox.log` already records temperature,
load, memory and throttling every twenty seconds, because it is the only
evidence that survives a power cut, so the charts read that rather than
sampling again. They can be narrowed to the last 30 minutes or hour. The
alarms deliberately do not follow that choice: one that did would answer "did
this box throttle" with whichever window happened to be selected.

Storage opens with the same tiles: both disks, what Docker occupies and what is
purgeable, each against its capacity.

Services shows a card per module with its status and its addresses, and offers
Update only where there is one. That check compares every image in a module
against its registry once a day, which is fussier than it sounds: a module can
ship five images, and a local digest and a per-platform manifest digest are
different things by construction, so a naive comparison reports everything as
stale forever. It also notices a tag that has stopped moving, because
`docker pull` saying "up to date" is true and useless when upstream has quietly
started a new release line. Where the check cannot tell, the button stays,
since removing a working control over a network blip is worse than an extra
button.

Maintenance shows each scheduled task, when it last ran, how long it took and
what it did, and can run one now. It reads the runner's own history rather than
the schedule, for the reason in that section.

It works on a phone. Tables scroll in their own box rather than dragging the
page sideways, dialogs stay inside the screen, and the sidebar becomes a
drawer.

Health is the half of monitoring a reachability check cannot see. Heat with its
own trend and how close it is to the shed threshold, SMART per disk, the
package database, and what the watchdog has found: a container stopped while
its restart policy says otherwise, one whose restart count is climbing, one
that was killed for memory. None of those changes an HTTP response. Doctor
lives here too, since it is a health check plus repair.

Storage shows both disks, a Docker usage table with a purgeable column, and
space per service. Cleanup can be previewed before it runs.

Network lists every address with its status, then checks them: HTTP status,
certificate expiry, and whether DNS resolves to the server or out through
Cloudflare. The table says what a hostname should be; the check says what it
does. Extra Traefik routes are listed here as well.

Catalogue is every service module CoreX has, installed or not, with a category
sidebar, a search and a filter for what you do and do not have. Each entry
shows what it replaces, its RAM and disk estimate, and the address it answers
on or would answer on once installed. The metadata is read from the modules
themselves, so it cannot drift from `corex manage list` and a new module
appears with no other change.

System shows host details, the SSH command with the right port, the direct
ports for the services you actually have, a command reference, and update-all.

Account appears once the dashboard has accounts of its own. Change your
password, your display name and the address a reset code goes to, add a
passkey, turn two-factor on or off, and see where you are signed in.

A command you ran is shown as its own output, colour and alignment intact,
rather than summarised. Those commands are the source of truth for the CLI too,
and paraphrasing them is a second place for the answer to be wrong. Numbers are
the exception: a temperature or a disk percentage is not prose, and reading one
out of a monospace block is work nobody should have to do.

Container logs are parsed into a clock, a level and a message, with errors and
warnings tinted and counted, and a filter, level toggles, wrap and follow. Every
image writes its own format, and left as one block the line you went looking
for reads exactly like the ones you did not.

Statuses refresh by themselves every fifteen seconds, and immediately after an
action finishes. Badges left stale until you changed section meant a service
that had come back up kept being reported as down.

A running action reports into one panel at the top of the page, which polls
until the job ends and then says what changed. Actions are asynchronous
because repair and update outlast any sensible request timeout, and a button
that appears to hang is how you end up clicking it twice.

Every button goes to the same privileged agent the Telegram bot uses, so the
GUI, the bot and the CLI cannot drift apart, and neither the GUI nor the bot
can do more than the agent's own whitelist. Service names and actions are
checked twice, once here and once in the agent. If the socket is unreachable
the page says so at the top, rather than letting each button fail on its own:
"the action failed" and "no action can ever work here" need different answers.

The interface is React with shadcn/ui components and Tailwind, dark by default
with a light theme, remembered per browser.

### Reaching it

On the LAN, `dashboard.yourdomain.com` has to resolve to your server.
`corex manage lan-setup` arranges that through AdGuard. Failing that, add a
hosts entry on your laptop.

From outside, the dashboard is not published through Cloudflare Tunnel unless
you add a public hostname for it yourself:

```
Subdomain: dashboard    Service: http://corex-dashboard:8080
```

Think about that one before you do it. The dashboard can stop and update every
service on the box. Its own login with two-factor turned on is a real answer,
and Cloudflare Access in front of the hostname is another, but LAN only is
still the safer default: set `dashboard_lan_only` to true in
`/etc/corex/state.json` and run `corex manage repair dashboard`, which
restricts it at Traefik to your own subnet regardless of what Cloudflare is
publishing.

### The Traefik dashboard is a different thing

Traefik has its own dashboard, and CoreX binds it to the server's loopback
because it exposes your full routing table. Docker published ports skip UFW, so
binding it anywhere else would put it on your LAN. Reach it over SSH:

```bash
ssh -L 8080:127.0.0.1:8080 youruser@your-server
# then open http://localhost:8080/dashboard/ on your own machine
```

### Polling, and services that sleep

The dashboard stops polling and closes its live streams while the tab is
hidden. Portainer and Grafana can sleep when nobody is using them and wake on
the next web request:

```bash
sudo bash corex-manage.sh cold enable portainer
sudo bash corex-manage.sh cold enable grafana
sudo bash corex-manage.sh cold status
```

Prometheus, Uptime Kuma, sync jobs and anything on a schedule stay running.
[Performance and storage](docs/performance-and-storage.md) covers the
behaviour and its limits, and the migration from the old two-partition disk
layout.

## HTTPS and certificates

Traefik gets certificates from Let's Encrypt and renews them without being
asked. Which challenge it uses matters a great deal on a home connection.

### Use DNS-01 if your ISP blocks ports

The default challenge, TLS-ALPN-01, needs Let's Encrypt to reach port 443 on
your server from the internet. Most residential ISPs block that, and CGNAT
makes it impossible either way. Check yours:

```bash
PUB=$(curl -s https://api.ipify.org)
for p in 80 443; do nc -z -G 8 "$PUB" $p && echo "$p open" || echo "$p blocked"; done
```

If either is blocked, use DNS-01 instead. It proves you control the domain by
writing a TXT record through the Cloudflare API, so it needs no inbound
connectivity at all, and it can issue wildcards.

1. Go to dash.cloudflare.com, then My Profile, then API Tokens, then Create
   Token.
2. Use the "Edit zone DNS" template.
3. Under Zone Resources, include only your zone.
4. Create the token and copy it.

```bash
sudo EMAIL='you@example.com' CLOUDFLARE_DNS_API_TOKEN='your-token' \
  bash corex-manage.sh repair traefik
```

Certificates appear within a minute or so. Check:

```bash
sudo jq -r '.myresolver.Certificates | length' \
  /mnt/corex-data/docker-configs/traefik/acme.json
```

Rotate the token whenever you like. Existing certificates keep working, since
the token is only needed at renewal, roughly every 60 days. Create a new one,
apply it with the same command, then delete the old one in Cloudflare.

### If Let's Encrypt cannot work

CoreX generates its own certificate authority and a wildcard certificate for
your domain, and uses it as Traefik's default certificate. Install the CA on
each device and you get a clean padlock on your LAN:

```bash
scp your-server:/mnt/corex-data/docker-configs/traefik/certs/ca.crt ~/corex-ca.crt

# macOS
sudo security add-trusted-cert -d -r trustRoot \
  -k /Library/Keychains/System.keychain ~/corex-ca.crt
```

On iOS, AirDrop the file, then enable it under Settings, General, About,
Certificate Trust Settings. On Android, use Settings, Security, Encryption,
Install from storage.

CoreX writes that default certificate only when no DNS token is configured. A
wildcard default matches every hostname, which satisfies Traefik's TLS lookup
and stops it from ever asking Let's Encrypt for anything. With a token
present, real certificates cover every route and no device needs the CA.

## Cloudflare Tunnel

The `cloudflared` container opens an outbound connection to Cloudflare and
holds it. Requests arrive over that connection, so nothing has to be reachable
from the internet and you never touch your router. DDoS protection and the WAF
come with it on the free plan.

### Setting it up

Add your domain to Cloudflare and point your registrar's nameservers at the two
Cloudflare gives you. Wait for the dashboard to show the domain as Active.

At one.dash.cloudflare.com, go to Networks, then Tunnels, then Create a tunnel.
Pick Cloudflared as the connector and name it. On the install screen, ignore
the install commands, because CoreX runs the connector for you. You only need
the token, which is the long string after `--token`.

```bash
sudo CLOUDFLARE_TUNNEL_TOKEN='eyJhIjoi...' bash corex.sh install

# or on an install that already exists
sudo CLOUDFLARE_TUNNEL_TOKEN='eyJhIjoi...' bash corex-manage.sh repair cloudflared
```

Confirm the connector registered:

```bash
sudo docker logs cloudflared --tail 20   # look for "Registered tunnel connection"
```

### Public hostnames use container names

For each service you want reachable from outside, add a Public Hostname under
your tunnel:

The simplest configuration is one wildcard hostname pointing at Traefik:

| Hostname | Service | Additional settings |
|---|---|---|
| `*.yourdomain.com` | `https://traefik:443` | turn No TLS Verify on |

Traefik then routes by Host header for external traffic exactly as it does on
the LAN, which matters more than it sounds. Anything Traefik adds, the
`noindex` header, HSTS, the CalDAV redirect, applies only to traffic that
passes through it, so a tunnel pointing straight at containers leaves external
visitors, including search engine crawlers, outside all of it. A container port
change also cannot break the tunnel any more, and a new service needs no
Cloudflare work.

No TLS Verify is needed because Traefik presents a certificate for the public
hostname while cloudflared connects to the name `traefik`, so verification
fails on a name mismatch. That hop is inside the Docker network.

Per-service hostnames also work, and are what CoreX documented previously:

| Subdomain | Service | Tunnel URL |
|---|---|---|
| `nextcloud` | Nextcloud | `http://nextcloud:80` |
| `photos` | Immich | `http://immich-server:2283` |
| `vault` | Vaultwarden | `http://vaultwarden:80` |
| `n8n` | n8n | `http://n8n:5678` |
| `mail` | Stalwart admin and webmail | `http://stalwart:8080` |
| `ai` | Open WebUI | `http://open-webui:8080` |
| `grafana` | Grafana | `http://grafana:3000` |
| `status` | Uptime Kuma | `http://uptime-kuma:3001` |
| `whiteboard` | Nextcloud whiteboard backend | `http://nextcloud-whiteboard:3002` |
| `portainer` | Portainer | `https://portainer:9443`, with No TLS Verify on |

Immich answers on `photos`, not `immich`. The subdomain is set by the Traefik
Host rule in `lib/services/immich.sh`, so that is the name to use here and the
only name that will resolve.

The URL has to be the container name and its internal port. This is where most
setups go wrong. `cloudflared` runs inside the `proxy-net` Docker network, so
`localhost` means the cloudflared container itself, which serves nothing.
`nextcloud:80` resolves through Docker's DNS.

Use the internal port too. Grafana publishes `3002:3000` on the host, but the
tunnel URL is `http://grafana:3000`.

Cloudflare creates the DNS records for you.

### Keeping the domain out of search results

Every route carries a `noindex` directive, set once as a middleware on
Traefik's `websecure` entrypoint so it covers services added later:

```
X-Robots-Tag: noindex, nofollow, noarchive, nosnippet, noimageindex, notranslate
```

`robots.txt` is not the mechanism. It asks a crawler not to fetch a URL, but a
URL that was never fetched can still be indexed from an external link and
listed without a snippet. `noindex` is the directive that removes it. Both are
requests rather than enforcement, so neither substitutes for authentication.

Check it, from outside rather than the LAN, because the two paths differ:

```bash
curl -sI https://nextcloud.yourdomain.com/ | grep -i x-robots-tag
```

If that comes back empty, the tunnel is pointing at containers rather than at
Traefik, so the header never gets added. See the wildcard hostname above.

Certificates are the other way a hostname becomes public. Let's Encrypt
publishes every certificate it issues to the Certificate Transparency logs, so
a certificate per hostname advertises every hostname at crt.sh. With a
Cloudflare DNS token configured, CoreX requests a single wildcard instead, and
the individual names never appear. Check what is already listed:

```bash
curl -s 'https://crt.sh/?q=%25.yourdomain.com&output=json' | grep -o '"name_value":"[^"]*"'
```

### What to leave off the internet

Publish only what you need. AdGuard's admin panel, Portainer, n8n, Coolify and
the CoreX Dashboard can all take control of the machine, so keep them on the
LAN or put Cloudflare Access in front of them. n8n runs arbitrary code in a
workflow node, Portainer holds the Docker socket, and Coolify deploys to the
host, so each one is equivalent to a shell.

Chrome gives a second, more surprising reason. Google Safe Browsing flagged
both `portainer.` and `n8n.` on a working install as a **"Dangerous site"**,
with a full red interstitial. Neither was compromised: one workflow, no
CrowdSec decisions, nothing in the logs. A generic admin login form on a
domain with no reputation history matches its phishing heuristics, and
Nextcloud and Vaultwarden escape only because their login pages are
recognisable. Publishing an admin panel therefore costs you a browser warning
as well as the exposure. Removing the Public Hostname clears both. If you need
it from outside, request a review at Google Search Console after verifying the
domain, and put Cloudflare Access in front.

## LAN fast path

By default a laptop on your own network resolves `nextcloud.yourdomain.com` to
Cloudflare, so a local upload leaves your house and comes back. `lan-setup`
points LAN clients at the server's local address instead:

```bash
sudo bash corex-manage.sh lan-setup
```

A DNS override alone is not enough, because browsers have four other ways to
reach Cloudflare anyway. `lan-setup` deals with all of them: SVCB and HTTPS DNS
records that carry Cloudflare's addresses, Chrome's cached QUIC connections,
Chrome's built-in DNS client, and IPv6 records pointing at Cloudflare's edge.

Do not add a second DNS server alongside AdGuard. Some queries will go to the
fallback, come back with a Cloudflare address, and send that traffic out over
the internet again.

## Outbound email

Several services need to send mail, and each fails differently without it.
Nextcloud cannot send password resets, share notifications or activity digests,
and its own warning says the configuration is "not set or verified" without
mentioning what breaks. Cal.com starts and runs and then cannot send a booking
confirmation. Some applications refuse to start at all rather than run without
a way to send mail.

The installer therefore asks for a relay once, during setup, and stores it in
`/etc/corex/smtp.conf` (0600) for any service that needs one. Skipping is fine;
services that need mail say so, and you can add it later with
`sudo bash corex-manage.sh mail-setup`.

A relay is not a mail server, and the difference matters. CoreX does not try to
run one, because a home connection generally cannot (see below). Sending
through an account that is already trusted is the part that works.

One detail that costs people an hour: a Gmail app password is displayed in four
groups of four for readability, and the spaces are not part of it. CoreX strips
them, but if you paste one into a configuration file by hand, remove them, and
quote the value. An unquoted password containing a space is read by the shell
as a command prefix and silently never set at all.

Self-hosting mail on a home connection usually cannot work, whichever mail
server you run. Check before you try:

```bash
PUB=$(curl -s https://api.ipify.org)

nc -z -G 8 "$PUB" 25 && echo "inbound 25 open" || echo "inbound 25 blocked"
timeout 8 bash -c 'cat </dev/null >/dev/tcp/aspmx.l.google.com/25' \
  && echo "outbound 25 open" || echo "outbound 25 blocked"
dig +short -x "$PUB"    # empty means no reverse DNS
```

Most residential ISPs block port 25 in both directions, and you cannot set a
PTR record on a residential address, which by itself makes Gmail and Outlook
reject or spam-file your mail. Cloudflare Tunnel does not help here, because
the free tunnel carries HTTP and not SMTP.

Submission on port 587 is normally open, so relaying through a provider works
where direct delivery does not:

```bash
sudo NC_SMTP_HOST=smtp.gmail.com \
     NC_SMTP_USER=you@gmail.com \
     NC_SMTP_PASS='abcd efgh ijkl mnop' \
     bash corex-manage.sh mail-setup
```

Run it without arguments to be prompted instead, with the password hidden. It
picks the encryption mode from the port, since 587 uses STARTTLS and 465 uses
implicit TLS, and getting that wrong is the usual cause of "email could not be
sent". It also checks the port is reachable before you start suspecting your
password.

Gmail needs an App Password from myaccount.google.com/apppasswords, not your
account password, and the option only appears once 2-Step Verification is on.
Brevo, Fastmail, Resend, and Postmark all work the same way.

Test it:

```bash
sudo docker exec -u www-data nextcloud php occ mail:test you@example.com
```

For incoming mail, Cloudflare Email Routing forwards `you@yourdomain.com` to a
mailbox you already have, for free. It takes over your MX record, so a
self-hosted mail server must not also claim it.

Stalwart is included for people who do have a public IP and can set a PTR
record, which in practice means a small VPS. On a home line it can still serve
mailboxes over IMAP on your LAN, but it will not exchange mail with the
internet.

## Monitoring and alerting

There are two layers, and they answer different questions.

Uptime Kuma answers "is the service reachable". It checks each service over
HTTPS every 60 seconds and notifies you when one stops answering. Set up a
notification channel in Kuma first, at `https://status.yourdomain`, then the
monitors use it.

One thing to get right: Kuma accepts only HTTP 200 to 299 by default, and
several services legitimately answer something else. Nextcloud and AdGuard
redirect to a login page (302), and the dashboard returns 401 because it sits
behind basic auth. Left at the default those three report permanently down,
which is worse than no monitoring because it teaches you to ignore the alerts.
Add the code each service actually returns under Accepted Status Codes.

The watchdog answers "what is degrading the box". Reachability checks miss most
of what goes wrong on small hardware: a container that is OOM-killed and
restart-looping, a disk filling up, load shedding in progress, or one
background container consuming five cores. None of that changes a 200 OK. Nor
can an HTTP check cover a container that has no URL, such as a database, a
Redis cache, or Nextcloud's cron.

Six checks run every 60 seconds:

| Check | Alerts when |
|---|---|
| CPU temperature | at or above 80C, or no sensor is installed |
| CPU load | 5-minute load average above 1.5 per core |
| Memory pressure | under 15% RAM available, or swap above 25% |
| Disk space | under 10% free on the OS disk, or 15% on the SSD |
| Container health | a container is stopped while set to restart, is unhealthy, was OOM-killed, or is restart-looping |
| Thermal shedding | the guardian currently has services stopped |

Every alert names the containers responsible, and says what to run about it.
Setup also applies a Telegram message template, so alerts arrive with the
verdict and the service on the first line and the detail below:

```
🔴 Down  Container Health

Stopped but set to restart: timemachine
Restart-looping: n8n (3x)
Cause: docker logs --tail 30 timemachine
```

```
🔴 Down  CPU Temperature

88C, over the 80C limit.
Heaviest: immich-ml 190%, nextcloud 52%
```

If you already wrote your own template in Kuma, setup leaves it alone.

The container check reads restart policy as intent, so a service switched off
with `corex-manage.sh disable` does not alert. That is what makes it safe to
leave running on a box where some services are deliberately stopped.

Results are delivered through Uptime Kuma, using whatever notification channel
you already configured there. Set it up with:

```bash
sudo bash corex-manage.sh watchdog setup   # install and register the monitors
sudo bash corex-manage.sh watchdog         # state, thresholds, recent findings
sudo bash corex-manage.sh watchdog run     # one cycle now, printed
sudo bash corex-manage.sh watchdog test    # send a real alert, end to end
```

Thresholds live in `/etc/corex/watchdog.conf`. Set `WATCHDOG_ENABLED=false`
there to stop it without uninstalling.

Kuma cannot alert on its own unavailability, so nothing here covers Kuma being
down. If that matters, add an external check from outside the machine.

## Control from Telegram

Send a command in the same chat that receives the alerts:

```
stop immich
restart n8n
update all
logs nextcloud 60
status
health
```

The bot replies straight away, and sends a second message when the job
finishes, saying what changed rather than just that it is done. Send `help` for
the full list.

Replies are reshaped for a phone rather than forwarded from the terminal.
`status` groups services by state and names only the ones needing attention.
`health` and `storage` keep their numbers as wrapping text and put only their
tables in monospace, which is the one place alignment matters.

It takes its bot token and chat id from the Telegram notification you set up in
Uptime Kuma, so there is nothing extra to configure. Commands from any other
chat are logged and ignored.

The dashboard's Start, Stop, Restart, Repair and Update buttons go through the
same path, so both work the same way and neither can do more than the other.

The same chat receives Cal.com booking alerts if you have that module
installed. Those come from `calcom-helper` rather than from the bot, and they
are one-way: nothing you send in reply changes a booking.

### Why it is built this way

The dashboard runs as `nobody` in a container and `corex-manage.sh` needs root,
so the buttons used to fail with "Run as root". Running a web-facing container
as root would hand it the whole machine, and passwordless sudo is the same
thing with extra steps.

Instead there is one privileged process, `corex-agent`, which accepts a fixed
list of actions over a unix socket. The dashboard and the bot are both
unprivileged clients of it:

| Component | What it can do |
|---|---|
| `corex-agent` | root, but only the whitelisted actions |
| `corex-bot` | its own user. Its only privilege is reaching that socket |
| dashboard | joins the same group, still runs as `nobody` |

Available: start, stop, restart, repair, update, cleanup, status, list, health,
storage, logs.

Not available, on purpose: removing a service, replacing one, adding one,
changing the domain, and uninstalling. Everything you can reach is reversible,
so a stolen phone cannot destroy your data. Those operations stay on SSH.

### What to be aware of

Anyone who can post in that chat can stop your services. Treat it the way you
would treat shell access: keep the chat private, and if you lose the device,
revoke the bot token in BotFather.

To point the bot at a different chat, edit `/etc/corex/telegram.conf` and
restart it with `systemctl restart corex-telegram`.

```bash
sudo bash corex-manage.sh agent        # is it running, and what will it run
sudo bash corex-manage.sh agent setup  # install or reinstall it
sudo bash corex-manage.sh agent test   # prove the socket works, including
                                       # from inside the dashboard container
```

## Scheduled maintenance

One timer, checked hourly, that runs whatever is due: a Restic snapshot daily,
automatic updates nightly, Docker cleanup weekly and whenever a disk runs low,
a Time Machine check weekly, and a supervised OS upgrade monthly if you turn
it on. Each task's schedule can also be changed from Settings in the dashboard.

```bash
sudo bash corex-manage.sh maintenance          # the schedule and the last outcome
sudo bash corex-manage.sh maintenance setup    # install the timer
sudo bash corex-manage.sh maintenance run backup
```

One timer rather than four, because the tasks share a machine that can overheat:
exactly one runs per invocation, and each is refused when the processor is
already too warm. A task overdue by half its interval again runs at the next
opportunity instead of waiting for its hour, so a machine that is switched off
overnight still gets its backup.

### The page reads the history, not the schedule

This matters more than it sounds. Before any of this existed, the nightly
backup on the machine CoreX is developed against had been failing every night
since installation and logging "Backup complete" regardless, because there was
no repository and nothing checked. A maintenance page that shows a schedule
would have agreed with it.

So every task records what actually happened. A task that has never run says
so rather than showing a tick, a missing prerequisite is a failed run rather
than a quiet success, and a run held back for temperature is a third state and
not either of the other two. The backup task fails if `restic snapshots` comes
back empty afterwards, because a backup that produced no snapshot did not
happen. Failures go to Telegram.

### A budget while it runs, not only a check before it starts

Refusing to start above a temperature is worth having and is not enough. A
first full snapshot on the development machine began at 66C and reached 96.8C
six minutes later, at which point the thermal guardian shut the machine down.
The pre-flight check had passed, correctly, thirty degrees earlier.

So a running task is paused with SIGSTOP when it crosses the limit and resumed
eight degrees lower, sampled every five seconds because this class of hardware
can climb ten degrees in fifteen. SIGSTOP rather than a kill, because restic,
apt and a Docker prune all resume from a stop with nothing lost, whereas
killing any of them is a choice between a wasted run and a dirty transaction.
Restic is also given a core budget and a cache directory, the latter because
under systemd there is no `HOME` and it was re-reading every file on every run.

Both limits are in `/etc/corex/maintenance.conf`. On a machine whose cooling is
marginal, lower them.

### `os-upgrade` is off by default

It is the only task here that can leave the machine unbootable, and it is the
one behind a confirmation in the dashboard. It refuses to start above 85C, with
a dirty package database, or under fifteen minutes of uptime.


### Automatic updates

Every service module declares how it may be updated, in
`SERVICE_UPDATE_POLICY`:

| Policy | What happens at night | Modules |
|---|---|---|
| `auto` | New image pulled, service watched, rolled back on failure | Traefik, AdGuard, Vaultwarden, CrowdSec, the dashboard |
| `backup-first` | A Restic backup first, then as `auto`; skipped if the backup fails | Nextcloud, Immich, Stalwart, Cal.com, Keeper, It's a Plan, Authelia, Jellyfin, n8n, Portainer |
| `manual` | Nothing. A new version opens a problem on Home for you to apply | AI, monitoring, Cloudflared, Coolify, Time Machine, Sablier, UPS |

A module that declares nothing is manual. Anything that migrates its database
in a way an older version cannot read is never `auto`, because putting the old
image back would not undo the migration.

After an update the box watches the service for ten minutes. A crash or a
restart rolls it back at once, and so does a service still not healthy when
the ten minutes end. The rollback puts back the previous compose file and the
previous images, and the last 20 log lines of the failing container go into
the event. If an old image was already cleaned up, the event says
`rollback-failed`, so you know to look. A service that was not healthy before
the update starts is left alone.

```bash
sudo bash corex-manage.sh auto-update --dry-run   # what tonight's run would update
sudo bash corex-manage.sh auto-update             # run it now
```

Only new images for the tags a compose file already names are applied. A new
pinned version reaches a module through a CoreX release.
## Powering the machine

Reboot and shut down are on the System tab of the dashboard, and both ask you
to confirm who you are first.

```bash
sudo bash corex-manage.sh power             # what is armed, and the clock ceiling
sudo bash corex-manage.sh power wol on      # arm the NIC, now and at every boot
sudo bash corex-manage.sh power cpu 3000    # cap the clock at 3000 MHz
sudo bash corex-manage.sh power restart     # restart the way this machine is set to
```

### Switching off is easy, switching on is the honest part

The dashboard cannot wake the machine, and no version of CoreX will be able to,
because the dashboard runs on the machine and the tunnel goes down with it.
Something else has to send a packet, or supply power. What actually works, in
order:

1. A smart plug, with "restore on AC power loss" set in the BIOS. Cut the power,
   restore it, the machine boots. This is the only option that also recovers a
   hung machine rather than only a cleanly stopped one, and it needs nothing on
   the network.
2. Wake-on-LAN from a phone or a router on the same network. Free once the NIC
   is armed, useless from outside the house. `power wol on` arms it and installs
   a unit to reapply it at boot, because the setting lives in the driver and not
   in anything persistent. Wake from S5 also has to be permitted in the BIOS,
   which nothing here can check for you.
3. `rtcwake`, for a fixed daily schedule. No second device at all, but it cannot
   answer an unplanned request.

Shipping a shutdown button without telling you which of those is configured is
how somebody locks themselves out of their own server, which is why the Power
card names what it found.

A clean shutdown is worth having on its own terms. The machine CoreX is
developed against has gone down hard at 93.5C, and the difference between that
and an orderly stop is a database that still works afterwards.

### The clock ceiling

`power cpu <MHz>` caps the processor and sets its energy preference, now and at
every boot. It is off by default, because it is hardware-specific and CoreX
does not guess.

It exists because an idle machine was sitting at 86C. The AMD P-State driver
under the `powersave` governor still boosts to the top of the range when the
energy preference is `performance`, which is what Ubuntu leaves it at. Measured
on a Ryzen 9 5900HX with 21 mostly idle containers:

| Setting | Mean | Cores |
|---|---|---|
| `performance`, no cap | 86.3C | 4.1 to 4.2 GHz |
| `balance_power`, no cap | 83.0C | 3.2 to 4.0 GHz |
| `balance_power`, 3.0 GHz cap | 76.8C | 2.4 to 2.9 GHz |

Ten degrees, for a ceiling below a base clock that chassis cannot sustain
anyway, so the peak given up is one the machine never actually held: it was
boosting and then shedding containers to cope. It matters beyond comfort,
because the thermal guardian's warning band starts at 80C and does nothing
useful above it, so getting the idle number below that is what makes the
guardian and the maintenance budget work at all.

Remove it with `power cpu off`.

### A restart for a machine that stays dark after a reboot

A reboot is a warm reset: the power stays on and the kernel hands over to the
firmware. Some small boards do not come back from that. One was rebooted
after a clean shutdown, showed nothing on its screen, and stayed that way
through two more restarts for seven hours. Switching it off and on at the
button brought it back at once.

`power restart-mode power-cycle` makes a restart do what the button did. The
machine shuts down cleanly and powers off with its clock alarm set five
minutes ahead, and the alarm switches it on with every device starting cold.
Measured on that machine: off at 19:00:54, alarm at 19:04:53, answering at
19:05:26.

```bash
sudo bash corex-manage.sh power restart-mode power-cycle   # restart by power-off and alarm
sudo bash corex-manage.sh power restart-mode reboot        # back to an ordinary reboot
sudo bash corex-manage.sh power restart                    # restart now
```

The dashboard's Reboot button uses the same setting. It is off by default,
because whether a board wakes from its clock alarm depends on the board and
its BIOS. Prove it once while you are next to the machine: set the mode, run
`power restart`, and watch it come back. The command refuses the mode on a
machine with no clock alarm, and falls back to an ordinary reboot if the
alarm cannot be set, so it never powers off without a way back on.

### Automatic restart when the system disk stops

A system disk can stop answering without the machine crashing. Requests to it
wait forever, so everything that touches it waits too: logins, `sudo`, Docker,
every service. The kernel is still running, so the hardware watchdog keeps
getting its signal and never resets anything, and nothing reaches the log
because the log is on that disk. Before this existed, the only way out was the
power button.

The I/O guard watches the disk that holds the system. When requests have been
in flight for two minutes with none completing, it sends a Telegram message
and reboots through the kernel, which needs no disk. It runs as one process
locked into memory, so it is never itself waiting on the disk it is watching.
It does nothing in the first ten minutes after boot, which is what stops one
bad disk from becoming a reboot loop.

The Automatic restart card on the System tab shows what it is watching and
every time it acted, and changes its settings after you confirm who you are.
From the command line:

```bash
sudo corex manage io-guard                    # state of each watched disk, recent events
sudo corex manage io-guard setup              # install or update it
sudo corex manage io-guard set action alert   # message only, never reboot
sudo corex manage io-guard set action power-cycle   # power off and back on
sudo corex manage io-guard set stall 300      # stuck for 5 minutes before acting
sudo corex manage io-guard disable            # or enable
```

Settings are in `/etc/corex/io-guard.conf`. Events are logged to
`/mnt/corex-data/io-guard.log`, on the data disk rather than the system disk
for the same reason the blackbox log is. A restart cuts off whatever was
being written, which is no worse than the power button and much sooner.

A hung NVMe can stay hung through a reboot, and the firmware then finds no
disk to boot. `power-cycle` is for that: it sets the board's clock to switch
the machine on five minutes later and powers off, so the disk loses power. The
kernel's power-off shuts devices down in order, the stuck disk included, so it
can hang too. If the machine is still running 150 seconds after the power-off
was asked for, the guard resets it cold through the chipset.

Every time the machine comes back after the guard acted, the guard records
how long that took and sends it to Telegram. A return within a few minutes was
automatic. A return after hours means someone had to press the button, and
the card shows it as the outage it was.

### An alert from outside when the machine stops

Uptime Kuma, the watchdog and the Telegram bot all run on this machine, so
they stop when it does. The one failure they cannot report is the whole
machine being down, and that is the failure that lasts longest.

The heartbeat sends one request a minute to a dead-man's-switch service you
choose, and that service alerts you when the requests stop. healthchecks.io
has a free tier that sends to Telegram; a push monitor on an Uptime Kuma
somewhere else works the same way. Create a check there that expects a beat
every minute with three minutes of grace, then give CoreX its URL:

```bash
sudo corex manage heartbeat setup https://hc-ping.com/your-check-id
sudo corex manage heartbeat          # is it beating, and when was the last one
sudo corex manage heartbeat test     # send one now
sudo corex manage heartbeat disable  # stop and forget the URL
```

Before each beat the machine writes to its system disk and asks Docker a
question, and sends nothing unless both finish. A machine that answers ping
with a dead disk therefore goes quiet, which is what raises the alarm. The
request carries no hostname or address. The URL is stored in
`/etc/corex/heartbeat.conf`, readable by root only, because whoever holds it
can keep the alarm quiet.

### A boot entry for when the system disk is missing

Firmware tries each boot entry once. When the system disk does not answer at
power-on, it finds nothing and waits at a "no boot device" screen until a
person arrives.

`rescue-boot` adds a 256MB EFI partition to the data disk and a second boot
entry pointing at it. That entry looks for the system disk. If the disk is
there it boots it at once. If not, it waits 45 seconds and resets, so the
machine keeps trying and boots normally on the first attempt after the disk
answers again. It cannot repair a dead disk.

```bash
sudo corex manage rescue-boot setup    # asks before adding the partition
sudo corex manage rescue-boot test     # route the next boot through it, once
sudo corex manage rescue-boot          # exists, position, and whether proven
sudo corex manage rescue-boot remove   # delete the boot entry
```

Existing partitions are not moved or resized. After `test` and a reboot, the
status line says whether the last boot came through the rescue entry and
reached the system, which is the proof that the firmware can start it.

## Keeping a panel off the internet

Some things do not belong on a public hostname. Portainer, Grafana and AdGuard
are opened from home, so the strongest thing you can do for them is stop
publishing them: a hostname nothing outside the house can reach cannot be
scanned, probed, or decided by somebody else to look like a phishing page.

```bash
sudo bash corex-manage.sh lan-only                  # what is restricted
sudo bash corex-manage.sh lan-only add portainer    # stop publishing it
sudo bash corex-manage.sh lan-only remove portainer # publish it again
```

It works because of the shape of the tunnel. A request from the internet reaches
Traefik from the tunnel connector's container address, which is not in your LAN
range, so a Traefik allowlist refuses it with no forwarded header to reason
about, while a browser at home reaches Traefik directly on 443. The allowlist
runs before the sign-in page, so an outside request is refused without costing a
round trip to the portal.

n8n is refused a place on the list by name, because its webhook endpoints are
the reason it is published.

Two things to know before you use it. AdGuard keeps its port 3000 address
whatever else you do, deliberately: it is your DNS, so a login that needs DNS
must never be the only way to reach the thing that serves it. And a hostname
you restrict is unreachable from mobile data, which is obvious in writing and
surprising in practice when you are away from home and reach for Portainer.

### The Safe Browsing warning

Chrome sometimes shows "Dangerous site" on admin hostnames. It is a false
positive on the pattern, not a sign of compromise, and putting a bare sign-in
form in front of one makes it likelier rather than less: an unfamiliar domain
serving a generic login is close to the middle of what those heuristics look
for.

Restricting a hostname to the LAN stops it recurring, because nothing outside
can see it. An already-issued flag has to be appealed by hand at
`safebrowsing.google.com/safebrowsing/report_error/`, once per hostname.

## Thermal protection

Small machines often use mobile CPUs in cases with limited cooling. Under
sustained container load they reach their thermal limit and the CPU cuts power
itself. The kernel logs nothing and flushes nothing, so you get a silent crash,
a possibly corrupt database, and a possibly broken package database if it
happened during an upgrade.

CoreX watches the temperature every 30 seconds and sheds container load instead
of waiting for that:

| Temperature | What happens |
|---|---|
| 80C | logged, nothing else |
| 85C | stops containers CoreX did not deploy, then the `ai` services |
| 90C | also stops monitoring, productivity, storage, and backup services |
| 97C | shuts down cleanly rather than letting the hardware cut power |

Containers come back on their own once the temperature drops. Traefik, the
security services, and mail are never stopped, so the machine stays reachable.
Containers deployed outside CoreX go first, because they carry no resource
limits and are usually the reason it got hot.

While an update is running, the guardian leaves the lower CPU ceiling the
update set in place. It can still lower it further or shed load.

Thresholds live in `/etc/corex/thermal.conf`. Set `THERMAL_ENABLED=false` to
turn it off. A reading has to hold for three consecutive samples before
anything is stopped, so a brief spike during a backup does not cost you your
services.

Alongside it, `corex-blackbox.timer` writes temperature, load, memory, and
throttle counts to `/mnt/corex-data/blackbox.log` every 20 seconds. When a
machine dies without warning, the last line in that file tells you what killed
it. `corex-boot-repair.service` then runs on the next boot, before the apt
timers, and repairs a package database left half-configured by the crash.

Check the current state with:

```bash
sudo bash corex-manage.sh health
```

## UPS monitoring

CoreX installs NUT on the host rather than in a container, because `upsmon` has
to keep working while Docker is shutting down.

```bash
sudo bash corex-manage.sh add ups
```

It detects a USB UPS automatically. On low battery it stops every container
with a 30 second grace period, which is enough for MariaDB and PostgreSQL to
checkpoint, then halts. Every step has a timeout, so one stuck container cannot
spend the rest of the battery.

```bash
upsc corex-ups@localhost              # live status
upsc corex-ups@localhost battery.runtime
grep ups- /mnt/corex-data/blackbox.log   # events
```

Test it before you rely on it. Unplug the UPS from the wall and check that an
ONBATT event appears in the blackbox log. Finding out during a real outage is
not the time.

If no UPS is connected, NUT is installed but left disabled, because a monitor
configured against a device that is not there can shut the machine down for no
reason.

## Backups

Restic runs once a day from the maintenance timer, preferring 03:00, and
writes an encrypted, deduplicated snapshot to
`/mnt/corex-data/backups/restic-repo`. It keeps 7 daily, 4 weekly, and 6
monthly snapshots. A machine that was off at 03:00 gets its backup at the next
opportunity instead.

Each run clears any lock a crashed earlier run left behind, then takes the
snapshot, prunes old ones and spot-checks 5% of the data. If the prune or the
check fails, the run is recorded as failed on the Maintenance tab, even though
the snapshot itself was saved. `/var/log/corex-backup.log` ends each run with
one line saying which stage failed.

```bash
sudo /usr/local/bin/corex-backup.sh     # run one now
sudo /usr/local/bin/corex-restore.sh    # interactive restore
sudo restic -r /mnt/corex-data/backups/restic-repo snapshots
```

The repository password is in `/root/corex-credentials.txt`. Do not change it
after setup, because that invalidates the repository and every snapshot in it.

A backup on the same SSD as the data protects you from mistakes and not from
losing the drive. Copy the repository somewhere else as well, whether that is
another disk or object storage.

## Security

The installer moves SSH to a non-default port, disables root login, and allows
only modern ciphers and key exchange algorithms. Fail2ban runs three jails,
including one that gives repeat offenders a 30 day ban. UFW denies inbound
traffic by default. AppArmor is enabled. CrowdSec, if you install it, adds
iptables DROP rules for addresses it sees attacking you.

Kernel parameters cover both hardening and throughput: reverse path filtering,
SYN cookies, no source routing, BBR congestion control, 64MB TCP buffers, and
TCP Fast Open.

`vm.dirty_ratio` is 10 rather than the Linux default. A higher value lets
gigabytes of written data sit in RAM, and an unclean shutdown loses all of it,
which is how databases get corrupted.

Unattended upgrades install security patches, but never the kernel, `libc6`, or
`systemd`. Restricting the origin to `-security` is not enough on its own,
because Ubuntu ships kernel updates through that origin. An unattended kernel
upgrade interrupted by a crash can leave a machine that will not boot. Apply
those deliberately:

```bash
sudo bash corex-manage.sh os-upgrade
```

That command refuses to start if the CPU is above 85C, if the package database
is already dirty, or if the machine has been up for less than 15 minutes. It
installs new dependencies, which is how a kernel update arrives, and never
removes a package.

Check the hardening at any time, and put back anything that has drifted:

```bash
sudo bash corex-manage.sh security check   # firewall, SSH, fail2ban, update timers, kernel, watchdog
sudo bash corex-manage.sh security apply   # repair what the check reports
```

`doctor` runs the check as well. `apply` rewrites the fail2ban,
unattended-upgrades and kernel settings, loads the watchdog driver, and
enables UFW with the base rules if UFW is off. It never upgrades packages and
never resets the firewall. It touches SSH in one way only: once an
administrator has an authorized key, it turns password login off, and it does
nothing when nobody has a key yet, because that would be a lockout. It never
changes the port, because a wrong port locks you out of a machine with no
screen attached. If root login is still allowed, it tells you what to change.

`apply` also refuses new inbound IPv6 connections from the internet. A home
router usually gives the server a public IPv6 address, and Docker publishes
every port on IPv6 ahead of UFW, so without this the server relies on the
router alone to keep DNS and every published service off the internet. Nothing
on a home network needs it: devices reach the server over IPv4, and Tailscale
uses its own interface.

A hardware watchdog reboots the machine when the kernel hangs. systemd is set
up to use one, but Ubuntu blocks the watchdog drivers from loading by default,
and without the device the setting does nothing: a hung machine stays powered
and unreachable until someone cuts the power. Hardening loads `sp5100_tco` on
AMD or `iTCO_wdt` on Intel with an explicit `modprobe` at every boot, because
`modules-load.d` honours the same block and loads nothing. Check that systemd
is holding it with `sudo ls -l /proc/1/fd | grep watchdog`.

The kernel gets a way back of its own as well. Ubuntu leaves a panicked kernel
panicked, and a CPU its lockup detector finds frozen only gets a log line that
never reaches the disk. CoreX sets `kernel.panic=10` and turns oopses, soft
lockups and hard lockups into panics, so each of them ends in a reboot ten
seconds later. A task blocked on disk I/O does not, because a USB disk can
stall for minutes and recover. The settings live in
`/etc/sysctl.d/98-corex-recovery.conf`, and `security check` reports them.

Neither of those helps when the whole platform freezes, because the watchdog
timer freezes with it. Ryzen mobile CPUs are known to do that while nearly
idle or busy, while the chip changes power state. On an AMD CPU,
`corex-idle-guard.service` applies three runtime switches at each boot: CPU
idle states with a wake latency of 10us or more are off, the integrated GPU
stays powered (GFXOFF off), and NVMe disks stay out of their deep power
states. The lightest CPU idle state still runs, so idle temperature rises only
a few degrees. The BIOS setting "Power Supply Idle Control" set to "Typical
Current Idle" covers the package states Linux cannot reach. Set `RECOVERY_DEEP_IDLE=allow` in
`/etc/corex/recovery.conf` to leave the kernel's choice alone. If the driver reports that the hardware is disabled, it
may need turning on in the BIOS.

## Architecture

```
Internal disk                 External SSD (/mnt/corex-data)
  Ubuntu 24.04                  docker-configs/<service>/   generated compose
  /var/lib/docker               service-data/<service>/     databases, uploads
    images, build cache         timemachine-data/           Mac backups
                                backups/restic-repo/        encrypted snapshots
                                blackbox.log                health samples
```

Three Docker networks keep things apart. `proxy-net` carries anything
web-facing plus Traefik and the tunnel. `monitoring-net` isolates Prometheus
and its exporters so they are not reachable from the web. `ai-net` sandboxes
Ollama and Browserless, which matters because Browserless executes code.
Grafana and Open WebUI sit on two networks each, deliberately.

Traefik routes by Docker label, so a service becomes reachable by declaring its
own route. `loadbalancer.server.port` is the container's internal port, not the
host-mapped one.

State lives in `/etc/corex/state.json`: which services are installed, the
domain, the server address, and the SSH port. `corex-manage` and `doctor` read
it to know what they are managing.

## Troubleshooting

Start here:

```bash
sudo bash corex.sh doctor               # service health, then auto-repair
sudo bash corex-manage.sh health        # temperature, SMART, package integrity
sudo bash corex-manage.sh network-check # HTTPS, certificates, DNS per service
```

| Symptom | Cause |
|---|---|
| Browser warns about the certificate | Let's Encrypt has issued nothing. Check `acme.json`, then use DNS-01 |
| 502 through the tunnel | The Public Hostname points at `localhost` or a host port instead of a container name and internal port |
| Cloudflare Error 1033 | `cloudflared` is not running or cannot reach Cloudflare |
| Uploads over 100MB fail | Cloudflare's free plan caps request bodies at 100MB. CoreX sets Nextcloud's chunk size to 10MB for this |
| Slow transfers on the LAN | Traffic is going out through Cloudflare. Run `lan-setup` |
| Nextcloud returns 503 | It is in maintenance mode. `occ maintenance:mode --off`, after any pending upgrade finishes |
| Services stopped by themselves | The thermal guardian shed load. Check `blackbox.log` and the temperature |
| Machine crashes with nothing in the log | Read the last line of `blackbox.log`. A high temperature means heat; a cool, idle reading points at power or a hardware hang |
| The machine is powered but unreachable for hours | The kernel hung and nothing reset it. Check `ls /dev/watchdog0`, then run `security apply` |
| It froze while idle and even the watchdog did not reset it | The whole platform froze. On AMD, check `systemctl status corex-idle-guard`, and put the box on a smart plug that power-cycles it when ping stops |
| An update refuses to start | The CPU is within 2C of the warning threshold, or the temperature cannot be read. Let it cool, or install `lm-sensors` |
| A service is left in Created after a crash during an update | `corex-update-recover.timer` finishes it once the CPU is cool. `journalctl -t corex-update-recover` shows what it did |
| Traefik dashboard refuses connections | It is bound to the server's loopback. Use an SSH tunnel |
| The mail hostname returns 502 while the container is healthy | A bot scanned the hostname and Stalwart banned the proxy's container IP, not the bot's. `corex manage repair stalwart` clears it. See below |
| Portainer returns 500 through Traefik but 200 on port 9443 | Its self-signed certificate is issued for `0.0.0.0`, so Traefik cannot verify it. Repair Traefik, then Portainer |
| The dashboard says no services are installed | It cannot read `/etc/corex/state.json`. Check the file's mode, then `docker logs corex-dashboard` |

### Stalwart bans the proxy instead of the scanner

Stalwart bans any IP that probes scanner paths. Behind a proxy the address it
sees is the proxy's, so a single bot request to `mail.DOMAIN//wp-content/.env`
bans cloudflared and cuts off every external visitor at once. The container
stays up and the LAN path keeps working, because Traefik has a different
container IP, which makes it look like a tunnel problem. Only
`docker logs stalwart` names the cause:

```
Banned due to scan (security.scan-ban) remoteIp=172.18.0.11 path="//wp-content/.env"
```

Restarting clears the ban list, which is held in memory. To stop it recurring,
set these two in Stalwart's own settings once initial setup is finished:

| Setting | Value |
|---|---|
| `proxyTrustedNetworks` | `172.16.0.0/12` |
| `useXForwarded` | `true` |

Together they tell Stalwart to trust the Docker network as a proxy and to ban
the real client from the forwarded header. They live in Stalwart's store, so
they cannot be set through environment variables or the compose file.

Traefik logs at INFO, which is where ACME problems show up:

```bash
sudo docker logs traefik 2>&1 | grep -i acme
```

## Ports

| Port | Service | Exposure |
|---|---|---|
| 22 or custom | SSH | LAN, or wherever you allow it |
| 80, 443 | Traefik | public if your ISP permits |
| 53 | AdGuard DNS | LAN |
| 8080 | Traefik dashboard | loopback only |
| 445, 137-139 | Time Machine over SMB | LAN |
| 11434 | Ollama | loopback only |
| 25, 587, 465, 143, 993 | Stalwart mail | see the email section |

Everything else reaches you through Traefik on 443.

## Uninstall

```bash
sudo bash nuke-corex.sh --dry-run   # show what would be removed
sudo bash nuke-corex.sh             # remove it
```

The dry run is worth reading first. Removing data requires typing a
confirmation word, and the script tells you which paths it is about to touch.

## Adding a service

Drop one file in `lib/services/` and it appears in the installer wizard,
`corex-manage list`, `doctor`, and `update`. No core file changes.

The file declares its metadata and seven functions:

```bash
SERVICE_NAME="gitea"
SERVICE_LABEL="Gitea, self-hosted Git"
SERVICE_CATEGORY="productivity"   # also drives thermal shed order
SERVICE_REQUIRED=false
SERVICE_NEEDS_DOMAIN=true
SERVICE_RAM_MB=512
SERVICE_DISK_GB=5

gitea_dirs()        { ... }   # directories, with the right ownership
gitea_firewall()    { ... }   # UFW rules, if any
gitea_deploy()      { ... }   # write compose, start, record state
gitea_destroy()     { ... }   # stop, optionally remove data
gitea_status()      { ... }   # HEALTHY, UNHEALTHY, or MISSING
gitea_repair()      { ... }   # regenerate compose, then recreate
gitea_credentials() { ... }   # lines for the summary document
```

`SERVICE_CATEGORY` decides when the thermal guardian stops your service, so
pick it accurately. `repair` must regenerate the compose file, or your fixes
will never reach anyone who installed before you shipped them.

Tests run without root or Docker:

```bash
bash test/run-tests.sh all           # syntax, Python, and bats and ShellCheck when installed
bats test/unit/                      # module contract and thermal logic
cd dashboard/web && npm run build    # TypeScript, bundle, polling and render checks
```

The Python tests mock host commands and do not touch the machine they run on.
In a bats test, write `refute cmd` rather than `! cmd`: bats ignores a negated
command on any line but the last, so `! grep` in the middle of a test can never
fail it.

## Version history

The current release is v3.60.0. It made the new dashboard layout the default,
added automatic updates with rollback, and added cleanup that runs when a disk
runs low. Earlier versions added It's a Plan for projects
and issues, a restart that powers off and wakes on the clock alarm, a heartbeat
to an outside service, a rescue boot entry, a disk guard that power cycles,
fixes for an Ollama port open to the LAN and for photo uploads that overheated
the machine, the PHP2Shell fix for
Nextcloud, a guard against the Ryzen low-load freeze, updates that stay inside
a thermal budget and finish after a crash, a security audit with a targeted
repair, a hardware watchdog that can actually fire, a per-device DNS rate
limit, an enforced dashboard design system, step-up confirmation before the
power actions, reboot and shutdown from the dashboard, wake-on-LAN, scheduled
maintenance, Authelia, a CPU clock ceiling, and `lan-only`. `CHANGELOG.md` has the detail, including the faults
each release fixed and how they were found.

v1.0.0 shipped a single-file installer with 14 services and Restic backups.
v2.0.0 replaced it with a modular `lib/` layout, a wizard, `state.json`, and
plugin-style services. v2.1.0 automated the LAN fast path. v2.2.0 added network
tuning and hardened SSH, Fail2ban, and the kernel. v2.3.0 and v2.4.x fixed
Nextcloud performance and upload failures. v2.5.0 added storage management and
resource limits. v3.0.0 introduced the web dashboard, a working CrowdSec
bouncer, and `network-check`. v3.1.0 added thermal load shedding, boot-time
package repair, and UPS monitoring. v3.2.x made `repair` regenerate compose
files so fixes reach existing installs, fixed certificate issuance behind
blocked ports, and documented the dashboard and Cloudflare setup. v3.11.0 added
the resource watchdog, so alerts cover memory, disk, heat and container faults
rather than only reachability, and fixed a Time Machine crash loop it found.
v3.12.0 made the dashboard buttons work and added Telegram control, both
through a single privileged agent rather than by granting either of them root.
v3.13.0 moved the mail relay into the installer and gave every service a
reference entry here. v3.14.0 added Cal.com, with the cron its hosting platform
would normally run and a Telegram message when someone books.

See [CHANGELOG.md](CHANGELOG.md) for the detail.

## License

MIT. See [LICENSE](LICENSE).
