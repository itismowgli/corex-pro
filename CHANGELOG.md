# Changelog

All notable changes to CoreX Pro will be documented in this file.

Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [Unreleased]

### Changed
- **Machine and Settings in the new layout no longer repeat each other.**
  Machine drops its Live tab, which was the classic overview and showed the
  same problems as Home and the same readings as Now. Health no longer draws
  a second temperature chart, and System no longer carries the power and
  stuck-disk cards, which are in Settings, Power. Each maintenance task shows
  its schedule with a "Change schedule" button, and the form opens only when
  asked for, with a visible label on its switch and a Cancel.
- Throttling on the Health page says "1 sample" rather than "1 samples".

## [v3.60.0] - 2026-12-11

### Added
- **Updates apply themselves where the module allows it.** Each service module
  now declares `SERVICE_UPDATE_POLICY` as `auto`, `backup-first` or `manual`,
  and a module that declares nothing is manual. A new nightly `autoupdate`
  task (`corex manage auto-update [--dry-run]`) updates the enabled services
  marked auto or backup-first when a new image exists. Backup-first services
  get a Restic backup run first and are skipped if it fails. After each update
  the box watches the service for ten minutes. A service that was not healthy
  before is left alone. A crash or a restart fails the update at once, and a
  service still not healthy when the ten minutes end fails it too. Either way
  the previous compose file and images go back, the service is recreated,
  and the last 20 log lines of the failing container are reported. If an old
  image was already pruned, the event says `rollback-failed` rather than
  claiming the rollback worked. Each result is one line in `events.log`.
  Jellyfin, n8n and Portainer migrate their databases on start and cannot run
  backwards, so they are backup-first. A tag that has stopped moving is not
  updated, because a pull would change nothing. Pinned tags still move only
  with a CoreX update. A manual-policy service with a new version opens an
  `update:<service>` finding on Home.
- **Cleanup also runs when a disk is low.** If the Docker disk or the data SSD
  is under the watchdog free-space floors, the hourly runner runs cleanup,
  at most once every six hours. Each run writes how much each disk gained to
  `events.log`. Existing installs keep their saved hours, so cleanup and
  automatic updates may both be due at 04:00 and run in consecutive hours.
- **The new dashboard layout is the default, and covers every section.**
  Machine opens on Now: two hours of CPU temperature on a real axis with
  dashed lines at the warning and shed temperatures, shading where the CPU
  ceiling was lowered, the load per core under it on the same time axis, the
  disks against their size with a cleanup preview, and short lists for memory,
  hardware and network. Settings gains Power, with the power controls and the
  stuck-disk guard, and each maintenance task's schedule can be changed in
  place behind the same step-up as power. A service gets a Metrics tab with
  two hours of CPU and memory summed over its containers, an Install button
  in Not installed, and Remove, which keeps the service's data and asks for
  step-up. On a phone the places are a bottom bar. The classic layout is one
  click away at the foot of the sidebar.
- **The five places of the new layout.** Home, Services, Activity, Machine and
  Settings replace the ten classic sections, and share one set of controls
  with the classic layout, so everything it does still works.
  - Home opens with a verdict ("All fine" or "2 things need you"). Each open
    problem shows when it started, which source reported it, and one button.
    Below that are four readings, each shown against its limit, and the last
    three things that happened.
  - Services is one list with CPU, memory, uptime and the last change per
    service. Filters cover needing attention, has an update, sleeping, off,
    and not installed, with an Install button. A side pane holds the
    actions, the containers and their restarts, and that service's history.
    Switch off asks first. J and K move through the list, R restarts the
    selected service, and slash searches.
  - Activity lists every recorded action with who started it, filters by
    person, Telegram or the box, and opens the full output of any job.
  - Every view has its own link, such as `#v4/services/immich`.
- **The agent keeps a record of what happened.** Three files, read through
  `/api/ledger/jobs`, `/api/ledger/findings` and `/api/ledger/events`, which
  Home and Activity are built on.
  - `/var/log/corex/events.log` has one JSON line per job, setting change,
    power request and finding, each with who asked: the dashboard user,
    `telegram` or `cli`.
  - `/var/lib/corex/findings.json` lists the problems open right now, with the
    time each one started. The agent rebuilds it every minute from the
    temperature, thermal guardian, Kuma, SMART, dpkg, disk use and the
    watchdog. A finding closes itself when the problem goes away, and both
    ends go to the events log.
  - `/var/lib/corex/jobs.jsonl` holds the last 200 finished jobs, so a restart
    of the agent no longer forgets them.

### Fixed
- **A service that was removed and added again stayed switched off.** Removing
  one stores `enabled: false` and the next install kept it, so the thermal
  guardian never restored the service and updates left it alone. A fresh
  install is enabled. A repair of a service you switched off still leaves it off.
- **`repair ai` no longer starts Open WebUI and Browserless after you switched
  them off.** It starts only the components that are on, and it no longer
  starts a model download on every repair of a box that already has one.
- **Ollama's context window fits an agent's prompt.** The default is 2048
  tokens, and an agent platform sends about 4000 even for a one-line task, so
  the model lost its instructions and generated at full CPU until it timed
  out, taking the machine to 82C. The AI module now sets 8192. Run
  `corex manage repair ai` on an existing install.
- **`doctor` no longer reports the AI stack unhealthy when Open WebUI is switched
  off.** The status check required every container. It now judges only the
  components meant to be running, the way the monitoring module does.
- **Removing, adding and LAN setup no longer fail quietly.** `remove` takes
  `--yes` and `--delete-data`, and without a terminal it refuses unless
  `--yes` is given. `--delete-data` refuses unless a backup succeeded in the
  last 26 hours, and says how to run one. A module with no destroy function,
  or a data directory that cannot be deleted, now fails with a non-zero exit
  instead of reporting a removal that did not happen. A failed `add` stops its
  containers, revokes its firewall rules, removes the empty directories it
  created and leaves the service marked not installed. `lan-setup` saves the
  current AdGuard rules under `/var/lib/corex/` before replacing them and
  puts them back if the replacement fails.
- **Uptime Kuma no longer reports a gated service as down.** Its checks
  for a router on the LAN-only list accept 403, and `lan-only add` and
  `remove` update the checks at once. Checks for a router behind Authelia
  accept 401, which is what Authelia answers anything that is not a browser,
  so Grafana's check is created at last. A gated
  check proves the gate answers, not the service behind it.
- The I/O guard log is rotated weekly, keeping eight.
- The agent can run `add` and `remove` as recorded jobs. `remove` from the
  agent never deletes data.

---

## [v3.59.0] - 2026-12-03

### Added
- **It's a Plan, for projects and issue tracking.** `corex manage add itsaplan`
  deploys it at `plan.DOMAIN`, pinned to 1.13.0. The api answers under `/api`
  on the same hostname, its database and attachment store sit on
  `backend-net` only, the nightly backup dumps its database, and the upstream
  daily usage report is turned off.
- **A restart that powers off and wakes on the clock alarm.** A reboot after
  a clean shutdown left one machine with a blank screen for seven hours;
  switching it off and on brought it straight back. `corex manage power
  restart-mode power-cycle` makes a restart do the same thing: a clean
  power-off with the clock alarm five minutes ahead. `corex manage power
  restart` and the dashboard's Reboot button both follow the setting. It is
  off by default, is refused on a machine with no clock alarm, and falls back
  to an ordinary reboot if the alarm cannot be set.
- **An alert from outside the machine when it stops.** Everything that
  watched this server ran on this server, so a machine that was down could
  not say so, and on 2026-11-07 and 2026-11-09 it stayed down for 2.4 and 3.6
  days. `corex manage heartbeat setup <url>` sends one request a minute to a
  dead-man's-switch service of your choice, which alerts when they stop. Each
  beat first writes to the system disk and asks Docker a question, so a
  machine with a hung disk goes quiet while it still answers ping.
- **A boot entry for the boot where the system disk is missing.**
  `corex manage rescue-boot setup` puts a small EFI partition on the data disk
  with a second boot entry. It boots the system disk when it can see it, and
  otherwise waits 45 seconds and resets, so a machine whose firmware found no
  boot disk keeps trying where it used to stop and wait for a person.
- **The disk guard reports how long each recovery took.** At every start it
  measures the gap since it last acted, records it, and sends it to Telegram.
  A return that took days is shown on the System tab as an outage.
- **The dashboard build checks accessibility on every screen.** Every control
  needs a name, every field a label, and each page one heading and a main
  landmark. The first run found no way for a keyboard to get past the
  navigation, so there is now a skip link, and animations stop for anyone who
  has asked their system for reduced motion.
- **Every suite runs on Linux for each push.** `.github/workflows/ci.yml` runs
  the syntax check, unit, Python and smoke tests, builds the dashboard image
  and drives the login end to end.
- **The machine restarts itself when its system disk stops answering.** On
  2026-10-27 the NVMe holding the root filesystem stopped completing requests.
  The volume above it held 22 in flight while the disk reported none, every
  process that touched it waited forever, and the load average passed 110 on
  an idle box. The hardware watchdog never fired, because systemd pets it from
  memory, and the journal recorded nothing, because it is on that disk. It
  took a power button to recover. `corex-io-guard` is one process locked into
  memory that reads only sysfs. When requests sit in flight with none
  completing for two minutes, it tells Telegram and reboots through
  `/proc/sysrq-trigger`. It never acts in the first ten minutes after boot.
  The System tab has an Automatic restart card that shows each watched disk,
  every time it acted, and its settings, which change after a step-up
  confirmation. `corex manage io-guard` does the same from SSH, and
  `corex manage self-heal` installs it.

### Fixed
- **A container the thermal guardian stopped late is restored.** Under load a
  stop could finish after the guardian had looked, so the container was on no
  list and stayed down. It is now recorded before the stop is issued.
- **The AI module no longer says Ollama answers on the server's address.** The
  credentials summary and the port table name loopback, and the firewall rule
  for 11434 is removed.
- **A bulk photo upload no longer overheats the machine into shutting services
  down.** The Nextcloud app container had no CPU limit, so uploading several
  hundred photos used every core to make previews, and the thermal guardian
  stopped sixteen services. The container is now limited to four CPUs. Run
  `corex manage repair nextcloud` on an existing install.
- **Ollama no longer answers the whole network.** The AI module published
  port 11434 on every interface. Ollama has no login, and a published port
  bypasses the firewall, so anyone on the LAN could run models, pull new ones
  and delete the installed ones. It now listens on the server itself only.
  Open WebUI reaches it by container name and is unaffected. Run
  `corex manage repair ai` on an existing install.
- **Installing the AI stack no longer reports success when it did not start.**
  It needs the `ai-net` network, which a box that once removed the stack no
  longer has, and compose refused to start while the command still said "ai
  added successfully". The module now creates the network and fails when the
  stack does not come up.
- **The disk guard could lose the record of what it did.** It wrote its
  action seconds before resetting the machine and left the line in memory,
  so on 2026-11-17 the log held NUL bytes where the action should have been
  and the next start recorded no return. Each event is now flushed to disk
  before the guard goes on, and a line written after such damage is still
  read.
- **One backup off schedule pushed every later one off it.** A task waited a
  full interval even at its own hour, so a catch-up backup at 08:56 made
  03:00 the next morning too soon, and the next backup came 36 hours after
  the last. At its own hour a task now needs half an interval.
- **Cleanup warned about old kernels on every run.** It printed "Old
  kernels/orphans not removed" whether or not anything was left to remove.
  It now counts what apt would remove and says so only when there is
  something, and still never removes packages itself.
- **Rescue boot setup made nothing on a box that had no rescue partition.**
  The lookup for an existing partition used `readlink -f`, which succeeds and
  prints the path it was given when only the last part is missing. Setup read
  that as a partition already made, skipped the partitioning and stopped at
  "Could not mount". Only a block device counts as the partition now.
- **A power cycle that hung left the machine down for days.** The guard asked
  the kernel to power off after arming a 90 second wake alarm. That power-off
  shuts devices down in order, the stuck disk included, and nothing limited
  how long it could take, so the alarm could fire into a machine that was
  still on. The alarm is now five minutes out, and if the machine is still
  running 150 seconds after the power-off was asked for, the guard resets it
  cold through the chipset. Which of the two happened in November is not
  recorded anywhere, because nothing can be written after the disk stops.
- **The disk guard can power cycle, because a reboot did not bring the
  machine back.** On 2026-11-01 the guard caught a stuck NVMe and rebooted as
  designed. The machine did not return: a reboot keeps the disk powered, its
  controller stayed hung, and the firmware found no boot disk until someone cut
  the power. `IO_GUARD_ACTION=power-cycle` arms the board's RTC wake alarm,
  which needs no disk, and powers off, so the disk loses power and the clock
  switches the machine back on 90 seconds later. Without a wake alarm it
  reboots instead.
- **The CrowdSec firewall bouncer starts.** CrowdSec 1.8 removed
  `cscli bouncers add --force`, so on the `:latest` image no key was made and
  the package's own config pointed the bouncer at port 8080 on loopback, which is
  Traefik. It exited on a 404 at every start. The key is now deleted and
  added.
- **AdGuard no longer depends on one resolver that blocks nothing.** Its
  default upstream, Quad9's dns10 address, does no malware blocking and no
  DNSSEC, and on a live box it failed about 130 lookups in four days. Repair
  replaces that default, and only that default, with Quad9 and Cloudflare's
  malware-blocking resolvers asked in parallel, adds their unfiltered public resolvers as
  fallbacks for when both are unreachable, and turns on optimistic caching.
- **Phones trying DNS over TLS no longer wait for a timeout.** Android's
  automatic Private DNS and some Apple devices try port 853 on the network's
  resolver first. The firewall dropped it, so each one waited before falling
  back to port 53; it is now refused, which answers at once.
- **n8n stops reporting usage to an address AdGuard blocks.**
  `N8N_DIAGNOSTICS_ENABLED=false`. With it on, the log carried an
  `ECONNREFUSED` for port 443 on the unspecified address every few minutes, 96 lines in four days.

### Security
- **SSH accepts keys only, once an administrator has one.** CoreX wrote
  `PasswordAuthentication` into `99-corex.conf`, but sshd keeps the first value
  it reads and Ubuntu's `50-cloud-init.conf` says yes, so password login stayed
  on through every hardening run. `security apply` writes `00-corex-auth.conf`
  instead, and only when a key exists.
- **New inbound IPv6 from the internet is refused.** The server had a public
  IPv6 address, and Docker publishes every port on IPv6 ahead of UFW, so DNS,
  AdGuard and every published service depended on the router alone. One rule
  before the host and Docker drops new connections from global IPv6 on the
  LAN interface.
- **Vaultwarden's admin panel is LAN-only** when the LAN allowlist exists. It
  was published with the vault and guarded by a single token. The vault itself
  stays reachable from anywhere.
- **CrowdSec reads the SSH log.** With no `acquis.yaml` the image parses a
  placeholder path, so it had never read a line.
- Image pins: Immich v3.3.5, Uptime Kuma 2.5.9, Portainer 2.45.3, and the
  Nextcloud whiteboard v2.1.2, which matches the whiteboard app Nextcloud had
  already moved to 2.1.0.

---

## [v3.58.2] - 2026-10-22

### Fixed
- **The idle guard now avoids every power transition known to hang a Ryzen
  5000 mobile SoC, not only the deepest one.** A read of every boot since
  October found at least 17 whole-platform freezes, at loads from 0.65 to
  3.3 and 70C to 79C. None left a log line, and the NVMe counts 51 unsafe
  shutdowns in 69 power cycles. Disabling C3 alone did not stop them, so
  `corex-idle-guard.service` now disables CPU idle states from 10us (C2 and
  C3), keeps the integrated GPU powered by turning GFXOFF off, and keeps
  NVMe disks out of their autonomous power states. All three are runtime
  switches applied at boot, so nothing needs a kernel parameter. Measured
  with all three on: idle at 64C to 67C. Never read the amdgpu debugfs files
  with an unbounded reader such as `od`: they do not return end of file.

---

## [v3.58.1] - 2026-10-22

### Security
- **PHP2Shell (CVE-2026-109618, CVE-2026-109619).** Two critical flaws in
  PHP's upload progress tracking let anyone run code on the server without
  signing in. The rebuilt `nextcloud:34` image carries PHP 8.5.12, which
  fixes both; the running container had 8.5.11. Nextcloud's PHP config now
  also sets `session.upload_progress.enabled = 0`, as the PHP team advises,
  so the feature stays off even on an unpatched image. Nextcloud shows
  upload progress from its own chunked uploads and never used it.

### Fixed
- **A Ryzen box could freeze solid while idle, and nothing brought it back.**
  The box froze at 13:51 on 2026-10-20 with a load under 1 and the CPU at
  71C, and stayed down for 34 hours until someone power-cycled it. The
  hardware watchdog was armed and held by systemd and still did not reset it,
  so the chipset froze along with the kernel. It was the third freeze in two
  days, all at low load. That matches a known fault in Ryzen mobile CPUs
  entering their deepest core sleep state. On AMD,
  `corex-idle-guard.service` now disables every idle state with a wake
  latency of 100us or more at each boot. Here that was C3 at 350us, and with
  it off the idle temperature stayed at 60C. `security check` reports it,
  and `RECOVERY_DEEP_IDLE=allow` in `/etc/corex/recovery.conf` turns it off.
  This rules out one known cause and is not proven to be the cause here: the
  box froze again at 00:09 on 2026-10-22, under load at 75C, with C3 already
  off. The remaining suspects are hardware and power, and the only thing that
  recovers a platform freeze is outside the machine.

---

## [v3.58.0] - 2026-10-19

### Changed
- **Keeper moves from 2.18.7 to 2.26.0.** It was held because 2.18.8 to
  2.23.2 refuse to migrate their timestamps unless the embedded Postgres is on
  UTC, and the hold's note said to set it to UTC first. That advice was lossy:
  columns the database filled with its own `now()` hold the box's local wall
  clock, and a UTC server would read them five and a half hours ahead for
  good. 2.23.3 and later read the server zone and convert those columns
  before migrating, so the zone is left alone. Take a `pg_dump` before
  updating; 2.25.0 also adds optional OIDC sign-in.
- **The Nextcloud whiteboard backend moves from v1.5.9 to v2.0.0**, and repair
  now runs `occ app:update whiteboard`, so the app follows the pinned
  container instead of staying where it was installed. The two ship from one
  repository and must match. v2.0.0 changes no environment variables, port or
  storage setting.

### Removed
- **Both "held back on purpose" entries.** Nothing is held now.

---

## [v3.57.5] - 2026-10-19

### Fixed
- **A kernel panic or a frozen CPU left the machine dead until someone cut
  the power.** Ubuntu ships `kernel.panic=0`, and its soft and hard lockup
  detectors only log, to a journal that never flushes from a frozen kernel.
  `self-heal` and `security apply` now write
  `/etc/sysctl.d/98-corex-recovery.conf`, which reboots ten seconds after a
  panic and turns oopses and soft and hard lockups into panics. A task blocked
  on I/O still does not reboot the machine, because the data disk is USB and
  can stall for minutes during a backup and recover. `security check` reports
  the settings.
- **`os-upgrade` could never install a kernel update.** A new kernel is a new
  package, and plain `apt-get upgrade` keeps back anything that needs one. It
  runs with `--with-new-pkgs` now, which installs new dependencies and still
  never removes a package.

---

## [v3.57.4] - 2026-10-19

### Fixed
- **A stale restic lock stopped every prune and integrity check for ten
  nights.** A crash on 2026-10-09 killed a restic run and left its lock in the
  repository. Every run after that saved its snapshot, failed to prune, and
  failed to check, and the log called the repository corrupted when the check
  had never run. The backup script now runs `restic unlock` first, which
  removes only locks whose process is gone, and says "did not run: the
  repository is locked" instead of "corrupted" when that is what happened.
- **The Maintenance tab recorded "backup ok" for those ten runs.** The task
  ignored the backup script's exit status and only asked whether a snapshot
  existed. A failed dump, prune or check now fails the task, and the summary
  names the stage.
- **A failed prune did not fail the backup script.** It was logged and the
  script went on to exit 0.
- **Two more bats assertions could never fail.** A `[ a ] && [ b ]` chain has
  the same hole as `! cmd`: set -e ignores a failure anywhere in an `&&` list
  except the last command.

---

## [v3.57.3] - 2026-10-19

### Fixed
- **The hardware watchdog disappeared at every reboot.** `self-heal` wrote
  the driver's name to `/etc/modules-load.d/`, and `systemd-modules-load`
  refuses a module on Ubuntu's deny-list, logging "Module 'sp5100_tco' is
  deny-listed (by kmod)" at every boot. The `modprobe` at install time worked,
  so the watchdog existed until the first reboot and never after. On
  2026-10-19 the box hung while idle at 77C and stayed powered and
  unreachable for twelve hours with nothing to reset it. A unit now runs an
  explicit `modprobe` before `sysinit.target`, which the deny-list does not
  stop, and a second unit re-executes systemd after boot if PID 1 is not
  holding the device. v3.57.0 said `modules-load.d` was enough; it is not.
  `security apply` uses the same code instead of a copy of it.

---

## [v3.57.2] - 2026-10-19

### Fixed
- **Rewriting `jail.local` dropped the operator's `ignoreip` allowlist.** The
  live box allowlisted its own LAN so that a mistyped password from a laptop
  does not ban it for a day, and `security apply` replaced the file with one
  that had no such line. An existing `ignoreip` is now carried into the new
  file. Found by diffing the configuration before and after the first real
  run.

---

## [v3.57.1] - 2026-10-19

### Fixed
- **The README had fallen thirteen releases behind.** The badge said v3.13.0
  and the version history said v3.25.1. It now documents the update thermal
  budget, recovery after a crash during an update, how disabled services are
  updated, `security check` and `security apply`, and the hardware watchdog.
  Six manage commands it never mentioned are listed, and three sections that
  had been appended after the licence are moved into the sections they
  belong to.

### Added
- **`test/unit/test_docs.bats`.** It fails when the README badge, the README's
  current release, `lib/state.sh`, `CLAUDE.md` or the changelog disagree with
  `corex.sh`, and when a `corex-manage.sh` command is missing from the README.

---

## [v3.57.0] - 2026-10-19

### Added
- **Security audit and targeted repair.** `corex manage security check`
  reports the firewall, SSH root login, fail2ban, the apt update timers, the
  unattended-upgrades package blacklist, kernel hardening and the hardware
  watchdog, and `corex manage doctor` includes it. `corex manage security
  apply` repairs what the check reports and nothing more: it rewrites the
  fail2ban, unattended-upgrades and sysctl configuration, loads the watchdog
  driver, and enables UFW with the base rules only if UFW is off. It never
  upgrades packages, never resets the firewall and never edits sshd.

### Fixed
- **The hardware watchdog was configured and could not fire.** The installer
  sets `RuntimeWatchdogSec=60s` so a hung kernel resets itself, and Ubuntu
  blacklists every hardware watchdog driver by default, so on a machine with
  no `/dev/watchdog` the setting does nothing. That matches what the unclean
  shutdowns on this hardware looked like: hours with power and no kernel until
  someone pulled the plug. Hardening now loads `sp5100_tco` on AMD or
  `iTCO_wdt` on Intel when no device exists, keeps it in `modules-load.d`, and
  the audit checks for the device and for systemd using it rather than for the
  config file.
- **`security apply` ran the whole installer hardening phase.** That meant a
  full `apt-get upgrade`, kernel and libc included, which is the transaction
  gotcha #18 keeps out of unattended runs, and `ufw --force reset`, which
  deleted every rule a service module had added and reopened mail, Ollama and
  Open WebUI ports for services that are not installed.
- **An inactive firewall passed the audit.** The check matched `active`
  anywhere in `ufw status`, and `Status: inactive` contains it.
- **Updating a disabled service started it.** When the module pinned a newer
  image, the update ran a repair to regenerate the compose file, and repair
  starts every container, then stopped them again. It now pulls the pinned
  images and touches no container. The first update after enabling applies
  them.
- **`update --all` could run the Coolify installer.** A disabled Coolify has
  no compose file under `DOCKER_ROOT`, so the update fell through to a new
  `coolify_update` that ran `upgrade.sh`, or `curl | bash` of the installer.
  Either restarts every Coolify container. Coolify stays manual, and the hook
  prints the upgrade command instead.
- **`update --all` ran apt for the UPS module.** NUT is a host package that
  unattended-upgrades already covers, and a dpkg transaction inside the update
  window is what the thermal budget exists to avoid. The hook reports the
  installed version.
- **The Nextcloud upgrade was not deprioritised.** `nice` and `taskset` were
  applied to the `docker exec` client, while `php occ upgrade` is started by
  containerd at normal priority whatever the client was given. `nice` now runs
  inside the container.
- **Nextcloud status booted PHP on every dashboard poll.** It ran `occ status`
  each time to detect maintenance mode and a pending upgrade. It reads
  `config.php` and `version.php` from disk instead, the two values occ itself
  compares, and falls back to occ only when they are unreadable.
- **The update checker claimed other services' containers.** For a stack with
  no compose file it asked `docker ps --filter name=`, which is a substring
  match. Names are compared exactly now, or by `<service>-` prefix.
- **Nine test assertions could never fail.** In bats, `! cmd` on any line but
  the last cannot fail the test, because `set -e` ignores a negated command. A
  `refute` helper replaces them in the unit and smoke suites.
- **Unattended updates unmask and enable systemd daily timers.** The security
  configuration previously wrote update configs but left `apt-daily.timer` and
  `apt-daily-upgrade.timer` untouched, so a masked or disabled timer left the
  server without automated package upgrades. Host health checks now warn when
  automatic update timers are masked.
- **Nextcloud maintenance mode detection and thermal-safe upgrade.** Nextcloud
  status now checks for pending schema upgrades and maintenance mode rather than
  reporting healthy while returning HTTP 503. Schema migrations run under
  reduced CPU priority to prevent thermal tripping on compact servers, and stuck
  maintenance flags are cleared cleanly after database upgrade completes.
- **Immich v3.3.3 is detected and shipped.** The pinned server and machine-
  learning images move from v3.2.2 to v3.3.3. Release probing now tolerates
  skipped patch numbers; Immich did not publish v3.3.2, so the previous walk
  stopped there and incorrectly reported v3.3.1 as the newest release.
- **Pinned service image tags updated for Uptime Kuma and Portainer.** Uptime Kuma
  pinned tag moves from 2.5.5 to 2.5.6 and Portainer CE pinned tag moves from
  2.45.1 to 2.45.2.
- **Disabled services and standalone stacks can be updated cleanly.** Service updates
  now pull newer images for disabled services without starting them, keeping the
  service stopped as intended. The update checker recognizes Coolify compose files
  in their standalone location and identifies host packages like UPS (NUT) so they
  no longer show as unknown with missing compose errors.
- **Update all stays inside a thermal budget and recovers after interruption.**
  Dashboard and CLI service updates now refuse to start without thermal
  headroom, temporarily cap every CPU frequency policy, serialize Compose
  pulls, and pause/resume the active client tree with hysteresis. The exact
  pre-update CPU ceilings are restored on success or signals. A durable
  per-service marker is written before Compose recreation; a post-Docker boot
  worker finishes an interrupted update only when that service is still
  installed and enabled, and never starts disabled components. The thermal
  guardian also honours the update lock, so its cooling path cannot raise the
  updater's temporary CPU ceiling while Docker work is still active. This closes the
  failure chain where image extraction drove the host from 77.5C to 84C in 36
  seconds, the machine thermal-tripped, and Nextcloud was left in Created.
- **DNS lookups no longer time out when the house is busy.** AdGuard ships a
  rate limit of 20 lookups a second per /24. On a home network every device is
  in the same /24, so the whole house shared twenty a second and anything over
  that was dropped without an answer. Measured from one laptop asking for a
  cached name forty times in a row: the 21st and the 40th timed out at
  3000 ms. Repair now makes the limit per device, at 100 a second, and leaves
  a limit someone chose alone. Measured before and after across 40 common
  domains, the worst case went from 3000 ms to 456 ms and the mean on cached
  lookups from 154 ms to 6 ms.
- **No encrypted DNS blocklist.** HaGeZi's DoH list was added to the baseline
  to stop devices routing around AdGuard, and was taken out again the same
  day after apps and websites stopped loading. Several Apple devices on the
  house network had a NextDNS profile installed on purpose, and an Apple
  device with a DNS profile does not fall back to the network's resolver when
  its own is blocked: it stops resolving. A list already added stays in the
  configuration switched off, so a repair does not enable it again.

### Added
- **Native tracker lists for Apple, Microsoft, Samsung and Amazon.** These four
  vendors appeared in a real query log and add 34 to 79 domains each beyond
  Multi PRO. Xiaomi, TikTok, Vivo, OPPO and LG added 1 to 8 each and are left
  out.

---

## [v3.56.0] - 2026-10-04

### Changed
- **The accent is a colour now, and the chrome is quiet.** `--primary` was
  pure greyscale in both themes, which is shadcn's neutral default left as it
  was found. On the dark theme that makes it a near-white fill, and everything
  reaching for "this is the important one" became a white slab: the switch on
  every service row, the chosen option in every filter, every Update button.
  The four brightest objects on the Services page were its switches, so the
  green that meant healthy and the red that meant not answering were quieter
  than a toggle.

  The rule the palette follows now is that on a status panel colour is a
  reading, and chrome gets none. The accent is one steel blue, spent on the
  single most important action in a view and nowhere else. The neutrals carry
  a faint cool cast rather than being flat grey. The switch is `--ok` when on,
  because it answers "is this service on", which is a reading and not an
  action, and it is smaller.

- **One way to show a choice, where there were three.** The catalogue state
  filter and the log level filter drew the chosen option with the button's
  accent variant; the services groups used a grey fill; the overview range
  used a third thing. `Segmented` replaces the first three and the button's
  new `toggle` variant covers the log levels, where several can be on at once.
  Selection never borrows the accent: a chosen filter rendered as the page's
  one accent reads as the thing to press next, which is backwards.

- **Service rows are a grid.** The state mark was inline, so the name began at
  a different place on every row depending on how long the state before it
  happened to be, and nothing on the row lined up with anything on the row
  above. State has a column, name and image tag sit together because the tag is
  meta about the name, and address, update mark and switch each have a column
  of their own.

  The state words come from one table shared with the filter, so the row and
  the filter cannot disagree. They did: a row said UNHEALTHY while the filter
  called the same service Needs attention.

- **The update mark on a row is a dot and a word.** It was a filled chip, wider
  and brighter than the red beside a service that is down, which puts "there is
  a newer image" above "this is not answering".

- **One accent per view on Updates.** Every per service Update is secondary and
  Update everything keeps the accent. Upgrade Ubuntu is an outline: it is the
  one action on the page that can leave the machine unbootable, so it is
  offered rather than invited.

- **The header service counts are a dot, a number and a word**, not three
  filled pills competing with the readings below them.

### Added
- **`dashboard/web/shot.mjs` renders the built app in a real browser** and
  writes a PNG per screen per theme, from the same fixtures every other check
  uses. Not part of the build, and playwright is deliberately not a dependency:
  `npm ci` runs in the first Docker stage and a browser download there would
  add a hundred megabytes and a network call to every image rebuild. The file
  says how to install it out of tree.

  Every fix above was found by looking at a screenshot. All of them passed
  every check in the build while they were wrong, because `render-check.mjs`
  proves a panel rendered its data and cannot see that a control is the
  loudest thing on a page it has no business leading.

- **`design-check.mjs` fails on the accent written by hand** outside
  `components/ui/`, so `bg-primary` cannot come back as a selected state. Put
  the violation back and confirm it fails, which is how this one was checked.

- **One fixture module.** `fixtures.mjs` holds the payloads the render check
  and the screenshots both drive from. Two copies drift, and the one that
  drifts is the one nobody runs.

## [v3.55.0] - 2026-10-04

### Changed
- **Services is a list, and its actions are one disclosure in.** Twenty
  services rendered twenty cards in a three column grid, each carrying four
  buttons and a switch whether or not there was anything to do, so the resting
  page was about a hundred controls. A grid of equal boxes also gives every
  service the same area, which means the one that is broken looks exactly like
  the nineteen that are fine and has to be found by reading rather than by
  looking.

  A row carries what answers "is this alright": a status mark, the name, the
  image tag, where it answers, and whether an update is waiting. Opening a row
  brings Restart, Repair, Update and Logs, one row at a time, so the page
  cannot grow back into what it was. Nothing was taken away, and the command
  palette still reaches every one of those actions by name. Measured on the
  render check fixtures, four services went from 937 characters of rendered
  text to 516.

  Two smaller things went with it. A healthy service gets a dot rather than a
  badge reading HEALTHY, because twenty identical words are what the eye learns
  to skip, and anything that is not healthy keeps the full badge so the
  exceptions stand out against it. And a switched off service no longer offers
  Restart, Repair or Update, all three of which start the thing they act on and
  would quietly undo the decision that switched it off.

