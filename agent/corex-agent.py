#!/usr/bin/env python3
"""CoreX action agent.

WHY THIS EXISTS
    The dashboard runs as `nobody` in a container and `corex-manage.sh`
    requires root, so every action button failed with "Run as root". The
    obvious fixes are both wrong: running the web container as root hands a
    web-facing process the whole host, and giving it passwordless sudo is the
    same thing with extra steps.

    Instead there is exactly one privileged process, here, with a fixed list of
    actions it is willing to perform. The dashboard and the Telegram bot are
    both unprivileged clients of it. That way there is a single place to audit,
    and adding a second client adds no new privilege.

WHY NOT `docker stop` FROM THE DASHBOARD
    It already has the Docker socket, so it could. But a bare `docker stop`
    leaves the restart policy at unless-stopped, so Docker brings the container
    back on the next boot, and the thermal guardian may restart it sooner than
    that. `corex-manage.sh disable` sets restart=no and records the intent in
    state.json, which is also what stops the resource watchdog reporting a
    deliberate stop as a fault. Going through corex-manage keeps one meaning of
    "stopped".

PROTOCOL
    A unix socket at /run/corex/agent.sock, mode 0660, group corex-agent.
    One line of JSON in, one line of JSON out, connection closed. Not HTTP:
    there is no browser on this path and a line of JSON has no parsing
    surface worth attacking.

    Requests carry a token from /etc/corex/agent.token. The socket permissions
    are the real boundary; the token is there so a mistake in those
    permissions is not immediately fatal.

WHAT IT WILL NOT DO
    remove, replace, nuke, migrate and add are absent by design. Everything
    reachable here is reversible, so a compromised Telegram account or
    dashboard session cannot destroy data or an install. Those stay on SSH.

THE DASHBOARD'S NUMBERS
    `metrics` returns temperature, load, memory, both disks, Docker's
    reclaimable space, the blackbox time series, watchdog findings, SMART, the
    dpkg state and Uptime Kuma's monitor states, as data rather than as
    terminal output. It lives here because the container sees its own
    filesystem rather than the host's, so `df` in there measures the wrong
    thing, and the obvious fix of bind-mounting the data root would hand a
    web-facing container every service's files and the bot token inside Kuma's
    configuration.

THE DASHBOARD'S ACCOUNTS
    Three more actions, users-get, users-put and auth-reset, exist so the
    dashboard can have a login of its own. /etc/corex/dashboard-users.json is
    0600 root and the dashboard container is nobody, so it reads and writes
    the document through here and does the hashing itself in Go.

    auth-reset is the one piece that cannot work that way. Mailing a reset
    code needs the relay credentials in /etc/corex/smtp.conf, which is also
    0600 root and must never reach a web-facing container. So the agent
    generates the code, stores only its hash in the document, sends the mail,
    and answers with nothing the caller did not already know. The web tier
    verifies the code later against that hash, having never seen either the
    code or the relay password.

    Note what this does not claim: anything that can reach this socket can
    already stop and repair every service on the box, so it can also take
    over a dashboard account. The socket's group membership is the boundary,
    here as everywhere else.
"""

import hmac
import json
import os
import re
import signal
import socket
import socketserver
import subprocess
import sys
import threading
import time
import uuid

sys.path.insert(0, "/usr/local/lib/corex")
import corex_common as cc  # noqa: E402
import corex_users as cu  # noqa: E402
import corex_metrics as cm  # noqa: E402
import corex_ledger as cl  # noqa: E402

CONF = cc.read_conf()
REPO_ROOT = CONF.get("COREX_REPO_ROOT", "/opt/corex-pro")
MANAGE = CONF.get("COREX_MANAGE", os.path.join(REPO_ROOT, "corex-manage.sh"))
SOCKET_PATH = CONF.get("AGENT_SOCKET", cc.DEFAULT_SOCKET)
SOCKET_GROUP = CONF.get("AGENT_GROUP", "corex-agent")
TOKEN_FILE = CONF.get("AGENT_TOKEN_FILE", "/etc/corex/agent.token")
LOG = CONF.get("AGENT_LOG", "/var/log/corex-agent.log")
NOTIFY = CONF.get("AGENT_NOTIFY", "true").lower() == "true"

# action -> (corex-manage arguments, takes a service, runs in background)
#
# Background is decided by how long the action can take, not by how dangerous
# it is: update pulls images and repair recreates containers, both of which
# outlast any sensible client timeout. Fast read-only actions answer inline so
# a caller does not have to poll for a one-line answer.
ACTIONS = {
    "start":   (["enable"],            True,  True),
    "stop":    (["disable"],           True,  True),
    "restart": (["restart"],           True,  True),
    "repair":  (["repair"],            True,  True),
    "update":  (["update"],            True,  True),
    # Any module in lib/services, installed or not, so the service check below
    # is the module list and not the installed list. remove never passes
    # --delete-data: deleting data is a decision made at a terminal.
    "add":     (["add"],               True,  True),
    "remove":  (["remove"],            True,  True),
    # One press: CoreX itself, then every service. Separate from "update"
    # because a version CoreX pins only reaches a service after the
    # repository is updated, so the order is the whole point.
    "update-everything": (["update-everything"], False, True),
    "cleanup": (["cleanup"],           False, True),
    # Read-only, so it belongs on the whitelist rather than being run by the
    # caller. The dashboard used to shell out to `corex-manage cleanup
    # --dry-run` itself and got "Run as root" every time, because that
    # container runs as nobody: the same fault the whole agent exists to fix
    # (gotcha #30), left behind in one path.
    "cleanup-preview": (["cleanup", "--dry-run"], False, False),
    "status":  (["status", "--plain"], False, False),
    "list":    (["list"],              False, False),
    "health":  (["health"],            False, False),
    "storage": (["storage"],           False, False),
    # ── Read-only reporting, for the dashboard ───────────────────────────────
    # These answer "what is degrading this box" and "is every hostname
    # actually reachable", which is the half of monitoring an HTTP check
    # cannot cover. They change nothing, but they are slow enough to want a
    # job rather than a synchronous reply: network-check curls every service
    # and inspects a certificate per hostname.
    "watchdog":      (["watchdog"],      False, True),
    "network-check": (["network-check"], False, True),
    "route-list":    (["route", "list"], False, False),
    # doctor repairs whatever it finds unhealthy. That is not new privilege:
    # repair is already reachable per service, and doctor is repair applied to
    # the ones that need it.
    "doctor":        (["doctor"],        False, True),
}
# Actions that change the system, and so are announced when they finish.
MUTATING = {"start", "stop", "restart", "repair", "update", "cleanup",
            "add", "remove"}

