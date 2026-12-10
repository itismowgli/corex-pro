#!/bin/bash
# lib/kuma.sh — CoreX Pro
# Seeds Uptime Kuma's HTTP monitors from the service modules.
#
# WHY THIS EXISTS
#   The six resource monitors have been seeded from code since v3.11.0
#   (lib/watchdog.sh), but the HTTP reachability checks were created by hand in
#   Kuma's own interface. That means they live in exactly one place, kuma.db,
#   and nothing recreates them: a fresh install has none, a restore from
#   backup has whatever the backup happened to hold, and adding a service
#   leaves it unmonitored until somebody remembers. Alerting that depends on
#   someone remembering is not alerting.
#
#   Each module now declares its own check, so a new service is monitored by
#   the same act that installs it.
#
# THE MONITOR NAME IS THE KEY
#   Monitors are matched by name, not by url, so this adopts the ones already
#   in the database rather than creating duplicates beside them. The names in
#   the modules were chosen to match what was there. Changing a module's
#   SERVICE_MONITOR_NAME later creates a second monitor and orphans the first,
#   which is worth knowing before renaming one.
#
# KUMA CACHES ITS MONITOR LIST IN MEMORY
#   A row inserted underneath a running instance is ignored until restart, so
#   this stops Kuma, writes, and starts it again, taking a cold backup first.
#   Same reasoning and same shape as watchdog_seed_monitors.

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

_KUMA_DB="${DATA_ROOT:-/mnt/corex-data/service-data}/uptime-kuma/kuma.db"

