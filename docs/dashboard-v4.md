# Dashboard v4

Status: delivery stages 1 to 5 are built (2026-12-10). The new layout is the default and the classic one is a click away. The classic sections still render inside Machine and Settings, and are removed once the new places have replaced them on the box. Pins in the modules still move only with a CoreX update.

The dashboard is rebuilt around one question: is the box fine, and if not, what do I press. Ten sections become five places. Every number on screen carries its limit or a reason to be there. Every action is recorded with who started it. Updates and disk cleanup stop being decisions the owner makes and become things the box does, reports, and undoes when they go wrong.

The frontend is rewritten from scratch. The Go server, the agent, the login (password, TOTP, passkey, step-up) and the build checks are kept and extended, because each of them is hardened against a bug that already happened.

This direction came out of a structured debate between three positions (an operator console in the Linear style, a calm phone-first instrument, and a full control plane replacing SSH), argued in three rounds with the positions swapped each round. All three final verdicts converged on what follows.

## What is wrong today

The sections follow data sources, not tasks. Temperature appears four times on Health. Disks appear on Overview, Health and Storage. There are ten sections for one machine.

The alarm box on Overview is four sentences with no start time, no cause and no button. It is assembled in the browser from a snapshot (`overview-tab.tsx:129-141`), so it has nothing to remember a start time with.

A service row shows a status word, a name, a URL and a switch. It has no CPU, memory, uptime or last change, and the switch is the loudest object on the page.

Prose explains the interface ("Tap a tile to see what is using it"). Sparklines have no scale and no threshold line. Actions open dialogs and leave no record of who did what.

## Rules every screen has to pass

1. A number is shown with its limit, its trend, or the reason it is on screen. A number that changes no decision is removed.
2. A fact is shown once. Other places link to it.
3. A problem is a finding: a stable id, when it started, the cause the source reported, and one action. It closes by itself when the condition clears. There is no snooze, because a single owner who snoozes a real fault forgets it.
4. A cause is shown only when a source reported it. Two problems open at the same time sit next to each other with their sources, and the page does not claim one caused the other. A wrong cause read on a lock screen is worse than none (gotcha #40).
5. An action changes its row at once, then the job result replaces that state. A failure rolls back and shows the reason.
6. Every action is recorded in Activity with who started it: the owner, Telegram, the schedule, or the box itself.
7. Every place has a URL that can be pasted into Telegram, such as `#services-immich`.
8. An empty state says what is true ("No open findings, checked 20 s ago"), never just nothing.
9. No sentence explains the interface. A sentence stays only where it changes what the owner would do.

## The five places

### Home

The default view. On a phone it is the whole product.

The first line is the verdict: "All fine" or "3 things need you". Under it, the open findings, newest first. Each row shows a state dot, the finding, the cause line from its source, when it started, the source, and one action button. Selecting a row opens a side pane with a two-hour status strip, the last log lines that explain it, any other open finding started in the same window, and the actions that apply.

Under the findings, four numbers with their limits: CPU temperature against the 80 C line, memory available, Data SSD free against its warning level, and the last backup with its check result. Then the three most recent Activity entries.

When nothing is open, the page is the verdict, the four numbers and the recent activity. That is the "all fine" screen.

Findings come from sources that exist today: the watchdog (temperature, load, memory, disk, containers, shed, routes), the thermal guardian, Kuma, dpkg, the backup and the stuck-disk guard.

### Services

One dense list, 32 px rows on a fixed column grid: state dot, name, version, CPU, memory, uptime, last change, update available. Filters replace three of today's sections: All, Needs you, Has update, Sleeping, Off, and Not installed (today's Catalogue). Sort only. There are no saved views, column pickers or bulk select in the first release: with 22 services, search and one sort are enough.

Selecting a row opens a pane with tabs for Overview, Logs, Metrics and History. Overview shows each container's state and exit code, the image and whether it is the newest, the data directory size, the memory limit, the services it depends on, and its route. Actions are Restart, Repair, Open logs and Switch off. Switching off asks first. The per-row switch is removed.

Keyboard: J and K move, Enter opens, R restarts, slash searches, Cmd+K runs any action.