# Powering the machine is not a corex-manage subcommand, so it gets its own
# branch rather than a row in ACTIONS. Two things follow from that separation.
#
# It is deliberately absent from the Telegram bot's word lists. Everything the
# bot can reach is reversible, which is what makes a stolen chat account
# survivable, and a poweroff is the one thing on this box nobody can undo
# remotely: the dashboard runs on the machine it would be switching off. The
# dashboard sends these behind a step-up confirmation instead.
#
# The command is delayed a few seconds so the caller gets an answer and the
# Telegram message leaves while there is still a network.
POWER = {
    # Through corex-manage, not systemctl: on a board that stays dark after a
    # warm reset the restart has to be a power-off and a clock alarm, and
    # /etc/corex/power.conf is where that is decided.
    "reboot":   (["bash", MANAGE, "power", "restart"], "Restarting now"),
    "shutdown": (["systemctl", "poweroff"], "Shutting down now"),
}
POWER_DELAY = 4

# Scheduled maintenance, run on demand. Its own branch for the same reason as
# power: the whitelisted argument is a task name, not a service, so it cannot
# go through valid_service.
MAINT_SCRIPT = "/usr/local/bin/corex-maintenance.sh"
MAINT_CONF = "/etc/corex/maintenance.conf"


def maint_tasks():
    """The tasks the runner knows, from the config it writes.

    This was a tuple of four names, and the reporter in corex_metrics.py had
    its own copy, and the dashboard had a third. `updates` was added to the
    runner and to none of them, so the task ran on schedule, then appeared on
    the page once the reporter was fixed, and pressing Run now still answered
    "no such maintenance task" from the two lists nobody had thought of.
    One source, read fresh, so a task added to the runner is runnable.
    """
    names = set()
    try:
        with open(MAINT_CONF, encoding="utf-8", errors="replace") as fh:
            for line in fh:
                m = re.match(r"^MAINTENANCE_([A-Z0-9_]+)_INTERVAL_H=", line.strip())
                if m:
                    names.add(m.group(1).lower().replace("_", "-"))
    except OSError:
        pass
    # An unreadable config must not make every task unrunnable, so the names
    # that have always existed remain available.
    return names or {"backup", "cleanup", "timemachine", "os-upgrade"}

# update-everything is a git pull followed by every service in turn, and a
# full run on this box pulls for twenty or more of them, so it gets more room
# than a single service update.
JOB_TIMEOUT = {"update": 1800, "update-everything": 3600,
               "repair": 900, "cleanup": 900, "add": 1800, "remove": 600}
DEFAULT_TIMEOUT = 300
MAX_JOB_HISTORY = 60

SERVICES = cc.discover_services(REPO_ROOT)

_jobs = cl.load_jobs()
_jobs_lock = threading.Lock()
# One mutating job at a time. Two `docker compose up` runs against the same
# project race, and two against different projects can still both be pulling
# images on a thermally marginal box, which is how a repair turns into a
# thermal event.
_run_lock = threading.Lock()
_running = {"job": None}


def say(msg):
    line = "%s agent: %s\n" % (time.strftime("%Y-%m-%dT%H:%M:%S%z"), msg)
    try:
        with open(LOG, "a", encoding="utf-8") as fh:
            fh.write(line)
    except OSError:
        pass


def load_token():
    try:
        with open(TOKEN_FILE, encoding="utf-8") as fh:
            return fh.read().strip()
    except OSError:
        return ""


def valid_service(name, action):
    """Accept a known service, or `all` where corex-manage supports it."""
    if action == "update" and name == "all":
        return True
    if not name or not cc.SERVICE_RE.match(name):
        return False
    if action in ("add", "remove") and ":" in name:
        return False
    return name.split(":", 1)[0] in SERVICES


def build_argv(action, service):
    args, needs_service, _ = ACTIONS[action]
    argv = ["bash", MANAGE] + list(args)
    if needs_service:
        argv.append("--all" if service == "all" else service)
    if action == "remove":
        argv.append("--yes")
    return argv


def run_manage(action, service):
    argv = build_argv(action, service)
    timeout = JOB_TIMEOUT.get(action, DEFAULT_TIMEOUT)
    try:
        proc = subprocess.run(
            argv, capture_output=True, text=True, timeout=timeout, check=False
        )
        out = (proc.stdout or "") + (proc.stderr or "")
        return proc.returncode, cc.strip_ansi(out).strip()
    except subprocess.TimeoutExpired:
        return 124, "timed out after %ds" % timeout
    except OSError as exc:
        return 125, "could not run %s: %s" % (MANAGE, exc)