# ── Discovery ─────────────────────────────────────────────────────────────────
# Emits one tab-separated line per monitor an installed module declares:
#   <name>\t<url>\t<accepted status codes json>
#
# Read from the modules in a subshell with printf, never eval, so a module
# cannot inject anything into this shell. DOMAIN and SERVER_IP are exported so
# a module's URL can interpolate them.
_kuma_declared_monitors() {
    local dir="${SCRIPT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}/lib/services"
    local f svc line
    for f in "${dir}"/*.sh; do
        [[ -f "$f" ]] || continue
        # ._* are AppleDouble sidecars from a macOS tar; they match the glob,
        # are binary, and once killed service discovery outright (gotcha #30).
        [[ "$(basename "$f")" == ._* ]] && continue
        svc=$(bash -c "source '$f' 2>/dev/null; printf '%s' \"\${SERVICE_NAME:-}\"" 2>/dev/null)
        [[ -n "$svc" ]] || continue
        if declare -f state_service_is_installed >/dev/null 2>&1; then
            state_service_is_installed "$svc" 2>/dev/null || continue
        fi
        # Installed is not enough: a service switched off on purpose would get
        # a monitor that is permanently DOWN, which means a Telegram alert
        # about a state the operator chose. Coolify is disabled on this box
        # precisely so it stops using resources; alerting about that would
        # train everyone to ignore the alerts.
        if declare -f state_service_is_enabled >/dev/null 2>&1; then
            state_service_is_enabled "$svc" 2>/dev/null || continue
        fi
        # A module may declare several checks, one per line, because a module
        # can publish more than one hostname: monitoring answers on both
        # grafana and status.
        line=$(DOMAIN="${DOMAIN:-}" SERVER_IP="${SERVER_IP:-}" \
            bash -c "source '$f' 2>/dev/null; printf '%s' \"\${SERVICE_MONITORS:-}\"" 2>/dev/null)
        [[ -n "$line" ]] || continue
        printf '%s\n' "$line"
    done
}

# Kuma probes the public hostname, and two gates answer before the service
# does: a LAN-only router answers 403, and a router behind Authelia answers 401
# (Authelia sends 302 only to a browser, and Kuma is not one). Either way a
# service that is up would read as down. So "403" is added to every declared
# check whose hostname label is on AUTHELIA_LAN_ONLY, and "401" to every one on
# AUTHELIA_PROTECT while AUTHELIA_ENABLED is not false. Both are read from
# /etc/corex/authelia.conf, or KUMA_LAN_ONLY and KUMA_PROTECT for tests.
# shortcut: a gated check proves Traefik and the gate answer, not the service
# behind them; the container status in doctor and the dashboard covers that.
# Filters stdin to stdout, in the tab separated form above.
_kuma_gated_codes() {
    local lan="${KUMA_LAN_ONLY:-}" sso="${KUMA_PROTECT:-}"
    local AUTHELIA_LAN_ONLY="" AUTHELIA_PROTECT="" AUTHELIA_ENABLED=""
    if [[ -z "$lan$sso" && -r /etc/corex/authelia.conf ]]; then
        # shellcheck source=/dev/null
        . /etc/corex/authelia.conf 2>/dev/null || true
        lan="$AUTHELIA_LAN_ONLY"
        [[ "$AUTHELIA_ENABLED" == "false" ]] || sso="$AUTHELIA_PROTECT"
    fi
    awk -F'\t' -v OFS='\t' -v lan=" ${lan} " -v sso=" ${sso} " '
        NF >= 3 {
            h = $2; sub(/^[a-z]+:\/\//, "", h); sub(/[.:\/].*$/, "", h)
            if (index(lan, " " h " ") && $3 !~ /"403"/) sub(/\]$/, ",\"403\"]", $3)
            if (index(sso, " " h " ") && $3 !~ /"401"/) sub(/\]$/, ",\"401\"]", $3)
        }
        { print }'
}

# ── Seed ──────────────────────────────────────────────────────────────────────
kuma_seed_http_monitors() {
    local monitors
    monitors=$(_kuma_declared_monitors | _kuma_gated_codes)
    if [[ -z "$monitors" ]]; then
        log_info "No service declares an uptime check, nothing to seed"
        return 0
    fi
    if [[ ! -f "$_KUMA_DB" ]]; then
        log_warning "Uptime Kuma database not found at ${_KUMA_DB}, skipping monitor setup"
        return 1
    fi
    command -v python3 &>/dev/null || { log_warning "python3 missing, cannot seed monitors"; return 1; }

    local was_running=false
    if docker ps --format '{{.Names}}' 2>/dev/null | grep -qxF uptime-kuma; then
        was_running=true
        log_info "Stopping Uptime Kuma to seed monitors..."
        docker stop uptime-kuma >/dev/null 2>&1 || true
    fi

    # Cold backup before touching the file that holds every monitor,
    # notification and heartbeat.
    cp -a "$_KUMA_DB" "${_KUMA_DB}.pre-seed" 2>/dev/null || true

    # The declarations go in a file, not down the pipe.
    #
    # This used to be `printf ... | python3 - "$db" << 'PYEOF'`, which is two
    # things competing for stdin: the pipe carried the monitor list and the
    # heredoc carried the program. The heredoc is the later redirection, so it
    # won, python read the program correctly and then found stdin already
    # consumed. Every run therefore iterated zero monitors and reported
    # success, which is why a declared check never once reached Kuma and the
    # monitors on this box had all been inserted by hand.
    local decl; decl="$(mktemp)"
    printf '%s\n' "$monitors" > "$decl"
    local rc=0
    COREX_SERVER_IP="${SERVER_IP:-}" python3 - "$_KUMA_DB" "$decl" << 'PYEOF' || rc=$?
"""Create or update one HTTP monitor per declared check, and link it to every
active notification so it actually reaches somebody.

Matched by name: this adopts monitors created by hand rather than duplicating
them. Operational settings (interval, retries, resend, timeout) are cloned
from an existing monitor where one exists, so a deliberate change in Kuma's
interface is not overwritten on the next run.
"""
import json
import os
import sqlite3
import ssl
import sys
import urllib.error
import urllib.request

DEFAULTS = dict(interval=60, retry_interval=60, resend_interval=0,
                maxretries=1, weight=2000, method="GET", maxredirects=10,
                ignore_tls=0, upside_down=0, expiry_notification=0, timeout=48)


def _acceptable(status, codes):
    """Does this status match Kuma's accepted-codes list, such as ["200-299"]."""
    try:
        ranges = json.loads(codes)
    except ValueError:
        ranges = ["200-299"]
    for spec in ranges:
        spec = str(spec)
        if "-" in spec:
            lo, hi = spec.split("-", 1)
            if lo.isdigit() and hi.isdigit() and int(lo) <= status <= int(hi):
                return True
        elif spec.isdigit() and int(spec) == status:
            return True
    return False


def _answers(url, codes):
    """One request, no redirects followed, certificate not verified.

    Not following redirects is deliberate: Kuma does not either, and a 302 is
    a pass only when the module says so. The certificate is not verified
    because these are LAN hostnames served by the CoreX certificate authority,
    which the host does not necessarily trust.
    """
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE

    class NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, *a, **kw):
            return None

    opener = urllib.request.build_opener(NoRedirect,
                                         urllib.request.HTTPSHandler(context=ctx))

    # Sent to the server directly, with the hostname only in the Host header.
    #
    # Resolving it normally sends the request out to Cloudflare and back down
    # the tunnel, which tests the wrong path and fails for a reason that has
    # nothing to do with the service: Cloudflare answers a bare
    # Python-urllib user agent with 403, so every check was skipped as "does
    # not answer acceptably yet". Kuma itself sits inside the Docker network
    # and reaches Traefik directly, so the LAN path is both the truer test and
    # the faster one.
    req = urllib.request.Request(url)
    host = req.host.split(":")[0]
    server_ip = os.environ.get("COREX_SERVER_IP", "")
    if server_ip and not host.replace(".", "").isdigit():
        target = url.replace("://" + req.host, "://" + server_ip, 1)
        req = urllib.request.Request(target, headers={"Host": req.host})
    # A user agent at all, because some services answer differently without
    # one and Kuma sends its own.
    req.add_header("User-Agent", "CoreX-Kuma-Seed/1.0")

    try:
        with opener.open(req, timeout=8) as r:
            return _acceptable(r.status, codes)
    except urllib.error.HTTPError as e:
        return _acceptable(e.code, codes)
    except Exception:
        return False


def main(db_path):
    checks = []
    for line in open(sys.argv[2], encoding="utf-8"):
        parts = line.rstrip("\n").split("\t")
        if len(parts) >= 2 and parts[0].strip() and parts[1].strip():
            checks.append((parts[0].strip(), parts[1].strip(),
                           parts[2].strip() if len(parts) > 2 and parts[2].strip()
                           else '["200-299"]'))
    if not checks:
        return 0

    db = sqlite3.connect(db_path, timeout=30)
    db.execute("PRAGMA busy_timeout = 30000")
    cur = db.cursor()

    user = cur.execute("SELECT id FROM user ORDER BY id LIMIT 1").fetchone()
    user_id = user[0] if user else 1
    notif = [r[0] for r in cur.execute("SELECT id FROM notification WHERE active = 1")]
    if not notif:
        print("# warning: no active notification in Kuma, monitors will be "
              "silent until one is configured", file=sys.stderr)

    # Clone the operational settings of an existing HTTP monitor, so a box
    # where the operator tuned the interval keeps that tuning.
    tpl = cur.execute(
        "SELECT interval, retry_interval, resend_interval, maxretries, weight, "
        "method, maxredirects, ignore_tls, upside_down, expiry_notification, timeout "
        "FROM monitor WHERE type = 'http' ORDER BY id LIMIT 1").fetchone()
    keys = ["interval", "retry_interval", "resend_interval", "maxretries", "weight",
            "method", "maxredirects", "ignore_tls", "upside_down",
            "expiry_notification", "timeout"]
    settings = dict(zip(keys, tpl)) if tpl else dict(DEFAULTS)

    created = updated = skipped = 0
    for name, url, codes in checks:
        # A monitor is only created for a hostname that answers now.
        #
        # A module can be installed and enabled while one of its containers is
        # deliberately stopped: the monitoring module ships Grafana,
        # Prometheus and Uptime Kuma, and this box runs only the last of them.
        # Creating a monitor for a component that was switched off produces a
        # permanently DOWN check, which means a Telegram alert about a state
        # the operator chose, and that is how alerts get ignored. Existing
        # monitors are never removed on this basis: switching something off
        # for an hour should not delete its history.
        # Uptime Kuma cannot answer a check about Uptime Kuma right now.
        #
        # Seeding writes straight into Kuma's SQLite database, so Kuma is
        # stopped for the duration. Its own hostname therefore cannot answer
        # during the only window in which its monitor would be created, and it
        # was skipped on every run since the feature shipped: the one service
        # whose entire job is noticing that something is down had nothing
        # watching it.
        #
        # The precheck exists to avoid creating a permanently DOWN monitor for
        # a component the operator deliberately switched off. That reasoning
        # does not apply to the container this function just stopped itself.
        self_check = name == "Uptime Kuma"
        if not cur.execute("SELECT 1 FROM monitor WHERE name = ?", (name,)).fetchone():
            if not self_check and not _answers(url, codes):
                skipped += 1
                print("skipped %s: %s does not answer acceptably yet" % (name, url),
                      file=sys.stderr)
                continue
        row = cur.execute(
            "SELECT id, url, accepted_statuscodes_json, active FROM monitor WHERE name = ?",
            (name,)).fetchone()
        if row:
            mid = row[0]
            # Only the address and the accepted codes are ours to correct: a
            # renamed hostname has to reach the monitor, but an interval the
            # operator changed in the interface is theirs.
            if row[1] != url or row[2] != codes or not row[3]:
                cur.execute("UPDATE monitor SET url = ?, accepted_statuscodes_json = ?, "
                            "active = 1 WHERE id = ?", (url, codes, mid))
                updated += 1
                print("updated %s -> %s" % (name, url), file=sys.stderr)
        else:
            cur.execute(
                "INSERT INTO monitor (name, url, type, active, user_id, "
                "accepted_statuscodes_json, created_date, interval, retry_interval, "
                "resend_interval, maxretries, weight, method, maxredirects, "
                "ignore_tls, upside_down, expiry_notification, timeout) "
                "VALUES (?, ?, 'http', 1, ?, ?, datetime('now'), ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                (name, url, user_id, codes, settings["interval"],
                 settings["retry_interval"], settings["resend_interval"],
                 settings["maxretries"], settings["weight"], settings["method"],
                 settings["maxredirects"], settings["ignore_tls"],
                 settings["upside_down"], settings["expiry_notification"],
                 settings["timeout"]))
            mid = cur.lastrowid
            created += 1
            print("created %s -> %s" % (name, url), file=sys.stderr)

        for nid in notif:
            cur.execute(
                "INSERT INTO monitor_notification (monitor_id, notification_id) "
                "SELECT ?, ? WHERE NOT EXISTS (SELECT 1 FROM monitor_notification "
                "WHERE monitor_id = ? AND notification_id = ?)", (mid, nid, mid, nid))

    db.commit()
    total = cur.execute("SELECT count(*) FROM monitor WHERE type = 'http'").fetchone()[0]
    db.close()
    print("SEEDED %d created, %d updated, %d skipped, %d http monitors total"
          % (created, updated, skipped, total), file=sys.stderr)
    return 0


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print("usage: seed <kuma.db>", file=sys.stderr)
        sys.exit(2)
    sys.exit(main(sys.argv[1]))
PYEOF
    rm -f "$decl"

    kuma_start_after_edit "$was_running"

    if (( rc != 0 )); then
        log_warning "Seeding monitors failed; the database backup is at ${_KUMA_DB}.pre-seed"
        return 1
    fi
    log_success "Uptime Kuma HTTP monitors seeded from the service modules"
}