- **The header status counts say what they count, and go somewhere.** Three
  bare numbers in coloured pills were legible only to whoever wrote them, and
  the obvious thing to do with "two are down" was to go and look at them, which
  they had no way to do. They read "16 up", "2 down" and "3 other" now, they
  are one button, and it lands on Services.

### Added
- **The render check opens a service row.** A collapsed row renders and a
  mounted tab passes, so both halves of the change above were invisible to
  every check in the build. It now asserts that the resting list offers no
  action, opens the first row, and asserts the actions arrive. Both were
  confirmed by putting the bug back: always-open rows fail the first, a missing
  `aria-expanded` fails the second.

- **The image tag on a row is asserted.** A comment in `render-check.mjs`
  described that assertion and nothing was ever written beneath it, so the
  version line was covered by no check at all.

## [v3.54.1] - 2026-10-01

### Fixed
- **Run now said "nothing was due" for a task that had just run.**
  Every line the maintenance runner produces went to its log file and none to
  stdout. The agent runs that script to serve Run now and shows what it
  captured, which was nothing, so it fell back to a message meaning the
  opposite of what happened. Measured on this box: the update check ran for
  seventy seconds, reported "18 checked, 1 with a new image, 2 held" into the
  log and the history, and the panel said nothing was due. Every task was
  affected, not one.

  The runner writes to both now. Under systemd the second copy lands in the
  journal, which costs nothing and is where someone would look anyway.

- **The history stored escape codes.** `maintenance.json` is read by the
  dashboard and rendered into a paragraph, so a stored `\033[1;33m[WARN]` is
  shown literally. That is the fault behind the old storage report, appearing
  in the maintenance history instead. The summary is stripped when it is
  written, because the document is data rather than terminal output.

## [v3.54.0] - 2026-10-01

### Fixed
- **Run now on the update check answered "no such maintenance task".**
  There were three lists of maintenance tasks besides the runner's own: the
  agent's run allowlist, the dashboard's 404 guard, and the reporter's
  wording. `updates` was added to the runner and to none of them. v3.53.0
  fixed the reporter, so the task appeared on the page, and pressing its
  button still failed from the two lists nobody had remembered.

  The agent reads the runner's config, which is the only thing that knows. The
  dashboard keeps no list at all: it checks the shape of the name and lets the
  agent answer, which is what its list was for. What stays in the dashboard is
  the elevation policy, because that says what is dangerous rather than what
  exists. A test now fails if either list comes back.

  The first version of this fix would have crashed on the first press:
  `corex-agent.py` does not import `re`, and nothing in the file had needed it
  before. Every agent module is now checked for a standard library name it
  uses without importing.

### Changed
- **Health leads with one scannable list.** It had five headings over eight
  facts, one of them wrapping a single row, which is structure doing nothing:
  a heading per fact reads the same as no headings, with more to get past. The
  page is opened with one question, so temperature, throttling, the guardian,
  each disk and the package database are one list with a colour at the right,
  and the chart follows it rather than leading.

  Explanation stays where it changes what you would do and goes where it only
  restates the label. The lm-sensors sentence stays, because a missing sensor
  is something to fix. "The CPU reducing its own clock is the last warning
  before it cuts power" went, because the row is already amber and says
  Throttling.

## [v3.53.1] - 2026-10-01

### Fixed
- **A held card printed its reason twice.** The service note for a hold is
  already "<image> is held at this version. <reason>", and the card body
  prints the reason as well, so the same paragraph appeared twice under one
  heading with a redundant prefix: the line above it has just named the image
  and the version it is held at. The note is no longer drawn on a held card.

  The render check could not see it, because the fixture's note did not embed
  the reason the way the agent's does. It does now, and a new assertion
  requires that text to appear exactly once: a panel rendering the same
  sentence from two sources reads as a stutter, and no "does it contain" check
  can ever catch that.

## [v3.53.0] - 2026-10-01

### Fixed
- **A scheduled task could run for a release without ever appearing.**
  The agent enumerated a hardcoded list of four maintenance tasks while the
  comment directly above it claimed a task added to the runner "appears with
  its own name rather than disappearing". It did not: the loop iterated the
  list. `updates`, added in v3.51.0, ran on schedule the whole time and the
  page showed four tasks with no sign of a fifth.

  Task names now come from the config the runner writes, so a task added
  there appears on its own and the list here is only the wording. A test
  checks both directions, including that wording exists for no task the runner
  does not define.

- **An any-hour schedule announced a time of day it does not have.**
  `int("*")` fails, the fallback was 0, and the page would have said "around
  0:00" for a task that runs whenever its interval elapses. The hour is kept
  as written and the schedule reads "whenever it falls due".

### Changed
- **Overview, Storage and Maintenance follow the screen patterns.**
  Overview keeps its alarm banner and four live tiles as the one loud thing on
  the page and drops "Recent findings", which repeated the watchdog log that
  Health already carries in full; the banner above it already surfaces
  anything urgent, so the copy was a second, shorter, staler version of a list
  that lives elsewhere.

  Storage loses "What CoreX writes to", which drew a meter per filesystem
  directly below the tiles that already carry both of them, with Overview
  drawing a third copy. Three renderings of two numbers is not three views.
  Its Docker table stays a table, because four columns compared down the page
  is what a table is for.

  Maintenance keeps a card per task, since each one is an object with its own
  action and its own history, and the facts inside became rows.

## [v3.52.1] - 2026-10-01

### Fixed
- **The command palette offered an action and sent you where it no longer
  was.** "Update every service" routed to System, and v3.52.0 moved that
  control to Updates. The name was wrong twice over, because it also updates
  CoreX itself now. It reads "Update everything" and goes to Updates, which is
  the button it runs: an action keeps one name through the whole flow.

  Found by diffing the served bundle against what the release was supposed to
  have removed, which is worth repeating after any change that moves a
  control: the build cannot see a reference that still compiles.

## [v3.52.0] - 2026-10-01

### Changed
- **Hierarchy comes from structure, not from 38 identical boxes.**
  Every screen was a grid of cards with the same radius and the same border
  whether the content was a list of facts or a thing you act on. Uniform cards
  carry no information: the chrome tells a reader nothing, so the hierarchy
  has to be rebuilt by reading every title. It is also the shape a generator
  reaches for by default.

  Three patterns replace it. A section is a heading and its content, with no
  chrome, and is now the default. Rows are hairline separated facts, which is
  the natural form for anything enumerable: ports, host details, disk checks.
  A card is kept for an object with its own actions, where the box really is
  around one thing, so Services, Updates, Catalogue and Account keep theirs.

  System, Health and Network are converted. The bundle got smaller.

- **Five all-caps tracked labels are gone.** An eyebrow caption above a block
  is decoration pretending to be structure, and `design-check.mjs` now fails
  on the pattern. The single real exception, a recovery code input where the
  data itself is uppercase, carries a `design-check-allow` marker so the
  exceptions can be counted rather than quietly multiplying.

- **The page header is one row.** It carried a description under the title on
  every screen, which the sidebar already implied and which is read once and
  skipped forever. The same sentence still appears in the command palette,
  where there is no surrounding page to explain the name.

- **The sidebar lost the label on itself.** "Sections" announced the most
  obvious element on the page; the collapse control moved onto the search row
  with the rest of the chrome. Rows are 32px rather than 36px. The group of
  one called "Dashboard", holding an item called "Overview", lost its title:
  a group earns a label when it gathers several things.

### Removed
- **System no longer offers "Update every service".** Updates owns that, and
  offering the same action from two places under two names is how a reader
  stops trusting either. System also stopped filing SMART results and the
  dpkg state in one box called "Disks and packages": two unrelated subjects
  sharing a heading is what a grid of equal boxes quietly encourages.

- **A dead `navHint` helper and its import**, left behind when the page header
  stopped taking a description.

## [v3.51.1] - 2026-10-01

### Fixed
- **The holds added in v3.50.0 did nothing.** The update checker looked for
  service modules under `/opt/corex-pro`, from an environment variable nothing
  sets. The repository here is under `/home`, so every lookup missed and
  `service_holds` returned an empty list, which a checker cannot tell apart
  from a module that holds nothing. Both deliberately held versions were
  advertised as available again by the release meant to stop exactly that. It
  reads the agent's own config now, which is where the answer already was.

- **A held version was reported or hidden depending on the rest of its
  stack.** "held" ranked equal to "current", so for a stack containing one
  held image the worst-news pick returned whichever row it reached first.
  Keeper has one image and reported held; Nextcloud has four and reported
  current, hiding the whiteboard hold entirely. It now sits above current and
  below unknown, so a hold is always reported and never outranks something
  actionable.

## [v3.51.0] - 2026-10-01

### Fixed
- **A running job showed nothing until it had finished.**
  The agent ran every job through `subprocess.run(capture_output=True)`, which
  returns nothing until the process exits. An update across twenty services
  takes minutes, so the dashboard showed an empty log for all of them and then
  everything at once. Nothing was broken and nothing moved, which reads
  exactly like a hung button, and it is also why the per-service progress
  added in v3.47.0 could never move: there was no output to read.

  Output is now recorded as it arrives, at most twice a second, which is what
  makes the progress live. The timeout became a timer rather than a check
  inside the read loop, because a process that hangs without printing produces
  no iterations and a per-line deadline would never fire on the one case that
  needs it.

### Added
- **Check now, separate from Update everything.**
  The page reads a cache, which is what lets it draw instantly, and the cache
  refreshed itself in the background when it went stale. That is the right
  default and it was also invisible: there was no way to ask, and no way to
  tell whether what you were reading was a minute or a day old. The header now
  says when it last checked, and Check now asks. It takes no lock and opens no
  log, because looking changes nothing.

- **A scheduled check, so the page already knows.**
  A maintenance task refreshes the cache every six hours. Without it the first
  view after a quiet day showed a day-old answer and corrected itself a second
  later. The scheduler learned `*` for the hour field, meaning any hour: a
  task cheap enough to run whenever its interval has elapsed does not want a
  time of day, and pinning one to an hour makes a six hourly task run once.

- **A design system, written down and enforced.**
  `dashboard/web/DESIGN.md` sets the vocabulary: one neutral ramp with one
  accent and three state colours, five type sizes, three radii, two durations
  with one easing, two elevations, and a 4px grid. `design-check.mjs` runs in
  the build and fails on anything outside it.

  It exists because the rules had already decayed. There were six type sizes
  outside any scale, four radii, colour literals in three components, and
  transitions at three different durations, none of which any check could see
  because all of it compiles and renders.

### Changed
- **The interface is denser and flatter.**
  The corner radius goes from 14px to 8px, which is the single change that
  moves this furthest from a tray of floating tiles toward one surface. Cards
  take a border and no shadow, since a surface takes one or the other and
  never both on the same edge; shadow is now reserved for things that sit over
  the page. Card padding and gaps move onto the 4px scale.

  The body size is 13px with a paired line height, and the five sizes are real
  utilities rather than Tailwind's defaults, so the old ones can be and are
  banned. Terminal colours became tokens with a light variant: they had been
  tuned against a dark background and were close to unreadable on white.

## [v3.50.0] - 2026-09-27

### Fixed
- **The Updates tab advertised two upgrades that were measured to break this
  box.** Keeper 2.21.7 crash-looped eight times, and the Nextcloud whiteboard
  v2.0.0 needs a Nextcloud app version that is not installed. Both were shown
  as available with instructions to apply them. Offering an upgrade that is
  known not to work is worse than saying nothing: it asks the operator to do
  the damage.

  A module can now declare `SERVICE_HOLDS`, naming an image, the version it
  will not take, and why. The reason lives beside the pin rather than in the
  checker. Anything at or above the named version is reported as held, so a
  hold does not have to be restated for every release upstream makes
  afterwards, and it is scoped to one image: the Nextcloud module holds the
  whiteboard without holding Nextcloud itself.

  Held ranks with current rather than above it, so a held version cannot make
  a healthy service look like it needs attention, and it is drawn in its own
  quiet group with nothing to press.

- **A card named one image and described another.** Monitoring showed the tag
  `latest` beside a note about `prom/prometheus:v3.14.0`, and Nextcloud showed
  `34` beside a note about the whiteboard. The version chip came from the
  service's main container while the note came from whichever image in the
  stack had moved. The card now names the image the note is about and shows
  the move, for example `whiteboard:v1.5.9 -> v2.0.0`.

### Changed
- **One button, always offered: Update everything.**
  It was hidden unless more than one service was waiting, which made the one
  control that fixes everything the hardest to find, and it only updated
  services. It now runs `corex manage update-everything`: CoreX itself first,
  then every service. That order is the whole point, because a version CoreX
  pins lives in the service module and a service cannot reach it until the
  repository has been updated.

  The second half runs through `exec` rather than as a call, because the
  first half has just rewritten the running script and bash reads a script
  incrementally as it executes.

  The per-card instructions to run two shell commands are gone. A pinned
  service says what it is and which control moves it.

- **Prometheus moves from v3.14.0 to v3.15.0.** Its only deprecation is
  `--log.level`, which CoreX does not pass.

## [v3.49.1] - 2026-09-27

### Fixed
- **`_module_images` read the caller's variable, not its own.**
  It declared `local svc="$1" module=".../${svc}.sh"` in one statement, and
  bash evaluates those right hand sides against the enclosing scope, so the
  path held whatever `svc` the caller had. That is gotcha #58, written a
  second time in this repo.

  What makes it worth a release of its own is that it appeared to work. The
  only caller runs inside a loop whose own `svc` holds the same service name,
  so the four regenerations observed on the live box were correct by
  coincidence. Called from anywhere else it returned nothing, which a check
  that reports "nothing is stale" hides completely.

  A test now scans every shell file for the shape rather than the result,
  because with a matching caller variable the result is indistinguishable
  from correct. It found one other candidate, a second assignment after a
  semicolon, which is a separate statement and correct, so the check stops at
  the first `;`.

- **Both greps in `_module_images` tolerate no match.**
  grep exits 1 when it matches nothing, which is the normal case for a module
  that names its image only one of the two ways. Under `set -e` the function
  stopped after the first grep and returned nothing at all.

### Changed
- **Keeper is held at 2.18.7 rather than 2.21.7.**
  2.21.x migrates timestamps to `timestamptz` and refuses to start while its
  embedded Postgres is not on UTC. The container takes the box timezone, so
  the server reports Asia/Kolkata, and the image stops rather than converting
  because doing so would move every stored timestamp by that offset. It
  crash-looped eight times on this box without touching the schema, and
  2.18.7 came straight back.

  Refusing is the right behaviour and the choice belongs to an operator, so
  the pin stays and the module records what moving it requires: set the
  embedded server to UTC first, so the conversion is a no-op.

## [v3.49.0] - 2026-09-27

### Fixed
- **A version shipped by a CoreX release never reached the box through
  `update`.** The pin lives in the service module; `docker compose pull` reads
  the compose file on disk, which deploy wrote when the service was installed.
  So after `corex update` brought new code down, `corex manage update` pulled
  the tag that was already there and reported success, and the new version
  arrived only if someone happened to run `repair`. Every pin bump this
  project has ever shipped was silent in that way.

  `_update_single` now compares the images the module declares against the
  ones the compose file names, and regenerates before pulling when they
  disagree. Only literal refs are read: a module that builds its image name
  from a variable is skipped rather than guessed at, because a wrong answer
  recreates a working service for nothing. That leaves Keeper needing an
  explicit repair, which is the conservative direction.

### Changed
- **Six services move to the versions upstream has published.**
  Found by the check added in v3.48.0, which is the first time any of them
  were visible: Immich v3.1.0 to v3.2.2, Keeper 2.18.7 to 2.21.7, Uptime Kuma
  2.5.3 to 2.5.5, Portainer 2.45.0 to 2.45.1, Sablier 1.17.0 to 1.18.0, and
  the Nextcloud whiteboard v1.5.3 to v1.5.9.

  The whiteboard is deliberately not taken to v2.0.0, which is what the check
  reported as newest. That release requires Nextcloud 31 or later, which is
  satisfied here, but the server has to match the whiteboard app installed
  inside Nextcloud, and that app is 1.5.9. Taking the newest tag would have
  broken a working service, which is why the check reports what exists and
  leaves the choice to a person.

  Sablier's one breaking change in 1.18.0 concerns custom themes and CoreX
  configures none. Keeper is the one with no published release notes, so it
  is the only bump here taken without reading them.

## [v3.48.0] - 2026-09-27

### Added
- **A pinned image that has fallen behind now says so.**
  The update check asked one question, "has this tag moved", which a pinned
  tag never does. So Immich sat on v3.1.0 while upstream published v3.2.2 and
  the dashboard reported it as current, which was true of the tag and
  misleading about the service. Pinning is deliberate and the check was right
  not to call it stale (that noise is what v3.26.0 removed), but "a newer
  version exists" is a different question and a real one.

  `newer_release` probes rather than lists. Enumerating tags is not viable:
  ghcr holds over 20000 for immich-server and pages 1000 at a time, so a full
  listing is twenty or more requests per image and does not even reach the
  v3 line. Probing the versions that could come next climbs majors, then
  minors, then patches, and stops as soon as one is absent. Measured against
  the live registry: v3.1.0 to v3.2.2 in six requests and 2.3 seconds.

  It is reported as its own state rather than folded into "update", and the
  card deliberately offers no Update button, because the pin lives in the
  service module: pulling would fetch the image it already has and report
  success, which is the fault v3.39.0 was written about. The card names the
  two commands that do move it.

  A registry that stops answering part way through a climb returns nothing
  rather than the best found so far, because a partial answer here is wrong
  rather than merely incomplete.

### Changed
- **Immich moves from v3.1.0 to v3.2.2.**
  Server and machine learning are pinned together because they have to match.
  Upstream documents no breaking changes across v3.2.0, v3.2.1 and v3.2.2, no
  database or vector extension requirement, and no manual step beyond an
  optional facial recognition reset for cluster groups. The Postgres image is
  unchanged.

## [v3.47.0] - 2026-09-27

### Added
- **Every service card shows the version it is running.**
  The dashboard could say a service was healthy and that a newer image
  existed, and never what you were on. `/api/services` now carries the tag of
  the image each container was created from, read for every container
  including stopped ones in a single call, and the Services and Updates cards
  show it.

  It is the image tag rather than the application's own build number on
  purpose: reading the latter means asking a service that may be the reason
  you opened the page. A container whose image has since been untagged reports
  no version at all rather than a confident "latest", which is what the first
  version of the parser did with the bare image IDs this box has left over
  from removed stacks.

- **Updates show per-service progress while they run.**
  A running update reported one spinner and an opaque log. Each card now shows
  what its own service is doing, read from the update's own output so the bar
  cannot disagree with the command: how many images are ready, how many layers
  on a single-image service, then the container being recreated and started.
  "Update all" is one job covering every service in turn, so the card being
  worked on is found from the output rather than guessed.

- **The thermal thresholds are drawn rather than only named.**
  The Health tab stated "Warns at 80C, sheds load at 85C, hardware cuts power
  around 97C" and left the reader to place the current reading among them, on
  the one measure this hardware actually fails by. A band gauge now shows it.

  This adds `@microcharts/react`, the UI's only chart dependency, which is
  compatible with the no-CDN rule rather than an exception to it: that rule is
  about fetching at runtime, and Vite bundles this into the same binary. The
  hand-drawn `spark.tsx` still draws every time series. Measured cost of the
  one chart: 2.04 kB gzipped, with the stylesheet adding nothing measurable.

### Fixed
- **The Updates tab could never show that a service was busy.**
  It received `busy={runningAction}` while `runService` sets `busy`, and the
  two never hold the same kind of value: `runningAction` carries a maintenance
  task or a box level action, never a service name. Each card compared its own
  name against it, so the spinner was unreachable for the life of the tab.

## [v3.46.0] - 2026-09-25

### Fixed
- **The blackbox log was read in the one way that hides a crash.**
  `blackbox.log` is the only evidence that survives an unclean shutdown, and
  an unclean shutdown is exactly what leaves a run of NUL bytes in it. Both
  readers used `grep` without `-a`, so grep classified the file as binary,
  stopped at the first such run, and reported a health sample from before an
  older crash as the last reading before the machine died.

  Measured on a box that had just gone down hard: 21,515 of 62,071 lines were
  read, `corex-boot-repair` named a sample 11 days stale and
  `corex manage health` one 10 days stale, both presented as pre-crash
  evidence. It matters on a pipe as much as on the file, because awk passes
  the NUL bytes straight through to the next command. Both call sites now use
  `grep -aE`, and a unit test fails when either loses the flag.

- **Immich was killed by its own memory limit whenever a phone backed up.**
  `immich-server` held a 1g cap, which covers the node process at rest, about
  440MB, and nothing else. A video upload queues a transcode in the same
  container, ffmpeg wants 600 to 780MB, and the cgroup then killed whichever
  it reached first. When it took ffmpeg the transcode failed; when it took the
  server every upload in flight aborted, the phone retried from the start, and
  the backup never finished.

  Every kill was `CONSTRAINT_MEMCG` while the host had 24GB available and 13GB
  free, so nothing was short of memory and the limit was the whole of the
  fault. Measured over three days: seven kills, four of them ffmpeg and three
  the server itself, against `Error: Request aborted` in the API log at the
  same moments.

  The server now has 4g, machine learning 3g and the database 1g, which are
  ceilings rather than reservations and total about 8g on a 31.5GB machine.
  Machine learning was raised for a related symptom: at 1g its workers were
  recycled under load and the server logged "failed for all URLs" for face
  detection and smart search, so those jobs were lost rather than delayed. The
  CPU limit stays at one core, because transcoding is the hottest thing this
  hardware does and a backup only needs the upload to finish.

- **The UPS module reported itself missing on a box where it was installed.**
  `ups_status` decided one branch with `systemctl list-unit-files | grep -q`.
  grep -q exits at the first match, systemctl then takes SIGPIPE, and every
  caller of the module runs under `set -o pipefail`, so the pipeline returned
  141 and the branch read as "no unit file" on a box that had one. Measured on
  the server: exit 141 with pipefail, 0 without.

  The branch is gone rather than repaired. NUT installs cleanly with no device
  configured, which is what deploy leaves behind when no UPS is attached, so
  the status now asks whether a device was written to `ups.conf`. No device
  reads as MISSING, because nothing is being protected and a permanent
  UNHEALTHY is an alert that can never clear. A configured device that stops
  answering still reads as UNHEALTHY, which is a real fault.

### Changed
- **`lan-setup` no longer asks you to make this server the only resolver.**
  The previous instruction was to set the server as primary DNS and leave the
  secondary blank, because a fallback resolver races AdGuard and returns the
  Cloudflare edge for the LAN hostnames. That is true, and it left every
  device on the network with no DNS at all whenever this server was off, which
  on a typical home router means no internet until someone changes the setting
  back by hand. Most home routers resolve nothing themselves, so there is no
  fallback waiting behind that setting.

  Step 1 now states both costs and recommends setting the secondary, because
  the race can be removed per device while the outage cannot. A hosts entry is
  read before any DNS query is sent, so a listed name cannot resolve to the
  edge whatever answered first, which is what makes a secondary safe. The
  hosts step is no longer described as a workaround for VPN software.

  A new step covers phones, which have no hosts file. Immich publishes its own
  port, so pointing the app at `http://SERVER_IP:2283` skips name resolution
  entirely and with it the tunnel's 100MB body limit. Nextcloud publishes no
  port and is reachable only by hostname, so it needs a Tailscale split DNS
  rule instead: that sends only this domain to the server and leaves the rest
  of the phone's DNS alone, so the server going down costs the phone this
  domain and nothing else. The rule is printed with this server's tailnet
  address filled in when Tailscale is installed.

---

## [v3.45.0] - 2026-09-18

### Added
- **AdGuard repairs now install a strong, resource-safe filtering baseline.**
  The live server had filtering enabled but only AdGuard Home's single default
  list, leaving many app ads, trackers and telemetry domains untouched.  Once
  the setup wizard has produced `AdGuardHome.yaml`, deploy and repair preserve
  every existing list, allow rule, rewrite and setting while atomically adding
  HaGeZi Multi PRO and the size-optimized TIF Mini security list.  Repeated
  repairs are idempotent, and a permission-preserving pre-change backup remains
  beside the configuration for recovery.

  The full TIF list documents a 2 GB AdGuard Home requirement and does not fit
  this service. TIF Mini retains 186k high-value threat entries; the container
  memory ceiling rises from 256 MB to 512 MB to cover update-time compilation
  without risking a network-wide DNS outage. The manual now also states the
  DNS-layer limit plainly: YouTube serves ads and videos from shared domains,
  so reliable YouTube in-stream blocking requires a client-side solution.

---

## [v3.44.1] - 2026-09-16

### Fixed
- **A maintenance command produced a Telegram alert with nothing wrong.**
  `watchdog setup` and `kuma-seed` both stop Uptime Kuma to write its SQLite
  file safely. While it is stopped nothing pushes, so its first check on the
  way back finds nothing inside the window, marks every push monitor down and
  notifies, and Kuma then re-notifies on its resend interval until a real beat
  arrives up to a minute later.

  This was the other half of the memory alerts fixed in v3.44.0: the beat that
  opened each episode read "No heartbeat in the time window", not "Swapping
  heavily". A maintenance command opened it and the swap threshold kept it
  open. What ruled out the watchdog itself is that the other push monitors,
  written by the same script in the same cycle, lost 0, 0, 1 and 2 beats over
  the same day while memory lost 173.

  `kuma_start_after_edit` starts the container, waits for it to answer, and
  runs one watchdog cycle so every push monitor has a fresh beat before Kuma
  checks. Verified by running a full `watchdog setup` on a live box: zero
  notifications and zero missed beats, where the same operation previously
  started the cascade.

---

## [v3.44.0] - 2026-09-16

### Fixed
- **The watchdog alerted constantly about swap that was not a problem.**
  "Swapping heavily: 28% of swap is in use, and the limit is 25%" fired again
  and again on a box with 25.9GB of its 31.5GB available, swappiness at 10,
  `/proc/pressure/memory` reading 0.00 across every window, and no swap traffic
  in `vmstat`. The 592MB in swap was pages parked long ago and never wanted
  since, which is swap doing its job.

  Swap in use is a level, not a rate, and a level that never falls is an alert
  that never clears. It is corroborating detail now and never a trigger. What
  triggers is headroom (`MemAvailable`) and stalling, read from
  `/proc/pressure/memory` `some avg60`, which is the share of the last minute
  in which something was actually blocked waiting for memory. That is the
  direct measurement of what the swap figure was being used to guess at, and
  unlike swap it falls back to zero on its own.

  `WATCHDOG_MEM_STALL_PCT` defaults to 10 and is backfilled into an existing
  `/etc/corex/watchdog.conf`. Swap is still reported in both the healthy and
  the unhealthy message, so the number remains visible without being an alarm.

### Added
- **`test/run-tests.sh` runs the whole suite, not two thirds of it.** It
  covered syntax, shellcheck, bats and python, and silently omitted the
  dashboard Go tests, the frontend build with its four checks, and the login
  end-to-end script. A runner that skips a third of the checks and prints a
  green total is the shape of problem the rest of this project keeps finding.

  New targets `go`, `frontend` and `e2e`, all included in `all`. Two
  prerequisites that used to read as broken builds are handled instead of
  documented: `main.go` embeds `web/dist`, so a missing `dist` fails at setup
  with "no matching files found" and is now built first when npm can; and the
  Go toolchain image is derived from `dashboard/go.mod` rather than typed, so
  it cannot go stale the way the network list and the watchdog check count
  did. An installed docker CLI with no running daemon skips with a reason
  rather than failing.

- `test/python/test_memory.py`, seven cases driven off `/proc` fixtures rather
  than whatever state the box is in, and `test/python/test_networks.py` from
  v3.43.2 alongside it.

---

## [v3.43.2] - 2026-09-16

### Fixed
- **`network-check` warned about a network nothing needs.** With all four
  networks finally checked (v3.43.1), a box that removed the AI stack got
  `WARN ai-net: network not found`, which is a warning about a correct state
  and nothing anyone can act on. That is the self-inflicted noise of gotchas
  #15 and #62: warnings that cannot be acted on teach an operator to skim
  warnings, and then the one that matters looks like the rest.

  A missing network is a fault only when something needs it. Need is read from
  the compose files on disk rather than from a table in the diagnostic, for
  the same reason `COREX_NETWORKS` exists: a second list drifts. A network no
  installed service names is now a note, and one that some service does name
  is a warning listing exactly those services and the command to create it.

---

## [v3.43.1] - 2026-09-16

### Fixed
- **backend-net was created and then forgotten by everything else.** The
  four-network split added it to `lib/docker.sh` and to nothing else, so
  `corex manage network-check` reported three networks on a box running four,
  and `nuke-corex.sh` left one behind on every uninstall. Neither failed;
  both were quietly incomplete, which is the harder kind to notice.

  `COREX_NETWORKS` in `lib/common.sh` is the list now. The installer creates
  from it and the diagnostic iterates it. `nuke-corex.sh` keeps a literal copy
  because it is standalone by design and sources nothing, the same rule as its
  logging functions, so a unit test compares the two and fails when they
  drift. `NUKE.md` was saying the same wrong thing and now does not.

- **`corex manage watchdog show` reported "7 of 6" registered checks.** The
  expected count was a literal typed beside the list it describes, so adding
  the Traefik Routing check made a correct install read as broken. It is
  counted from `WATCHDOG_CHECKS`.

---

## [v3.43.0] - 2026-09-16

### Fixed
- **Traefik no longer downloads its plugin at every start, so a DNS gap cannot
  take routing down.** v3.42.0 diagnosed the outage and left the fix open. This
  is the fix.

  The Sablier middleware source is vendored at `vendor/traefik-plugins`, in the
  layout Traefik expects under `/plugins-local/src`, and `traefik.yml` names it
  through `experimental.localPlugins`, which reads from disk and never contacts
  plugins.traefik.io. Every vendored file matches both the upstream v1.3.0 tag
  and the copy the live server was already running, so the code is the same
  code and only the delivery changed.

  Both halves were measured on a throwaway Traefik 3.6.25 whose DNS pointed at
  an unroutable address, and then again on the live box by stopping AdGuard and
  restarting Traefik, which is exactly what caused the outage:

  | Configuration | Result under dead DNS |
  |---|---|
  | `localPlugins` | "Plugins loaded", middleware enabled, router enabled |
  | `plugins` | "Plugins are disabled because an error has occurred", 404 |

  Traefik refuses to start when `localPlugins` names a source it cannot read,
  and a Traefik that does not start takes every route down rather than two. So
  the block is written only after the files are confirmed on disk, and the
  download path stays reachable as a fallback that announces itself.

### Added
- **The resource watchdog checks Traefik's routing, not only container state.**
  The outage that prompted it had every container healthy for hours while two
  hostnames answered 404, so nothing on the box reported a fault. The new
  Traefik Routing monitor reads `/api/http/routers` and pushes down when any
  router is not enabled, naming the router and quoting Traefik's own reason.

  The reason is the point. "grafana is 404" sends the reader to Grafana;
  "invalid middleware type or middleware does not exist" sends them to the
  middleware that did not load, which is where the fault is. It also covers
  gotcha #44, where a router names a middleware whose container is gone.

  An unreachable API is reported as unverifiable rather than passed off as
  healthy, and a box with no Traefik says so instead of alerting forever.

---

## [v3.42.0] - 2026-09-16

### Fixed
- **Grafana and Portainer were both serving 404.** Not a routing mistake and
  not cold start misbehaving: Traefik downloads the Sablier middleware from
  plugins.traefik.io at startup, that download failed, and Traefik responds to
  a failed plugin load by disabling plugins entirely. Every router naming one
  then reports "invalid middleware type or middleware does not exist" and
  answers 404, which is gotcha #44 arriving from the static config rather than
  from a missing container.

  It failed because AdGuard was restarting during a repair and Traefik came up
  in the DNS gap. Nothing pointed at the cause: the routers existed, Authelia
  was healthy, the containers were fine, and Traefik logged the real reason
  once at startup and never again. Restarting Traefik once DNS worked restored
  both, grafana to its expected 302 to the sign-in portal and portainer to 200.