def service_containers(service):
    """Containers belonging to one service, via its compose project label.

    The compose project is the directory under docker-configs, which is the
    service name, so this covers a module that deploys several containers
    without needing a hardcoded map.
    """
    try:
        proc = subprocess.run(
            ["docker", "ps", "-a", "--filter",
             "label=com.docker.compose.project=%s" % service,
             "--format", "{{.Names}}"],
            capture_output=True, text=True, timeout=30, check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        return []
    return [n for n in proc.stdout.split() if n]


def action_logs(service, tail):
    names = service_containers(service)
    if not names:
        return 1, "no containers found for %s" % service
    chunks = []
    for name in names[:6]:
        try:
            proc = subprocess.run(
                ["docker", "logs", "--tail", str(tail), name],
                capture_output=True, text=True, timeout=30, check=False,
            )
            body = cc.strip_ansi((proc.stdout or "") + (proc.stderr or "")).strip()
        except (OSError, subprocess.TimeoutExpired):
            body = "(could not read logs)"
        chunks.append("=== %s ===\n%s" % (name, body or "(empty)"))
    return 0, "\n\n".join(chunks)


# ── Job handling ────────────────────────────────────────────────────────────

def record(job_id, **fields):
    with _jobs_lock:
        job = _jobs.setdefault(job_id, {})
        job.update(fields)
        if len(_jobs) > MAX_JOB_HISTORY:
            for stale in sorted(_jobs, key=lambda k: _jobs[k].get("started", 0))[:10]:
                if _jobs[stale].get("state") in ("done", "failed"):
                    _jobs.pop(stale, None)


# How each action reads when it has finished. The whitelist keys are verbs
# aimed at the machine; a notification is aimed at a person, and "stop
# nextcloud" arriving on a phone is a command, not news.
_DONE_PHRASE = {
    "start":   "%s is running",
    "stop":    "%s is stopped",
    "restart": "%s has restarted",
    "repair":  "%s has been repaired",
    "update":  "%s is up to date",
    "cleanup": "Cleanup finished",
    "doctor":  "The health check finished",
    "watchdog": "The resource sweep finished",
    "network-check": "The reachability check finished",
}

_FAILED_PHRASE = {
    "start":   "%s would not start",
    "stop":    "%s would not stop",
    "restart": "%s would not restart",
    "repair":  "%s could not be repaired",
    "update":  "%s could not be updated",
    "cleanup": "Cleanup failed",
    "doctor":  "The health check failed",
    "watchdog": "The resource sweep failed",
    "network-check": "The reachability check failed",
}


def _headline(action, service, ok):
    table = _DONE_PHRASE if ok else _FAILED_PHRASE
    phrase = table.get(action)
    if phrase is None:
        return ("%s %s" % (action, service or "")).strip()
    if "%s" in phrase:
        return phrase % (service or "the service")
    return phrase


def _outcome_lines(output, rc):
    """The lines worth putting in a notification.

    On success that is the summary corex-manage already prints, which says what
    actually changed ("vaultwarden stopped and set not to restart"). Reporting
    only "finished in 6s" makes every job look identical and tells the reader
    nothing. On failure it is the tail, because that is where the error is.
    """
    lines = [ln.strip() for ln in (output or "").splitlines() if ln.strip()]
    if not lines:
        return []
    if rc != 0:
        return lines[-4:]
    ok_lines = [ln for ln in lines if ln.startswith("[  OK]")]
    chosen = ok_lines[-1] if ok_lines else lines[-1]
    for prefix in ("[  OK] ", "[INFO] ", "[STEP] "):
        if chosen.startswith(prefix):
            chosen = chosen[len(prefix):]
    return [chosen]


def announce(action, service, rc, elapsed, output):
    """Tell Telegram the job finished.

    Kuma only notifies on a state change, so a job that succeeds is not
    something it can report: a successful `stop` produces no Kuma event beyond
    the service monitor going down a minute later, and a successful `update`
    produces none at all. The completion notice therefore comes from the bot
    directly, in the same chat as the alerts.
    """
    if not NOTIFY:
        return
    token, chat = cc.telegram_creds(CONF)
    if not token or not chat:
        return

    ok = rc == 0
    headline = _headline(action, service, ok)
    took = cc.human_duration(elapsed)
    detail = _outcome_lines(output, rc)

    if ok:
        body = "Took %s." % took if took else ""
        # The summary line corex-manage prints says what actually changed, and
        # it reads as a sentence already, so it goes in the body rather than
        # into a code block a phone will render as a grey slab.
        if detail:
            body = (body + " " + detail[0]).strip() if body else detail[0]
        cc.telegram_send(token, chat, cc.message("ok", headline, body))
        return

    reason = "It ran for %s and then failed." % took if took else "It failed."
    if rc == 124:
        reason = "It ran for %s and was stopped for taking too long." % took
    cc.telegram_send(token, chat, cc.message(
        "fail", headline, reason,
        detail="\n".join(detail),
        footer="Nothing was rolled back. Look at it with: corex manage status"))


def run_manage_streamed(action, service, job_id):
    """Run a job and record its output as it arrives, not when it ends.

    `subprocess.run(capture_output=True)` returns nothing until the process
    exits, so a ten minute update left the dashboard showing an empty log for
    ten minutes and then everything at once. Nothing was broken and nothing
    moved, which reads exactly like a hung button.

    The dashboard polls the job record every second and a half, so writing
    each line into it as it arrives is the whole of what makes progress live.

    The timeout is a timer rather than a check inside the loop: a process that
    hangs without printing produces no iterations, so a deadline tested per
    line would never fire on the one case that needs it.
    """
    argv = build_argv(action, service)
    limit = JOB_TIMEOUT.get(action, DEFAULT_TIMEOUT)
    chunks = []
    killed = {"yes": False}

    def _kill():
        killed["yes"] = True
        try:
            # The update governor has a background child that may itself have
            # a stopped Compose process. Killing only the shell leaves that
            # tree orphaned, the global update lock held, and the temporary
            # CPU ceiling unrestored. Give the whole session TERM so the
            # shell trap restores host state, then bound cleanup with KILL.
            os.killpg(proc.pid, signal.SIGTERM)
            time.sleep(5)
            if proc.poll() is None:
                os.killpg(proc.pid, signal.SIGKILL)
        except Exception:                               # noqa: BLE001
            pass

    try:
        proc = subprocess.Popen(
            argv, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            text=True, bufsize=1, errors="replace",
            start_new_session=True,
        )
    except OSError as exc:
        return 1, "could not start %s: %s" % (action, exc)

    timer = threading.Timer(limit, _kill)
    timer.daemon = True
    timer.start()
    last = 0.0
    try:
        for line in proc.stdout:
            chunks.append(line)
            now = time.time()
            # Twice a second at most. A docker pull prints a line per layer
            # per tick, and recording every one of them turns a progress
            # display into a write-amplification problem.
            if now - last > 0.5:
                record(job_id, output=cc.strip_ansi("".join(chunks)).strip())
                last = now
    finally:
        timer.cancel()
        try:
            proc.stdout.close()
        except Exception:                               # noqa: BLE001
            pass
        rc = proc.wait()

    if killed["yes"]:
        chunks.append("\n[stopped after %ds, which is this action's limit]\n" % limit)
        rc = 124
    return rc, cc.strip_ansi("".join(chunks)).strip()


def finish(job_id):
    """Keep a finished job on disk and say so in events.log."""
    with _jobs_lock:
        job = dict(_jobs.get(job_id, {}))
    cl.save_job(job_id, job)
    name = job.get("action", "")
    if name == "maintenance":
        name = "maintenance " + (job.get("service") or "")
        subject = ""
    else:
        subject = job.get("service") or ""
    cl.event("job", subject, job.get("state", ""), actor=job.get("actor", ""),
             detail="%s rc=%s in %ss" % (name, job.get("rc"), job.get("elapsed")), ref=job_id)


def worker(job_id, action, service):
    started = time.time()
    try:
        rc, out = run_manage_streamed(action, service, job_id)
    finally:
        _running["job"] = None
        _run_lock.release()
    elapsed = int(time.time() - started)
    record(job_id, state="done" if rc == 0 else "failed", rc=rc,
           output=out, finished=time.time(), elapsed=elapsed)
    say("job %s %s %s rc=%d in %ds" % (job_id, action, service or "-", rc, elapsed))
    finish(job_id)
    if action in MUTATING:
        announce(action, service, rc, elapsed, out)


def start_job(action, service, actor="unknown"):
    if not _run_lock.acquire(blocking=False):
        busy = _running.get("job") or "another action"
        return {"ok": False, "error": "busy running %s, try again shortly" % busy}
    job_id = uuid.uuid4().hex[:12]
    _running["job"] = "%s %s" % (action, service or "")
    record(job_id, state="running", action=action, service=service,
           actor=actor, started=time.time(), output="", rc=None)
    threading.Thread(target=worker, args=(job_id, action, service),
                     daemon=True).start()
    return {"ok": True, "job_id": job_id, "state": "running",
            "message": "%s %s started" % (action, service or "")}


# ── Dashboard accounts ──────────────────────────────────────────────────────
#
# One lock over the whole document. Every one of these is a read or a write of
# a single small file, and the dashboard is the only caller, so contention is
# not a concern and a lost update would be: two browser tabs enrolling in
# two-factor at once must not leave one of them with a secret the file does
# not have.

_users_lock = threading.Lock()


def _domain():
    """The domain, for the link in the reset mail. Absent is not an error."""
    try:
        with open("/etc/corex/state.json", encoding="utf-8") as fh:
            return str(json.load(fh).get("domain", "") or "").strip("\"'")
    except (OSError, ValueError, AttributeError):
        return ""


def handle_users(action, req):
    with _users_lock:
        try:
            doc = cu.load()
        except cu.UserError as exc:
            return {"ok": False, "error": str(exc)}

        if action == "users-get":
            return {"ok": True, "doc": doc}

        if action == "users-put":
            given = req.get("doc")
            if not isinstance(given, dict) or not isinstance(given.get("users"), dict):
                return {"ok": False, "error": "not a user document"}
            if len(given["users"]) > cu.MAX_USERS:
                return {"ok": False, "error": "too many accounts"}
            # Optimistic concurrency. The caller sends back the revision it
            # read; anything else means someone wrote in between, and the
            # right answer is to make it re-read rather than clobber.
            try:
                if int(given.get("rev", -1)) != int(doc.get("rev", 0)):
                    return {"ok": False, "error": "stale revision, re-read the document"}
            except (TypeError, ValueError):
                return {"ok": False, "error": "missing revision"}
            # An empty document is how a lockout happens, and it is never what
            # a caller means: the CLI is the only thing that removes the last
            # account, and it refuses to.
            if doc.get("users") and not given["users"]:
                return {"ok": False, "error": "refusing to remove every account"}
            try:
                rev = cu.save(given)
            except cu.UserError as exc:
                return {"ok": False, "error": str(exc)}
            return {"ok": True, "rev": rev}

        # auth-reset
        username = str(req.get("username", "") or "")
        try:
            sent = cu.request_reset(doc, username, domain=_domain())
        except cu.UserError as exc:
            # A missing relay is an operator fault and has to be visible;
            # an unknown username is not, and request_reset already answers
            # the same way for both of those.
            say("reset for %s could not be mailed: %s" % (username, exc))
            return {"ok": False, "error": str(exc)}
        except Exception as exc:
            say("reset for %s failed to send: %r" % (username, exc))
            return {"ok": False, "error": "the reset mail could not be sent"}
        if sent:
            try:
                cu.save(doc)
            except cu.UserError as exc:
                return {"ok": False, "error": str(exc)}
            say("password reset mailed for %s" % username)
        # `sent` says whether mail left the box, which the operator needs in
        # the log above. The reply says only that the request was accepted, so
        # the login page cannot be used to find out which usernames exist.
        return {"ok": True}


# ── Maintenance ─────────────────────────────────────────────────────────────


def _maint_worker(job_id, task):
    started = time.time()
    try:
        proc = subprocess.run([MAINT_SCRIPT, task], capture_output=True,
                              text=True, timeout=14400, check=False)
        rc = proc.returncode
        out = cc.strip_ansi((proc.stdout or "") + (proc.stderr or "")).strip()
    except subprocess.TimeoutExpired:
        rc, out = 124, "timed out after 4 hours"
    except OSError as exc:
        rc, out = 125, "could not run %s: %s" % (MAINT_SCRIPT, exc)
    finally:
        _running["job"] = None
        _run_lock.release()
    elapsed = int(time.time() - started)
    # The runner writes its own history and its own Telegram notice on failure,
    # so nothing is announced here: two messages for one event is worse than
    # one. The output is still recorded, because that is what the page shows.
    if not out:
        out = "nothing was due" if rc == 0 else "no output, exit %d" % rc
    record(job_id, state="done" if rc == 0 else "failed", rc=rc,
           output=out, finished=time.time(), elapsed=elapsed)
    say("maintenance %s rc=%d in %ds" % (task, rc, elapsed))
    finish(job_id)


def handle_maintenance(req):
    task = str(req.get("task", "") or "")
    if task not in maint_tasks():
        return {"ok": False, "error": "unknown task"}
    if not os.path.exists(MAINT_SCRIPT):
        return {"ok": False,
                "error": "maintenance is not installed, run: corex manage maintenance setup"}
    # A backup and a repair at the same time is two heavy jobs on a box that
    # trips at TjMax, so this takes the same lock every other job does. The
    # runner also holds its own flock, which covers the timer firing while
    # this is going.
    if not _run_lock.acquire(blocking=False):
        busy = _running.get("job") or "another action"
        return {"ok": False, "error": "busy running %s, try again shortly" % busy}
    job_id = uuid.uuid4().hex[:12]
    _running["job"] = "maintenance %s" % task
    record(job_id, state="running", action="maintenance", service=task,
           actor=_actor(req), started=time.time(), output="", rc=None)
    threading.Thread(target=_maint_worker, args=(job_id, task),
                     daemon=True).start()
    return {"ok": True, "job_id": job_id, "state": "running",
            "message": "%s started" % task}


def handle_maintenance_set(req, conf=None):
    """Change one task's schedule: enabled, interval in hours, clock hour.

    maintenance.conf is sourced by root, so a value is never copied from the
    request: each is matched against an enum or a number range and the agent
    writes the whole line itself. A line that is not there is appended.
    """
    conf = conf or MAINT_CONF
    task = str(req.get("task", "") or "")
    if task not in maint_tasks():
        return {"ok": False, "error": "unknown task"}
    key = "MAINTENANCE_%s_" % task.upper().replace("-", "_")
    new = {}
    if "enabled" in req:
        if req["enabled"] not in (True, False):
            return {"ok": False, "error": "enabled is true or false"}
        new[key + "ENABLED"] = "true" if req["enabled"] else "false"
    if "interval_h" in req:
        v = req["interval_h"]
        if isinstance(v, bool) or not isinstance(v, int) or not 1 <= v <= 8760:
            return {"ok": False, "error": "the interval is 1 to 8760 hours"}
        new[key + "INTERVAL_H"] = str(v)
    if "hour" in req:
        v = req["hour"]
        if v != "*" and (isinstance(v, bool) or not isinstance(v, int) or not 0 <= v <= 23):
            return {"ok": False, "error": "the hour is 0 to 23, or * for any hour"}
        new[key + "HOUR"] = str(v)
    if not new:
        return {"ok": False, "error": "nothing to change"}
    try:
        with open(conf, encoding="utf-8") as fh:
            lines = fh.read().splitlines()
        st = os.stat(conf)
    except OSError as exc:
        return {"ok": False, "error": "cannot read %s: %s" % (conf, exc.strerror)}
    left = dict(new)
    for i, line in enumerate(lines):
        name = line.split("=", 1)[0].strip()
        if name in left:
            lines[i] = "%s=%s" % (name, left.pop(name))
    lines += ["%s=%s" % kv for kv in left.items()]
    tmp = conf + ".tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        fh.write("\n".join(lines) + "\n")
    os.chmod(tmp, st.st_mode & 0o7777)
    try:
        os.chown(tmp, st.st_uid, st.st_gid)
    except OSError:
        pass                                       # not root in tests
    os.replace(tmp, conf)
    detail = ", ".join("%s=%s" % (k[len(key):].lower(), v) for k, v in new.items())
    cl.event("setting", "maintenance " + task, "changed", actor=_actor(req), detail=detail)
    return {"ok": True, "output": "%s: %s" % (task, detail)}


# ── I/O guard settings ──────────────────────────────────────────────────────

# The dashboard's settings for the guard that reboots on a stuck system disk.
# Each value is checked here and again by corex-manage, and passed as its own
# argv element, so nothing from the request reaches a shell.
IO_GUARD_KEYS = {
    "enabled": lambda v: v in (True, False),
    "action": lambda v: v in ("reboot", "power-cycle", "alert"),
    "stall_sec": lambda v: isinstance(v, int) and 30 <= v <= 3600,
    "boot_grace_sec": lambda v: isinstance(v, int) and 120 <= v <= 7200,
}
IO_GUARD_ARG = {"enabled": "enabled", "action": "action",
                "stall_sec": "stall", "boot_grace_sec": "grace"}


def handle_io_guard_set(req):
    changes = req.get("settings")
    if not isinstance(changes, dict) or not changes:
        return {"ok": False, "error": "no settings given"}
    for key, val in changes.items():
        check = IO_GUARD_KEYS.get(key)
        if check is None or isinstance(val, bool) and key != "enabled" or not check(val):
            return {"ok": False, "error": "invalid value for %s" % key}
    out = []
    for key, val in changes.items():
        arg = ("true" if val else "false") if key == "enabled" else str(val)
        proc = subprocess.run(["bash", MANAGE, "io-guard", "set", IO_GUARD_ARG[key], arg],
                              capture_output=True, text=True, timeout=30, check=False)
        out.append(cc.strip_ansi(proc.stdout + proc.stderr).strip())
        if proc.returncode != 0:
            return {"ok": False, "error": out[-1] or "could not change %s" % key}
    actor = str(req.get("actor", "") or "unknown")
    say("io-guard settings changed by %s: %s" % (actor, json.dumps(changes, sort_keys=True)))
    cl.event("settings", "io-guard", "changed", actor=actor, detail=json.dumps(changes, sort_keys=True))
    cu.auth_log_append("io-guard-settings", username=actor, ip=str(req.get("ip", "")),
                       detail=json.dumps(changes, sort_keys=True))
    return {"ok": True, "output": "\n".join(out)}


# ── Power ───────────────────────────────────────────────────────────────────


POWER_CONF = os.environ.get("POWER_CONF", "/etc/corex/power.conf")


def restart_mode(path=None):
    """How a restart is done here: "reboot", or "power-cycle" when
    power.conf asks for a power-off and a clock alarm."""
    try:
        with open(path or POWER_CONF, encoding="utf-8", errors="replace") as fh:
            text = fh.read()
    except OSError:
        return "reboot"
    found = re.findall(r'^POWER_RESTART_MODE="?([a-z-]*)"?\s*$', text, re.M)
    return "power-cycle" if found and found[-1] == "power-cycle" else "reboot"


def _power_fire(mode, argv):
    """Run the command after a pause, and report if it refuses to run."""
    time.sleep(POWER_DELAY)
    try:
        proc = subprocess.run(argv, capture_output=True, text=True,
                              timeout=60, check=False)
        if proc.returncode == 0:
            return
        detail = cc.strip_ansi((proc.stdout or "") + (proc.stderr or "")).strip()
    except (OSError, subprocess.SubprocessError) as exc:
        detail = "could not run %s: %s" % (" ".join(argv), exc)
    # Still here, so the box is not going anywhere. Say so on both channels and
    # give the lock back, or every later action reports the box as busy.
    say("power %s failed: %s" % (mode, detail))
    _running["job"] = None
    try:
        _run_lock.release()
    except RuntimeError:
        pass
    token, chat = cc.telegram_creds(CONF) if NOTIFY else ("", "")
    if token and chat:
        cc.telegram_send(token, chat, cc.message(
            "fail", "The %s did not happen" % mode,
            "systemd refused the request, so the machine is still running.",
            detail=detail,
            footer="Try it over SSH: sudo %s" %
                   ("corex manage power restart" if mode == "reboot"
                    else "systemctl poweroff")))


def handle_power(mode, req):
    if mode not in POWER:
        return {"ok": False, "error": "unknown action"}
    argv, headline = POWER[mode]
    # The same lock every mutating job takes. Cutting power part way through a
    # `docker compose up` or an apt transaction is how this box ended up with
    # an unconfigured dpkg database, so a running job wins.
    if not _run_lock.acquire(blocking=False):
        busy = _running.get("job") or "another action"
        return {"ok": False,
                "error": "busy running %s, so this is not the moment" % busy}
    _running["job"] = mode
    actor = str(req.get("actor", "") or "unknown")
    say("power %s requested by %s" % (mode, actor))
    cl.event("power", mode, "requested", actor=actor)
    cu.auth_log_append("power-" + mode, username=actor,
                       ip=str(req.get("ip", "")),
                       detail=str(req.get("detail", "")))

    # Sent before the command, not after: there is no after. A clean shutdown
    # is exactly what was missing the last time this machine went down, so the
    # message that says it was deliberate is worth as much as the shutdown.
    token, chat = cc.telegram_creds(CONF) if NOTIFY else ("", "")
    if token and chat:
        if mode == "shutdown":
            body = ("Asked for by %s from the dashboard. Nothing on the network "
                    "can turn it back on again." % actor)
            footer = "Cut and restore the power at the plug to boot it."
        elif restart_mode() == "power-cycle":
            body = ("Asked for by %s from the dashboard. It switches fully off "
                    "and its clock switches it back on." % actor)
            footer = "It should answer again in about six minutes."
        else:
            body = "Asked for by %s from the dashboard." % actor
            footer = "It should answer again in a couple of minutes."
        cc.telegram_send(token, chat, cc.message("warn", headline, body,
                                                 footer=footer))

    threading.Thread(target=_power_fire, args=(mode, argv), daemon=True).start()
    return {"ok": True, "state": "done", "mode": mode,
            "output": "%s in %d seconds" % (headline.lower(), POWER_DELAY)}


# ── Findings ────────────────────────────────────────────────────────────────

FOLD_EVERY = 60


def _cached_updates():
    """The update cache with each service's policy. Never asks a registry."""
    import corex_updates as up
    out = {}
    for svc, row in (up._read_cache().get("services") or {}).items():
        if isinstance(row, dict):
            out[svc] = dict(row, policy=up.update_policy(svc))
    return out


def _fold_loop():
    """Fold the box's signals into the findings ledger once a minute.

    It runs whether or not anyone is looking, so a finding's first_seen is
    when the problem started and not when the page was next opened. SMART and
    dpkg are slow and change slowly, and the update cache changes at most
    every few hours, so those are read every tenth pass.
    """
    slow = {}
    n = 0
    while True:
        try:
            if n % 10 == 0:
                slow = {"smart": cm.smart(), "dpkg": cm.dpkg_clean(),
                        "updates": _cached_updates()}
            temp, _ = cm.cpu_temp()
            m = dict(slow, cpu={"temp_c": temp}, thermal=cm.thermal_state(),
                     monitors=cm.kuma_monitors(), disks=cm.disks(),
                     watchdog=cm.watchdog_findings())
            cl.fold(cl.signals(m))
        except Exception as exc:                        # noqa: BLE001
            say("findings fold failed: %r" % (exc,))
        n += 1
        time.sleep(FOLD_EVERY)


def _actor(req):
    return str(req.get("actor", "") or "unknown")[:64]


# ── Request dispatch ────────────────────────────────────────────────────────

def handle(req):
    token = load_token()
    given = str(req.get("token", ""))
    if not token or not hmac.compare_digest(given, token):
        return {"ok": False, "error": "unauthorised"}

    action = str(req.get("action", ""))
    service = str(req.get("service", "") or "")

    if action == "job":
        job_id = str(req.get("job_id", ""))
        with _jobs_lock:
            job = dict(_jobs.get(job_id, {}))
        if not job:
            # Older than the in-memory window: Activity opens these from disk.
            job = cl.load_jobs().get(job_id, {})
        if not job:
            return {"ok": False, "error": "unknown job"}
        return {"ok": True, "job_id": job_id, "state": job.get("state"),
                "rc": job.get("rc"), "output": job.get("output", ""),
                "elapsed": job.get("elapsed"), "action": job.get("action"),
                "service": job.get("service"), "actor": job.get("actor")}

    if action == "jobs":
        # Newest first, without output: the list is a history, and one job's
        # output is fetched by id when it is opened.
        with _jobs_lock:
            mem = {k: dict(v) for k, v in _jobs.items()}
        rows = dict(cl.load_jobs(), **{k: dict(v, id=k) for k, v in mem.items()})
        out = sorted(rows.values(), key=lambda j: j.get("started") or 0, reverse=True)
        return {"ok": True, "jobs": [{k: v for k, v in j.items() if k != "output"} for j in out]}

    if action == "findings":
        return {"ok": True, "findings": cl.read_findings()}

    if action == "events":
        try:
            limit = max(1, min(1000, int(req.get("limit", 200))))
        except (TypeError, ValueError):
            limit = 200
        return {"ok": True, "events": cl.read_events(limit)}

    if action == "services":
        return {"ok": True, "services": sorted(SERVICES),
                "actions": sorted(ACTIONS) + sorted(POWER) +
                           ["maintenance", "logs", "metrics", "updates-refresh",
                            "jobs", "findings", "events",
                            "users-get", "users-put", "auth-reset", "auth-log"]}

    if action == "logs":
        if not valid_service(service, action):
            return {"ok": False, "error": "unknown service"}
        try:
            tail = max(1, min(400, int(req.get("tail", 40))))
        except (TypeError, ValueError):
            tail = 40
        rc, out = action_logs(service, tail)
        return {"ok": rc == 0, "output": out}

    if action == "updates-refresh":
        # An explicit "check now". The cache is what the page reads, so the
        # only thing this does is make it old: the refresh itself runs in a
        # background thread and the page keeps showing the previous answer
        # until the new one lands. Read-only as far as the box is concerned,
        # so it is not on the ACTIONS whitelist, which maps to corex-manage
        # subcommands that change things.
        try:
            import corex_updates as cu_up
            return {"ok": True, "updates": cu_up.updates(refresh=True)}
        except Exception as exc:                        # noqa: BLE001
            say("updates-refresh failed: %r" % (exc,))
            return {"ok": False, "error": "could not start the check"}

    if action == "metrics":
        # Read-only and cheap apart from `du`, which caches itself. It is not
        # on the ACTIONS whitelist because that maps to corex-manage
        # subcommands, and this answers with data rather than terminal output.
        try:
            return {"ok": True, "metrics": cm.collect(
                want_sizes=bool(req.get("sizes", True)))}
        except Exception as exc:                    # never take the agent down
            say("metrics failed: %r" % (exc,))
            return {"ok": False, "error": "could not collect metrics"}

    if action == "auth-log":
        # Two directions on one action: a caller either records an event or
        # reads the tail. Both are cheap and neither can rewrite history.
        if req.get("event"):
            ok = cu.auth_log_append(
                str(req.get("event")), req.get("username", ""),
                req.get("ip", ""), req.get("user_agent", ""),
                req.get("detail", ""))
            return {"ok": bool(ok)}
        try:
            limit = max(1, min(500, int(req.get("limit", 200))))
        except (TypeError, ValueError):
            limit = 200
        return {"ok": True, "events": cu.auth_log_read(limit)}

    if action in ("users-get", "users-put", "auth-reset"):
        return handle_users(action, req)

    if action in POWER:
        return handle_power(action, req)

    if action == "maintenance":
        return handle_maintenance(req)

    if action == "io-guard-set":
        return handle_io_guard_set(req)

    if action == "maintenance-set":
        return handle_maintenance_set(req)

    if action not in ACTIONS:
        return {"ok": False, "error": "unknown action"}

    _, needs_service, is_async = ACTIONS[action]
    if needs_service and not valid_service(service, action):
        return {"ok": False, "error": "unknown service"}
    if not needs_service:
        service = ""

    if is_async:
        return start_job(action, service, _actor(req))

    rc, out = run_manage(action, service)
    return {"ok": rc == 0, "rc": rc, "output": out, "state": "done"}


class Handler(socketserver.StreamRequestHandler):
    timeout = 30

    def handle(self):
        try:
            raw = self.rfile.readline(65536)
        except (socket.timeout, OSError):
            return

        # A peer that connects and closes without sending anything is asking
        # whether the socket is there, not asking for an action. The dashboard
        # does exactly that on every poll, in agentReachable(), to answer "can
        # the buttons work" without performing anything.
        #
        # It used to fall through to the token check, where an empty payload
        # has no token and no action, and was logged as
        # "refused None None: unauthorised". At the dashboard's poll and
        # stream intervals that is about sixteen lines a minute: 10,000 of
        # them accumulated in four days, and the one genuine refusal in that
        # window, a "stop traefik" with a bad token, was indistinguishable
        # from the noise. Same failure as the UFW BLOCK flood in gotcha #15,
        # where self-inflicted volume buried the events worth seeing.
        #
        # Answered, and deliberately not logged. Nothing is authorised by
        # this path: the reply carries no capability, and any payload at all
        # goes through the token check below.
        if not raw.strip():
            try:
                self.wfile.write(b'{"ok": false, "error": "empty request"}\n')
            except OSError:
                pass
            return

        try:
            req = json.loads(raw.decode("utf-8", "replace") or "{}")
            if not isinstance(req, dict):
                raise ValueError("not an object")
        except ValueError:
            resp = {"ok": False, "error": "malformed request"}
        else:
            try:
                resp = handle(req)
            except Exception as exc:                      # never die on one bad request
                say("unhandled error: %r" % (exc,))
                resp = {"ok": False, "error": "internal error"}
            else:
                if not resp.get("ok"):
                    say("refused %s %s: %s" % (req.get("action"),
                                               req.get("service"),
                                               resp.get("error")))
        try:
            self.wfile.write((json.dumps(resp) + "\n").encode())
        except OSError:
            pass


class Server(socketserver.ThreadingUnixStreamServer):
    daemon_threads = True
    allow_reuse_address = True


def main():
    import grp

    try:
        gid = grp.getgrnam(SOCKET_GROUP).gr_gid
    except KeyError:
        gid = -1
        say("group %s does not exist; the socket stays root-only and the "
            "dashboard will not be able to reach it" % SOCKET_GROUP)

    # The directory's ownership is fixed here rather than left to
    # systemd-tmpfiles. On a cold boot Docker can start the dashboard, and so
    # create this directory itself as root:root, before tmpfiles has run.
    # Setting it on every start removes the ordering question entirely.
    run_dir = os.path.dirname(SOCKET_PATH)
    os.makedirs(run_dir, exist_ok=True)
    if gid >= 0:
        try:
            os.chown(run_dir, 0, gid)
            os.chmod(run_dir, 0o750)
        except OSError as exc:
            say("could not set permissions on %s: %s" % (run_dir, exc))

    if os.path.exists(SOCKET_PATH):
        os.unlink(SOCKET_PATH)

    server = Server(SOCKET_PATH, Handler)
    if gid >= 0:
        try:
            os.chown(SOCKET_PATH, 0, gid)
        except OSError as exc:
            say("could not set socket group %s (%s); leaving it root-only"
                % (SOCKET_GROUP, exc))
    # 0660: the group is the boundary. Never 0666, which would let any process
    # on the host drive the agent.
    os.chmod(SOCKET_PATH, 0o660)

    threading.Thread(target=_fold_loop, daemon=True).start()
    say("listening on %s, %d services, actions: %s"
        % (SOCKET_PATH, len(SERVICES), ",".join(sorted(ACTIONS))))
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
        if os.path.exists(SOCKET_PATH):
            os.unlink(SOCKET_PATH)


if __name__ == "__main__":
    main()