A service that is not installed shows the exact `corex manage add` command to copy, until install from the browser exists (see the capability table below).

### Machine

One page replaces Health, Storage, Network and System. One fixed window of two hours, sampled every 20 s from `blackbox.log`, which already exists. There is no range toggle.

The temperature chart has a real y axis, dashed lines at 80 and 85 C, hover values, and a shaded band wherever the guardian lowered the CPU ceiling. CPU use is drawn under it on the same time axis, so a spike and its heat line up.

Disks are rows with a bar, used and total, and growth per day. The cleanup preview lives here. Memory and load, SMART results, the stuck-disk guard, the address, the tunnel, the certificate expiry and the CPU ceiling are short fact lists.

### Activity

One reverse timeline of everything the box and its owner did, kept 30 days. Filters by who started it (you, Telegram, schedule, the box itself) and by kind (all, failures, findings). A failed action keeps its full output.

### Settings

The account (password, TOTP, passkeys, sessions, access log), plus typed forms for the stuck-disk guard, power and maintenance schedule. The watchdog thresholds form comes later because it has no validating setter yet.

## The phone

Home is designed for the phone first. The other places collapse to one column, and the pane opens full screen. Navigation is a bottom bar with the four places, and Settings sits behind the account menu. The phone layout is designed, not just squeezed: the verdict, the three findings with their buttons and the four numbers fit one 390 by 844 screen.

## Updates and storage run themselves

Today the 7am `updates` task only counts new images (`lib/maintenance.sh:409`), and the owner decides each update. Some images track `latest`, some are pinned to an exact version, and some carry a hold with a reason. The owner should not have to decide any of that.

### Updates

Each module declares an update policy once, written by whoever maintains the module, never by the owner:

| Policy | What the box does | Examples |
|---|---|---|
| automatic | Applies new patch and minor releases at night | Vaultwarden, Traefik, AdGuard, CrowdSec |
| automatic with backup | Takes a Restic snapshot of that service's data first, then applies | Nextcloud within a major, Immich within a minor, Jellyfin, n8n and Portainer, whose migrations do not run backwards |
| one step at a time | Opens a finding with one button, because the upgrade runs a migration that cannot be skipped or undone | Nextcloud 34 to 35, PostgreSQL majors, Immich with its paired database (gotcha #79) |

Every automatic update runs the same way. The box pulls the new image, recreates the service, and watches its health check and Kuma for ten minutes. If either fails, it puts the previous image back on its own and opens a finding with the log lines that explain why. Every update, success or rollback, is an Activity entry.

The pins stay in the modules, but the box moves them. A pin becomes the last version that passed on this box, recorded in state, instead of a number someone typed. `latest` is never used, because a moving tag can carry a major upgrade with a migration overnight (gotchas #19 and #26).

The Updates section disappears. What remains is the Has update filter on Services, and a finding when a one-step-at-a-time upgrade is waiting.

### Storage

Cleanup becomes adaptive instead of weekly. Today `task_cleanup` runs every 168 hours whatever the disk is doing. In v4, the box cleans when a disk crosses its warning level, and cleans only what can be rebuilt: unused images, build cache, rotated logs, the journal past its size cap, and the apt cache. User data is never touched automatically: photos, files, mail, model downloads, databases.

The dashboard shows two things. The first is what is using each disk, grouped by service. The second is the Activity entry for each cleanup with how much it freed. When a disk will still be full within 30 days after cleanup, Home gets a finding that names the biggest consumer, such as Immich uploads at 412 GB, with a link to that service.

Ollama models are the one judgement call: they are large and can be downloaded again. They stay manual, as a button that lists each model with its size and when it was last used.

## Backend prerequisites, in order

1. One JSON lines file, `/var/log/corex/events.log`, that every writer appends to with a timestamp, actor, kind, subject and result. The agent writes the actor on every job line (`agent/corex-agent.py:489`); today it has none. Until every source writes here, Activity reads `blackbox.log`, `corex-agent.log` and the dashboard auth log directly, and marks other sources as not yet recorded.
2. A findings ledger: id `source:subject`, first seen, last seen, cause text, action. Built by folding the watchdog log (first DOWN after the last UP per key, `lib/watchdog.sh:205-223`), the thermal state, Kuma heartbeats and `dpkg_clean()`. Closed findings move to Activity.
3. Job history that survives an agent restart. Today the agent keeps 60 jobs in memory (`MAX_JOB_HISTORY`, `corex-agent.py:197`).
4. Agent actions for the three settings forms, reusing the bash setters that already validate (`lib/io_guard.sh:140-160`, `lib/power.sh:255-290`, `lib/maintenance.sh:90-92`). Three of the config files are `source`d by root, so every value is matched against a strict pattern or an enum and the agent writes the whole line itself. A `$(...)` in a value would otherwise run as root.
5. Update policies in the module metadata, the nightly apply with health watch and rollback, and the pin recorded in state.
6. Adaptive cleanup driven by the disk warning levels, with freed bytes written to `events.log`.

## What the dashboard can do

| Capability | When |
|---|---|
| Start, stop, restart, repair, update, logs, cleanup preview, doctor | Release 1, as recorded jobs |
| Settings forms for the stuck-disk guard, power and maintenance | Release 1, behind step-up |
| Watchdog thresholds form | Later, needs a new setter |
| Install and remove services | Later, after the bash is fixed (below) |
| Ubuntu upgrade as a long job | Later, needs a job that survives a dashboard restart |
| LAN setup | Not until it can snapshot and restore AdGuard rules |
| Nuke, rescue boot, migrate domain, Restic password, `os-upgrade --force` | Never from the browser |

### Bash that has to be fixed first, whatever the dashboard does

The debate turned up four faults in `corex-manage.sh` that are worth fixing on their own:

- `cmd_remove` uses `rm -rf ... || true`, which swallows failures, and a module without a `destroy` function only warns (lines 213-215 and 433). Remove can report success having done nothing.
- `cmd_remove` prompts twice with `read -r -p` (lines 400-401). It needs `--yes` and `--delete-data`, and `--delete-data` should refuse unless the last backup is recent.
- `cmd_add` exits on the first error (line 363) and leaves directories, firewall rules and a half-started stack behind. It needs a rollback or an honest partial result.
- `cmd_lan_setup` replaces every AdGuard user rule (around line 1790). A failure halfway loses the owner's custom filters.

`io-guard.log` also has no logrotate entry.

## Design system changes

Most of `DESIGN.md` and `index.css` stays: the five type sizes, tabular numbers, the 4 px grid, radii of 4, 6 and 8, motion of 90 and 140 ms, colour as a reading, and the design and screenshot checks.

What changes:

- New tokens for row height (32 px), pane width, and a sticky list header. The card model in rule 10 does not describe a list with a pane.
- An explicit selected row token, separate from the accent.
- Rule 14 ("no spinner") becomes a requirement for optimistic state.
- A new rule that every number shows its threshold or a reason.
- State is a small dot, not a coloured pill.
- Two font weights only, 400 and 500.

## Checks that move with it

`render-check.mjs` mounts every place with fixtures, with every fetch failing, and at 360 px, and asserts one fixture-only string per place and `ONCE` for anything that could render twice. New checks are added for the finding fold (a DOWN then UP sequence closes the finding; two DOWNs keep one start time), for the actor on every job, and for the settings validators (each rejects `$(`, a backtick, a newline and an out-of-range number). `shot.mjs` renders every place in both themes for review.

## Delivery

The old dashboard stays in place until the new one covers everything it did.

1. Backend prerequisites 1 to 3, with tests. No visible change.
2. The new shell, Home and Services behind a `#v4` route on the same binary, so both can be compared on the box.
3. Machine, Activity and Settings. The old sections are removed when the served bundle no longer needs them (grep it for their strings, as after v3.52.0).
4. Update policies with rollback, and adaptive cleanup.
5. Install and remove, after the bash fixes.

## Open questions

- Is a two-hour window enough on Machine, or does the owner want a day for slow trends such as disk growth? A second fixed chart for 24 hours of disk is cheap, while a toggle is not.
- Which modules get which update policy. The table above is a first draft and needs one pass per module.
- Whether the Telegram bot should send the finding's URL with each alert, so a tap opens the dashboard at that finding.