### Changed
- **Traefik's plugin cache is kept on disk.** It makes the cache inspectable
  and survives a container recreate.

  It does **not** make startup independent of the network, which is why it was
  added, and the measurement says otherwise: with the cache populated at 3.3MB,
  stopping AdGuard and restarting Traefik reproduced the failure exactly and
  both services returned to 404. Traefik calls the plugin service on every
  start whatever is cached. The comment and the test say that rather than the
  thing that sounded right, because a claim nobody re-measured is how a
  feature comes to be documented and absent (gotcha #63).

  The real fix is `experimental.localPlugins`, which reads the plugin from disk
  and never calls out. That is a static-config change worth making deliberately:
  getting it wrong takes all routing down rather than two services.

---

## [v3.41.0] - 2026-09-16

### Fixed
- **Uptime Kuma had never been monitored, by itself or anything else.** Seeding
  writes directly into Kuma's SQLite database, so Kuma is stopped for the
  duration, and the seeder only creates a monitor for a hostname that answers
  now. Its own hostname therefore could not answer during the only window in
  which its monitor would have been created, and it was skipped on every run
  since the feature shipped. The one service whose entire job is noticing that
  something is down had nothing watching it.

  The precheck exists so that a deliberately stopped component does not get a
  permanently DOWN monitor and train the operator to ignore alerts. That
  reasoning does not apply to the container the seeder has just stopped itself,
  so its own check is exempt. 13 monitors to 14.

---

## [v3.40.0] - 2026-09-16

### Fixed
- **The whole suite is green: 186 unit and 56 smoke, nothing failing.** It had
  been carrying a documented baseline of 21 known failures for long enough that
  the number was treated as furniture, and comparing a new run against it was
  being reported as success. Every one of the remaining five turned out to be
  the test being wrong rather than the code, and each accused working code of a
  specific bug.

- **Four tests broke their own shell quoting.** They ran
  `bash -c "echo '$body' | grep -c ..."`, which falls apart the moment the
  extracted body contains a single quote, and the body did: the Stalwart
  function being checked holds `'{{.State.StartedAt}}'`. The command then
  failed to parse, `$output` was a shell error rather than a count, and the
  comparison against `"0"` failed. They use `printf` into `grep` now, with no
  round trip through a nested quoting context.

- **One test was reading its own documentation.** It checked that cloudflared
  resolves its token before removing the container, by finding the line numbers
  of each. The comment above that function explains the original bug and
  therefore contains the words `docker rm -f cloudflared`, so the search found
  the removal on a comment line, placed it before the token resolution, and
  reported a fix that has been in place for releases as missing. It reads code
  lines only.

- **One asserted an opinion that had since changed.** The Authelia check named
  portainer, grafana and auth as protected hostnames. Portainer stopped being
  protected when it moved to cold start, and the list is grafana, adguard and
  n8n now. It reads `AUTHELIA_DEFAULT_PROTECT` instead of naming services, so
  it cannot go stale again. Deny-by-default makes this worth checking properly:
  a hostname absent from the rules is refused outright with no sign-in that
  fixes it (gotcha #58).

---

## [v3.39.0] - 2026-09-16

### Fixed
- **An unreadable state.json counted as a finished installation.** `state_init`
  returned early when the file merely existed, without asking whether it could
  be read. A zero-length or truncated `state.json` therefore passed as
  initialised: every `state_get` answered nothing and the box reported no
  services while running thirty containers.

  That is gotcha #24's symptom arriving by a different road, and it is
  reachable on this hardware, which loses power without flushing (gotcha #16).
  An empty file is exactly what that leaves behind. The check is now existing
  **and parseable**, and a file that cannot be parsed is moved aside rather
  than overwritten, because it holds nothing worth keeping but is still
  evidence. `state_set` writes atomically through mktemp and mv, so a
  half-written file is never observable and this cannot fire mid-write on a
  healthy box.

- **Fifteen state tests had never once run.** Their setup built a temp file
  with `mktemp /tmp/corex-test-state-XXXXXX.json`. GNU mktemp allows trailing
  text after the X block and BusyBox does not, answering "Invalid argument",
  and the suite runs in a BusyBox container. One line failed setup for the
  whole file, which then reported as fifteen separate state bugs that did not
  exist, and sat in the "known failures" baseline long enough to be treated as
  furniture.

- **A test that asserted a guess rather than the design.** It required
  `services.traefik.installed` to be `"true"` or `"false"` on a fresh state,
  with a comment conceding it "could be true or false depending on design". It
  is neither: `state_init` writes an empty services object, so the value is
  null and always has been. It now checks the contract the rest of the file
  depends on, that a fresh state records nothing as installed, which is why
  `state_list_installed` comes back empty and why marking traefik installed
  before it is deployed would make doctor believe in a service that is not
  there.

- **A test that accused working code of rotating credentials.** It checked that
  a module reads back a persisted secret before generating one, which is the
  right property, by matching three blessed variable names. calcom guards with
  `[[ -s "$env_file" ]]` and keeper with `[[ ! -s "$file" ]]`, so both were
  reported as regenerating secrets on every run while both are correct. It
  matches the shape now. A test that names the variables it will accept fails
  the next module that picks a different name, and the failure it prints
  accuses working code of the Stalwart bug (gotcha #3).

  Unit failures go from 21 to 5.

---

## [v3.38.0] - 2026-09-16

### Added
- **An Updates section, so "what needs attention today" has an answer.** The
  information already existed, one badge at a time across the service cards,
  which answers "is this one current" and never answers the question people
  actually open a dashboard with. Per-service update, Update all when more than
  one is waiting, and a count in the nav.

  Services whose registry could not be reached are listed separately rather
  than folded into either number. An unreachable registry is not "up to date",
  and flattening it would make the count one people learn to ignore, which is
  the whole value of having one.

- **The Ubuntu upgrade has a surface and a number.** `os-upgrade` already
  existed as a supervised maintenance task, behind step-up auth, refusing to
  start above 85C, on a dirty dpkg, or within fifteen minutes of boot. What was
  missing was any way to see that anything was pending.

  `os_updates()` in `agent/corex_metrics.py` reports both figures, because they
  disagree on purpose. `apt-check` says what unattended upgrades would install
  tonight, and CoreX deliberately holds back `linux-*`, `libc6`, `libc-bin`,
  `systemd` and `udev` (gotcha #18), since a kernel upgrade interrupted by a
  thermal trip can leave the machine unbootable. So "4 upgradable" and "0 can
  be applied immediately" are both true at once, and the held count is the one
  the supervised upgrade exists for. Measured on a live box: total 4, auto 0,
  held 4. The card says which is which rather than presenting one number and
  letting the other look like a contradiction.

---

## [v3.37.0] - 2026-09-16

### Changed
- **The service groups are tabs, and a select on a phone.** Stacked sections
  meant the group you cared about could be three screens down, and on a phone
  that is most of them. Tabs on a wide screen, because all four are visible at
  once and cost one click.

  A native select below that breakpoint rather than the same tabs shrunk down:
  four targets side by side at 360px are either too small to hit reliably or
  they wrap onto a second row and push the cards off the fold. A select is also
  the control a phone already knows how to present full screen.

  Each tab carries its own count, an empty group is not offered at all, and
  choosing a group that then empties falls back to All rather than leaving the
  reader on a blank page. That last case is the common one: you open "Needs
  attention", the service repairs itself, and the group you are standing in
  disappears.

### Fixed
- **The new filter state was added below two early returns.** `ServicesTab`
  returns early while loading and while the list is empty, so hooks placed
  after those are skipped on the first render and called on the next one. React
  answers that with "rendered more hooks than during the previous render", and
  the moment it would have happened is the ordinary one: the first poll
  arriving and turning an empty list into a populated one.

  Caught by reading the component rather than by any check. The build's render
  pass mounts each tab with data and with the server down, and neither of those
  crosses the empty-to-populated transition that breaks it, which is worth
  knowing about what that check does and does not cover.

---

## [v3.36.0] - 2026-09-16

### Changed
- **Start and Stop are one switch.** They were never two actions; they are one
  piece of state, and a pair of buttons asks the reader to work out which one
  is currently true before pressing either. The switch says it.

  It drives the same pair underneath, enable and disable, which write the
  restart policy and `state.json` so the box comes back the way it was left. A
  bare docker stop looks identical in the moment and is undone by the next
  reboot (gotcha #30). Restart and Repair stay as buttons, because those are
  verbs rather than states.

  The switch is written rather than pulled in: Radix is not a dependency of
  this app, and adding one for a control this small would put a package between
  the operator and the button that stops their file server. It is a checkbox
  underneath, so it focuses, toggles on space, and announces itself. It also
  shows a pending state, because the action behind it takes several seconds and
  the natural reading of nothing happening is that the click was missed.

- **Services are grouped by what is true of them**, rather than listed in one
  block: Running, Sleeping, Needs attention, Switched off. Empty groups are not
  drawn.

  Sleeping is its own group on purpose. Cold mode stops a container deliberately
  and wakes it on the next request, so filing it under stopped would report a
  working service as a problem. That is the same mistake the monitoring module
  made for months, fixed in v3.35.0, and it should not be reintroduced by the
  page that displays the result.

---

## [v3.35.0] - 2026-09-16

### Added
- **A rung below shedding, so the guardian stops services last instead of
  first.** The warn band logged "no action" and did nothing, which meant the
  first thing the guardian ever did was stop containers. Nobody notices a clock
  step; everybody notices Nextcloud disappearing. The warn band now lowers the
  CPU ceiling, the cooling path raises it again, and shedding is unchanged
  underneath.

  Measured end to end by forcing the band: the ceiling walked 3000 to 2700 to
  2400 to 2100 MHz after the three-sample hysteresis, then back up and stopped
  exactly at the operator's configured value. Every core moved, not just cpu0,
  which matters because writing one policy leaves the hot cores untouched and
  looks like the step did nothing.

- **Self-recovery, so a wedged box fixes itself.** Two failures that look
  identical from outside and need opposite answers. A kernel hang cannot be
  fixed by software on the machine, because no software on the machine is
  running, so the board's watchdog is enabled and systemd pets it; if systemd
  stops, the hardware resets. Services being down while the box is fine is
  fixable in software, so a healer restarts what is actually broken and reboots
  only after that has failed for long enough to mean something else is wrong,
  with a cooldown held on disk so a reboot loop cannot start.

  On this hardware the watchdog is `sp5100_tco`; the module is probed rather
  than assumed, because loading the wrong one does nothing at all: no device
  appears, systemd runs without a watchdog, and nothing says so.

### Fixed
- **A deliberately sleeping service reported as broken, forever.** Cold mode
  stops containers on purpose and `docker stop` SIGKILLs anything that does not
  exit within the timeout, so a slept container exits 137. The monitoring
  module's check accepted only exit code 0, so it reported UNHEALTHY
  permanently on a perfectly working box.

  That was harmless while nothing acted on it. The healer added above would
  have restarted a healthy service every five minutes and then rebooted the
  machine every six hours, forever, which is the exact failure the healer
  exists to prevent. Found by running it.

  The logic now lives in one helper rather than one copy per module, which is
  how the two drifted: portainer accepted 0, 2 and 143 while monitoring
  accepted only 0. `OOMKilled` is still what separates a deliberate stop from a
  container killed for memory, since both exit 137.

- **The critical band sheds containers without lowering the clock.** A
  full-core encode took the box from 56C to 92.6C between two samples, so the
  band went from normal straight to critical and the new warn rung never ran.
  Every band above warn drops the ceiling now. Same load, before and after: 38
  containers shed, then 4, with the temperature held around 75C instead of
  reaching 92.6C.

- **The guardian sampled slower than the hardware heats.** Gotcha #47 measured
  ten degrees in fifteen seconds on this class of machine and the guardian was
  left on a thirty second timer anyway, which is how a spike skips the gentle
  rung entirely. Ten seconds now. The normal path is cheap by design: read one
  sensor, check an empty list, maybe write a sysfs file.

---

## [v3.34.0] - 2026-09-15

### Added
- **`corex manage network-check` now reports the wired link speed and says
  which end is limiting it.** "Uploads are slow" is usually answered here and
  almost never looks like a fault: nothing errors, every service responds, and
  the only evidence is a number nobody reads.

  Found on a live box whose card offers gigabit while the router port offers
  only 100Mb. That caps every transfer through the server at about 12MB/s, and
  it was invisible: no errors on the interface, no dropped packets, every
  service healthy. Measured from a laptop on the same network, 3.1MB/s up and
  5.7MB/s down.

  The check compares what the card advertises against what the link partner
  advertises, because those two numbers say which end to change. A server whose
  card offers gigabit is not the thing to replace, and telling someone to buy a
  cable when the port is the problem wastes their afternoon. It names the cable
  when both ends offer gigabit and negotiated less, the port when only one end
  offers it, and the card when the card cannot.

  It degrades quietly where `ethtool` is not installed, rather than taking the
  rest of the network check down.

---

## [v3.33.0] - 2026-09-15

### Added
- **`corex manage video-fix`, because iPhone video does not play in the
  Nextcloud app and never has.** Every video an iPhone records is a `.mov`
  whose container is QuickTime, and HTML5 video will not play a QuickTime
  container. The H.264 and AAC inside decode in hardware on every device, so
  the file is intact and only the wrapper is refused. Nextcloud reports the
  mimetype correctly, the browser refuses it correctly, and nothing is broken
  at any layer.

  This gets reported as a size problem, because the files people notice are the
  big ones, and size has nothing to do with it. Everything measurable said the
  server was healthy: correct mimetype in the database, `206` to a ranged
  request, a seek three gigabytes into a 3.8GB file answering in 68ms, 105MB/s
  sustained on the LAN, and not one error in the log.

  The command reports by default and changes nothing. `--apply` rewraps the
  streams into an MP4 container with `-c copy`: no decode, no re-encode, no
  quality change. Eight files, 24.7GB, took 128 seconds and peaked at 73.9C,
  which is below the warn threshold and nowhere near the shed one. A re-encode
  of the same library would take hours at full load, so it will never do one: a
  file whose streams MP4 cannot legally hold is reported and left alone.

  It decides from the file's own bytes rather than its extension, since plenty
  of `.mov` files are already MP4 inside. The original is kept until the new
  file is verified to hold the same duration, and Nextcloud is told to rescan
  so its library matches what is on disk.

### Fixed
- **The LAN allowlist assumed a /24 and did not say so.** It derived the
  allowed range from `SERVER_IP` by zeroing the last octet, which is right in
  most houses and silently wrong everywhere else. On the /22 a mesh system
  hands out, most of the wifi falls outside the range, so a LAN-only service
  answers 403 to a device sitting in the same room. There is no remedy from the
  client side for that and nothing reported which range had been chosen, so it
  reads as the service being broken. The mask now comes from the interface that
  actually holds `SERVER_IP`, found by address rather than by name so a Docker
  bridge cannot be mistaken for the LAN, with the old behaviour as a fallback
  that says it is guessing.

- **Immich could not upload large video away from home, and said nothing
  useful.** Gotcha #12 set Nextcloud's chunk size to 10MB because Cloudflare
  refuses a request body over 100MB. The same limit applies to everything
  published through the tunnel, and Immich sends each photo or video as one
  body, so a 1GB clip is one 1GB body. Measured with a 150MB upload to the same
  hostname: `201 Created` at 112MB/s direct to the LAN address, and `413`
  through the tunnel, aborted after 3.2MB.

  Nothing appears in the Immich log, because the request never reaches Immich.
  From the phone it is a failed upload with no reason, and it only happens away
  from home, which makes it read as a flaky network. There is no server-side
  fix: the limit belongs to the CDN, paid plans raise it rather than removing
  it, and an application that does not chunk cannot be made to. The credentials
  file now says this plainly, with the measurement and the two paths that work.

---

## [v3.32.0] - 2026-09-15

### Fixed
- **Every install had its own DNS pointed away from itself.** `adguard_deploy`
  wrote two public resolvers into `/etc/resolv.conf` and locked the file, which
  is right as a bootstrap, since AdGuard is not running yet and a box with no
  DNS cannot pull the image that would give it DNS. Nothing ever switched it
  back, so those two lines were the permanent configuration of every CoreX
  install.

  Measured on a live server, asking it for a service it was itself running:
  5.03s of DNS and 6.60s in total, against 0.04s pinned to the LAN address and
  0.01s straight to the container. The 5.03s is a resolver timeout, paid on
  every request the box makes to itself, which then leaves over the internet and
  returns through the tunnel. Uptime Kuma runs on the box, so its checks took
  that path too, and anything restricted to the LAN is answered 403 through the
  tunnel and could never pass its own monitor.

  The switch now happens once AdGuard is up, and it proves the end state rather
  than the precondition: it writes the file, runs a real lookup, and puts the
  public resolvers back if that lookup fails. AdGuard can hold port 53 and still
  not resolve, and writing a resolver the box cannot use is worse than leaving
  it wrong, because it cannot then pull the image that would repair AdGuard.
  Loopback rather than the LAN address, so it survives the machine changing IP,
  and no public fallback on purpose: glibc only falls through after a timeout,
  so a slow AdGuard would bring the slow path back at random. The recovery
  commands are written into the file, where they will be read at the moment they
  are needed.

  Verified by breaking it deliberately on a running box and repairing: 5.04s to
  the public edge before, 0.0012s to the LAN address after.

- **A new Jellyfin was published to the internet with an unclaimed setup
  wizard.** The first visit to a fresh install has no password and whoever
  finishes it becomes the administrator. That would be survivable if the
  hostname were a secret, and it is not: issuing its certificate publishes the
  name to the public Certificate Transparency logs, so it is discoverable within
  minutes by anyone, without guessing. A new install now starts restricted to
  the local network and prints the two commands that publish it once an account
  exists. Only on a first install, so an operator who has deliberately published
  it is not overruled on every repair.

- **Compose generation reached the network.** The static ffmpeg fetch was placed
  in `_nextcloud_write_compose`, which both deploy and repair call, so
  `corex manage repair nextcloud`, the command someone runs when the service is
  already broken, depended on a 145MB transfer completing. It also turned the
  smoke suite into a download. The fetch moved to `_dirs`, where preparing the
  filesystem belongs, `COREX_NO_DOWNLOADS=1` declines it for an air-gapped
  install or a test, and a connect timeout means a dead network fails instead of
  hanging.

- **The AdGuard readiness wait ran where there was no AdGuard.** Polling for
  port 53 is correct on a real box and pure delay anywhere else, and it took the
  smoke suite from 19 seconds to 141. It is gated on the container actually
  being there.

### Changed
- **The installer explains the one answer that cannot be changed by rerunning
  it.** The mode screen asked "How do you want to access your services?" and
  offered three one-line options, so choosing LAN-only without knowing it drops
  thirteen services was easy and had to be reinstalled to undo. It now says what
  each choice means, that a domain has to be managed by Cloudflare and needs no
  router configuration or static IP, which services are unavailable without one
  and why, and that adding a domain later is one command rather than a
  reinstall.

  The count and the list are read from the modules rather than written down. A
  number typed into that screen is wrong the first time a module is added, and
  nothing fails when it drifts: the wizard simply tells the next person
  something untrue at the one point where they cannot check it. The first draft
  of this entry said nine, and the modules said thirteen.

  The domain and email prompts say what a valid answer looks like, what is
  rejected and why. The domain prompt shows the shape to type and the shape not
  to, since pasting from a browser address bar is the usual mistake, and the
  email prompt says what the address is actually for.

---

## [v3.31.0] - 2026-09-15

### Added
- **Video thumbnails in Nextcloud, so a file list of recordings is browsable.**
  The upstream image carries no ffmpeg and Nextcloud's default provider list
  has no Movie entry, so every video showed the same generic icon whatever
  else was configured. Both are fixed, and the cost is close to nothing:
  extracting one frame 60 seconds into a 3.5 GB recording moved the CPU from
  59.5C to 60.0C, because seeking to a timestamp decodes a fraction of a
  second rather than the file.

  A static ffmpeg is fetched and mounted rather than baked into a derived
  image. Nextcloud then keeps tracking its pinned tag and repair stays a pull,
  which matters because building is the hottest thing this project does and
  the one workload that has actually tripped this hardware (gotcha #31). A
  feature worth a thumbnail is not worth a compile on every repair.

  Setting the provider list at all replaces the default rather than adding to
  it, so the image and PDF providers are named again alongside Movie. Without
  that, turning on video thumbnails turns off every other kind.

### Fixed
- **A bind mount whose source file is absent becomes a directory.** Naming one
  does not fail: Docker creates a directory at that path, so the container
  gets a directory where it expects an executable and every preview fails with
  an error pointing at Nextcloud rather than at the mount. The mount is now
  emitted only when the binary is present and runs, which is the same rule the
  Jellyfin module applies to `/dev/dri`. A failed fetch leaves no mount and
  says so.

- **Eight preview providers were stored with doubled backslashes.** In bash,
  `'OC\\Preview\\PNG'` inside single quotes is a literal string with two
  backslashes in each position, so occ stored a class name that resolves to
  nothing. The check that looks right is what makes this expensive: reading
  the setting back shows eight providers configured, `occ` exits 0 for every
  one, and no preview is ever generated for any file type, including the ones
  that worked before the list was set.

  Single quotes are what made it look safe, since they usually mean what is
  written is what is stored. A backslash is the exception worth remembering,
  because `\\` is two characters there and one almost everywhere else.

---

## [v3.30.0] - 2026-09-15

### Added
- **Jellyfin, for watching long video that already lives in Nextcloud.**
  Nextcloud serves a video file correctly and has no notion of a library: no
  resume across devices, no per-person progress, no scrub preview, no playback
  speed. On a three hour lecture, resume is the whole feature. The module reads
  the Nextcloud data directory in place, so nothing is copied, moved or
  duplicated, and a file uploaded through Nextcloud appears in the library.

  The design target is Direct Play for everything, and it is worth being exact
  about why rather than treating it as a preference. Measured on the library
  this was built for: 8 files, 25 GB, H.264 High at 1920x1080 in yuv420p with
  AAC-LC stereo, 2.77 Mbps, 11,866 seconds each. Every one of them is a
  fragmented MP4 whose atom order is `ftyp moov moof mdat`, so the index is at
  the front and both start and seek are immediate. iPhone, iPad, Safari and
  Swiftfin hardware-decode that exact combination, which means the server reads
  bytes off the disk and sends them and the CPU stays near idle.

  That matters because transcoding is the one workload that can take this class
  of hardware down. A local build already reached 96.4C and shed twelve
  containers (gotcha #31), and a thermal trip leaves no kernel log at all
  (gotcha #17). Compressing video on sixteen cores is the same shape of load. So
  two guards ship with it: `/dev/dri` is passed through when the host has it, so
  anything that does need converting lands on the integrated GPU rather than the
  cores, and the CPU limit is a quarter of the machine, which keeps a runaway
  software transcode inside the thermal guardian's shed band rather than past
  it.

  Pinned to `jellyfin/jellyfin:12.0`. The 10.11 line was last rebuilt on
  2026-06-06 while 12.x continued, which is gotcha #26 exactly: a tag that
  stops moving is quieter than one that moves too fast, and tracking it would
  have frozen the server three months behind while every check reported success.

  The container runs as uid 33 rather than root. Nextcloud's data root is 0770
  www-data, so nothing outside uid or gid 33 can traverse into it at all, and
  matching the uid is what makes a read-only mount of that tree readable without
  handing the container root. Read-only is not a nicety either: Nextcloud tracks
  every file it owns in its own database, so a second process writing there
  produces files the web UI cannot see until someone runs a scan by hand. The
  supplementary groups for `/dev/dri` are read from the host rather than
  hardcoded, because render is 993 on one box and 104 on another, and a wrong
  number is not an error, it is a device the container can see and cannot open.

  Not behind the shared login, and deliberately absent from
  `AUTHELIA_DEFAULT_PROTECT`. Authelia answers an unauthenticated request with a
  browser redirect, and Swiftfin, Infuse and the Apple TV client cannot follow
  one, so the middleware would break every native app while adding nothing:
  Jellyfin has its own accounts. The same reasoning already excludes Nextcloud
  and Vaultwarden (gotcha #44).

  The LAN allowlist is wired up instead, and a fresh install needs it. The first
  visit to a new server is an unauthenticated setup wizard that claims it, and
  issuing the certificate publishes the hostname to the Certificate Transparency
  logs (gotcha #28), so "nobody knows the name" stops being true within minutes
  of deploying. `corex manage lan-only add jellyfin` refuses the request from
  the tunnel while leaving it reachable from home. Verified both ways on a live
  box: 403 arriving through Cloudflare, 200 at 130ms direct on the LAN, against
  a Let's Encrypt certificate issued over DNS-01 for the new hostname with no
  Cloudflare configuration of any kind, because the tunnel already points a
  wildcard at Traefik (gotcha #27).

### Fixed
- **A generated block lost its trailing newline and welded the next key onto
  it.** Command substitution strips every trailing newline, so a helper that
  ended with one could not be followed by another key on the next heredoc line:
  the newline was gone by the time it was interpolated. The compose file came
  out holding `- "44"    volumes:` on a single line, and Docker reported
  `did not find expected key` against a line number rather than a cause.

  Every block is complete on its own now, including its own key, and the heredoc
  gives each one a line of its own, so an empty block leaves a blank line that
  YAML ignores rather than eating the key after it. This is the shape
  `sso_label_for` already relies on.

  What makes it worth a test rather than a fix: five assertions over that file
  passed with the bug present, because grep finds a string just as well on a
  joined line. The compose file has to be parsed, and parsed both with the
  optional block present and with it absent, since the empty case is where a
  stripped newline eats the key after it. Confirmed by putting the bug back and
  watching only the new check fail.

---

## [v3.29.0] - 2026-09-07

### Fixed
- **Reclaim offered space it could not free, and the build cache had never once
  been pruned.** `--filter until=` reclaims nothing on this Docker. Gotcha #50
  established that for `docker image prune` and removed it there; it stayed on
  `docker builder prune`, where it did the same thing. Measured on Docker
  29.8.0: the filtered prune removed 0B twice, the unfiltered one removed
  8.477GB, and the root filesystem went from 68G free to 76G on that single
  command. So the cache grew without bound while the button reported 2.92GB
  available and delivered none of it, which is exactly the fault gotcha #50 was
  written about.

  The cleanup takes all reclaimable cache now, and the age limit is gone rather
  than corrected: build cache is regenerable, so removing it costs one slower
  build, and an age policy only made sense while the filter worked.
  `docker_purgeable` stopped splitting the cache by age at the same time,
  because its entire purpose is that the button's number and the command's
  behaviour come from one place. Verified end to end on a throwaway build: it
  offered 363.9MiB, reclaimed 363.9MiB, and left 0B eligible.

  What let this survive a fix aimed at it: the cleanup was already printing
  `docker reports 0B removed` and `Still eligible: 3.0GiB` on the same run.
  Those two lines together say the filter is not working, and there was never
  an error to find, only a disagreement between two of the command's own
  numbers.

- **The agent logged about 10,000 unauthorised requests in four days, all of
  them its own health check.** The dashboard answers "can the buttons work" by
  dialling the agent socket and closing it without sending anything. On the
  agent side an empty read becomes an empty object, which has no token and no
  action, so it went through the token check and was logged as
  `refused None None: unauthorised` at roughly sixteen lines a minute. The one
  genuine refusal in that window, a `stop traefik` with a bad token, was
  indistinguishable from the noise, which is gotcha #15's lesson repeated.

  An empty payload is answered without being logged. Nothing is authorised by
  that path and any payload at all still goes through the token check. Verified
  both ways: an empty probe adds no line, and a real bad-token request still
  logs.

### Changed
- Two contract tests, each confirmed by reintroducing the defect: one fails if
  any prune regains an `until=` filter, the other if `docker_purgeable` starts
  modelling an age limit the cleanup does not apply. The second one initially
  could not fail at all, because its pattern omitted a quote and so matched
  nothing.

---

## [v3.28.1] - 2026-09-07

### Fixed
- **A browser sign-in dialog reappeared endlessly over any service behind the
  shared login.** The trigger is an `Authorization` header on the request.
  Authelia's forward-auth endpoint defaults to a strategy list that inspects
  that header, and when it cannot authenticate it the reply is 401 with
  `WWW-Authenticate: Basic`, which is what makes a browser show its own
  dialog. A browser that has ever cached a basic credential for the hostname
  resends it on every request, so the dialog returns as fast as the page
  retries: measured at 325 challenges in thirty minutes on n8n, peaking at 113
  a minute, each one logged as "failed to find the password in the decoded
  basic value as it was empty".

  Nothing the operator types into that dialog can help, because Authelia is
  not offering its own credentials there. The forward-auth endpoint is now
  pinned to cookie sessions only, so the header is never inspected and the
  challenge is never sent. Removed rather than reordered: nothing here
  authenticates to Authelia by header, and a proxy that consumes an
  `Authorization` header is taking one that may have been meant for the
  application behind it. Grafana and AdGuard were affected identically and are
  fixed by the same change.

  A contract test fails if the strategy list is absent, and also if a header
  strategy is added back alongside the cookie one. Both were confirmed by
  reintroducing them.

---

## [v3.28.0] - 2026-09-06

### Fixed
- **One of n8n's two hostnames was hard-denied by the shared login, webhooks
  included.** n8n answers on a second hostname because a browser blocklist
  flagged the obvious one, so its Traefik router carries a rule for both.
  Authelia's protected list was built as one entry per service, named after
  the module, so it knew the first hostname and had never heard of the second.
  With `default_policy: deny` that is not "unprotected", it is refused: the
  second name returned 403 to everything, its webhook bypass included, with no
  sign-in that could fix it and nothing reaching n8n to be logged.

  Measured before and after on the second hostname: the root was 403 and is
  now a 302 to the portal, `/webhook/<id>` was 403 and now reaches n8n, and
  `/healthz` was 403 and now answers 200.

  The module is the authority on its own hostnames, so it is asked.
  `_authelia_hostnames_for` calls `<svc>_hostnames` where a module declares it
  and falls back to the module name otherwise, and both the protected list and
  the bypass block expand every hostname. Two contract tests cover it, each
  confirmed by reintroducing the defect: one fails when a multi-hostname
  module declares no `<svc>_hostnames`, the other asserts the helper's shape,
  because the first version of the fix built its module path in the same
  `local` statement that declared the variable it referenced, which expands
  empty, so it fell back to the module name and looked exactly like a working
  fix while changing nothing.

- **The v3.26.0 Vaultwarden dump fix had never run.** It shipped in the
  release and the box was still executing the previously generated
  `/usr/local/bin/corex-backup.sh`, so the vault still had no consistent dump
  and no snapshot contained `vaultwarden.db`. `corex manage maintenance setup`
  regenerates the generated scripts and the next run produced it. This is
  gotcha #22 in the place it costs the most: a released fix to a generated
  script reaches nothing until the script is regenerated.

- **`release-notes.py` checked only the first match of each forbidden
  pattern.** With the loopback allowlist added in v3.27.0, an allowed literal
  early in the body would stop the scan and a real address further down would
  publish. It iterates every match now, and both cases are covered.

### Verified
- **The other half of the restore.** Gotcha #52 covered the file restore and
  one Postgres dump; this covers MariaDB and SQLite. Restoring the dump
  directory alone takes 1 second rather than the whole 42 GiB.

  `nextcloud-db.sql.gz` into a throwaway engine of the same image: 254 tables
  on both sides, 249 row counts identical, 5 higher on live, none lower, none
  missing, none extra. All five are append-only, so growth since the dump is
  the only acceptable direction and the only one seen.

  For SQLite, an integrity check says a file parses, not that the application
  will accept it, so the restored vault was put in a scratch data directory
  and Vaultwarden was started against it: `/alive` 200, configuration serving,
  zero error lines, 598 entries before and after and matching live exactly.
  The Uptime Kuma dump checked the same way at 18 monitors and 34,730
  heartbeats.

  Three of these checks passed while measuring nothing before they were
  fixed, which is recorded in gotcha #59: a diff of two empty query results
  reported every table as matching, an `--all-databases` load moves the root
  credential part way through so assuming either password gives a misleading
  "Access denied", and a health probe built on `wget` reported failure from an
  image that has no `wget` while the application had in fact started.

---

## [v3.27.0] - 2026-09-06

### Added
- **A fourth Docker network, `backend-net`, and the databases moved onto it.**
  proxy-net had 25 members, and six of them were databases and caches:
  `nextcloud-db`, `nextcloud-redis`, `immich-db`, `immich-redis`, `immich-ml`
  and `calcom-db`. Docker's embedded DNS resolves container names across a
  shared network, so anything that got into any one web application could open
  every other application's database directly, by name, with no routing to
  arrange.

  Redis was the worst of the engines, and the measurement is the argument:
  `occ config:system:get redis` returns an empty password, because on a
  private network it did not need one. That assumption was what was wrong.

  Each database and cache now shares `backend-net` with only the application
  that owns it. The application keeps both networks; the database keeps one.
  proxy-net is down to 17 members. Verified by attaching a throwaway container
  to each network in turn: proxy-net cannot reach any of them, backend-net
  can, and Nextcloud, Immich and Cal.com all report healthy with their data
  intact.

  `nextcloud-whiteboard` deliberately stays on proxy-net, because it has a
  Traefik router of its own and reaches the app by name there. `keeper`
  bundles its PostgreSQL and Redis inside the application container, so it has
  nothing to move.

- **Three contract tests covering network placement and port binding**, each
  confirmed by reintroducing the defect it exists to catch.

### Fixed
- **Prometheus answered the whole LAN, and `ufw status` listed no rule for
  it.** Docker writes its own DNAT and forward rules for a published port, and
  they are consulted before the filter chain UFW manages, so `ufw allow`
  governs host services and says nothing about container ones. 9090 was tested
  as reachable from a second machine while having no rule at all.

  Prometheus authenticates nothing, its console enumerates every target and
  label on the box, and its API can delete series, so "LAN only" was never a
  small exposure. It binds to `127.0.0.1` now, which is what actually closes a
  port, and `monitoring_firewall` deletes the 9090 rule rather than merely not
  adding it, because a box installed earlier has that rule and a rule with
  nothing behind it is all of the exposure and none of the service. Grafana
  reaches Prometheus over `monitoring-net` and never used the published port,
  so nothing was lost. Confirmed closed from off-box and still working on
  loopback.

### Changed
- The recovery runbook no longer assumes GnuPG is installed. It is not on
  macOS by default, which is the kind of thing worth knowing before a recovery
  rather than during one, so the runbook now gives a container one-liner that
  needs nothing but a container runtime.

---

## [v3.26.0] - 2026-09-06

### Added
- **`/etc/corex/backup.conf` is written, having been read by three scripts and
  created by none.** `corex-backup.sh`, `corex-restore.sh` and the maintenance
  runner all sourced it when present, so the indirection was already in place
  and the file had never existed on any install. Every script carried the path
  as a constant instead, which meant moving the repository was three edits
  that had to agree. It is written by `phase6_backup` and regenerated by
  `corex manage maintenance setup`, and a `BACKUP_ROOT` already in the file
  wins, because an operator who moved the repository must not have it moved
  back by a repair.

- **Prometheus scrapes itself.** Nothing anywhere could see
  `prometheus_tsdb_blocks_loaded` or
  `prometheus_tsdb_wal_truncations_failed_total`, which is how the fault below
  ran unnoticed while every outward sign was healthy.

- **The credentials file can now leave the box, because the backup cannot
  carry it.** The Restic repository holds everything else. It cannot hold
  `/root/corex-credentials.txt`, and the reason is circular rather than an
  oversight: opening the repository needs the Restic password, and the only
  copy of that password is in that file. A backup readable only by someone who
  already has what it contains protects nothing.

  `corex manage credentials export` writes one GnuPG symmetric bundle holding
  the credentials file, the dashboard guide, `/etc/corex`, `/etc/fstab`, every
  per-service secret found beside its compose file, and a recovery runbook.
  The per-service secrets are discovered rather than listed, so a service
  added later cannot end up with its secret in no bundle at all.

  GnuPG rather than `openssl enc` because the cipher and the KDF parameters
  travel inside the file. A bundle gets opened years later, on a machine with
  no CoreX on it, by someone who does not remember which flags were used, and
  `gpg -d` needs none of them told to it.

  `corex manage credentials verify` does the check that matters: it decrypts
  the bundle and confirms the Restic password inside actually opens the
  repository. A bundle that merely unpacks proves only that gpg and tar agree
  with each other. Verified against a deliberately corrupted bundle, which is
  refused with the reason.

  Writing the bundle inside the backup repository is refused outright. It is
  the one placement that guarantees the bundle is useless.

- **A recovery runbook, inside the bundle.** A procedure stored on the machine
  being recovered is not a procedure. It carries the order that matters, which
  is credentials file before installer and fstab before data, and the traps
  that cost an hour each: Nextcloud coming back in maintenance mode and
  answering 503 to everything, a router naming an absent middleware returning
  404 rather than falling back, and the Cloudflare DNS token without which
  Traefik cannot issue a certificate here.

### Fixed
- **Prometheus retained no history at all, while reporting itself ready and
  scraping correctly.** Three faults interlocked. An unclean shutdown
  corrupted WAL segment `00000211`, so checkpointing failed and
  `wal_truncations_total` stayed at 0 and the WAL grew to 13GB across 1,252
  segments. `--storage.tsdb.retention.size` is not a budget for blocks: in
  Prometheus 3.x `db.Size()` includes the WAL, so an 8GB figure was already
  spent before a single block counted, and 1,181 compactions produced 1,182
  immediate deletions and `blocks_loaded` of 0. The queryable window was under
  three hours on a 30 day retention setting. And because the WAL could not
  truncate, startup replayed it for 19 minutes 28 seconds, returning 503 to
  Grafana throughout, which reads as monitoring collecting nothing.

  The size figure now leaves real headroom above any plausible WAL, since
  unclean shutdowns are expected on this hardware rather than rare, the image
  is pinned off `:latest`, and Prometheus scrapes itself so the next
  occurrence is visible. Nothing outward-facing showed any of this: `/-/ready`
  answered 200 and `up` was 1 for every target the entire time.

- **The password vault was the one database with no consistent dump, and
  nothing said so.** The SQLite dump loop probed for `sqlite3` inside each
  container and moved on in silence when the probe failed. Uptime Kuma's image
  carries one, so a single probe looked like it worked. Vaultwarden's does
  not, so the vault had only a file copy, and restic walks a directory over
  seconds: it can read `db.sqlite3` at one instant and its `-wal` at another
  and store a pair that do not belong together.

  The tool is looked for in the container and then on the host, `sqlite3` is
  installed by `lib/security.sh`, every dump is checked with
  `PRAGMA integrity_check` before it is kept, and a database that cannot be
  dumped is now a failed run with a warning naming it. Measured on a running
  box: the vault dumps at 598 entries, matching the live database exactly.

- **Dead code claimed to exclude database files and never once did.** `dumped`
  was initialised empty and never appended to, so the `--exclude` list built
  from it was always empty. Both a dump and the raw files were being kept for
  every database, which is the behaviour worth having. The loop and the
  comment describing an exclusion that never happened are gone.

### Changed
- **Two unit tests count the service module files on disk against what
  discovery returns.** `all_service_names` sources each module with stderr
  discarded and prints nothing when `SERVICE_NAME` comes back empty, so a
  module that cannot be read was absent from the list, and every test built on
  that list passed while saying nothing. Confirmed by putting the defect back:
  a syntax error before the name assignment and a file of binary rubbish both
  fail now, and the preset test still passes on both, which is the gap.

  Two things measured while writing it. A syntax error after the assignment
  hides nothing, because bash runs a sourced file one command at a time and
  the name is set before the parse fails. And bash never sees an AppleDouble
  sidecar at all, since `*.sh` does not match a leading dot, so the skip for
  one inside `all_service_names` cannot fire and the check for one has to name
  dotfiles explicitly. That path matters because the agent reads the same
  directory from Python, where `iterdir` does return them.

### Verified
- **The backup restores.** Nothing had ever been restored from this
  repository, which made every fix to it a hypothesis. A full snapshot was
  restored to a scratch directory: 186,821 files and 42.013 GiB in 2 minutes 7
  seconds, verified in a further 1 minute 3, peaking at 74.2C from a 59.5C
  start and never entering the thermal warn band. `/etc/corex` came back
  byte-identical to live with modes and ownership intact, and `/etc/fstab`
  matched, so the NVMe database bind mounts survive. One dump was loaded into
  a throwaway Postgres and compared against the running database: 66 tables,
  every row count identical.

---

## [v3.25.4] - 2026-09-06

### Fixed
- **Grafana opened on an empty welcome page.** The dashboard was provisioned
  correctly and Prometheus was storing everything, but a provisioned dashboard
  sitting in a folder is one nobody navigates to: the first thing anyone saw
  was Grafana's default home screen, which reads as "monitoring is collecting
  nothing" when it was collecting everything and showing it one click out of
  sight. Grafana now opens on the CoreX dashboard.

---

## [v3.25.3] - 2026-09-06

### Fixed
- **Every correctly sleeping Portainer reported itself unhealthy.** Cold mode
  stops a container when nothing is using it, and the check for "stopped on
  purpose" required an exit code of 0. Measured on this image, a clean
  `docker stop` on a healthy, fully started Portainer leaves exit code 2, not 0
  and not 143, because it exits on SIGTERM through its own path. So the status
  read UNHEALTHY every time cold mode did exactly what it was asked to, and
  `corex doctor` would have "repaired" it by starting it again, defeating the
  feature and teaching the reader to ignore an unhealthy service.

  The check accepts the codes a graceful stop actually produces, and tests
  OOMKilled separately: that flag stays true until the container is recreated,
  so a container killed for memory must never be read as a deliberate stop.

---

## [v3.25.2] - 2026-09-06

### Fixed
- **A database belonging to a newly added service had no backup of any kind.**
  The backup dumps databases through their engine and excludes the raw data
  directories, because a file copy taken while Postgres is still writing is not
  a backup of that database. But the dump list was three hardcoded names while
  the exclusion was a blanket `*-db` pattern, so the two disagreed the moment
  anyone added a service. Keeper arrived with a `keeper-db` Postgres directory:
  excluded from the file backup, absent from the dump list, and backed up
  nowhere at all, with nothing to report it.

  Databases are discovered now, and by which dump client is actually present in
  the image rather than by the container's name or its tag, because neither is
  reliable. A container that looks like a database and carries no dump tool
  fails the run instead of being passed over in silence.

- **A disabled service would have lost its database copy.** The same mismatch
  had a second victim: a stopped database is not in `docker ps`, so it could not
  be dumped, while the blanket pattern still dropped its files from the
  snapshot. A stopped database is exactly what a disabled service has, so a
  service switched off for a week would quietly have lost its only copy. The
  exclusion list is built from the dumps that actually succeeded, so a database
  that was not dumped keeps its files.

- **The Python suite would not run on a newer interpreter.** `run-tests.sh`
  calls `unittest discover` against an absolute path, which Python 3.14 refuses
  with "Start directory is not importable" while 3.12 accepts it. Nothing was
  broken on Ubuntu 24.04, which is what CoreX targets, so the failure was
  reserved for anyone contributing from a newer machine. An `__init__.py` makes
  the start directory importable on both.

## [v3.25.1] - 2026-09-06

### Fixed
- Grafana is reachable remotely through Authelia instead of being restricted to
  the LAN. Portainer is excluded from the shared login because it already has
  its own account screen, preventing a double sign-in.

## [v3.25.0] - 2026-09-06

### Added
- Grafana can opt into the same Sablier wake-on-access policy as Portainer with
  `corex manage cold enable grafana`; Prometheus and Uptime Kuma remain online
  for collection and alerts.

- Service discovery tests now source and syntax-check every `lib/services/*.sh`
  file, require its declared name to match its filename, and account for hidden
  modules. A broken module or macOS sidecar can no longer disappear from the
  coverage check.

- `keeper` installs the standalone Keeper.sh calendar sync service behind
  Traefik. It keeps its PostgreSQL data on the CoreX data pool, stores generated
  keys in a private environment file, backs up the database with `pg_dump`, and
  accepts optional Google and Microsoft OAuth credentials from a separate
  private file. Nextcloud connects through CalDAV.

- `corex manage cold enable portainer` installs an internal Sablier controller.
  Portainer can stop after 15 minutes without web activity and wake through its
  HTTPS route. Background services such as Keeper, Nextcloud, mail, n8n and
  backups stay running because they work without an open browser.

- **`corex manage disk`, and a fast tier for the databases.** The internal NVMe
  had 240GB never handed out while the four databases sat on a USB SSD doing
  the one workload that disk is worst at. They are under a gigabyte together,
  so `disk fast-tier` carves a volume, moves them, and leaves the rest of the
  NVMe unallocated as headroom.

  They move by **bind mount, not by editing compose files**, and that is the
  whole design. A module regenerates its compose on every repair (gotcha #22),
  so a path edited there is reverted the next time anyone runs
  `corex manage repair`, and the database then starts against an empty
  directory on the old disk and initialises itself fresh. The bind keeps the
  path the module writes and changes only what sits behind it.

  The original of each directory is kept as `<name>.pre-fast` until
  `disk fast-commit` removes it, and that command refuses to delete an original
  whose replacement is not mounted.

- **`corex manage disk fast`** reports where each database is actually reading
  from, rather than where it was configured to read from.


### Fixed
- Monitoring compose generation no longer evaluates backticks in comments as
  shell commands while writing the file.

- Keeper's Bun workers and database pools use bounded concurrency and Bun's
  small-memory mode, reducing idle resident memory while keeping calendar sync
  available.
- The dashboard now shares one live host sampler, pauses browser requests while
  the page is hidden, and limits container statistics to one sample every 30
  seconds. The fast metrics path no longer scans disks, logs, SQLite, SMART or
  update state. A cold Portainer appears as sleeping instead of failed or
  stopped. Dashboard repair now builds and recreates the container once.

- The setup wizard now retries invalid menu input, handles cancellation and
  end-of-file input, preserves its selected services after returning, validates
  addresses and ports, and removes domain-dependent services from LAN-only
  installs. The installer stops when the wizard, preflight or drive phase fails.

- **The Update button worked, and then reported that it had not.** The check
  answers from a cache held for a day, and nothing invalidated it when an
  update ran, so a service that had just been updated kept its "Update
  available" badge and kept offering the button for up to 24 hours. That reads
  as the update having silently failed.

  The check itself was never wrong. Run fresh against two services the cache
  was reporting as needing an update, both came back current with the local and
  remote digests matching exactly, character for character. It was only ever
  answering an older question.

  A successful update now re-checks the service it just updated, synchronously,
  which is one HEAD request against a registry the pull has just finished
  talking to. It fires per service, so `update --all` settles every one of
  them, and it can never turn a successful update into a reported failure.

  An update is not the only thing that replaces an image, though: a repair, the
  scheduled maintenance, or someone at a shell all pull too. So every verdict
  now records the digest it was made about, and a local comparison on each read
  catches all of those with no registry round trip. A verdict about an image
  that has since moved is reported as unknown rather than as either answer,
  which leaves the Update button where it was instead of hiding a working
  control on a stale claim, and a background refresh settles it within the
  minute.

- **The Reclaim button freed nothing, and said it had worked.** Three
  independent faults, each sufficient on its own, and all three silent.

  The number and the action measured different things. The button offered
  `docker system df`'s reclaimable figure, which has no notion of age, while
  `corex manage cleanup` only removed images unused for seven days and build
  cache older than three. On a box that rebuilds its own dashboard image the
  cache is always recent, so the button advertised 3.7GB and removed 0B. It
  now offers what the policy will actually take, and when that is nothing it
  says so and names how much is being held back and for how long.

  `docker image prune` without `-a` removes only dangling images, but every
  figure anyone reads counts every unused image. And `--filter until=168h`
  was doing the opposite of its intent: with the containerd image store an
  unused 212-day-old image was absent from
  `docker image ls --filter until=168h`, so the filtered prune reclaimed 0B
  where the unfiltered one reclaimed 771MB. The filter is gone, because the
  safety it was meant to add is already in `-a`, which never touches an image
  any container references, stopped ones included.

  `docker builder prune` is buildx on Docker 29. It renamed `--keep-storage`
  to `--reserved-space`, and it has no `--dry-run` at all, so the preview
  passed a flag that made the command exit 125 and report nothing for the
  largest category on the box. Both corrected.

  Every step was `2>/dev/null || true`, so a prune that rejected a flag
  outright looked exactly like a prune with nothing to do. Each step now
  reports what it reclaimed, from Docker's own output rather than a `df`
  delta, and a failed step makes the command exit non-zero. The scheduled
  weekly cleanup had been recording `rc: 0` and "Cleanup complete" for a run
  that freed nothing, which is gotcha #43 one layer further down.

- **Start and Stop reported success whatever happened.** In the branch for a
  service with no CoreX compose file, `docker start` and `docker stop` were
  `>/dev/null 2>&1 || true` followed by an unconditional "started" or
  "stopped". A stop that failed was worse than a plain error: `state.json`
  then recorded the stop as deliberate, so the resource watchdog would not
  report the still-running container either.

### Changed
- New installations create one `COREX_DATA` ext4 partition and leave 2 percent
  unallocated by default. Time Machine uses a directory in that shared pool.
  Existing two-partition disks require a verified backup, recreation and restore;
  `corex manage disk shared-plan` reports the live layout without changing it.

- Ollama unloads models after two idle minutes and allows one loaded model and
  one inference at a time. Browserless allows two concurrent sessions. Time
  Machine now has a CPU and memory limit.

- **The login offers the passkey first, and offers it from the username field
  itself.** A passkey already proves possession of the device and verifies the
  person holding it, so it is both factors in one gesture; putting a password
  in front of it would add a step and no security. It leads now, with the
  password kept below as the way in when the device is not to hand.

  The username field is marked `autocomplete="username webauthn"` and a
  conditional ceremony is armed while the form is open, so the browser offers
  the passkey in that field's own autofill dropdown beside the saved
  passwords. Nothing pops up unbidden, typing a password there still behaves
  exactly as before, and a visitor with no passkey sees no difference. Every
  failure on that path is swallowed deliberately: it is an offer, not the way
  in, and an aborted ceremony must not paint an error over a form nobody has
  submitted.

  `render-check.mjs` stubs WebAuthn for the login mount, because jsdom has
  none and without the stub the passkey half of the form was invisible to
  every check. It asserts both ways in are present, that the passkey comes
  first, and that the field carries the `webauthn` token, since a conditional
  request without it is armed and never offered.

- **Monitoring is on again, and now shows something.** Grafana had no
  datasource and no dashboards, so four containers scraped into a store nobody
  could see, which is why the stack read as unused. It is provisioned now, with
  one dashboard of eight panels. And cAdvisor was walking every container's
  filesystem on every scrape: 51.9 seconds for a single container by its own
  log, 5m44s for a full scrape against a 10s timeout, so Prometheus recorded
  `context deadline exceeded` forever while cAdvisor burned disk and CPU
  continuously. Measured after disabling the filesystem metrics: 0.059s.

- **The dashboard populates in about a second instead of about four.** Opening
  it asks `/api/services` and `/api/overview` at the same moment, and both ran
  `corex manage status --plain` (0.7s measured) and `docker stats --no-stream`,
  which costs a full sampling interval by design (2.1s measured). So the same
  two commands ran twice per load, and `/api/overview` ran its three slow reads
  in series. Those reads are independent and now run together, and the two
  shared commands are cached for a window deliberately shorter than the poll
  interval of anything that reads them: it collapses duplicate work inside one
  page load and hides no state change.

---

## [v3.24.0] - 2026-09-05

### Changed
- **The dashboard navigation is a sidebar rather than a row of tabs.** Nine
  sections had outgrown a tab strip: on a wide screen they wrapped, and on a
  phone they were a dropdown that gave no sense of where anything lived. The
  sections are now grouped by what you came to do, as Dashboard, Services,
  Monitoring and Machine, in a fixed left column that collapses to an icon
  rail and is remembered per browser. Below the medium breakpoint that same
  column is a drawer opened from the header, so one list serves both and
  neither can drift from the other.

  The column is fixed, which settles an older rule structurally. Nothing
  rendered on the page can push the navigation off screen any more, because
  the navigation is not on the page.

- **Cmd+K opens a command palette.** It searches the sections, the box-wide
  commands, and every service by name, offering restart, logs and the
  service's own address. Words match in any order, so "restart next" finds
  Nextcloud without knowing the wording. The list is assembled by the app from
  the same handlers the buttons use, never redefined, because a palette that
  defines its own actions is a second place for an action to be wrong.

  Written out rather than added as a dependency, for the reason in gotcha #35:
  this page fetches nothing at runtime.

- **The Overview tiles read as a value against a capacity.** Temperature
  against the shed threshold, load against the core count, memory against
  total, containers running against containers present. Each carries a bar and
  takes its colour from where it sits, which is what makes a number legible
  without knowing the machine: 4.0 is idle on sixteen cores and a queue on
  two. The sparklines and the click through to what is consuming a vital are
  unchanged.

- **Cards are rounder, with a lighter border and a soft shadow**, set once in
  `ui/card.tsx` and `index.css` rather than per panel.

- **Every section opens with its own heading**, drawn by `page-header.tsx`
  from the same list the sidebar and the palette read, so a section cannot be
  described one way in the palette and another at the top of its own page. The
  branding moved to the topbar, which is where the reference keeps it.

- **The Overview charts take a time range**, 30 minutes, 1 hour or the full
  two hours the blackbox holds. The alarms below deliberately do not follow
  it: an alarm that narrowed with the chart would answer "did this box
  throttle" with whichever window happened to be selected.

- **Storage opens with the same tiles as Overview.** The data SSD, the OS
  disk, what Docker occupies and what is purgeable, each as a value against
  its capacity. The tile itself is now `stat-tile.tsx` and both pages draw it,
  rather than each inventing a presentation for the same kind of number.

### Fixed
- **Three service modules were offered by no install preset at all.** The
  dashboard, the shared login and the UPS monitor could only be reached by
  choosing "custom", because the presets were hand written lists and adding a
  module never touched them. The "all services" preset is now read from
  `lib/services/` itself, so a new module is in it by definition, and a unit
  test fails when any module is offered by no preset. The test that should
  have caught this was called "apply_profile full includes all services" and
  checked three of them.

- **`SERVICE_NEEDS_DOMAIN` was declared by all eighteen modules and read by
  nothing.** A LAN-only install therefore selected services that answer on a
  hostname it does not have: the "no domain" preset offered the monitoring
  stack, and the custom checklist offered Cal.com and Stalwart. The wizard
  reads the field now. The LAN-only preset is derived from it, services that
  need a domain are not listed on a LAN-only install and are named as such,
  and anything a preset selects that cannot work is dropped with a line saying
  which and how to add it later.

- **Services were deployed in whatever order they were listed.** Traefik
  creates `proxy-net` and owns the routing every other web service registers
  with, and the installer deploys in array order, so a custom selection built
  from the checklist deployed AdGuard first. Selection is sorted into deploy
  order now: Traefik, AdGuard and Portainer, then by category, which also puts
  Authelia ahead of the services whose routers name its middleware. A router
  naming a middleware that does not exist yet answers 404 rather than falling
  back, which is gotcha #44.

- **`apply_profile` could abort the installer.** Its LAN-only branch ended in
  `cond && array+=(...)`, so it returned non-zero whenever the last module
  tested needed a domain, and `install-corex-master.sh` runs with `set -e`.
  Found by running the new tests under bats, which checks a return status that
  an interactive shell throws away.

- **The preset menu quoted RAM figures written when the presets were.**
  "~8GB RAM" for minimal and "~32GB RAM" for full were both wrong. The menu
  sums `SERVICE_RAM_MB` from the modules at the moment it is drawn.

### Removed
- `ui/tabs.tsx` and `@radix-ui/react-tabs`, which nothing imports now.

### Testing
- Ten new wizard tests: that every module is in the full preset and in at
  least one preset, that the LAN-only preset and filter honour
  `SERVICE_NEEDS_DOMAIN`, that Traefik is deployed first from every preset,
  that Authelia precedes what it protects, and that the field is read by
  something outside `lib/services/`.
- `responsive-check.mjs` rules 5 and 6 are rewritten for the sidebar. They
  check that the fixed column is hidden on a phone, that a drawer and the
  control that opens it both exist, and that no banner or running job renders
  above that control. Each was confirmed by putting the fault back.
- `render-check.mjs` asserts every section name is present on every mount,
  that each one drew an `h1`, and opens the palette with a synthetic Cmd+K, because a palette is closed until
  someone presses a key and no other check could see it. It looks for a
  section, a box-wide command, and a service action built from the services
  payload: the last of those can only appear if the palette read the live list.

---

## [v3.23.1] - 2026-09-05

### Fixed
- **Uptime Kuma seeding had never once worked.** The declarations were piped to
  the seeder on stdin while the Python program was supplied by a heredoc on the
  same stdin. The heredoc is the later redirection, so it won: the program
  loaded correctly and then read an already-consumed stdin, iterated zero
  monitors, and reported success. Every run since the feature shipped did
  nothing, which is why the monitors on this box had all been inserted by hand
  and why a newly installed service was never watched. The declarations go in a
  file now.

- **And once it ran, it skipped almost everything.** The reachability probe
  resolved each hostname normally, which sends the request out to Cloudflare
  and back down the tunnel: Cloudflare answers a bare `Python-urllib` user
  agent with 403, so every check was recorded as "does not answer acceptably
  yet". It connects to the server directly with the hostname in the Host
  header now, which is both the truer test and the faster one, because Kuma
  itself sits inside the Docker network and reaches Traefik directly.

  Two skips are legitimate and remain: a service whose container is
  deliberately disabled, and Uptime Kuma's own hostname, which cannot answer
  while the seeder has it stopped.

---

## [v3.23.0] - 2026-09-05

### Fixed
- **Authelia in front of n8n was the wrong fit, and is removed.** Three
  reasons, two of them measured. Its webhook endpoints needed a bypass list to
  keep working at all. Its interface is a single-page app, and Authelia answers
  an XHR with 401 rather than a redirect, so `/rest/settings` returned 401 and
  the app could not recover: no XHR can follow a redirect to a login page. And
  n8n has its own user management, so the portal was a second prompt for a door
  that already had a lock.

  Verified after removal, from a tunnel-shaped address: the interface, the API
  and a webhook path all answer correctly.

- **Adding a service did not register its Uptime Kuma check.** Authelia is the
  proof: the module declared `SERVICE_MONITORS`, it was installed and healthy,
  and Kuma knew nothing about it, because seeding only ever ran from the
  installer or an explicit `kuma-seed`. `corex manage add` now registers the
  checks a module declares, so a service is watched from the moment it exists.
  A service nobody is watching is one that fails quietly, which is the entire
  point of the monitoring.

- **Portainer reported DOWN the moment the shared login went in front of it.**
  Its monitor accepted only 200-299 and the hostname now answers 302, a
  redirect to the portal, which means the router is up and the portal is
  answering. 302 is accepted now, the way Nextcloud and AdGuard already do for
  their own login redirects. A monitor that cries wolf is worse than no
  monitor, because it trains you to ignore the next alert.

---

## [v3.22.1] - 2026-09-04

### Fixed
- **The Authelia account was created with an address that cannot receive
  mail**, which with a `two_factor` policy is a lockout rather than an
  inconvenience: the registration link is emailed, so nobody could ever
  satisfy the second factor and every protected panel was unreachable.

  The address came from `state.json`, which holds the Let's Encrypt contact,
  `admin@DOMAIN` on a domain with no mailbox, because no mail server can
  receive on a residential line. It now prefers the relay account, which is an
  address the box demonstrably reaches since it is the mailbox it
  authenticates as in order to send at all, and it warns loudly when the
  chosen address is at the box's own domain.

---

## [v3.22.0] - 2026-09-04

### Added
- **`corex manage lan-only`, so a panel you only use from home stops being
  published.** A hostname nothing outside the house can reach cannot be
  scanned, probed or decided to look like a phishing page, which is a stronger
  answer than a login for Portainer, Grafana or AdGuard.

  It works because of how the tunnel is shaped: external traffic reaches
  Traefik from cloudflared's container address, which is not in the LAN range,
  so a Traefik `ipAllowList` refuses it with no `X-Forwarded-For` to reason
  about, while a browser at home reaches Traefik directly on 443. The
  middleware lives in the file provider, so it exists whether or not Authelia
  does, and `sso_label_for` builds the chain with the allowlist first: a
  request from the internet is refused before it costs a round trip to the
  portal.

  `n8n` is refused a place on the list by name. Its webhook endpoints are the
  reason it is published at all.

  This is also the practical answer to Chrome's "Dangerous site" interstitial
  on the admin hostnames. That warning is a false positive and putting a bare
  login form in front of them made it likelier, not less; not publishing them
  removes the question. An existing flag still has to be appealed by hand.

---

## [v3.21.1] - 2026-09-04

### Fixed
- **Authelia was intercepting every n8n webhook.** n8n is published so that
  other systems can call it, and a forwardAuth middleware on its router
  answered a POST to `/webhook/<id>` with a 302 to the login portal. Every
  incoming call from every external service failed, and silently as far as n8n
  was concerned, because nothing reached it to be logged. Measured after
  putting Authelia in front: all of `/webhook`, `/webhook-test`, `/form`, the
  OAuth callback and `/healthz` returned 302.

  Those paths are bypassed in the Authelia access control rules now, which is
  one list in one file rather than a second Traefik router whose priority has
  to be reasoned about. The n8n interface itself is still behind the portal.
  The endpoints are not unprotected by being open: they are protected by the
  unguessable id in the path, which is n8n's own design.

- **The dashboard fired a 26 second request on every page load.** `/api/storage`
  shells out to `corex manage storage`, which walks `/var/lib/docker` and every
  service directory with `du`: 26.7 seconds measured, most of it waiting on a
  USB-attached SSD. It ran on mount for every visitor whether or not they ever
  opened the Storage tab, pinning a core on a box that is thermally limited and
  dragging the whole page behind it.

  `usePoll` takes an `enabled` flag now, so Storage, Ports and Catalogue wait
  until their tab is opened, and the Go side caches the report for five minutes
  behind a single flight, so a reload during those 26 seconds joins the run in
  progress instead of starting a second one.

- **The vitals stream sampled once per viewer instead of once per box.**
  `collectVitals` runs `docker stats --no-stream`, which costs a full sampling
  interval: 1.16 seconds here. At a five second tick that is a quarter of a
  core for one open tab, half for two, and most of a core for three, for as
  long as a tab is left open. The dashboard was one of the hottest things on
  the box purely to draw itself.

  Subscribers share one loop now. It starts when the first arrives, stops when
  the last leaves, and a new subscriber is handed the most recent sample
  straight away rather than triggering one of its own.

---

## [v3.21.0] - 2026-09-04

### Added
- **A CPU clock ceiling, which is the first software answer to this project's
  oldest problem.** `corex manage power cpu <MHz>` caps `scaling_max_freq` and
  sets the energy performance preference, now and at every boot through
  `corex-cpu.service`. It is off by default, because it is hardware-specific
  tuning and CoreX does not guess at it.

  It was found by asking why an idle box was at 86C. `amd-pstate-epp` under the
  powersave governor still boosts to the top of the range when the energy
  performance preference is `performance`, which is what Ubuntu leaves it at.
  Measured on a Ryzen 9 5900HX mini server with 21 mostly idle containers,
  eight samples over a minute for each setting:

  | Setting | Mean | Cores |
  |---|---|---|
  | `performance`, no cap | 86.3C | 4.1 to 4.2 GHz |
  | `balance_power`, no cap | 83.0C | 3.2 to 4.0 GHz |
  | `balance_power`, 3.0 GHz cap | 76.8C | 2.4 to 2.9 GHz |

  Ten degrees, for a ceiling below a base clock the chassis cannot sustain
  anyway, so the peak given up is one the machine never actually held: it was
  boosting and then thermally shedding.

  It matters beyond comfort. `THERMAL_WARN_C` is 80, so at 86C the guardian sat
  permanently in its warn band, the shed list could never drain, and the
  maintenance governor would have paused forever. A number below the warn
  threshold is what makes either of them work.

### Fixed
- **The thermal guardian could leave containers shed indefinitely, and this is
  the third form of the same bug.** `recover` and `normal` both restore
  containers and differ only in batch size, but they counted as separate bands,
  so a box drifting across `THERMAL_RECOVER_C` reset the hysteresis counter on
  every crossing and never reached `THERMAL_CONFIRM_SAMPLES` in either.

  Measured: three containers stayed shed for six minutes while the temperature
  moved 70.2, 70.6, 75.8, 73.6, 75.2, 78.9, with the state file stuck at
  "recover 2". That band edge is exactly where a cooling machine sits, so it
  was not an edge case. The counter is now keyed on what the band will do
  rather than on its name.

  The first form of this was a recover threshold below the machine's idle
  floor, the second was restoring the whole list at once, and this is a counter
  that cannot count.

---

## [v3.20.1] - 2026-09-04

### Fixed
- **Every generated script is written atomically, not truncated where it is.**
  CoreX generates nine scripts into `/usr/local/bin`, and several are running
  when it regenerates them: the blackbox recorder every 20 seconds, the thermal
  guardian every 30, the resource watchdog every 60, and the maintenance runner
  for hours during a first Restic snapshot. Bash reads a script incrementally as
  it executes, so the running copy resumed at its saved byte offset inside
  content that had become something else.

  Reproduced on Ubuntu with a script long enough that bash cannot have buffered
  all of it: the old way ran garbage and exited 127 with
  `line 3: _SHORT: command not found`, the new way let the running copy finish
  its own tail and exit 0. Worth mentioning that the same test on macOS printed
  the new content and looked harmless, because a short script is read in one
  gulp and bash 3.2 differs, so a claim about process behaviour has to be
  measured on the platform the code runs on.

  `install_script` in `lib/common.sh` takes the content on stdin, writes it
  beside the destination and moves it into place, applying the mode after the
  move rather than inheriting `mktemp`'s 0600.

- `lib/selfheal.sh`, `lib/thermal.sh` and `lib/watchdog.sh` source `common.sh`
  explicitly instead of relying on the caller. They already depended on
  `log_info`, so nothing is new, but a missing `install_script` fails far worse
  than a missing log function: the generated script is never written, so the
  guardian does not exist and nothing says so.

---

## [v3.20.0] - 2026-09-04

### Added
- **Confirm who you are before something that cannot be undone.**
  `POST /api/auth/stepup` takes a password, a current TOTP code, or a passkey
  assertion with user verification required, and marks the session confirmed
  for five minutes. `requireElevated` sits beside `requireAuth` and guards
  the routes that need it, answering 403 with an `elevation_required` flag so
  the page can ask for a factor and retry rather than guess which kind of
  refusal it got.

  The passkey path is the one worth preferring, and the dialog says so: user
  verification means the authenticator checked a fingerprint, a face or a PIN
  just now, which proves someone is present. A password proves only that the
  browser still remembers one. It is still accepted, including on an account
  with two-factor enrolled, because a lost phone must not lock the operator
  out of their own power button.

  Confirmation is per browser, not per account: it is found by cookie, so
  confirming on a laptop does not arm a phone. A password change closes the
  window the old password opened. Every confirmation and every refusal lands
  in the access log.

- **Reboot and shut down, on the System tab.** Two new agent actions with
  their own branch, absent from `ACTIONS` because they are not corex-manage
  subcommands and absent from the Telegram bot on purpose: everything the bot
  can reach is reversible, which is what makes a stolen chat account
  survivable, and a poweroff is not.

  Both refuse while another job is running, announce to Telegram before acting
  rather than after (there is no after), and record who asked in the access
  log. The command is delayed four seconds so the reply and the message get
  out while there is still a network. Shutting down asks for the word
  SHUTDOWN to be typed, and says in those words that nobody can turn the
  machine on again from the network, including whoever is reading it.

  A clean shutdown is worth having on this hardware regardless. The last time
  this box went down it was a thermal trip at 93.5C with nothing flushed.

- **Wake-on-LAN, and an honest account of the rest.** `corex manage power`
  reads which interfaces can answer a magic packet and whether they are armed,
  and `power wol on` arms them now and at every boot through
  `corex-wol.service`, because ethtool writes to the driver and not to
  anything persistent.

  The dashboard cannot wake the box and never will: it runs on the machine and
  the tunnel goes down with it. So the Power card names what does work, in
  order, with a smart plug plus "restore on AC power loss" first, since it is
  the only option that also recovers a hung machine. Shipping a shutdown
  button without that is how someone locks themselves out of their own server.

- **Scheduled maintenance.** `lib/maintenance.sh` installs one hourly timer
  and a runner that decides what is due: a Restic backup daily, Docker cleanup
  weekly, a Time Machine check weekly, and a supervised OS upgrade monthly if
  it is turned on. One timer rather than four, because the tasks share a
  machine that thermal trips: exactly one may run at a time, each is refused
  above 85C, and that decision belongs in one place.

  A task overdue by half its interval again runs at the next opportunity
  instead of waiting for its hour, so a machine that is off overnight still
  gets its backup.

  The Maintenance tab reads the runner's own history rather than the schedule,
  which is the whole point: a page showing only the schedule would report a
  backup as configured on a box whose repository does not exist. A task that
  has never run says so, a missing prerequisite is recorded as a failure, and
  a run held back for temperature is neither of those. Failures go to
  Telegram. Installing the timer also removes the v1 backup entry from root's
  crontab, so the snapshot is not taken twice.

  os-upgrade is off by default and is the one task behind a confirmation. It
  is the only one here that can leave the machine unbootable: an unattended
  kernel upgrade interrupted by a thermal trip is what left this box with
  systemd unpacked and unconfigured.

- **Update is only offered when there is one.** `agent/corex_updates.py`
  compares every image in a service against its registry, once a day, on a
  background thread, and the Services tab shows "Update available" with what
  moved. A card the check is confident about loses the button and says the tag
  is current.

  The previous attempt at this had two bugs and both were easy to repeat. It
  read `config --images | head -1`, which is one image out of a stack that may
  ship five, and the one at the top was usually node-exporter. And it compared
  a local `RepoDigest` against a per-platform entry from `docker manifest
  inspect`, which are different digests by construction, so nothing ever
  matched. Every image is checked, and the registry is asked for the index
  digest with the index media types in the Accept header, which is the same
  thing the local image records.

  A third failure mode no digest comparison can see is a tag that has stopped
  moving. Where the registry will say when a tag was last built, that is read
  too, and a moving tag nobody has rebuilt in six months is its own state
  rather than being reported as current. Only tags that were meant to move are
  asked: a pinned `v6.2.0` is supposed to sit still, and calling that stale is
  the kind of noise that teaches people to ignore a badge.

  "unknown" is shown as itself. A registry that could not be reached leaves
  the Update button exactly where it was.

- **One sign-in, with two-factor, for the panels that have no real login.**
  `lib/services/authelia.sh` puts Authelia in front of Portainer, Grafana,
  AdGuard and n8n, and deliberately not in front of Vaultwarden, Nextcloud,
  Immich, Cal.com or the dashboard: every one of those has a login of its own
  and fronting them means signing in twice for one door.

  Newly possible rather than newly thought of. The tunnel used to point at
  container names, so Traefik was only in the path for LAN requests and a
  forwardAuth middleware would have protected nothing arriving from the
  internet. It is one wildcard route to Traefik now.

  Authelia and not Authentik, and on this hardware that is the whole argument:
  one Go binary in one container with a file backend and no Redis, against
  Python plus PostgreSQL plus Redis plus a worker on a box that thermal trips.

  The middleware label is conditional and has to be. A Traefik router naming a
  middleware Traefik cannot find does not fall back to serving the site: the
  router goes into an error state and the hostname answers 404. So
  `sso_protects` checks the config and that the container is running, and
  installing or removing Authelia regenerates the compose files of the
  services concerned. A service switched off with `corex manage disable` stays
  off; the label lands when it is enabled again.

  AdGuard gets a Traefik router for the first time, at `adguard.DOMAIN`, and
  keeps port 3000 published. That is the point rather than an oversight:
  AdGuard is the DNS, so a login that needs DNS must never be the only way to
  reach the thing that serves it. Uptime Kuma is excluded for the same kind of
  reason, being the page you open to find out why something is down.

  Two factors only where a registration link can be delivered. With the shared
  relay configured the policy is `two_factor`; without it, asking for a second
  factor would lock the operator out with no way to enrol a device, so it
  drops to one and notifications are written to a file the deploy names.

  The healthcheck is `GET /api/health` and not `authelia healthcheck`, which
  every self-hosting guide suggests and 4.39 does not have. That was not a
  cosmetic detail: Traefik's Docker provider ignores a container that is not
  healthy, so a check that could never pass made Authelia invisible to
  Traefik, the middleware its labels define did not exist, and three hostnames
  answered 404 while the error named them rather than the container that was
  missing.

### Fixed
- **There were no backups, and there could not have been.** Two faults, either
  of which was enough on its own, and both silent.

  The generated backup script read the Restic password with
  `sed 's/^[^:]*: //'`. `/root/corex-credentials.txt` is column aligned, so
  that takes one space off the padding and leaves the rest inside the
  password, while the repository was created from the properly trimmed value.
  restic answers "wrong password or no key found", which reads as a lost
  password rather than as two strings differing by whitespace.

  And the script ran all four restic commands without looking at any exit
  status, then logged "Backup complete". So a repository it could not even
  open reported a successful backup every night.

  Both are fixed, the repository on this box has been created, and
  `corex manage maintenance setup` rewrites the generated scripts rather than
  trusting whatever is installed, because a box from before v2.5.0 also has
  the Restic password written into a world-readable file.

- **A thermal shutdown no longer takes the services with it permanently.**
  The guardian stops every container and powers the machine off at TjMax,
  which is right and worked as designed during the first full backup. Coming
  back did not: `docker stop` on a container whose policy is `unless-stopped`
  means Docker will not start it at the next boot, so the box came up with 23
  containers stopped, 0 running, and nothing recording why.

  The emergency path now writes what was running before it stops anything, and
  the boot-time self-repair restores it three at a time with a temperature hold
  between. Not the shed list, which is only drained in the recover and normal
  bands and would never be drained on a box whose idle floor is above the warn
  threshold. It also announces itself to Telegram before acting, because there
  is no after.

- **Maintenance tasks are held to a thermal budget while they run, not only
  before they start.** The first full backup began at 66C and was at 96.8C six
  minutes later, and the guardian shut the machine down at 97C. The pre-flight
  check had passed correctly thirty degrees earlier, which is what gotcha #31
  says in as many words.

  restic now runs with `GOMAXPROCS=2`, because it is Go and compresses on every
  core otherwise, and with a cache directory, because under systemd there is no
  HOME and it was re-reading every file on every run. And the task is paused
  with SIGSTOP when it crosses the limit and resumed eight degrees lower.
  SIGSTOP rather than a kill: restic, apt and a Docker prune all resume with
  nothing lost.

  The signal walks the process tree rather than the process group. Inside a
  command substitution bash does not reliably make a background job its own
  group leader, so `kill -- -$pid` either fails or names the group the script
  is in, which stops the governor along with the task.

  Sampling is every five seconds, which was measured rather than chosen: with
  a fifteen second interval the 85C limit was first seen at 95C, because this
  hardware climbs ten degrees in fifteen seconds under a compressing backup.

- **`maintenance setup` no longer rewrites a script that is running.** It
  truncated `/usr/local/bin/corex-maintenance.sh` in place, and that script
  can be running for hours: bash reads a script incrementally, so a rewrite
  underneath a running copy makes it resume in the middle of whatever now
  occupies that offset. It is written to a temporary file and moved into
  place, with the mode set afterwards rather than inherited, which is the same
  trap gotcha #24 records for state.json.

- **AdGuard's admin port was read with a window too small to reach it.**
  `grep -A5 "http:"` no longer finds `address:` in `AdGuardHome.yaml`, because
  current AdGuard writes a `pprof` block and a `doh` routes list in there
  first and the line is eleven down. The fallback was 3000, so the generated
  mapping was `3000:3000` against a container listening on 80 and the admin
  panel stopped answering. `lan-setup` was fixed for this in v2.1.1; the
  module had its own copy of the parse, which was not.

- **`repair adguard` never rewrote resolv.conf after the first install.** The
  installer sets the immutable bit on `/etc/resolv.conf` (gotcha #7) and the
  deploy then tried to `rm` it, which fails with EPERM. It was the last
  command in a function whose status nobody checked, so the file was silently
  left as it was. The lock comes off first now.

- **A deferred maintenance run no longer counts as a run.** Measured on the
  first hot hour after the timer shipped: the backup came due during a
  dashboard rebuild, the CPU was at 86C, the runner correctly declined, and
  stamping the attempt as the last run meant it would not ask again for a day.
  A refusal to start is recorded separately, does not reset the clock, and the
  Maintenance tab shows it as its own line under the last real outcome.

- **The Restic repository now exists.** `/mnt/corex-data/backups/restic-repo`
  had never been created, so the nightly cron had been logging "Is there a
  repository at the following location?" and reporting "Backup complete" every
  night since installation. There were no backups at all. Nothing in the
  installer was wrong; the repository was simply never initialised on this
  box, and nothing checked. The maintenance runner now treats a missing
  repository as a failed run rather than a quiet success.

### Changed
- Root is 250GB rather than 100GB. It holds Docker's images and build cache on
  a box where a local image build is routine, it was 60% full with 38GB free,
  and 374GB of the NVMe was unallocated. `lvextend` plus `resize2fs`, live.
  223GB is left unallocated for a future fast tier for the databases.
- `corex manage agent show` lists the two power actions and the maintenance
  task separately from the rest, and says why the bot cannot reach them.
- The build checks grew a rule: a tab that mounts is not the same as a tab
  that rendered its data, so `render-check.mjs` now asserts one substring per
  tab that only a panel reading its fixture can produce. It also carries a
  wake-on-LAN entry the hardware supports and nobody armed, and one
  maintenance task of each outcome including one that has never run.
- `test/e2e/dashboard-auth.sh` drives the confirmation gate: a power action
  refused with the elevation flag, a wrong password that confirms nothing, a
  right one that lets the action through, an unknown power action refused even
  when confirmed, and a password change closing the window it opened.

---

## [v3.19.0] - 2026-09-04

### Added
- **The overview is live.** Temperature, load, memory, container counts and the
  heaviest containers arrive over Server-Sent Events every five seconds, and
  the page says whether the feed is connected. Polling left the numbers up to
  twenty seconds old, which for a temperature on hardware that trips at TjMax
  with nothing in any log is the wrong kind of stale. The heavier half of the
  payload, which walks both disks, reads Kuma's database and may wait on a
  `du`, stays on a slower poll: doing that every five seconds would spend more
  time measuring than waiting.

- **Click a number to find out whose it is.** Every vital opens the answer
  Activity Monitor and Task Manager give: a sorted list, biggest first, with a
  bar. Heat and load open the containers burning processor, memory opens them
  by resident size against their own limits, and disk opens both volumes and
  then space per service with what is purgeable. It refreshes while open,
  because the question being asked is what is doing this right now.

- **A mobile layout.** Tables scroll in their own box instead of pushing the
  page sideways, dialogs are capped to the viewport so the close control stays
  reachable, recovery codes are one column on a narrow screen, and the tab bar
  is one scrolling row rather than three wrapped ones.
  `responsive-check.mjs` holds four of those rules in the build, each one a
  mistake that was actually in the tree, and the render check now mounts every
  tab at 360px as well.

### Changed
- **`status` in Telegram says how the machine is, not just the services.** The
  reply opens with heat, load, memory and whichever disk is fuller, so one
  command answers whether anything is wrong. The full hardware report stays
  behind `health`, and the reply says so.
- **Telegram messages read like a person wrote them.** Every message is built
  in one place, so the bot, the job notices and the Uptime Kuma alerts share
  one shape: a headline in plain words, the detail, then the single next step.
  A phone notification shows two lines and then stops, so the first line has to
  carry the point.

  "temp DOWN: 83C, over the 80C limit" is now "Running hot at 83C, above the
  80C limit". "Heaviest:" is "Working hardest:". "OOM-killed, so its memory
  limit is too low" is "Killed for using too much memory, so the limit is set
  too low". Job notices said "restart nextcloud", which is a command rather
  than news, and now say "nextcloud has restarted".

  The Kuma template gains a blank line and a closing line that differs by
  state, and nothing more, deliberately: Telegram rejects a message whose
  MarkdownV2 does not parse, so a clever template that breaks on one monitor
  name silently turns monitoring off. It was rendered through the running
  Kuma's own Liquid engine before shipping.

- **The job strip says what happened; the tab shows the output.** Running a
  hardware check used to print the identical report twice on one screen. A
  failure with nowhere else to go still expands on its own.

- Two `code_block` implementations had drifted to opposite truncation rules,
  each with a written rationale, and both were right for their own case. One
  function now, with the mode named at the call site.

### Fixed
- **The hardware report appeared twice on one screen.** The job strip decided
  whether the tab below already owned the output by reading which action was
  running, and that is cleared the instant a job finishes, so the answer was
  always "no" by the time there was any output to place. The owning panel is
  recorded when the action starts and kept until the strip is dismissed.
- **Nothing renders above the tab bar any more.** A banner or a running job
  there pushed the tabs and everything under them down the screen, so opening
  the dashboard on a phone showed no dashboard.
- **The tab bar collapses into a select below the sm breakpoint.** Eight tabs
  in a scrolling strip means the one you want is usually off screen with
  nothing to say so.
- **The Account tab fits a phone.** The activity table's four columns do not
  fit at 360px, and squeezing them makes every column unreadable rather than
  one of them missing, so those rows stack. Addresses wrap, and a terminal
  block is capped to its container, since overflow alone still lets the block
  size the page.
- **A Telegram reply that failed to send left no trace at all.** The bot logged
  the command as received, sent nothing, and logged nothing else, which is
  indistinguishable from success on one side and from an unanswered command on
  the other. Telegram answers a message it cannot parse with a 400 naming the
  offending offset, and all of that was being discarded. The reason is now
  logged beside the first 120 characters of the refused message.
- The improved Telegram template would never have reached a phone.
  `apply_telegram_template` skipped any notification that already had one,
  which is gotcha #22 in a new place: a generated thing written only when
  absent never changes on an existing install. Every template CoreX has written
  is now listed and upgraded; anything an operator wrote is still left alone.

## [v3.18.0] - 2026-09-03

### Added
- **An Overview tab that shows the box rather than reporting on it.** The
  question this page is opened to answer is "is anything wrong", so that is now
  what it leads with. Temperature, load, memory and container count across the
  top, each with two hours of history; both disks with what is purgeable; the
  heaviest containers; every Uptime Kuma check; and what the resource watchdog
  has logged.

  Anything already wrong is gathered into a banner so it cannot be scrolled
  past: past the shed threshold, throttled recently, containers shed by the
  thermal guardian, an uptime check down, a SMART failure, a half-configured
  dpkg, a disk over 90%, a container restarting in a loop, or an unreachable
  agent.

  The history was free. `blackbox.log` already records temperature, load,
  memory, swap, throttling and container count every twenty seconds, because it
  is the only evidence that survives an unclean shutdown. The graphs read it
  instead of adding a second sampler.

- **Passkeys.** WebAuthn, replacing the password and the second factor in one
  step. They cannot be phished: the browser only signs for the origin the key
  was created on, so a convincing copy of the page on another hostname gets
  nothing. Enrolment is discoverable, so signing in asks for no username at
  all. An authenticator whose signature counter goes backwards is refused,
  because that is the documented signal of a cloned key.

  The password stays when a passkey is added. A passkey lives in one
  authenticator, and an operator locked out because a phone was lost is the
  failure this whole design exists to avoid.

- **A record of who signed in from where.** The account page lists the devices
  holding a session, with address and last activity, and can sign the others
  out. Below it is the account's own history: sign-ins, refusals, lockouts,
  password changes, two-factor changes and passkey changes, each with the
  address and the device it came from.

  The log is append-only and lives on the privileged side. That is the point
  rather than an implementation detail: a record of who signed in is worth
  something only if the thing being audited cannot quietly edit it.

- **A `metrics` action on the agent**, returning temperature, load, both disks,
  Docker's reclaimable space, the blackbox series, watchdog findings, SMART,
  the dpkg state and Kuma's monitor states as data. It is privileged because
  the container sees its own filesystem rather than the host's, so `df` in
  there measures the wrong thing, and bind-mounting the data root instead would
  hand a web-facing container every service's files and the bot token inside
  Kuma's notification config.

- **`corex manage kuma-seed`** now has a dispatch entry, so the HTTP checks each
  module declares can be created again at any time.

### Changed
- **Storage and Health show numbers instead of terminal output.** Storage
  opened with `[0;36m[1mCoreX Storage Report[0m`, because the panel rendered
  escape codes literally, and Health printed the same hardware report twice.
  Both are structured now: disk meters, a Docker usage table with a purgeable
  column, space per service, and heat with its own trend. The report each is
  rendered from is still one click away, because those commands remain the
  source of truth.

- **Logs are parsed rather than dumped.** A clock, a level and the message,
  aligned, with errors and warnings tinted and counted, plus a filter, level
  toggles, wrap, follow and copy. Four parsing faults were only visible against
  lines this box actually emits: Traefik's `WRN` was read as having no level,
  an access log's clock came out of the middle of the year, removing that
  timestamp left a bare `[]`, and a generic bracket strip turned `[MONITOR]`
  into `MONITOR]`.

- **The Catalogue has a category sidebar with counts, a search and a state
  filter**, and every entry shows the address it answers on, or would answer on
  once installed. "Needs a domain" was not something anyone could act on.

- **The Go builder moves to 1.25** for the WebAuthn library, which is this
  binary's first external dependency. `go.sum` is committed so the build
  resolves to the versions that were tested.

### Fixed
- A service with no browsable address blanked the entire dashboard. Go marshals
  a nil slice as JSON `null`, three services have no address, and
  `svc.urls.length` threw into the error boundary. The server now always emits
  an array and the components no longer assume.
- Rate limiting counted every internet visitor as one address. Traefik replaces
  `X-Forwarded-For` with its own peer unless told to trust the sender, so
  everyone shared a bucket and one attacker could lock every account out of the
  login. `Cf-Connecting-Ip` is read first.
- Rate limiting also counted successful sign-ins, so five logins across a phone
  and a laptop locked the operator out for fifteen minutes. Only failures
  count, and a correct password forgives the bucket.
- The longest service label pushed the status badge off its card. `CardHeader`
  is a grid, so `CardTitle` defaults to `min-width:auto` and would not shrink.
- `test/e2e/dashboard-auth.sh` was committed without its executable bit.

## [v3.17.0] - 2026-09-03

### Added
- **The dashboard has a login of its own.** Traefik basic auth cannot change
  its own password, cannot recover one, and has no idea who is signed in. The
  dashboard now has accounts: a login page, a password you can change, a
  display name, a forgotten-password code sent through the server's own mail
  relay, and two-factor authentication with an authenticator app.

  Accounts live in `/etc/corex/dashboard-users.json`, mode 0600 root. Not in
  `state.json`, which is 0644 and bind-mounted into the very container being
  protected. Passwords, recovery codes and reset codes are PBKDF2-HMAC-SHA256
  with a per-record salt and iteration count, 600,000 iterations for a
  password. Sessions are server side, in the dashboard's memory, so restarting
  the container signs everyone out, which is the right behaviour for a control
  panel.

  Two-factor is RFC 6238, checked against the specification's own test
  vectors. Enrolment shows a QR code rendered in the page itself, with no
  request to any CDN, and hands over ten single-use recovery codes. A code
  cannot be replayed inside its validity window, and an enrolment that is
  never confirmed changes nothing, so an abandoned setup cannot lock anyone
  out.

- **`corex manage dashboard-user`, which is the way back in.** Add an account,
  change a password, set the recovery address, turn two-factor off, and
  `disable-auth` to put Traefik basic auth back. It edits the user file
  directly, so it needs no container, no agent and no network. This exists
  because a control panel whose own login breaks is a lockout, and the
  dashboard is what you open when the box is already in trouble.

  Nothing changes on an existing install until you ask for it. Basic auth
  stays in front until the first account exists and `dashboard-user
  enable-auth` takes it away.

- **Three agent actions for the account store.** The dashboard container runs
  as `nobody` and cannot read a 0600 file, so it reads and writes the document
  through `users-get` and `users-put` and does the hashing itself.

  `auth-reset` is the part that cannot work that way. Mailing a reset code
  needs the relay credentials in `/etc/corex/smtp.conf`, which a web-facing
  container has no business holding, so the agent generates the code, stores
  only its hash and sends the mail. The web tier verifies the code later
  against that hash, having seen neither the code nor the relay password.

- **Rate limits on every path worth guessing at.** An emailed code is eight
  characters and a second factor is six digits, and PBKDF2 does not help
  there: it costs the server as much as the attacker. Login, reset and code
  entry are limited per address, per username and globally, the last of those
  because a caller reaching the container directly can forge
  `X-Forwarded-For`. A reset code is also dead after six wrong guesses.

- **Tests that run where the mistake would be made.** `dashboard/auth_test.go`
  checks a hash written by `agent/corex_users.py` against the Go
  implementation, which is a contract neither language can verify alone and
  which fails as a correct password being refused. It also runs RFC 6238's
  published vectors. Both run in the image build, alongside the existing
  render check, so a disagreement fails the build rather than the login.

- **Uptime Kuma's HTTP checks are seeded from the service modules.** The six
  resource monitors have come from code since v3.11.0, but the reachability
  checks were made by hand in Kuma's interface, so they lived in exactly one
  place: `kuma.db`. A fresh install had none, a restore had whatever the backup
  held, and a new service went unmonitored until somebody remembered. Alerting
  that depends on someone remembering is not alerting.

  Each module now declares its own check as `SERVICE_MONITORS`, and
  `lib/kuma.sh` seeds them: fourteen checks across twelve modules, matched by
  name so an existing monitor is adopted rather than duplicated. Run it again
  with `corex manage kuma-seed`.

  Only services that are installed and enabled are considered, so a
  deliberately disabled Coolify does not start alerting about a state you
  chose. A new monitor is created only for a hostname that answers acceptably
  now, because a module can be enabled while one of its containers is stopped
  on purpose, and seeding blind would leave a permanently down Grafana check.
  Existing monitors are never removed on that basis: switching something off
  for an hour should not delete its history. Interval and retries are cloned
  from a monitor you already have, so tuning done in the interface survives a
  reseed, and only the address and the accepted status codes are treated as
  ours to correct.

### Changed
- The Go builder moves from 1.22 to 1.24, for `crypto/pbkdf2` in the standard
  library. The alternative was this binary's first external dependency, or
  hand-written key derivation in the one place a subtle mistake is invisible.
- `_dashboard_write_compose` is split out of `dashboard_deploy`, so repair
  regenerates the compose file and a smoke test can check the middleware chain
  without building a two-stage image first. Getting that chain wrong asks for
  a password twice in one direction, and publishes the dashboard with nothing
  in front of it in the other, so there are now tests for both.
- The dashboard no longer prints a password in the post-install summary once
  it has accounts of its own. There is nothing to print: the file holds
  hashes, and the way back in is a reset from SSH.

## [v3.16.0] - 2026-09-03

### Added
- **The dashboard covers what you would otherwise SSH for.** Two new tabs and
  four new panels, all of it through the same privileged agent, and none of it
  adding a capability the agent did not already have.

  Health runs `corex manage health` and the resource watchdog: CPU
  temperature, SMART per disk, the dpkg state, whether the last shutdown was
  clean, then memory, disk, heat, containers stopped against their restart
  policy, climbing restart counts and OOM kills. On this class of hardware the
  most common failure is a thermal trip that logs nothing at all, and those
  numbers were only ever visible over SSH.

  Catalogue lists every service module, installed or not, with its label,
  category, description, RAM and disk estimate and whether it needs a domain.
  The metadata is read from the modules themselves rather than from a list in
  the dashboard, so it cannot drift from `corex manage list`, and a new module
  appears with no other change.

  Network gains the reachability and certificate check, and the extra Traefik
  routes. System gains update-all. Health gains doctor.

- **Terminal output keeps its colour.** These commands are written for a
  terminal and their colour carries the meaning: `[  OK]` green, `[WARN]`
  amber, `[FAIL]` red, headings cyan. The dashboard translates the escape
  sequences rather than stripping them, because a wall of grey text where the
  important line looks like every other line is worse than no colour at all.

- **Four read-only actions on the agent whitelist**: `watchdog`,
  `network-check`, `route-list` and `doctor`. The first three change nothing.
  `doctor` repairs what it finds unhealthy, which is not new privilege: repair
  is already reachable per service, and doctor is repair applied to the ones
  that need it.

- **`npm run smoke` now renders every tab, not just the default one.** Radix
  renders tab content lazily, so a component that throws is invisible until
  someone opens it: the same blank page, one click further in.

- **Every action button disables while any job runs.** The agent deliberately
  serialises jobs and refuses the rest with "busy running X", and a click that
  lands on that refusal reads as a broken button rather than as a queue. The
  reachability check also says how long it takes, since it requests every
  hostname in turn: 118 seconds on this box, which without a hint looks like a
  hang.

## [v3.15.1] - 2026-09-03

### Fixed
- **The new dashboard rendered a blank page, and every check that had been run
  passed.** The bundle built, the types checked, the server answered 200 with
  the right content types through Traefik, and the assets were the right size.
  None of that executes the page.

  Two causes, both now fixed. `useTheme` read `localStorage` inside a
  `useState` initialiser, and reading it throws rather than returning null in
  a browser with site data blocked: an exception during the first render makes
  React unmount the tree, so the page goes completely blank with no visible
  cause. And the build target was Vite's default of whatever is baseline
  widely available, which is newer than an older Safari or the browser on a
  phone; a module the browser cannot parse is a SyntaxError before any of the
  app's own code runs.

- **A blank page can no longer happen silently.** `index.html` ships an inline
  styled placeholder that says the script did not run, plus a `window.onerror`
  handler that paints the message into the page, which catches the failures
  React never sees because it never starts. A React error boundary catches the
  rest and prints the stack instead of unmounting to nothing.

- **The dashboard build ran on Node 20, which is end of life,** and jsdom
  cannot import on it: `webidl.util.markAsUncloneable is not a function`. It
  only failed inside the image, because a current Node imports it fine, which
  is a fair argument for the image being the only supported build path. Now
  Node 22.

- **A failed image build reported "deployed".** The build's exit status was
  not checked, and `up -d` after a failed build starts the previous image, so
  the container comes up and every check after that point passes. It now takes
  the status from `PIPESTATUS`, leaves the running image alone, and prints the
  two commands that reproduce the failure.

- **The build bounds its own heat.** Both compilers in the Dockerfile are Go
  programs that size their parallelism from the CPU count, esbuild inside vite
  and the Go compiler itself. Unbounded, this build took the box from 62C to
  93.4C, a degree and a half from the guardian's shed threshold. `GOMAXPROCS=4`
  in both stages sets heat; `nice` only ever set priority.

- **The fix for the blank page could not have reached the browser, because
  the asset names had no content hash while the server called them
  immutable.** `Cache-Control: public, max-age=31536000, immutable` on a name
  fixed as `assets/app.js` pins the first build for a year: Cloudflare held
  the old bundle and served it alongside the new `index.html`
  (`cf-cache-status: HIT`, `age: 1040`), so redeploying changed nothing a
  browser could see. Vite's content hashing is restored, which is what makes
  the immutable header true, and `index.html` stays `no-cache` so it always
  names the current build.

### Added
- **`npm run smoke`, a render check that runs as part of the build.** It mounts
  the built bundle in a DOM with the network disabled and fails if the page
  comes out empty, if the boot placeholder was never replaced, or if the error
  boundary caught anything. Verified against three negative cases: a bundle
  that throws, an empty bundle, and the real one. The Dockerfile runs it, so a
  dashboard that does not render cannot become an image.

## [v3.15.0] - 2026-09-03

### Fixed
- **Every button on the dashboard was inert, and had been.** The layout loaded
  htmx from unpkg with an `integrity` attribute of 63 characters, where a
  base64 sha384 is 64, and the value did not match the file. Browsers refuse
  to execute a script that fails Subresource Integrity and they do it
  silently, so htmx never loaded, every `hx-post` attribute on the page did
  nothing, and the tabs kept working because they were plain links. Recorded
  as gotcha #35, with the one-line command that computes a real hash.

### Changed
- **The dashboard is rebuilt as a React and shadcn/ui interface**, in place of
  server-rendered templates with Tailwind's Play CDN. Cards, badges, tabs,
  tables and the log dialog are shadcn components over Tailwind v4 tokens,
  dark by default with a light theme remembered per browser.

  Nothing is fetched at page load any more. The stylesheet, the JavaScript and
  the icons are compiled and embedded into the Go binary with `go:embed`,
  which removes both CDN dependencies: a dashboard whose stylesheet lives on
  the internet is unstyled exactly when the tunnel is down, which is when it
  is needed.

- **The server is a JSON API rather than an HTML fragment renderer.**
  `/api/state`, `/api/services`, `/api/storage`, `/api/ports`, the action and
  job endpoints, and the existing log stream. The agent contract is unchanged,
  so the dashboard, the Telegram bot and the CLI still cannot drift apart, and
  the dashboard still cannot do more than the agent's whitelist allows.

- **Statuses refresh on their own** every fifteen seconds and immediately
  after an action completes. They used to stay stale until the operator
  clicked a tab again, so a service that had come back up went on being
  reported as down.

- **An unreachable agent is now reported once, at the top of the page,**
  instead of each button failing separately. "The action failed" and "no
  action can ever work here" need different answers.

- **A deliberately stopped service reads as DISABLED, not UNHEALTHY.** Docker
  keeps the last health verdict on a stopped container forever, and treating a
  deliberate stop as a fault is how a status colour stops meaning anything.

- **The direct-ports table lists only installed services.** It was hardcoded
  in the template, so it advertised Grafana and Open WebUI on boxes that had
  neither.

- **Cleanup preview goes through the agent**, as a new read-only
  `cleanup-preview` action. It used to run `corex-manage cleanup --dry-run` in
  the dashboard container, which is `nobody`, so it answered "Run as root"
  every time: the exact fault the agent exists to fix (gotcha #30), left
  behind in one path because it read as a permissions problem rather than a
  design one.

- **Three host facts were the container's, or stale.** The System tab showed
  the container id as the server's hostname, because `os.Hostname()` inside a
  container returns its own; it now asks Docker for the host's name. Uptime
  held BusyBox's usage message, because `uptime -p` is a procps flag and the
  image is Alpine; it now reads `/proc/uptime`, which is not namespaced. And
  the version came from `state.json`, which records the version that
  installed the box and is never updated, so the footer read v3.10.2 on a box
  running v3.15.0; it now reads `corex.sh` from the mounted repo.

- **The dashboard build has a thermal gate and runs at `nice -n 19`.** It now
  has two compilers in it, npm and Go, which makes it the second hottest thing
  CoreX does; it refuses to start above 85C (gotcha #17 and #31). BuildKit
  ignores `--cpuset-cpus`, so priority is the lever.

### Removed
- `dashboard/templates/` and `dashboard/static/`, replaced by `dashboard/web/`.
  The 991-byte `static/tailwind.min.css` was not Tailwind, and the layout also
  carried an Alpine.js `x-cloak` rule for a library the page never loaded.
- The stale `/opt/corex-pro` clone on the server, four months behind at
  commit 4ff4621. Nothing ran from it: the agent's default repo path is
  overridden in `/etc/corex/agent.conf`, and the dashboard container's
  `/opt/corex-pro` is a mount of the live checkout.

## [v3.14.2] - 2026-09-03

### Fixed
- **Every Cal.com booking page returned 404, because v3.14.1 silenced a
  warning that was doing something.** Setting `ALLOWED_HOSTNAMES` stopped the
  "Match of WEBAPP_URL with ALLOWED_HOSTNAMES failed" line, and that line is
  the branch of `getOrgSlug` which returns null and makes the instance a plain
  one rather than an organization. With the bare domain in the list,
  `cal.DOMAIN` matches `DOMAIN`, the remainder `cal` becomes an organization
  slug, and every profile is then looked up inside an organization that does
  not exist. `/username` answered 404 saying the username was still available
  while the account was present, ADMIN, and fully onboarded.

  The variable is now deliberately unset, with the reason recorded in the
  compose comment and as gotcha #34. The warning stays. Log volume is a
  rotation problem and `/etc/logrotate.d/corex` already handles it.

## [v3.14.1] - 2026-09-03

### Fixed
- **Cal.com's account probe queried a table that does not exist.** The Prisma
  model is `User`, and most Cal.com models map to their own name, but this one
  carries `@@map(name: "users")`. The query therefore failed with "relation
  does not exist" on a database that had migrated perfectly, so every install
  reported "schema is not ready yet": public signup was never closed and the
  Telegram webhook was never written. Guarding the query with
  `CASE WHEN to_regclass(...) IS NULL` does not help either, because
  PostgreSQL plans both branches of the CASE, so a missing relation is a
  planning error rather than an unevaluated branch. A failed call is the
  signal now.

- **`corex-manage.sh` did not source `lib/wizard.sh`,** which is where
  `smtp_conf_load` lives, so `add` and `repair` ran with the function
  undefined. Any service that takes its relay from `/etc/corex/smtp.conf`
  found none and reported outbound mail as unconfigured on a box with a
  working relay.

- **`ALLOWED_HOSTNAMES` is set for Cal.com.** Left empty, the application logs
  "Match of WEBAPP_URL with ALLOWED_HOSTNAMES failed" at WARN several times
  per page render, which buries everything else in the container log.

## [v3.14.0] - 2026-09-03

### Added
- **Cal.com, the seventeenth service module**, at `cal.DOMAIN`: booking links
  with availability rules, calendar sync and confirmation mail, in place of
  Calendly. Three containers, `calcom`, `calcom-db` (PostgreSQL 16) and
  `calcom-helper`, nothing published to the host, and the image pinned to
  `calcom/cal.com:v6.2.0` rather than a tag that moves.

  Nothing is compiled. `NEXT_PUBLIC_WEBAPP_URL` is a build argument, which is
  why every self-hosting guide says the image has to be rebuilt for a custom
  domain, but the Dockerfile records the same value again as
  `BUILT_NEXT_PUBLIC_WEBAPP_URL` and the entrypoint rewrites the compiled
  assets on boot when the two differ. So the published image is pulled and
  pointed at the domain at run time, which matters because compiling a Next.js
  application is the peak thermal load on this hardware (gotcha #31).

- **`calcom-helper`, which supplies the two things Cal.com expects a hosting
  platform to provide.** Its cron endpoints exist in the image and nothing
  calls them outside Vercel, so without them reminder mail for unconfirmed
  bookings is never sent, scheduled webhook triggers never fire, and a
  connected Google calendar's watch subscription expires and stops delivering
  changes. The helper calls each on upstream's own schedule, trying POST and
  falling back to GET on 405 because the routes disagree about which verb they
  export, and sending either `CRON_API_KEY` bare or `Bearer CRON_SECRET`
  because they authenticate against two different variables.

- **A Telegram message when someone books.** Cal.com sends webhooks; it does
  not send messages. The helper receives them and posts a plain-text summary
  with the time in the organiser's own timezone to the same chat as the Uptime
  Kuma alerts and the control bot, for new bookings, requests awaiting
  confirmation, reschedules, cancellations, rejections and meeting starts. The
  payload is signed and the signature is checked before anything is sent, so
  being reachable on the Docker network is not enough to make it message you.
  The wiring is one webhook row per account, written by deploy and repair and
  visible in the app under Settings, Developer, Webhooks.

- **Signup that closes itself.** Cal.com's signup form is open by default,
  which on a published hostname lets strangers create accounts, and closing it
  before the first account exists locks the owner out. It now follows the
  account count: open at zero, closed above it, applied on the next repair.
  Set `calcom_allow_signup` in `state.json` to keep it open.

### Changed
- **The shared mail relay is written before services deploy, not after.** It
  was persisted in Phase 5b, so on a fresh install every module that reads
  `/etc/corex/smtp.conf` found nothing and had to be repaired afterwards to
  pick the relay up.

## [v3.13.0] - 2026-09-03

### Added
- **The installer asks for an outbound mail relay.** Several services need one
  and each fails differently without it: Nextcloud silently cannot send a
  password reset, and some applications refuse to start rather than run with no
  way to send mail. Collecting it once at setup and storing it in
  `/etc/corex/smtp.conf` (0600) means a service that needs mail finds it
  already configured rather than failing afterwards. Skipping is offered and
  safe.

  The wizard strips whitespace from the password, because Google displays app
  passwords in four groups for readability while SMTP authentication wants the
  sixteen characters. Values are written quoted, which is not tidiness: an
  unquoted password containing a space is parsed by the shell as a command
  prefix, so the variable is silently never set while the file looks correct.

- **A reference entry in the README for all sixteen services**, installed or
  not, written for someone who has not used them. Each says what the thing is,
  where to reach it, which containers it starts, where its data lives, what it
  needs before it will work, and what to do on first run, along with the
  specific trap that service is known for. Stalwart's entry leads with why a
  home connection usually cannot run a mail server, and Coolify's explains why
  CoreX will not install it automatically.

- **Two gotchas about building images locally** (#31 and #32), which matter for
  any service without a published image. #31 records that compiling is the
  peak thermal load on small hardware, with measurements from a build that took
  a Ryzen mini server from 64C to 96.4C and made the thermal guardian shed
  twelve containers, and that two services sharing an image must not both
  declare a build or BuildKit compiles it twice in parallel. #32 records how to
  find a container's real requirements in its compiled bundle when it
  crash-loops without explaining itself.

## [v3.12.1] - 2026-09-03

### Changed
- **One release convention, and a tool that enforces it.** Release titles had
  drifted through three styles at once, so fourteen of the thirty-six were
  renamed and the title is now exactly the tag. Four versions documented here
  had no GitHub release and three had no tag; v2.1.0, v2.2.0, v2.4.1 and
  v2.5.0 are now tagged at the commits whose subjects match their entries, and
  released.

  `tools/release-notes.py` takes a release body from this file, so the
  changelog stays the single source of truth, and refuses to print notes
  containing em dashes, an IP address, an email address, a bot token or a
  credential. It refuses rather than warns because a release body cannot be
  quietly fixed later: it is what people receive in notifications.

  Prose em dashes in the v2.1.0 to v2.5.0 sections are rewritten, since those
  sections became release bodies for the first time.

## [v3.12.0] - 2026-09-03

### Added
- **The dashboard action buttons work, and the same actions are available from
  Telegram.** The buttons had never worked: the dashboard runs as `nobody` in a
  container and `corex-manage.sh` requires root, so every click returned "Run
  as root: sudo bash corex.sh". Both obvious fixes are wrong. Running a
  web-facing container as root hands it the host, and giving it passwordless
  sudo is the same thing with extra steps.

  `lib/agent.sh` installs one privileged process, `corex-agent`, which accepts
  a fixed list of actions over a unix socket at `/run/corex/agent.sock`, mode
  0660, group `corex-agent`. The dashboard joins that group and keeps running
  as `nobody`. There is one place to audit, and a second client adds no new
  privilege.

  Reachable: start, stop, restart, repair, update, cleanup, status, list,
  health, storage, logs. Absent by design: remove, replace, add, migrate and
  nuke, so neither a stolen Telegram account nor a dashboard session can
  destroy data or an install. Those stay on SSH.

- **`corex-telegram`, a control bot.** Send `stop immich` or `restart n8n` in
  the chat that already receives the alerts and it happens. It long-polls
  rather than using a webhook, so nothing has to be forwarded through the
  router, which is the same reason CoreX uses a Cloudflare tunnel at all.

  It takes its bot token and chat id from the Uptime Kuma Telegram
  notification, so there is nothing extra to configure and replies land in the
  same chat as the alerts. Commands from any other chat id are logged and
  ignored without a reply.

  The bot is not root. It runs as `corex-bot`, whose entire privilege is
  membership of the `corex-agent` group. It cannot read the credentials file,
  reach the Docker socket, or remove anything. This is the process that parses
  untrusted input from the internet, so it holds nothing worth stealing.

- **Job completion notices.** Actions run asynchronously, because update and
  repair outlast any sensible request timeout and a button that appears to hang
  gets clicked twice. The dashboard polls and updates itself; Telegram gets a
  second message when the job finishes.

  The notice comes from the bot rather than from Kuma because Kuma only
  notifies on a state change: a successful `update` produces no Kuma event at
  all, and a successful `stop` produces one only when the service monitor
  notices a minute later.

- **`corex manage agent`**, with `setup`, `test` and a default view showing
  what the agent will and will not run. `test` also checks the path from inside
  the dashboard container, which is the one that was broken.

- **`corex manage restart <service>`**, distinct from `repair`: it restarts
  containers and changes nothing else.

- **Formatted Telegram replies.** `corex-manage.sh` writes for an 80-column
  terminal: box-drawing rules, aligned columns and lines well past 60
  characters. Telegram renders none of that well, and a code block does not
  wrap, so a wide line becomes a horizontal scrollbar on a phone. Each
  command's output is reshaped rather than forwarded.

  `status` groups services by state, naming the ones needing attention
  individually and collapsing the healthy ones into a block. `list` splits
  installed from available and says where to install one, since that is not an
  action the agent will perform. `health` and `storage` keep their labelled
  lines as wrapping text and put only their tables in a code block, which is
  the one place monospace is the point. `logs` gives each container its own
  block.

### Fixed
- **`help` replied with nothing at all.** Its text contained unescaped `.`,
  `-` and `(`, which MarkdownV2 reserves, so Telegram rejected the entire
  message with HTTP 400 and no reply ever arrived. Every reply is now checked
  by sending it and reading the API's answer, rather than by looking at it.

- **`corex manage restart` resurrected disabled components on its first run.**
  `docker restart` starts a stopped container, so operating on the full
  container list started Prometheus, Grafana, cAdvisor and node-exporter, all
  four deliberately switched off, one of which had previously been measured
  burning 49% of a core on a box that thermal-trips. It now restarts only what
  is already running, and skips any disabled component regardless.

- **`corex manage enable` left the restart policy at `no`, so a re-enabled
  service did not survive a reboot.** `docker update --restart=no`, which
  `disable` uses, changes the running container's HostConfig without changing
  the config hash Compose compares against, so `up -d` saw nothing to
  reconcile and started the container with disable's policy still in place.
  The service ran immediately and silently failed to come back after a power
  cut, which is the worst version of this bug because nothing looks wrong
  until it matters. `enable` now restores the policy explicitly, the way the
  per-component branch already did.

- **`corex manage enable <service>` started components that were individually
  disabled.** It used a bare `docker compose up -d` rather than
  `compose_up_enabled`, so enabling a service as a whole overrode the
  per-component choices inside it.

- **A non-UTF-8 file in `lib/services/` crashed the agent on startup.** A macOS
  `tar` had left an AppleDouble sidecar named `._dashboard.sh`, which matches
  the `*.sh` service-module glob and is binary. Service discovery now skips
  `._*` and decodes with `errors="replace"`, because one undecodable byte
  anywhere in `lib/` must never stop the agent from starting.

- **`agent setup` installed new code and kept running the old.** It used
  `systemctl enable --now`, which leaves an already-running unit alone. Same
  trap as regenerating config only when it is missing, gotcha #22.

- **ANSI colour codes reached the browser and Telegram.** `corex-manage.sh`
  colours its output, which rendered as a literal `[0;32m` in both. Stripped
  once in the agent, where output leaves the host, so no client needs to know.

## [v3.11.0] - 2026-09-03

### Added
- **`lib/watchdog.sh`, resource alerting for the faults an HTTP check cannot
  see.** The nine Uptime Kuma monitors added previously answer one question:
  does the URL respond. On this hardware that misses most of what goes wrong.
  A container OOM-killed and restart-looping, a disk filling, the thermal
  guardian shedding services, one background container pinning five cores:
  none of it changes a 200 OK. It also cannot cover a container with no URL at
  all, so an HTTP-only setup reported a healthy Nextcloud while its cron
  container had been dead for a week.

  Six checks run every 60 seconds and push to Kuma, which already owns retry,
  dedupe, re-notify and Telegram delivery: CPU temperature, load per core,
  memory and swap, free space on both disks, container health, and whether the
  thermal guardian currently has anything shed. Every alert names the
  containers responsible, because "the box is hot" is not actionable and
  "immich-ml at 190%" is. `docker stats` is the expensive call, so it runs only
  after a threshold has tripped, never on the healthy path.

  Not Prometheus and Grafana, which is the textbook answer and the wrong one
  here: that stack was measured holding 13GB of TSDB and burning 49% of a core
  on a box that thermal-trips, so the observability was itself a load source,
  and its alerting still needed a separate route to reach a phone.

- **`corex manage watchdog`**, with `setup` to install and register the Kuma
  monitors, `run` to execute one cycle and print what it found, `test` to send
  a real alert through the whole chain, and no argument to show state,
  thresholds and recent findings. `corex manage health` now reports whether
  the watchdog is running, so a silent phone can be told apart from nothing
  measuring.

- **Readable alert formatting.** Kuma's default Telegram message is
  `[name] [status] msg` on one line, which buries the two things read first.
  `watchdog setup` now applies a message template putting the verdict and the
  service on line one, where the phone's notification preview shows them, and
  the detail below. It skips any Telegram notification that already has a
  template, so an operator's own is never overwritten.

  MarkdownV2 rather than HTML, because in that mode Kuma escapes the
  interpolated values, so a container name or an error string containing
  brackets or a hyphen cannot break the parse and silently drop the whole
  notification.

  Each alert is now built as three parts: what happened with numbers, who is
  responsible, and what to run about it. Container faults get one line each,
  since a container can be in several of those states at once. The log keeps
  the flattened single-line form so `watchdog show` and grep still work.

- **Log rotation for CoreX logs.** Nothing rotated them before. The blackbox
  log gets its own longer schedule because it is crash evidence rather than
  operational noise (gotcha #16), and rotation needs an `su root syslog`
  directive or logrotate skips every entry, since Ubuntu ships `/var/log`
  group-writable.

### Fixed
- **`watchdog test` never actually alerted.** It sent one DOWN beat, and the
  monitor allows a single retry, so the beat only reached PENDING and no
  notification was ever sent. It sends two now, which is what crosses the
  retry threshold, and the next scheduled cycle delivers the recovery.

- **Time Machine had been crash-looping 60 times and nothing reported it.**
  `CUSTOM_SMB_CONF=true` tells `mbentley/timemachine` that the operator
  supplies the whole of `/etc/samba/smb.conf`, so the image generates nothing
  and exits 1 when that exact path is missing. CoreX set the flag while
  mounting a partial overlay at `/etc/samba/smb-performance.conf`, a path the
  image never reads, so the container never started and none of the SMB3
  tuning added in v2.2.0 was ever in effect. The module now writes a complete
  `smb.conf`, including the `fruit:` settings the image would have generated,
  without which macOS does not offer the share as a backup target at all.

  Found by the watchdog on its first run. See gotcha #29.

- **`SO_RCVBUF` and `SO_SNDBUF` removed from the Samba socket options.**
  Setting either disables Linux TCP buffer autotuning and pins the window at
  the value given, which would have overridden the 64MB buffers
  `corex manage network-tune` configures. Samba's own `testparm` warns about
  exactly this. They never applied, since the config was never loaded.

## [v3.10.2] - 2026-09-02

### Fixed
- **The thermal guardian resurrected services the operator had disabled.** It
  restarts whatever is on its shed list and knew nothing about the disabled
  flag, so Prometheus, cAdvisor, Grafana and node-exporter came back after
  being deliberately switched off. Prometheus alone then burned 49% CPU, a
  large share of the heat that caused the shed in the first place: the guardian
  was fighting the operator and losing to itself. `restore` now skips any
  container belonging to a disabled service or component, reading both flags
  from `state.json`, and drops it from the shed list rather than deferring it,
  since deferring means retrying forever a container it must never start.

- **A container the guardian killed but failed to record stayed down
  indefinitely.** `shed` recorded a container only if the `docker stop` client
  returned success within its 45s timeout. But `docker stop --time 25` waits
  25s for SIGTERM before sending SIGKILL, so under load the call can exceed
  that timeout: the client is killed while the daemon stops the container
  anyway. The container ends up stopped and absent from the shed list, and an
  unlisted container is never restored. Found on `nextcloud-cron`, sitting at
  exit code 137 with Nextcloud's background jobs silently not running.
  Recording is now decided by whether the container is still running, and a
  container that genuinely refuses to stop is logged and left alone.

### Notes
- The symptom was Immich and Uptime Kuma repeatedly going down. The guardian
  was behaving correctly; the box was oscillating. From `blackbox.log`:
  recovering six containers took it from 70C to 94C in ninety seconds, which
  tripped the critical shed, then it cooled to 58C and recovered six again.
- `THERMAL_RESTORE_BATCH` is set to 1 on that machine. Three, or six in the
  recover band, is reasonable on hardware with cooling headroom and far too
  aggressive where each container costs several degrees.
- Those 93C readings included the resurrected Prometheus at 49% CPU, so they
  measured the bug rather than the hardware. With it fixed the same nineteen
  containers converge and idle at 60C to 70C, well under the 80C warn
  threshold: recovery walked back from 11 shed to 0 while staying in the 60s.
  Bursts still reach the low 90s, so the cooling is worth fixing, but it does
  not limit which services can run.

---

## [v3.10.0] - 2026-09-02

### Added
- **Disable one container inside a module.** `corex manage disable
  monitoring:grafana` stops that component and leaves the rest of the module
  supervised. Previously turning Grafana off meant disabling the whole
  monitoring module, which made `repair` skip it and Uptime Kuma stop being
  auto-healed: a working service lost its supervision to turn off two it
  happened to sit next to. Recorded in `state.json` as
  `disabled_components`, and `enable` takes the same syntax.
- `compose_up_enabled`, which is what makes the choice stick. A plain
  `up -d` starts every service in the file, so a repair silently restarted a
  component that had been deliberately stopped. It names only the enabled
  ones, then stops the disabled ones and clears `restart=always`, so the
  choice survives repair, update and reboot. With nothing disabled it behaves
  exactly like `up -d`. An unknown component name is rejected with the list of
  real ones rather than recorded and silently ignored.

### Fixed
- **Deploy wiped the service's own state on every run.**
  `state_service_installed` assigned a fresh object to `.services[$svc]`,
  discarding every other field, and deploy calls it each time. So a repair
  threw away `disabled_components` and restarted a component that had been
  stopped on purpose, and would have reset `enabled` to true, undoing a
  disable. `installed_at` also came to mean "last repaired". It now merges.
- **The first attempt at that merge reintroduced the jq trap** fixed earlier
  in this release: `(.enabled) // true` is `true` when enabled is `false`, so
  a disabled module came back enabled. The guard test only matched
  `.enabled //` and missed `.enabled) //`, which is how it got back in.
- **monitoring reported UNHEALTHY for a component that was switched off.**
  `monitoring_status` checked Grafana unconditionally, so doctor kept flagging
  a fault that was a choice. It now judges only the components meant to be
  running.

---

## [v3.9.0] - 2026-09-02

### Fixed
- **A disabled service started itself again on the next doctor run.**
  `corex manage disable` recorded `enabled=false` in `state.json` and nothing
  ever read that flag, so doctor saw a stopped container, called it UNHEALTHY
  and started it back up. A service could not be turned off and left off.
  `state_service_is_enabled` now exists; repair skips a disabled service
  rather than treating it as a fault, update skips it since `up -d` would
  start it, and status reports DISABLED with the action column pointing at
  enable. Absent means enabled, so older state files behave as before.
- **The first version of that reader always returned true.** Written as
  `.enabled // true`, it could not work: jq's alternative operator treats
  `false` as absent, so `false // true` evaluates to `true`. Both boolean
  readers now test for null explicitly, and a test fails the build if `//`
  reappears on a boolean field.
- **Removing a service left its firewall rules open forever.** No
  `<svc>_destroy` revoked anything, across ten modules and twenty-two rules.
  Uninstalling Stalwart left ports 25, 143, 465, 587 and 993 allowed from
  Anywhere with nothing listening behind them. Each module now declares
  `SERVICE_FIREWALL_SPECS` and `cmd_remove` revokes them after destroy. Full
  `ufw allow` specs rather than bare ports, because a scoped rule can only be
  deleted by repeating the spec it was added with.
- **`enable` and `disable` could not touch a service that installs its own
  stack.** Both hard-failed with "No compose file", so Coolify could not be
  switched off through CoreX at all. They now resolve containers from the
  compose file when there is one and from the container name prefix when there
  is not. `disable` also sets `restart=no` before stopping, because a
  container on `restart=always` returns when the daemon restarts even though
  it was stopped deliberately, and `enable` restores `unless-stopped`.

### Notes
- `docker builder prune` failed with a permission error on a root-owned
  `~/.docker/buildx` lock, left behind by an earlier `sudo docker compose
  build`. The same class of problem as the root-owned `.git` directory fixed
  in v3.3.0: running a user-scoped tool under sudo leaves state the user can
  no longer write.

---

## [v3.8.0] - 2026-09-02

### Added
- **`corex manage route`**, for containers CoreX did not deploy:

      corex manage route list
      corex manage route add crm.example.com http://twenty-server:3000
      corex manage route remove crm.example.com

  Pointing the tunnel at a single wildcard hostname makes Traefik decide every
  name, so a hostname Traefik does not route returns a Traefik 404 rather than
  reaching its container. Anything deployed outside CoreX, a Coolify app for
  instance, needs a route or it stops being reachable. Routes live in Traefik's
  file-provider directory rather than the application's compose file, because
  whatever deployed the application owns that file and rewrites it on upgrade,
  and a test asserts a Traefik repair never wipes that directory.

  Both inputs are validated. A malformed hostname produces a router Traefik
  silently ignores, and a backend without a scheme is rejected when the file
  loads, taking every other route in that file down rather than just the bad
  one. An https backend also gets the `insecure-backend` transport, since a
  self-signed or mismatched origin certificate otherwise returns 500.

### Fixed
- `route add` printed a verify hint with an over-escaped newline, so it
  rendered across two lines with a stray quote.

### Notes
- With the wildcard tunnel entry in place, all fourteen hostnames were
  confirmed to route through Traefik, each returning the `noindex` header on
  the external path. Before the change that header only ever applied to LAN
  traffic.
- Cloudflare terminates TLS at the edge for proxied hostnames, so external
  visitors see Cloudflare's certificate rather than Traefik's. Traefik's
  Let's Encrypt certificates serve the LAN fast-path, which is what limits how
  much the wildcard-certificate question in gotcha #28 matters.

---

## [v3.7.2] - 2026-09-02

### Added
- **n8n can answer on more than one hostname.** `n8n_subdomain` accepts a
  space-separated list. The first entry is primary and drives `N8N_HOST` and
  `WEBHOOK_URL`, so the links and webhook URLs n8n generates match the URL
  people actually open; every entry gets a Traefik Host rule, so the rest work
  as aliases. Two names are useful when one has been flagged by Safe
  Browsing: Chrome then refuses that name everywhere, including the LAN, while
  the service keeps returning HTTP 200, so a second unflagged name gives a URL
  that opens while a review is pending.

### Fixed
- **n8n's own configuration pointed at the wrong hostname.** After the earlier
  rename, `N8N_HOST` and `WEBHOOK_URL` still said `flows` while requests
  arrived for `n8n`, so every link and webhook URL it generated named a host
  nobody was using.

---

## [v3.7.1] - 2026-09-02

### Fixed
- **n8n crash-looped out of memory, 33 restarts.** It was unreachable because
  it was not running. The log ends in `FATAL ERROR: Ineffective mark-compacts
  near heap limit / JavaScript heap out of memory`, dying at roughly a 250MB
  heap against a 512m container limit: Node sizes its old-space from the
  cgroup limit, so 512m leaves it about 256MB and n8n 2.x needs more just to
  start. Nothing in docker pointed at memory, because `OOMKilled` stayed false
  throughout: Node killed itself at its own ceiling rather than the kernel
  killing the container. The limit is now 1536m with
  `NODE_OPTIONS=--max-old-space-size=1024`, set explicitly rather than
  inferred, and deliberately below the container limit so the kernel does not
  OOM-kill the container instead of Node collecting.
- **uptime-kuma raised from 256m to 512m.** Also Node, and 2.x is heavier than
  the 1.x line it was pinned up from, so it was one step from the same
  failure. cadvisor stays at 256m, being Go.

### Corrected
- **The wildcard certificate added in v3.7.0 is inert**, and the release notes
  overstated it. `entryPoints.websecure.http.tls.domains` does not override a
  router's own `tls.certresolver`, which every CoreX service sets. Measured
  after deploying it: `acme.json` held 13 certificates, all per hostname, none
  with a SAN, and a hostname added afterwards still got its own certificate.
  Making it work needs `tls.domains` labels on all eleven routers, which
  changes issuance for every service and wants doing deliberately. Documented
  as gotcha #28, with what reduces its importance: Cloudflare terminates TLS
  at the edge for anything published through the tunnel, so it is the LAN
  fast-path that uses Traefik's certificate.

---

## [v3.7.0] - 2026-09-02

### Added
- **Every route carries a `noindex` directive.** Set once as a middleware on
  Traefik's `websecure` entrypoint, so it covers services added later:
  `X-Robots-Tag: noindex, nofollow, noarchive, nosnippet, noimageindex,
  notranslate`. A per-service label would be one forgotten label away from a
  hostname being indexable. Nextcloud's own weaker `X-Robots-Tag` is removed,
  because router middlewares run after entrypoint middlewares and it would
  have replaced the full set.
- **A wildcard certificate is requested** when a Cloudflare DNS token is
  configured, though see the correction in v3.7.1: the entrypoint default it
  uses does not override a router's own resolver, so per-hostname issuance
  continues. Let's Encrypt publishes every certificate it issues
  to the Certificate Transparency logs, so a certificate per hostname
  advertises that hostname at crt.sh; eleven certificates meant eleven names.
  A wildcard names only `*.DOMAIN`. It also covers a newly added hostname
  immediately with no ACME round trip, which is what left Coolify on the
  self-signed CA, and leaves one certificate to renew rather than one per
  service.
- **n8n's hostname is overridable** through `$N8N_SUBDOMAIN` or
  `n8n_subdomain` in `state.json`. A hostname can be blocked by something
  outside the service: Google Safe Browsing flagged `n8n.DOMAIN` as a
  "Dangerous site" while n8n itself kept returning HTTP 200, and that block
  follows the name rather than the address, so it applies on the LAN too. Set
  it once and the Traefik router, `N8N_HOST`, `WEBHOOK_URL`, the credentials
  output and the dashboard link all follow.

### Documented
- Gotcha #27: the tunnel bypasses Traefik, so Traefik cannot protect external
  traffic. Public Hostnames point at container names, meaning cloudflared
  talks to applications directly and everything Traefik adds is absent from
  exactly the traffic that comes from the internet. Measured: on the LAN all
  ten hostnames returned the full `noindex` set, while from outside `mail` had
  no such header at all and `vault` had only what Vaultwarden sets itself. The
  fix is one wildcard Public Hostname pointing at `https://traefik:443` with
  No TLS Verify, which also stops a container port change from breaking the
  tunnel.
- README: a section on keeping the domain out of search results, including why
  `robots.txt` is not the mechanism, and the `crt.sh` query for checking what
  is already public.

---

## [v3.6.0] - 2026-09-02

### Fixed
- **`corex manage update --all` reported success while Uptime Kuma sat ten
  months behind.** The root cause is upstream:
  `louislam/uptime-kuma:latest` was last built in October 2025 and is frozen
  on the 1.x line, because the current release ships as `:2` and `:2.5.3`. A
  moving tag that stops moving is the inverse of gotcha #19 and nothing below
  the tag can detect it: `docker pull` correctly reports "Image is up to
  date". Pinned to `2.5.3`, which migrates the 1.x database on first start.
- **The update logic decided a whole stack from one image.** The digest
  shortcut read `config --images | head -1`, so a single current image
  returned early and skipped the rest. `monitoring` ships five images and `ai`
  ships three, and the one it always checked was `node-exporter`, which rarely
  changes. It also compared a `RepoDigest` against a per-platform entry from
  `docker manifest inspect`, which are different digests by construction, so
  the comparison was not meaningful either way. The shortcut is gone; docker
  already skips layers it has.
- **A failed pull was reported as an update.** `docker compose pull` ran
  without its exit code being checked, `up -d` ran regardless, and success was
  logged either way, so a rate limit, an expired tag or a dropped connection
  all looked identical to a successful update. Both commands are checked now,
  and `update --all` collects failures and names them at the end.
- **Browserless ran a two-and-a-half-year-old abandoned image.**
  `browserless/chrome` on Docker Hub was last built in February 2024; upstream
  moved to `ghcr.io/browserless/chromium` for v2. Now pinned to `v2.38.1`.
  `MAX_CONCURRENT_SESSIONS` is a v1 name that v2 ignores, which would have
  left the default concurrency in force, so it is `CONCURRENT` with an
  explicit `TIMEOUT`.

### Changed
- Browserless publishes on loopback rather than every interface. Open WebUI
  reaches it over `ai-net` by container name, so a LAN-facing port was never
  needed, and what it exposed was a scriptable browser behind one token.
- `update` now reports which images actually changed, so "already current" and
  "updated" are different messages.

### Documented
- Gotcha #26: a moving tag can stop moving, with the registry query that
  detects it, since neither `docker pull` nor `docker inspect` can.

---

## [v3.5.3] - 2026-09-02

Three faults in `corex update`, each hiding the next. Together they meant the
command could neither be run unattended nor talked past when it refused.

### Fixed
- **A non-interactive `corex update` reported success while doing nothing.**
  With no terminal, `read` returns an empty answer, so the confirmation prompt
  printed a bare "Aborted." and returned 0. A cron job or a `sudo -n`
  invocation therefore looked like it had updated. It now says why it cannot
  ask and returns non-zero.
- **`corex update` dropped its own `--force` flag.** The dispatch called
  `do_update` with no arguments, unlike `nuke` and `migrate`, which both shift
  and forward. So `corex update --force` behaved exactly like `corex update`,
  and the warning telling you to use `--force` was advice you could not
  follow.
- **`--force` could not be used without a terminal.** The terminal check ran
  before `--force` was considered, so the one flag meant to make the update
  non-interactive was itself blocked by the absence of a terminal. `--force`
  is now tested first and answers the prompt as well as waiving the
  local-changes check.

All three paths are verified on a live install: in sync reports up to date,
behind without a terminal warns and exits non-zero, and behind with `--force`
pulls and validates the scripts.

---

## [v3.5.2] - 2026-09-02

### Fixed
- **`corex update` refused to run on a repo that was already in sync.** It
  reported "Local changes detected, update would overwrite them" on a checkout
  zero commits behind, where there was nothing to pull and nothing that could
  be overwritten. The three offending files were macOS AppleDouble sidecars
  left behind by a file copy, and `git pull` does not touch an untracked file
  unless an incoming commit writes the same path. The check ran before the
  fetch, so "already up to date" never got a chance to win, and it used plain
  `git status --porcelain`, which counts untracked files. It now runs after the
  commits-behind count, considers tracked modifications plus untracked files
  that collide with an incoming path, and lists the offending files rather than
  leaving you to guess. Aborting also restores repository ownership, which the
  early return skipped.


### Added
- `.gitignore` entries for `._*` and `.DS_Store`. Those sidecars arrive from
  any macOS copy and are not project files.

---

## [v3.5.1] - 2026-09-02

### Added
- **Coolify is published at `https://coolify.DOMAIN`.** It was reachable only
  at `http://SERVER_IP:8000` with no certificate. Coolify installs its own
  stack on its own Docker network with no interface on `proxy-net`, so
  `coolify:8080` does not resolve from Traefik and a Docker label cannot
  describe the backend. Traefik addresses it directly through a rule in its
  file-provider directory, written from both deploy and repair and removed on
  destroy. The rule lives outside Coolify's own compose, which Coolify
  rewrites on upgrade.
- **Traefik's file provider reads a directory** rather than a single
  `dynamic.yml`, so any service whose backend Traefik cannot discover can
  contribute a route. The TLS defaults move to `dynamic/00-tls.yml`.

### Fixed
- **Repair silently reverted Traefik from DNS-01 to `tlsChallenge`.** The
  Cloudflare DNS API token lived only in the environment of whoever ran the
  command, and repair regenerates `traefik.yml` unconditionally, so a repair
  without it exported restored both faults that stopped certificates being
  issued in the first place: the wrong challenge type and the wildcard
  `defaultCertificate` that suppresses the resolver. It hides well, because
  certificates already in `acme.json` keep being served and only a newly added
  hostname is affected. `_traefik_cf_token` now resolves from the environment,
  then a 0600 dotfile, then the running compose file, persisting forward at
  each step.

### Documented
- README: n8n and Coolify added to the list of things to keep off the
  internet, with the reason each is equivalent to a shell, and the observation
  that Google Safe Browsing flagged both `portainer.` and `n8n.` as a
  "Dangerous site" on a clean install. A generic admin login form on a domain
  with no reputation matches its phishing heuristics; neither host was
  compromised.
- Gotcha #21 extended with the token persistence requirement.

---

## [v3.5.0] - 2026-09-02

### Fixed
- **The dashboard linked to four hostnames that do not exist.** It built every
  link as `<service>.DOMAIN`, but a name only resolves if a Traefik Host rule
  declares it. Immich answers on `photos`, AdGuard has no router and is reached
  on port 3000, the Traefik dashboard is bound to loopback, and Coolify runs
  its own stack on port 8000. `status.DOMAIN` was missing altogether, because
  its map key was `uptime-kuma`, which is not a service module. `serviceURLs`
  now holds the addresses each module actually answers on, including the ones
  that are not Traefik routes, and a module can list more than one.
- **Immich would not start.** The moving `:release` tag had carried it from the
  1.x line to 3.1.0, which supports only VectorChord or pgvector, while the
  database holds its embeddings in pgvecto.rs columns. Server and machine
  learning images are pinned to `v3.1.0`, and the database moves to the
  transitional image that carries both extensions so Immich migrates the
  embeddings itself. The Nextcloud whiteboard backend and Open WebUI are pinned
  for the same reason, and a test fails the build on any `:release`, `:stable`
  or `:main` tag.
- **Two credential loaders disagreed, locking Immich out of its database.**
  `lib/preflight.sh` read the column-aligned credentials file with `awk` on a
  field number, which drops the alignment padding, so the database was created
  with the trimmed password. `corex-manage.sh` read it with a `sed` that left
  the padding in place, so a repair sent Postgres `"      nJBrU8gc..."` and
  authentication failed. Both now call `cred_get`, which trims the padding and
  keeps spaces inside a value. This affected all eleven credentials, including
  the Restic repository password.
- **Thermal recovery waited for a temperature the hardware never reaches.** The
  guardian shed 24 containers and left them stopped, because recovery only ran
  at `THERMAL_RECOVER_C` (72C) and this machine idles between 79C and 84C.
  Recovery now also runs below `THERMAL_WARN_C`.
- **Restoring the shed list at once re-triggered the shed.** Measured while
  restoring by hand in groups of three, the temperature went 79C, then 92.9C,
  then 96.2C in under two minutes, one degree below the emergency threshold.
  `restore` now restarts at most `THERMAL_RESTORE_BATCH` containers per cycle,
  doubled where there is real headroom.

### Added
- `cred_get` in `lib/common.sh`, the single way to read the credentials file.
- `THERMAL_RESTORE_BATCH`, written into `/etc/corex/thermal.conf`.
- Tests: dashboard links must match the Traefik Host rules in both directions,
  map keys must name real modules, no image may track a moving major tag, no
  script may parse the credentials file by hand, and thermal recovery must be
  both reachable and batched.

### Documented
- Writing rules at the top of `CLAUDE.md`: run the humanizer skill before
  writing, committing or publishing any prose, and never put AI attribution in
  the repository, its history or its releases. Both carry a verification
  command.
- Gotcha #25: thermal recovery must be reachable and gradual, with the
  measurements that show the cooling itself is the limit.
- README lists all ten public hostnames with their tunnel URLs, and a table of
  where every service answers and which addresses carry a certificate.

---

## [v3.4.1] - 2026-09-02

Follow-on fixes to v3.4.0, all found by making failures visible rather than
by reading code.

### Fixed
- **`pipefail` inverted Stalwart's bootstrap-mode check.** It used
  `docker logs stalwart | grep -q ...`; grep exits on the first match, docker
  logs takes SIGPIPE, and under `set -o pipefail` the pipeline reports 141. So
  the check returned false exactly when it matched, and a bootstrap-mode
  server reported HEALTHY through `corex-manage.sh`, which sets pipefail.
  Called directly it worked, which is what made it confusing. Both checks now
  capture the output and pattern-match instead. A test blocks
  `docker logs | grep -q` from coming back.
- **`jq` was missing from the dashboard image**, so every `state_get` inside
  the container returned empty.
- **The dashboard's Storage tab had never worked.** `corex-manage.sh` required
  root, the container runs as `nobody`, and `main.go` called it as
  `out, _ :=` so the "Run as root" message went nowhere. `storage` and
  `status --plain` are read-only and now run without root; the error is
  logged.
- **The dashboard Go build broke on a redeclared `err`.** docker compose kept
  serving the previous image and `repair dashboard` still reported success.

### Added
- `corex-manage.sh status --plain`, a machine-readable
  `<service><TAB><STATUS>` listing that asks each service module for its
  status. The dashboard now uses it instead of deriving health from
  `docker ps`, which is why it disagreed with `corex doctor`.

### Known limitation
- Service actions from the dashboard (start, stop, update, cleanup) still
  require root and fail from the unprivileged container. Those handlers show
  the error rather than hiding it. How an unprivileged container should
  perform privileged work is a design question, not a patch.

---

## [v3.4.0] - 2026-09-02

### Fixed
- **The dashboard reported "No services installed" on a box running 36
  containers.** `state.json` is mode 0600 root, the dashboard container runs as
  `nobody`, and `loadState` discarded the read error. The file is now 0644 and
  the read failure is logged. Every write site re-applies the mode, because
  `mv` from `mktemp` preserves 0600 and a single `state_set` silently re-broke
  it.
- **The Cloudflare tunnel token was stored in `state.json`**, which is
  bind-mounted into that same web-facing container. It now lives in
  `${DOCKER_ROOT}/cloudflared/.tunnel-token` at mode 0600, matching every other
  CoreX secret. `state_set` refuses secret-looking keys outright rather than
  trusting callers, and `state_strip_secrets` removes the legacy copy from an
  installed box.
- **A repair destroyed working Cloudflare tunnels.** `cloudflared_deploy` ran
  `docker rm -f cloudflared` before checking for a token, so a repair on a box
  whose `state.json` lacked one tore down all external access and returned only
  a warning. The token is resolved first, from env, the dotfile, legacy
  `state.json`, or the running compose file, and an existing tunnel is left
  alone when no token can be found.
- **The dashboard mounted `/root/corex-credentials.txt`** and never read it.
  The container cannot read it either, so the mount only exposed every service
  password to a web-facing service. Removed.
- **Stalwart reported healthy through a total external mail outage.** A bot
  probed `mail.DOMAIN//wp-content/.env`; because the request arrived through
  the tunnel, Stalwart banned cloudflared's container IP and with it every
  external visitor. Traefik has a different container IP, so the LAN path kept
  working and the failure looked like tunnel misrouting. `stalwart_status` now
  returns UNHEALTHY when a proxy IP is banned or when the server is still in
  bootstrap mode, since both leave mail unusable while `docker ps` looks fine.
- **Portainer returned 500 through Traefik on every request.** Its self-signed
  certificate is issued for `0.0.0.0`, so Traefik could not verify it against
  the container IP. `dynamic.yml` now defines an `insecure-backend`
  serversTransport that Portainer opts into by label. Scoped on purpose:
  `serversTransport.insecureSkipVerify` in `traefik.yml` would disable backend
  verification for every route.

### Added
- `state_strip_secrets` for migrating a credential out of an existing
  `state.json`.
- Detection for Stalwart bootstrap mode and for a banned reverse proxy, both
  surfaced through `corex doctor` and `corex manage repair stalwart`.
- Unit tests covering the no-secrets invariant, the state file mode after a
  write, the token resolution order, and the honest Stalwart status.

### Documented
- CLAUDE.md gotcha #23: Stalwart bans the reverse proxy, not the scanner, and
  the two settings that fix it for good.
- CLAUDE.md gotcha #24: `state.json` must never hold a credential, and why its
  mode is load-bearing.

---

## [v3.3.0] - 2026-09-02

### Fixed
- **Certificates were never issued behind a residential ISP.** Four separate
  faults, each hiding the next: a stale `dynamic.yml` pointing at a cert
  filename that no longer existed; `tlsChallenge` requiring inbound port 443,
  which most home ISPs block; an empty ACME email, without which Let's Encrypt
  will not register; and a wildcard `defaultCertificate` that matched every
  route, so Traefik's TLS lookup always succeeded and the resolver was never
  invoked. That last one was the real culprit. Removing it caused DNS-01 to
  issue 10 certificates in seconds after months of issuing none.
- **Traefik logged at ERROR**, hiding all ACME activity. A misconfigured
  resolver presented only as a browser warning with an empty log. Now INFO.
- **The Traefik dashboard and API were unreachable.** The entrypoint bound the
  container's own loopback, but Docker publishes to a container's external
  interface, so every request was reset. Exposure is still restricted to the
  host's loopback by the publish itself.
- **The CoreX Dashboard misreported a healthy system.** No membership of the
  Docker socket group meant every `docker ps` failed, and `containerExists`
  read the permission error as output, so 15 running services showed as
  UNHEALTHY. Links were also broken by a quoted domain in `state.json`, which
  `state_set` now strips on write and the dashboard trims on read.
- **`mail-setup` wrote the wrong encryption mode and never enabled auth**, so a
  correct Gmail app password still failed. The mode is now derived from the
  port, and `mail_smtpauth` uses a type `occ` accepts.

### Added
- **`corex manage mail-setup`** configures Nextcloud outbound SMTP, verifying
  the port is reachable before credentials get blamed.
- **README rewritten.** The web dashboard shipped in v3.0.0 with no documented
  way to log into it, and Cloudflare Tunnel had two sentences. Now covers
  dashboard access, tunnel setup, DNS-01 certificates, outbound email limits on
  home connections, thermal protection, and UPS monitoring.

## [Unreleased]

### Added
- **`corex manage mail-setup`**: configures Nextcloud outbound SMTP. Nextcloud
  cannot send password resets, share notifications or activity digests until
  this is set, and its own setup check only reports the config as "not set or
  verified" without saying what breaks. Takes settings from the environment
  (scriptable) or prompts with hidden password input, and verifies the SMTP
  port is actually reachable before credentials get blamed.
- **README section on outbound email**: documents that
  self-hosting mail on a residential connection generally cannot work, with the
  three commands to prove it (inbound 25, outbound 25, reverse DNS). Most ISPs
  block port 25 in both directions and `PTR` cannot be set on a residential IP,
  which alone causes major providers to reject the mail. Submission (587) is
  normally open, so relaying through an authenticated provider works where
  direct delivery does not.

## [v3.2.1] - 2026-09-02

### Fixed
- **The CoreX Dashboard had never actually run.** See the entry below — this
  release is what makes it work. Split out from v3.2.0 because the fix landed
  after that tag.

## [v3.2.0] - 2026-09-02

### Fixed — `repair` never delivered compose-level fixes (systemic)

**14 of 16 service modules recreated their container from whatever
`docker-compose.yml` was already on disk.** Only `nextcloud` (v2.4.2) and
`stalwart` regenerated it. Every CoreX fix expressed in the compose file —
environment variables, resource limits, `security_opt`, published ports,
Traefik labels — therefore never reached an existing install. Since
`corex doctor` / `corex manage repair` is the only mechanism users have for
picking up fixes, this quietly blunted the entire self-healing story.

The concrete casualty: the Traefik dashboard publish was changed to
`127.0.0.1:8080:8080` in code, but deployed instances kept `8080:8080` —
binding `0.0.0.0` and exposing the full routing table to the LAN. Docker's
published ports are written straight into the `DOCKER-USER` iptables chain, so
UFW's default-deny did not cover it either.

Every module's `repair()` now regenerates its compose first. `coolify`
(installs its own stack upstream) and `ups` (NUT runs on the host) are the only
exclusions, and a test asserts they genuinely have no compose file.
`_traefik_write_compose()` was extracted so Traefik regenerates without losing
its existing certificate and `dynamic.yml` repair logic.

### Fixed — generated secrets rotated on every run

Making `repair` call `deploy` exposed a latent problem: secrets generated
inline in `deploy` were regenerated on every invocation. A repair would have
silently changed credentials to values nothing recorded.

- **CoreX Dashboard** Basic Auth password — would have locked the operator out
  of the GUI on any repair. Now persisted to
  `${DOCKER_ROOT}/dashboard/.dashboard-password` (0600).
- **Browserless token** — now persisted; a rotation would break any client
  already configured against it.
- **NUT monitor password** — `upsd.users` and `upsmon.conf` must agree on it, so
  a rotation would leave `upsmon` unable to authenticate to `upsd`, silently
  disabling the shutdown-on-battery protection the module exists to provide.

### Fixed — Stalwart could never be logged into

`STALWART_ADMIN_USER` / `STALWART_ADMIN_SECRET` are **not read** by current
Stalwart images. CoreX generated a good password and passed it through
variables the image ignores, so Stalwart fell back to bootstrap mode with its
own random temporary password, printed once to the container log. Observed in
the field as a mail server nobody could configure: no Stalwart entry in the
credentials file, a 4KB data directory weeks after install, and a container
reporting healthy throughout.

Now pinned via `STALWART_RECOVERY_ADMIN` (`user:password`), the supported
variable that Stalwart's own bootstrap message points at, and persisted to
`${DOCKER_ROOT}/stalwart/.admin-password` (0600).

### Fixed — `corex update` poisoned the repo for its owner

`do_update` normally runs under `sudo`, so git wrote new objects, refs and
`.git/config` as root. The repo owner could then never fetch again
(`insufficient permission for adding an object`). Because a failed `git pull`
inside a longer script is easy to miss, the repository silently stopped
updating while deployments appeared to succeed. It now records the repo
directory's owner and restores it on every exit path.

### Fixed — the CoreX Dashboard had never actually run
`ghcr.io/itismowgli/corex-dashboard:latest` was never published. Pulling it
fails with `error from registry: denied`, so the web GUI documented as
auto-installed since v3.0.0 had never started for anyone. Worse,
`dashboard_deploy` logged `CoreX Dashboard deployed` and marked the service
installed **even when the pull failed**, so a completely absent dashboard
reported as healthy — which is how this went unnoticed across two releases.

It is now built from source on the server (all of `main.go`, `templates/` and
`static/` are in the repo, embedded via `//go:embed`), with
`pull_policy: build` so Compose does not consult the registry at all. Deploy
now waits for the container to actually be running and reports a real failure
with the commands to diagnose it if not.

### Added — documentation for things that had none

- **CoreX Dashboard — Web GUI**: the GUI shipped in v3.0.0 with no documented
  way to log into it. Now documents the URL, that the username is `admin`,
  where to find the generated password, how to change it, LAN access, what
  each tab does, and troubleshooting for 404 / 502 / auth-loop.
- **Cloudflare Tunnel — Step-by-Step Setup**: previously two sentences. Now a
  full walkthrough: nameserver change, tunnel creation, where the token
  actually is, wiring it into CoreX, and a Public Hostname table. Explains why
  the URL must be a **container name and internal port** rather than
  `localhost` — the most common setup failure — plus what not to expose, and a
  troubleshooting table (Error 1033, 502, HTTP 413).
- Corrected the README's Traefik access instructions, which told users to open
  `http://YOUR_IP:8080`. That is the Traefik dashboard, it is loopback-only by
  design, and the line also invited exposing it. Replaced with the SSH-tunnel
  command and a pointer distinguishing it from the CoreX Dashboard.

### Added — tests
- `test/unit/test_service_contract.bats` — asserts every `repair()` regenerates
  its compose, that the exclusion list is honest, that the Traefik dashboard is
  never bound to `0.0.0.0`, that generated secrets are persisted, that all
  seven contract functions exist in every module, and that Nextcloud pins a
  major version instead of tracking `:stable`.

## [Unreleased]

### Fixed — Nextcloud 34 broke the occ hook (outage)
- **`nextcloud:stable` pulled a major upgrade that removed `gosu`.** The
  `before-starting` hook hardcoded `gosu www-data`, so on Nextcloud 34 every
  `occ` call failed with `gosu: command not found`. Wrapped in a 6-attempt /
  30-second retry loop across 8 calls, that blocked container startup for
  roughly four minutes on every restart, Traefik served **502** for the whole
  window, and none of the configuration was applied. The hook now probes for
  `gosu` / `setpriv` / `runuser` / `su` and fails fast with a clear message if
  none can drop privileges, instead of retrying something unsatisfiable.
- **Pinned `nextcloud` to `:34`.** `:stable` follows major versions, so a
  routine `corex manage update` performed an unattended major upgrade — and
  Nextcloud does not support skipping majors, so an instance two versions
  behind cannot upgrade itself. Majors should be a deliberate decision, as
  `traefik:v3.6` and `mariadb:10.11` already are.

### Added — Whiteboard real-time collaboration
- **Whiteboard WebSocket backend** (`nextcloud-whiteboard`). The Whiteboard app
  draws fine standalone but real-time multi-user editing needs a separate
  WebSocket server, which Nextcloud's setup checks flag as "WebSocket server
  URL is not configured". Added to the Nextcloud compose with a Traefik route
  at `whiteboard.DOMAIN`, Redis-backed shared state, and resource limits. The
  shared JWT secret is persisted in `${DOCKER_ROOT}/nextcloud/.whiteboard-secret`
  (0600) so it survives re-runs — regenerating it would silently break
  collaboration — and deliberately kept out of `corex-credentials.txt`, whose
  format is parsed by exact grep patterns in phase 0.

### Fixed — Nextcloud setup warnings
- **HSTS header missing on tunnel traffic.** Traefik's `nc-headers` middleware
  sets `Strict-Transport-Security`, but Cloudflare Tunnel connects directly to
  `nextcloud:80` and never traverses Traefik, so requests arriving through the
  tunnel carried no HSTS header and Nextcloud's setup checks reported it as not
  set. Now also set at the Apache layer with `Header always setifempty`, which
  covers both paths without duplicating Traefik's value on the LAN path.
- **`maintenance_window_start` was never configured**, so Nextcloud ran heavy
  daily jobs (file scans, preview generation, cleanup) whenever cron fired,
  including during peak use. On a mini server those jobs are a thermal event as
  well as a performance one, so it is now pinned to 01:00 UTC.
- **`nextcloud.log` grew unbounded** — it is written by PHP, not Docker, so the
  daemon's `json-file` rotation never applied to it. Observed at 91MB in the
  field. `log_rotate_size` is now 10MB.
- **Missing database indices were never added.** Nextcloud and its apps
  introduce indices over time but never apply them automatically, so the admin
  panel accrues "Database missing indices" warnings and the affected queries
  stay slow (15 were outstanding in the field). `occ db:add-missing-indices` now
  runs on deploy; it is idempotent and a no-op when nothing is missing. The
  mimetype migration is deliberately left manual, as it can take a very long
  time on a large instance.

### Fixed
- **`corex manage health` labelled a live reading as pre-crash evidence.** On
  detecting an unclean shutdown it printed the last line of `blackbox.log`
  under "Last health sample before it died" — but that line comes from the
  *running* system, so a perfectly healthy current reading was presented as the
  state at the moment of the crash. It now selects the last sample recorded
  before the current boot began, and says so plainly when none exists (e.g.
  the blackbox was not yet installed during that boot).
- **A successful `corex update` dropped the user on the interactive-setup
  screen.** `do_update` ended with `exec bash corex.sh "$@"`, but inside that
  function `"$@"` is the function's own arguments and all three call sites
  invoke `do_update` with none. The re-exec therefore ran `corex.sh` with an
  empty argument list and fell through to the no-args path, printing
  "CoreX Pro v2 — Interactive Setup" — which reads as though updating had
  launched the installer. Nothing runs after an update, so the re-exec served
  no purpose; it now reports success and returns.

## [v3.1.1] - 2026-09-02

### Fixed
- **`corex manage health` reported "clean" for unclean shutdowns.** `grep -c`
  prints `0` *and* exits non-zero when nothing matches, so the trailing
  `|| echo 0` fired as well and the variable became the two-line string
  `"0\n0"`. That compares unequal to `"0"`, so the unclean-shutdown branch was
  never taken — the one check specifically meant to detect a thermal trip or
  power loss silently claimed the last shutdown was fine. The same pattern also
  produced a visible `((: syntax error` on the thermal shed count, and affected
  the pending-package count in `os-upgrade` and the container count in
  `network-check`. All four now assign the fallback with `|| var=0` so the
  fallback replaces the value instead of appending to it.

## [v3.1.0] - 2026-09-02

### Fixed — `corex update` reported "already up to date" while behind

`do_update` compared only the `COREX_VERSION` string between local and
`origin/main`. Any commit pushed without a version bump — the normal case for
a hotfix — was therefore invisible: the command printed "Already up to date"
and pulled nothing, leaving users on stale code with no indication. At the time
this was found the repo was 8 commits ahead of the v3.0.0 tag and `update`
still reported no changes available.

Commits behind (`git rev-list --count HEAD..origin/main`) is now the
authoritative signal; the version string is only used for display. The command
also now lists the incoming commit subjects, so what is arriving is visible
even when the CHANGELOG has no section for it yet, and reports the resulting
commit hash after updating.

Also fixed the changelog preview, which grepped for `## [3.0.0]` while the
CHANGELOG writes `## [v3.0.0]` — so it silently matched nothing and no
changelog was ever displayed. It now accepts either form.

### Added — Resilience & self-healing

The goal is a mini server that tolerates its own failure modes instead of
needing a human. All of the following came out of diagnosing a real crash loop
where a Ryzen 9 5900HX thermal-tripped every ~5 minutes.

- **Thermal guardian** (`lib/thermal.sh`). Mini servers run mobile-class CPUs in
  chassis with marginal cooling; at TjMax the CPU fires THERMTRIP, an instant
  hardware power cut that logs nothing and flushes nothing. The guardian samples
  temperature every 30s and sheds container load progressively instead:
  unmanaged containers first (Coolify apps etc., which carry no resource
  limits and are the usual cause), then `ai`, then
  `monitoring`/`productivity`/`storage`/`backup`. `core`, `security` and
  `communication` are never shed, so the box stays reachable. Shed containers
  restart automatically once temperature drops below the recovery threshold.
  At 97°C it performs a graceful shutdown rather than waiting for THERMTRIP.
  Shed order derives from the existing `SERVICE_CATEGORY`, so no service module
  needed changing. Thresholds and the enable flag live in
  `/etc/corex/thermal.conf`; `THERMAL_NEVER_SHED` protects `ups` regardless of
  category. 3-sample hysteresis prevents a transient spike from shedding load.
- **Boot self-repair** (`lib/selfheal.sh`). Ubuntu does not repair a dpkg
  database left broken by an interrupted transaction — it stays broken until
  someone runs `dpkg --configure -a` by hand, while every unattended-upgrade
  run fails or worsens it. `corex-boot-repair.service` now runs before the apt
  timers, detects an unclean shutdown via a marker file (far more reliable than
  grepping a journal that an unclean shutdown truncates), repairs dpkg,
  flags kernel packages needing reinstall, and checks the data pool's
  filesystem state.
- **`corex manage health`** — host hardware health, which service checks never
  covered: CPU temperature with verdict, thermal guardian state and what it has
  shed, whether the last shutdown was clean, dpkg integrity, per-disk SMART
  (including `-d sat` fallback for USB bridges), and swap pressure.
- **`corex manage os-upgrade`** — supervised OS upgrade that refuses to start
  when an interrupted dpkg transaction is likely: CPU at or above 85°C, dpkg
  already dirty (it repairs first, then re-checks), or uptime under 15 minutes.
  Overridable with `--force`. Always reconciles with `dpkg --configure -a`
  afterwards regardless of the upgrade's exit status.
- **Docker start delayed 15s** so ~38 containers no longer start while the
  kernel, SSD mount and journald compete for CPU. This does not stagger
  individual containers; the thermal guardian handles the residual surge, and
  now begins sampling at 45s so it is watching while the surge happens.
- `test/unit/test_thermal.bats` — 15 tests covering the now load-bearing
  `SERVICE_CATEGORY` contract, shed-tier partitioning, threshold ordering and
  hysteresis, and bash-validity of both generated helper scripts.

### Fixed
- **UFW silently dropped and logged all Docker Swarm / Coolify overlay traffic.**
  `lib/security.sh` allowed only `docker0` and `172.16.0.0/12`, but Swarm-based
  services (Coolify) allocate overlay networks from `10.0.0.0/8`. Every overlay
  packet (e.g. `10.0.1.x -> 10.0.0.1`) was dropped and kernel-logged every
  10-60 seconds, producing a continuous `[UFW BLOCK]` flood that buried real
  security events. Added an explicit `10.0.0.0/8` allow rule and an explicit
  `ufw logging low` so the intent is recorded rather than inherited.
- **`vm.dirty_ratio` lowered from 40% to 10%** (`dirty_background_ratio` 10 -> 5,
  added `dirty_expire_centisecs=3000`). Allowing 40% of RAM to hold un-flushed
  writes meant multiple GB of unwritten data during heavy transfers; on an
  unclean shutdown all of it is lost, risking MariaDB/PostgreSQL corruption. It
  also caused multi-second stalls on flush.

### Added
- **Systemd journal size cap** (`/etc/systemd/journald.conf.d/99-corex.conf`).
  journald previously ran with its default of 10% of the filesystem and was
  never bounded. Now `SystemMaxUse=500M`, `SystemKeepFree=1G`,
  `MaxRetentionSec=1month`, with `Storage=persistent` retained so post-crash
  forensics remain possible.
- **Blackbox crash-forensics recorder** — `corex-blackbox.timer` samples
  temperature, load, memory, swap, CPU throttle count and container count to
  `/mnt/corex-data/blackbox.log` every 20 seconds. An unclean shutdown leaves
  nothing in the journal because journald never flushes; this makes the last
  line before a crash the diagnostic. Self-truncating at ~20MB.
- **Hardware watchdog** (`RuntimeWatchdogSec=60s`) so a hard kernel hang
  triggers an automatic reset instead of leaving the machine dark until it is
  manually power-cycled.
- **`lm-sensors` and `smartmontools`** added to the install package set. Neither
  was previously installed, so no temperature or SMART disk health data was
  available on any CoreX system.

### Changed
- **`corex manage cleanup` now actually reclaims the bulk of recoverable space.**
  It previously pruned only stale images, build cache and `/tmp`. It now also
  vacuums the systemd journal (30 day / 500M), clears the apt cache, prunes
  unused Docker networks, removes rotated logs older than 30 days, and reports
  before/after free space per filesystem. Docker volumes remain deliberately
  un-pruned. `apt-get autoremove --purge` is reported but not executed, since a
  dpkg transaction interrupted by a crash can remove a running kernel.
- **Unattended-upgrades no longer performs kernel upgrades.** Restricting
  `Allowed-Origins` to `-security` is not sufficient protection: Ubuntu ships
  kernel updates *through* the security origin. An unattended kernel upgrade is
  the most dangerous unsupervised operation on a mini server — it raises CPU
  load, and an interruption leaves `systemd` and `libc-bin` unconfigured, which
  can render the machine unbootable. `linux-*`, `libc6`, `libc-bin`, `systemd`
  and `udev` are now explicitly blacklisted and applied only via
  `corex manage os-upgrade`. `Remove-Unused-Kernel-Packages` is also now
  `false`, since removing a kernel is itself a dpkg transaction and a
  known-good fallback kernel is worth the disk space.

---

## [v3.0.0] - 2026-06-04

### Added
- **CoreX Dashboard (Go + HTMX)** — browser-based management UI at `https://dashboard.DOMAIN`
  - 4 tabs: Services, Storage, Network, System
  - Services tab: health status cards (HEALTHY/UNHEALTHY/MISSING), Start/Stop/Update actions, real-time log viewer via SSE
  - Storage tab: raw `corex manage storage` output + Cleanup / Preview Cleanup buttons
  - Network tab: service URL table with health badges + LAN setup reminder
  - System tab: host info (hostname, kernel, uptime, Docker/CoreX versions) + quick-reference command reference
  - `hx-boost` navigation — full page re-render on tab switch keeps nav active state correct
  - Input validation on all API endpoints (service names and actions allowlisted)
  - Log streaming via Server-Sent Events (`/api/logs/<container>`) — cancel on tab close / Escape key
  - Single Go binary ~15MB image (`golang:1.22-alpine` builder → `alpine:3.20` runtime)
  - Embedded templates/static via `//go:embed` — no files outside the binary
  - `dashboard/Dockerfile`, `dashboard/go.mod`, `dashboard/main.go`, `dashboard/templates/*.html`, `dashboard/static/tailwind.min.css`
- **CrowdSec firewall bouncer** — `crowdsec-firewall-bouncer-iptables` installed on host, adds iptables DROP rules for flagged IPs (previously CrowdSec collected intel but never blocked)
  - Bouncer connects to CrowdSec LAPI on `127.0.0.1:8081` (container port 8080 exposed to host port 8081 to avoid conflict with Traefik API on :8080)
  - API key auto-generated via `cscli bouncers add --force` (idempotent on re-run)
  - `crowdsec_repair()` restarts bouncer service; `crowdsec_destroy()` uninstalls package
- **CrowdSec `crowdsecurity/nginx` collection** added alongside existing linux/traefik/http-cve/sshd/nextcloud
- **`corex manage network-check`** — read-only diagnostic that tests HTTPS reachability (HTTP status code), SSL certificate expiry (days remaining), and DNS routing (LAN vs WAN) for every installed service. Also checks Traefik API health and Docker network membership for `proxy-net`, `monitoring-net`, and `ai-net`.

### Changed
- **Nextcloud before-starting hook: sed → occ** — all `config.php` edits now use `occ config:system:set` and `occ config:app:set` instead of `sed -i "s|);|...|"` (fragile, injection-prone). Introduced `_occ()` helper with 6-attempt retry loop. `config:system:set` writes directly to `config.php` (no DB dependency); `config:app:set` retries cover DB startup delay.

---

## [v2.5.0] - 2026-06-04

### Security Fixes (Critical)
- **Bash injection via eval in wizard.sh**: replaced with safe `printf+IFS read` pattern (no eval)
- **Traefik dashboard on all interfaces**: bound to `127.0.0.1:8080` only; UFW rule for 8080 removed
- **Vaultwarden open signup**: `SIGNUPS_ALLOWED` now defaults to `false`
- **Stalwart password from Docker logs**: pre-generated, passed via `STALWART_ADMIN_SECRET` env var
- **Restic password in world-readable backup script**: single-quoted heredoc; runtime read from credentials file
- **Temp file leaks in state.sh**: `trap 'rm -f "$tmp"' RETURN` added to all 5 `mktemp` functions

### Security Fixes (High)
- **awk credential parsing**: replaced with `sed 's/^[^:]*: //'` (handles passwords with spaces)
- **Dangerous glob in rm -rf**: `"${DATA_ROOT}/${svc}"*` → exact path, no glob
- **Silent `git reset --hard` on update**: confirmation flow, `git pull --ff-only`, `bash -n` post-validation
- **`log_warning` undefined in corex.sh**: added standard logging functions block

### Added
- Docker log rotation: `json-file` driver, `max-size: 10m`, `max-file: 3` (30MB cap per container)
- Docker on SSD opt-in via wizard (`DOCKER_ON_SSD` state, `data-root` in daemon.json)
- Per-service resource limits: `deploy.resources.limits` on all 14 service containers
- `corex manage storage`, OS disk, SSD, per-service data breakdown, Docker usage
- `corex manage cleanup [--dry-run]`, safe image/cache cleanup (no `docker system prune`)
- Prometheus disk alerts: SSD < 15% free, OS disk < 10% free (`alerts.yml`)
- Backup integrity verification: `restic check --read-data-subset=5%` after each backup
- Restore `--list` (snapshots only) and `--dry-run` (preview) flags
- Immich DB health check: `pg_isready -U postgres` with 30s start period
- Separate `BROWSERLESS_TOKEN` credential (was shared with `WEBUI_SECRET_KEY`)
- CrowdSec `crowdsecurity/nextcloud` collection added
- `lib/services/dashboard.sh`, plugin stub for upcoming Go+HTMX web UI (v3.0.0)
- Conditional directory creation, only creates dirs for selected services

### Changed
- `state.sh` `_COREX_VERSION`: `2.0.0` → `2.4.2` (version sync fix)
- `corex.sh` version: `2.4.0` → `2.5.0`
- `generate_pass()` entropy: 32 input bytes → 32 output chars (was 24 bytes, fewer chars after stripping)
- Nuke log path: `/tmp/` → `/var/log/` (survives reboot, audit trail)
- `cmd_update` digest check: skips pull+restart when remote digest matches local
- Unattended upgrades: proper `/etc/apt/apt.conf.d/50unattended-upgrades` (security-only, no auto-reboot)

---
## [v2.4.2] - 2026-03-09

### Added

- **HEVC video streaming via Memories** — iPhone `.mov` files (HEVC/H.265) cannot play in Chrome or Firefox natively. Added the Memories app with internal go-vod transcoding (Memories v7+ ships its own `go-vod-amd64` binary in `bin-ext/`). Transcodes on-demand to H.264 HLS adaptive bitrate streams for cross-browser playback. Falls back to the original stream if transcoding fails. ffmpeg is auto-installed in the Nextcloud container (skipped on restarts, only runs on recreate).

### Fixed

- **CalDAV/CardDAV redirect broken by docker-compose variable interpolation** — The CalDAV redirect regex replacement `https://$1/remote.php/dav/` used `\${1}` in the heredoc, which docker-compose interprets as a variable reference (producing empty string). Fixed by using `$$1` (docker-compose escape for literal `$`).
- **Memories config layer mismatch** — Memories reads transcoding settings from `config.php` via `config:system:set`, not from the database via `config:app:set`. Settings are now written to the correct config layer with proper `--type bool` for boolean values.
- **Upload speed regression after revert** — Extracted `_nextcloud_write_compose()` helper so `nextcloud_repair()` regenerates docker-compose.yml (previously repair only force-recreated from stale compose). Added `--remove-orphans` to clean up removed containers.

### Removed

- **ClamAV antivirus** — Removed. Hard `depends_on: service_healthy` risked blocking Nextcloud startup if ClamAV was slow. Not needed for a single-user homelab.
- **External go-vod container** — Removed. The `radialapps/go-vod:latest` container tried to download its binary from a Memories endpoint (`/static/go-vod`) that no longer exists in Memories v7+. Memories now handles transcoding internally.
- **`enabledPreviewProviders` override** — Removed. Replacing the entire default provider list broke preview generation for common file types.

---

## [v2.4.1] - 2026-03-07

### Fixed

- **Nextcloud "Unknown error during upload"**: Multiple issues caused file uploads to fail silently:
  - **`APACHE_BODY_LIMIT` not set**: Apache 2.4.54+ changed the default `LimitRequestBody` from unlimited to 1GB. The Nextcloud Docker image inherits this default, silently rejecting uploads >1GB. Now explicitly set to `0` (unlimited) via the official `APACHE_BODY_LIMIT` env var.
  - **`.htaccess` overrides server config**: Nextcloud regenerates `.htaccess` on every startup, and `AllowOverride All` means it can override `conf-enabled/` settings. Before-starting hook now patches `.htaccess` with `LimitRequestBody 0` after Nextcloud creates it (background process, adapted from Umbrel's post-start hook pattern).
  - **`max_chunk_size` occ command ran as root**: Created cache files with wrong ownership and failed silently (`2>/dev/null || true`). Now runs via `gosu www-data` with a 30-second retry loop for database readiness.
  - **PHP JIT instability**: `opcache.jit=1255` (aggressive tracing mode) known to cause segfaults in Nextcloud's chunked upload and WebDAV code paths. Disabled JIT, OPcache without JIT provides 95% of the performance benefit for I/O-bound workloads.

### Added

- **MariaDB health check**: `healthcheck.sh --connect --innodb_initialized` with 30s start period ensures database is ready before Nextcloud starts. Before-starting hooks that run `occ` commands now reliably find the database.
- **Redis health check**: `redis-cli ping` with 5s start period. Combined with `depends_on: condition: service_healthy` for proper startup ordering.
- **Nextcloud cron container**: Dedicated `nextcloud-cron` container runs background jobs (`/cron.sh`) so they don't compete with web request PHP workers. Shares the same data volume and image.
- **Security headers**: Added `X-Robots-Tag: noindex,nofollow` (prevents search engine indexing) and `Permissions-Policy: interest-cohort=()` (blocks FLoC tracking) via Traefik middleware.

### Changed

- **`depends_on` with health checks**: Nextcloud app and cron containers now use `condition: service_healthy` instead of simple service dependency, eliminating the race condition where hooks fail because the database isn't ready.
- **Triple-layer body limit fix**: `APACHE_BODY_LIMIT=0` env var + `LimitRequestBody 0` in `conf-enabled/` + `.htaccess` patching. Defense in depth against Apache's 1GB default.

---
## [v2.4.0] - 2026-03-07

### Fixed

- **Browser LAN bypass via SVCB/HTTPS DNS records** — Cloudflare publishes SVCB/HTTPS (Type 65) DNS records containing embedded IPv4/IPv6 address hints and ECH (Encrypted Client Hello) configuration. Chrome, Edge, and Firefox query these records and connect directly to the embedded Cloudflare IPs, completely bypassing AdGuard's A-record wildcard rewrite. `lan-setup` now blocks `||domain^$dnstype=SVCB` and `||domain^$dnstype=HTTPS` via AdGuard's filtering rules API.

- **Browser LAN bypass via QUIC Alt-Svc caching** — Chrome caches HTTP/3 QUIC connections to Cloudflare via the `Alt-Svc` HTTP header. Even after DNS changes, Chrome reuses these cached connections for up to 30 days. `lan-setup` now prints Chrome/Edge policy instructions to disable QUIC (`QuicAllowed=false`) and the built-in DNS client (`BuiltInDnsClientEnabled=false`) per platform.

- **Browser LAN bypass via IPv6** — When a domain uses Cloudflare, AAAA records point to Cloudflare IPv6 edge servers. Browsers prefer IPv6 over IPv4, so even with a correct A-record rewrite to the LAN IP, the browser connects via IPv6 to Cloudflare. `lan-setup` now prints IPv6 disable instructions per platform (macOS `networksetup`, Windows `Disable-NetAdapterBinding`, Linux `sysctl`).

- **Nextcloud upload failures via Cloudflare Tunnel** — Default chunk size (100MB) exceeds Cloudflare free plan's 100MB body limit, causing HTTP 413 errors on large file uploads. Now set to 10MB (10485760 bytes) via `occ config:app:set files max_chunk_size` in the before-starting entrypoint hook.

- **Secondary DNS defeating LAN fast-path** — `lan-setup` previously recommended `1.1.1.1` as secondary DNS. DNS race conditions meant some queries hit the fallback server, returning Cloudflare IPs instead of the LAN IP. Steps 1 and 2 now explicitly warn against setting a secondary DNS server.

### Added

- **Self-signed CA + wildcard certificate generation** — Traefik now auto-generates a CoreX Pro CA and `*.DOMAIN` wildcard certificate on deploy. The wildcard cert is served as Traefik's default TLS certificate via a file provider (`dynamic.yml`). LAN clients that trust the CA get valid HTTPS without Let's Encrypt, which is critical for setups where TLS-ALPN-01 challenges are blocked by NAT or ISP restrictions.

- **Traefik file provider** — Added `providers.file` configuration in `traefik.yml` pointing to `dynamic.yml`. This loads the default wildcard cert store alongside the existing Docker provider and ACME resolver. Let's Encrypt certs take priority when available.

- **`lan-setup` Step 4: Browser Configuration** — Platform-specific instructions for disabling Chrome/Edge QUIC caching and built-in DNS client. Covers macOS (`defaults write`), Windows (registry policies), and Linux (JSON policy files).

- **`lan-setup` Step 5: Disable IPv6** — Platform-specific instructions for disabling IPv6 on the LAN interface to prevent Cloudflare IPv6 bypass. Covers macOS (`networksetup -setv6off`), Windows (`Disable-NetAdapterBinding`), and Linux (`sysctl`).

- **`lan-setup` Step 6: Trust CA Certificate** — Instructions for trusting the CoreX Pro CA cert on macOS (Keychain Access), Windows (Certificate Manager), iOS (Profile Install + Trust Settings), and Android (Install from storage).

- **`lan-setup` SVCB/HTTPS DNS blocking** — Automatically adds AdGuard custom filtering rules via the `set_rules` API to block SVCB and HTTPS DNS record types for the domain.

- **`lan-setup` verification improvements** — Updated verify section with browser DevTools instructions (check for `cf-ray` response header), browser restart guidance, and improved troubleshooting pointers.

### Changed

- **`lan-setup` DNS advice** — Steps 1 and 2 now warn against setting a secondary DNS server, as DNS race conditions with fallback servers are the most common reason the LAN fast-path fails.
- **Traefik `docker-compose.yml`** — Added volume mounts for `dynamic.yml` and `certs/` directory.
- **Traefik `traefik_repair()`** — Now regenerates LAN certs and `dynamic.yml` if missing before force-recreating containers.
- **Traefik `traefik_credentials()`** — Now prints the CA cert path when available.
- **Nextcloud before-starting hook** — Now also sets `max_chunk_size` to 10MB via `occ` command.

### How it works

When a domain uses Cloudflare (proxy enabled), browsers have five independent paths that can bypass the AdGuard DNS rewrite and route traffic through Cloudflare instead of the LAN:

1. **A-record lookup** → solved by AdGuard wildcard DNS rewrite (existing)
2. **SVCB/HTTPS (Type 65) DNS records** → contain embedded Cloudflare IPs that browsers query directly → solved by AdGuard filtering rules
3. **HTTP/3 QUIC Alt-Svc cache** → Chrome caches QUIC connections to CF for 30 days → solved by Chrome policy
4. **Browser built-in DNS** → bypasses system DNS entirely → solved by Chrome policy
5. **IPv6 AAAA records** → browsers prefer IPv6 to CF over IPv4 to LAN → solved by disabling IPv6 on LAN interface

All five layers must be addressed for the LAN fast-path to work reliably. The `lan-setup` command now handles all of them: layers 1-2 are automated via AdGuard API, layers 3-5 are guided with per-platform instructions.

**For existing installations:** Re-run `sudo bash corex-manage.sh lan-setup` and follow the new Steps 4-6.

---

## [v2.3.0] - 2026-03-07

### Fixed

- **Traefik Docker Engine 29+ compatibility** — Upgraded from `traefik:v3.0` to `traefik:v3.6`. Docker Engine 29 raised the minimum API version from v1.25 to v1.44, but Traefik versions prior to v3.6 hardcoded Docker API v1.24 in their Go client library. This caused Traefik's Docker provider to fail completely — zero routes discovered, no container labels read, no Let's Encrypt certificates issued. All traffic was forced through Cloudflare Tunnel instead of the LAN fast-path, resulting in KB/s transfer speeds. Traefik v3.6 includes automatic Docker API version negotiation ([traefik/traefik#12256](https://github.com/traefik/traefik/issues/12253)).

### Added

- **Nextcloud LAN transfer performance tuning** — Fixes KB/s transfer speeds over LAN, achieving full gigabit throughput:
  - **PHP streaming:** `output_buffering = Off` — the #1 fix. Default 4KB buffering caused PHP to churn through tiny chunks instead of streaming files directly to Apache
  - **OPcache + JIT:** PHP scripts precompiled with JIT (1255 mode, 128MB buffer) — faster page loads and file browser rendering
  - **APCu local cache:** 128MB shared memory cache for Nextcloud metadata lookups — injected into `config.php` via startup hook
  - **Redis file locking:** Automatically configured via `before-starting` entrypoint hook to prevent file corruption on parallel access
  - **Apache binary bypass:** `mod_deflate` disabled for images, videos, archives, and ISO files — eliminates CPU-bound gzip bottleneck on large transfers
  - **Apache timeout extension:** `mod_reqtimeout` body timeout set to unlimited (`body=0`) — multi-GB uploads no longer killed after 20 seconds
  - **MariaDB performance:** `innodb-buffer-pool-size=256M`, `innodb-log-file-size=64M`, `O_DIRECT` flush method, relaxed commit flushing — faster file listing queries
  - **Redis persistence:** `--save 60 1 --loglevel warning` — periodic snapshots with reduced log noise
  - **CalDAV/CardDAV middleware:** Traefik regex redirect for `.well-known/caldav` and `.well-known/carddav` — fixes iOS/macOS calendar and contacts sync discovery
  - **HSTS headers:** `Strict-Transport-Security` with 180-day max-age, includeSubdomains, and preload via Traefik middleware
  - **Traefik response streaming:** `flushInterval=100ms` on Nextcloud loadbalancer — ensures Traefik forwards response chunks immediately

- **Traefik transport timeout configuration** — Unlimited read/write timeouts on the `websecure` entrypoint:
  - `readTimeout: 0s` — large file uploads no longer killed after Traefik's default 60-second timeout
  - `writeTimeout: 0s` — large file downloads stream without time limit
  - `idleTimeout: 300s` — 5-minute idle timeout for persistent connections

### Changed

- **Nextcloud docker-compose** — Three new volume mounts for performance configs:
  - `zzz-corex-performance.ini` → `/usr/local/etc/php/conf.d/` (PHP tuning, loaded last via zzz- prefix)
  - `corex-apache-perf.conf` → `/etc/apache2/conf-enabled/` (Apache transfer tuning)
  - `hooks/before-starting/` → `/docker-entrypoint-hooks.d/before-starting/` (config.php injection)
- **`nextcloud_repair()`** now regenerates performance config files before force-recreating containers — existing installations get the tuning via `corex manage repair nextcloud` without a full redeploy

### How it works

The default `nextcloud:stable` Docker image is optimized for compatibility, not LAN speed. PHP's `output_buffering=4096` forces every file download through a 4KB buffer-and-flush cycle. Apache's `mod_deflate` tries to gzip binary files (photos, videos), burning CPU for zero compression gain. Apache's `mod_reqtimeout` kills request bodies after 20 seconds. Traefik's default `readTimeout=60s` drops upload connections.

These four bottlenecks compound: a 500MB photo upload gets gzipped (CPU-bound), buffered through 4KB PHP chunks, timeout-killed by Apache after 20s, and dropped by Traefik after 60s. The result is KB/s transfer speeds on a gigabit LAN.

The fix: stream (don't buffer), skip compression on binary content, and remove all timeout ceilings. After applying, Nextcloud file transfers should saturate your LAN link.

**For existing installations:** `corex manage repair nextcloud` (after updating CoreX Pro scripts).

---

## [v2.2.0] - 2026-03-06

### Added

- **Network performance tuning** (`corex manage network-tune`): New command that diagnoses network interfaces, displays current vs optimal kernel parameters, and applies high-performance tuning. Transforms file transfer speeds from KB/s to hundreds of MB/s on gigabit+ networks.
  - Detects all ethernet and wireless interfaces with link speed, state, and MTU
  - Shows 14 critical kernel network parameters with current values
  - Applies BBR congestion control (Google's algorithm, 2-10x better than CUBIC on LAN)
  - Tunes TCP buffer sizes from ~200KB default up to 64MB max per socket
  - Enables TCP Fast Open, MTU path probing, window scaling, and SACK
  - Prints diagnostic speed tips (cable check, iperf3 testing, SMB multichannel verification)
  - Safe to re-run, detects if tuning is already applied

- **High-performance SMB3 for Time Machine**: Rebuilt the Time Machine service with optimized Samba configuration for multi-gigabit LAN transfers:
  - SMB3 minimum protocol enforced (disables insecure SMB1/SMB2)
  - SMB multichannel enabled (uses all available NICs simultaneously)
  - 8MB read/write chunks per SMB request (up from default 64KB, 128x larger)
  - 2MB socket buffers with TCP_NODELAY for low-latency transfers
  - Async I/O via sendfile for zero-copy kernel-level file transfers
  - Aggressive client caching via level2 oplocks
  - Custom `smb-performance.conf` overlay bind-mounted into the container
  - Increased file descriptor limits (ulimits 65536)

- **Interactive menu option 4**: "Network tune" added to `corex.sh` interactive menu

### Changed

- **Kernel network parameters** (lib/security.sh): Expanded from 14 security-only params to 50+ params covering both security and performance:
  - TCP buffer auto-tuning: min 4KB → default 256KB → max 64MB
  - BBR congestion control with fq qdisc (replaces CUBIC + pfifo_fast)
  - Connection handling: somaxconn 4096, netdev_max_backlog 16384
  - TCP keepalive tuned for faster dead connection detection (60s interval)
  - VM tuning: swappiness 10, dirty_ratio 40 for file-server workloads
  - File descriptor limits: 2M max, inotify watches 524K
  - Source route rejection on all interfaces (IPv4 + IPv6)
  - TCP RFC 1337 compliance (TIME-WAIT assassination protection)

### Security Hardened

- **SSH ciphers restricted**: Only modern, audited algorithms allowed:
  - KEX: curve25519-sha256, diffie-hellman-group16/18-sha512
  - Ciphers: chacha20-poly1305, aes256-gcm, aes128-gcm
  - MACs: hmac-sha2-512-etm, hmac-sha2-256-etm
  - Empty passwords disabled, Debian banner removed
  - Client alive interval 300s with max 2 probes (auto-disconnect idle sessions)

- **Fail2ban upgraded to 3-jail system**:
  - `sshd`: Standard jail, 3 failures in 10min → 24hr ban
  - `sshd-aggressive`: Aggressive detection, 2 failures in 1hr → 7-day ban
  - `recidive`: Repeat offender jail, 3 Fail2ban bans in 24hrs → 30-day ban
  - Ban action changed from iptables to UFW for consistent firewall management

---
## [v2.1.1] - 2026-03-02

### Fixed

- **`corex manage lan-setup` HTTP 400 on domain with embedded quotes** — The v1→v2 state migration extracted the domain from `traefik.yml`'s `email:` field using a regex that captured surrounding YAML quotes (e.g. `"admin@yourdomain.com"` → after stripping `admin@`, stored `"yourdomain.com"` with literal quote characters). This caused the AdGuard DNS rewrite API call to send malformed JSON (`{"domain": "*."yourdomain.com"", ...}`) and receive HTTP 400.
  - Root-cause fix in `_migrate_v1_if_needed()`: pipe through `tr -d '"'` before calling `sed 's/admin@//'` to strip any YAML quote characters during migration.
  - Defensive fix in `_load_config()`: `DOMAIN` and `SERVER_IP` are now cleaned with `| tr -d '"'` on load, so existing installations with already-corrupt `state.json` values are fixed transparently on the next run — no manual state file editing required.

---

## [v2.1.0] - 2026-03-01

### Added

- **LAN fast-path setup** (`corex manage lan-setup`): New command that eliminates the manual AdGuard DNS rewrite step and prints complete router/device DNS configuration instructions.
  - Automatically detects the AdGuard admin port from `AdGuardHome.yaml`
  - Calls AdGuard's REST API (`POST /control/rewrite/add`) to register a wildcard `*.yourdomain.com → SERVER_IP` DNS rewrite
  - Prompts for AdGuard credentials if the API requires auth (post-wizard state)
  - Falls back to manual instructions if the API call fails
  - Prints step-by-step DNS setup instructions for router, macOS, Windows, iPhone, and Android
  - Includes a verification step (`nslookup nextcloud.domain`) to confirm the fast-path is working
- **Interactive menu option 3**: "LAN fast-path setup" added to `corex.sh` interactive menu for post-install systems
- **Post-install guide updated**: `lib/summary.sh` now shows `lan-setup` as step 2 in "First Things To Do" (replacing the old manual AdGuard UI instruction)

### How it works

When devices on your LAN use AdGuard (running on the CoreX server) as their DNS server, `*.yourdomain.com` resolves to the server's local IP instead of Cloudflare. All traffic, file uploads to Nextcloud, photo syncs with Immich, Vaultwarden vault access, stays entirely on the local network at full LAN speed (~1 Gbps), bypassing the Cloudflare Tunnel entirely.

External access through Cloudflare Tunnel continues to work unchanged for devices off the LAN.

---
## [v2.0.1] - 2026-02-22

### Fixed

- **`corex doctor` on v1 installs:** `corex-manage.sh` was hard-failing with "No state file found" when `/etc/corex/state.json` didn't exist. `_load_config` now calls `_migrate_v1_if_needed()` automatically before reading state — detecting running Traefik, reconstructing state from `docker ps`, and writing `state.json` inline, then proceeding with the doctor health check without any user action required.
- **v1→v2 migration coverage:** Expanded container-to-service mapping to include all sub-containers (nextcloud-db, nextcloud-redis, immich-redis, immich-ml, node-exporter, cadvisor, browserless) so all services are correctly detected from a v1 install.
- **Duplicate service recording in migration:** Services with multiple containers (Nextcloud, Immich, monitoring) were being recorded multiple times; fixed with a `seen_svcs` deduplication guard.

---

## [v2.0.0] - 2026-02-21

This is a major architectural release. The monolithic 1,865-line installer is replaced by a modular `lib/` system. Existing v1 installations are not broken — a migration path reconstructs state from running containers automatically.

### Added

- **`lib/` modular architecture** — All installer logic extracted into focused, testable modules:
  - `lib/common.sh` — Shared logging, colors, and utility functions
  - `lib/state.sh` — `/etc/corex/state.json` management via jq (tracks installed services and configuration)
  - `lib/wizard.sh` — Full interactive setup wizard with whiptail UI + plain-read fallback
  - `lib/preflight.sh` — Pre-flight checks and password generation (Phase 0)
  - `lib/drive.sh` — SSD partitioning and mounting (Phase 1)
  - `lib/security.sh` — SSH hardening, UFW, Fail2ban, sysctl (Phase 2)
  - `lib/docker.sh` — Docker install and network creation (Phase 3)
  - `lib/directories.sh` — Directory structure and file ownership (Phase 4)
  - `lib/backup.sh` — Restic setup, corex-backup.sh, corex-restore.sh (Phase 6)
  - `lib/summary.sh` — Credentials file and dashboard docs (Phase 7)

- **Plugin-style service modules** — Each service is now a self-contained file in `lib/services/`:
  - `traefik.sh`, `adguard.sh`, `portainer.sh`, `nextcloud.sh`, `immich.sh`
  - `vaultwarden.sh`, `n8n.sh`, `stalwart.sh`, `timemachine.sh`, `coolify.sh`
  - `crowdsec.sh`, `cloudflared.sh`, `monitoring.sh`, `ai.sh`
  - Each module exports metadata vars and 6 lifecycle functions: `_dirs`, `_firewall`, `_deploy`, `_destroy`, `_status`, `_repair`
  - Auto-discovered by wizard, doctor, and manage commands — drop a new file, it appears everywhere

- **Interactive wizard** (`lib/wizard.sh`) — Replaces manual config editing:
  - Guided prompts for domain, server IP, email, timezone, SSH port, Cloudflare token
  - Service selection with whiptail checklist (categories: core, storage, security, productivity, AI, monitoring)
  - Installation profiles: `minimal`, `full`, `privacy`, `dev`, `nodomain`
  - Input validation with immediate re-prompting on invalid entries
  - Plain-read fallback when running non-interactively or without whiptail

- **`corex-manage.sh`** — Full post-install service manager:
  - `status` — Live health table (HEALTHY / UNHEALTHY / MISSING) for all installed services
  - `add <svc>` — Deploy a new service without re-running the installer
  - `remove <svc>` — Stop and optionally delete a service and its data
  - `enable / disable <svc>` — Start or stop a service without removing it
  - `update [--all | <svc>]` — Pull latest images and recreate containers
  - `repair [--all | <svc>]` — Force-recreate unhealthy containers (no data loss)
  - `replace <svc>` — Full destroy + redeploy of a service
  - `doctor` — Check all services and auto-repair unhealthy ones

- **`corex.sh` new commands**:
  - `doctor` — Runs `corex-manage doctor` (health check + auto-repair)
  - `manage <cmd>` — Passes through to `corex-manage.sh`
  - Context-aware interactive menu (shows different options pre/post install)

- **`/etc/corex/state.json`** — Machine-readable installation state:
  - Stores domain, server IP, email, timezone, SSH port, CF tunnel token
  - Tracks each service: installed, enabled, installed_at timestamp
  - Read/written by `lib/state.sh` functions; overridable with `COREX_STATE_FILE` env var for testing

- **v1 → v2 migration** — Running the installer on an existing v1 system:
  - Detects Traefik running + missing `state.json`
  - Reconstructs state from `docker ps` output (container-to-service mapping)
  - Writes `state.json` and exits — no restarts, no data changes

- **Test infrastructure** (`test/`):
  - `test/Dockerfile.test` — Ubuntu 24.04 container with bats, shellcheck, jq, docker-compose
  - `test/run-tests.sh` — Test runner (unit + smoke)
  - `test/unit/test_common.bats` — Unit tests for logging and utility functions
  - `test/unit/test_state.bats` — Unit tests for all state.sh functions
  - `test/unit/test_wizard.bats` — Unit tests for validation functions
  - `test/smoke/test_all_compose.bats` — Validates generated docker-compose files for all 14 services

- **`CLAUDE.md`** — Comprehensive AI assistant context document covering architecture, decisions, gotchas, conventions, and service dependency map

### Changed

- **`install-corex-master.sh`** refactored from 1,865-line monolith to ~200-line thin orchestrator:
  - Sources all `lib/` modules; calls `run_wizard` then the 7 phases in sequence
  - Loops over `SELECTED_SERVICES[]` from wizard; calls `_deploy_service` for each
  - All business logic lives in the modules — orchestrator is just sequencing
- **`corex.sh`** version bumped to `2.0.0`; banner uses `v${COREX_VERSION}` dynamically
- **README** fully rewritten to document v2 architecture, wizard, manage commands, v1 upgrade path, and plugin extensibility

### Architecture

- No live server required for testing (Docker-in-Docker + bats)
- Re-run on existing install → health check + repair only (healthy services never restarted)
- Adding a new service = one file in `lib/services/` (zero changes to core scripts)
- Strict mode (`set -uo pipefail`) on all new lib files; `set -e` kept on orchestrator

---

## [v1.1.0] - 2026-02-11

### Fixed

- **AdGuard Home:** Port mapping mismatch — first-run wizard listens on 3000, post-setup switches to 80. Script now auto-detects and maps accordingly.
- **Time Machine:** Authentication failure — env var is `PASSWORD` not `TM_PASSWORD` for the `mbentley/timemachine:smb` image.
- **Time Machine:** Moved from rigid dedicated 400GB partition to shared data pool for flexible storage.
- **Time Machine:** Removed dbus/avahi socket mounts that caused container socket conflicts.
- **Phase 6 (Backup):** `cron` package not installed on Ubuntu 24.04 Server minimal — added explicit install.
- **Phase 6 (Backup):** `restic` install check before attempting repo initialization.
- **Phase 6 (Backup):** Crontab update crashed with `set -o pipefail` on empty crontab — rewritten with safe intermediate variables.
- **Prometheus:** Restart loop caused by incorrect data directory permissions — added `chown 65534:65534`.

### Added

- **Stalwart Mail:** Auto-captures admin credentials from first-run container logs and saves to credential file.
- `corex.sh` — Unified CLI entry point (install / nuke / migrate).
- `nuke-corex.sh` — 10-phase uninstall/rollback script with dry-run support.
- `migrate-domain.sh` — Domain migration across all 14 services with backup and auto-restart.
- `NUKE.md` — Complete documentation for the nuke script.
- `CHANGELOG.md` — This file.

### Changed

- `cron` added to Phase 2 apt-get package list.
- Stalwart credentials now included in `/root/corex-credentials.txt` and dashboard docs.
- README updated with one-liner install, uninstall section, domain migration, and repo structure.

---

## [v1.0.0] - 2026-02-10

### Fixed

- Added `loadbalancer.server.port` labels to ALL 9 web services (was missing on 8 of 9).
- **Time Machine:** Added `TM_UID`/`TM_GID`, avahi socket, dbus mount, samba state volume.
- **n8n:** Added `N8N_PORT`, `N8N_PROTOCOL: https`, `user: 1000:1000`, `GENERIC_TIMEZONE`.
- **Nextcloud:** Added `OVERWRITEPROTOCOL: https`, `OVERWRITEHOST`, `TRUSTED_PROXIES` (fixed redirect loops).
- **Immich:** Quoted `model-cache:/cache` volume reference (YAML syntax fix).
- **Portainer:** Data stored on SSD (`${DATA_ROOT}/portainer`) instead of anonymous Docker volume.
- **Stalwart Mail:** Updated from pinned `v0.8.0` to `latest`.
- **resolv.conf:** Locked with `chattr +i` to survive reboots.
- **Cloudflared:** Uses docker-compose instead of raw `docker run` (manageable, restartable).
- **Directories:** Added missing `n8n`, `open-webui`, `browserless`, `crowdsec-config` directories.

### Added

- Phase 6: Restic backup system with `corex-backup.sh`, `corex-restore.sh`, and daily cron.
- `avahi-daemon` package install for Time Machine macOS Bonjour discovery.
- Open WebUI `loadbalancer.server.port` label for Traefik routing.
- Comprehensive inline comments explaining every architectural decision.
- `/root/CoreX_Dashboard_Credentials.md` — Full Markdown docs with credentials, URLs, and setup guide.

---

## [v0.1.0] - 2026-02-09

### Added

- "Brains on System, Muscle on SSD" architecture — Docker engine on local disk, all data on external SSD.
- Smart credential loading — generates on first run, loads from file on re-runs.
- Explicit `container_name` on all services for predictable Docker DNS.
- Bridge-mode AdGuard Home (avoids port 80 conflict with Traefik).
- Interactive SSD partitioning with safety checks and skip-format option.
- UUID-based fstab entries for stable mounts across device reordering.

### Services (14 total)

- Traefik v3, AdGuard Home, Portainer, Nextcloud (MariaDB + Redis), Immich (PostgreSQL + ML), Vaultwarden, n8n, Time Machine, Stalwart Mail, Coolify (installer only), CrowdSec, Uptime Kuma, Grafana + Prometheus + Node Exporter + cAdvisor, Cloudflare Tunnel, Ollama + Open WebUI + Browserless.

### Security

- SSH hardening (custom port, root disabled, max 3 attempts).
- UFW firewall with per-port rules and Docker subnet allowance.
- Fail2ban (3 failures → 24hr ban).
- CrowdSec community IPS.
- Kernel hardening via sysctl (anti-spoof, SYN cookies, ICMP lockdown).
- Automatic security updates via unattended-upgrades.

---

## Version Numbering

CoreX Pro uses semantic versioning: `MAJOR.MINOR.PATCH`

- **MAJOR** (v1, v2...): Breaking changes, architectural shifts, new phases
- **MINOR** (v1.1, v1.2...): New features, bug fixes, new scripts
- **PATCH** (v1.1.1, v1.1.2...): Small fixes, typos, documentation updates

[v2.4.0]: https://github.com/itismowgli/corex-pro/releases/tag/v2.4.0
[v2.3.0]: https://github.com/itismowgli/corex-pro/releases/tag/v2.3.0
[v2.2.0]: https://github.com/itismowgli/corex-pro/releases/tag/v2.2.0
[v2.1.1]: https://github.com/itismowgli/corex-pro/releases/tag/v2.1.1
[v2.1.0]: https://github.com/itismowgli/corex-pro/releases/tag/v2.1.0
[v2.0.1]: https://github.com/itismowgli/corex-pro/releases/tag/v2.0.1
[v2.0.0]: https://github.com/itismowgli/corex-pro/releases/tag/v2.0.0
[v1.1.0]: https://github.com/itismowgli/corex-pro/releases/tag/v1.1.0
[v1.0.0]: https://github.com/itismowgli/corex-pro/releases/tag/v1.0.0
[v0.1.0]: https://github.com/itismowgli/corex-pro/releases/tag/v0.1.0
