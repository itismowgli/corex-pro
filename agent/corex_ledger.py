"""What happened, what is wrong now, and what ran: three small files.

events.log is one JSON object per line: time, actor, kind, subject, result.
Every writer appends; nothing rewrites it. Activity reads it.

The findings ledger is the list of problems open right now. A finding's id is
`source:subject`, so the same problem seen twice is one finding with one start
time. A finding closes itself when its signal goes away, and the opening and
the closing both go to events.log. There is no snooze: a finding that should
not be one is a threshold to change, not a thing to hide.

Job history keeps the last finished jobs on disk, so a restart of the agent
does not wipe the record of what the dashboard did.

Every reader fails soft, like corex_metrics: a missing file is an empty list.
"""

import json
import os
import threading
import time

EVENTS = os.environ.get("COREX_EVENTS_LOG", "/var/log/corex/events.log")
FINDINGS = os.environ.get("COREX_FINDINGS", "/var/lib/corex/findings.json")
JOBS = os.environ.get("COREX_JOBS", "/var/lib/corex/jobs.jsonl")
JOBS_KEEP = 200
JOB_OUTPUT_KEEP = 20000
# The watchdog logs a DOWN line every minute while a check fails and nothing
# when it recovers, so a key is open while its last DOWN is this recent.
WATCHDOG_OPEN_S = 180

_lock = threading.Lock()


def _iso(t):
    return time.strftime("%Y-%m-%dT%H:%M:%S%z", time.localtime(t))


def event(kind, subject, result, actor="", detail="", path=None, now=None, ref=""):
    row = {"t": _iso(now or time.time()), "actor": actor or "system",
           "kind": kind, "subject": subject or "", "result": result,
           "detail": (detail or "")[:500]}
    if ref:
        row["ref"] = ref
    line = json.dumps(row, sort_keys=True)
    try:
        os.makedirs(os.path.dirname(path or EVENTS), exist_ok=True)
        with _lock, open(path or EVENTS, "a", encoding="utf-8") as fh:
            fh.write(line + "\n")
        return True
    except OSError:
        return False


def _tail_json(path, limit):
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            lines = fh.readlines()[-limit:]
    except OSError:
        return []
    out = []
    for line in lines:
        try:
            out.append(json.loads(line))
        except ValueError:
            continue
    return out


def read_events(limit=200, path=None):
    """Newest first."""
    return list(reversed(_tail_json(path or EVENTS, limit)))


# ── Findings ────────────────────────────────────────────────────────────────

def _wd_time(text):
    try:
        return time.mktime(time.strptime(text[:19], "%Y-%m-%dT%H:%M:%S"))
    except ValueError:
        return 0


def signals(m, now=None):
    """Turn one metrics reading into the problems it shows.

    Each signal is (id, cause, action). The cause is what was measured, never
    a guess at why; the action is the one thing worth doing, or "" if there is
    nothing to do but wait.
    """
    now = now or time.time()
    out = []
    th = m.get("thermal") or {}
    temp = (m.get("cpu") or {}).get("temp_c")
    shed_c = th.get("shed_c") or 85.0
    if temp is not None and temp >= shed_c:
        out.append(("thermal:cpu", "CPU at %.1f C, at or past the %.0f C shed line" % (temp, shed_c), ""))
    for name in th.get("shed") or []:
        out.append(("thermal:" + name, "%s was stopped by the thermal guardian" % name,
                    "It comes back once the CPU has been cool for a while"))
    for mon in m.get("monitors") or []:
        if mon.get("active") and mon.get("status") == "down":
            out.append(("kuma:" + mon["name"], "%s is not answering: %s" % (mon["name"], mon.get("message") or "no reply"),
                        "Repair the service"))
    for d in m.get("smart") or []:
        if "FAIL" in str(d.get("status", "")).upper():
            out.append(("smart:" + d["device"], "SMART reports %s as failing" % d["device"],
                        "Check the last backup, then replace the disk"))
    dp = m.get("dpkg")
    if dp and not dp.get("clean"):
        out.append(("dpkg:packages", "dpkg has half-configured packages: " + ", ".join(dp.get("packages") or []),
                    "Run: sudo dpkg --configure -a"))
    for d in m.get("disks") or []:
        if d.get("pct", 0) >= 90:
            out.append(("disk:" + d["path"], "%s is %s%% full" % (d["label"], d["pct"]), "Run cleanup"))
    # Only manual-policy services: the others update themselves at night.
    for svc, row in sorted((m.get("updates") or {}).items()):
        row = row or {}
        if row.get("policy") != "manual" or row.get("state") not in ("update", "newer-release"):
            continue
        newer = next((i["newer"] for i in row.get("images") or [] if i.get("newer")), "")
        out.append(("update:" + svc,
                    "A new version needs you to start it" + (": %s" % newer if newer else ""),
                    "Update"))
    latest = {}
    for w in m.get("watchdog") or []:          # newest first
        if w.get("level") != "down":
            continue
        key = w["text"].split(" DOWN", 1)[0]
        latest.setdefault(key, w)
    for key, w in latest.items():
        if now - _wd_time(w["t"]) <= WATCHDOG_OPEN_S:
            out.append(("watchdog:" + key, w["text"].split("DOWN:", 1)[-1].strip(), ""))
    return out


def fold(sigs, path=None, now=None, events_path=None):
    """Merge the current signals into the ledger and return the open findings.

    A new id opens with first_seen now; a known id keeps its first_seen; an
    id no longer signalled closes. Openings and closings go to events.log.
    """
    now = now or time.time()
    path = path or FINDINGS
    with _lock:
        try:
            with open(path, encoding="utf-8") as fh:
                ledger = json.load(fh)
        except (OSError, ValueError):
            ledger = {}
        seen = {}
        opened, closed = [], []
        for fid, cause, action in sigs:
            old = ledger.get(fid)
            if old is None:
                opened.append((fid, cause))
            seen[fid] = {"id": fid, "first_seen": (old or {}).get("first_seen", now),
                         "last_seen": now, "cause": cause, "action": action}
        closed = [(fid, f) for fid, f in ledger.items() if fid not in seen]
        if seen != ledger:
            try:
                os.makedirs(os.path.dirname(path), exist_ok=True)
                tmp = path + ".tmp"
                with open(tmp, "w", encoding="utf-8") as fh:
                    json.dump(seen, fh)
                os.replace(tmp, path)
            except OSError:
                pass
    for fid, cause in opened:
        event("finding", fid, "opened", detail=cause, path=events_path, now=now)
    for fid, f in closed:
        event("finding", fid, "closed",
              detail="open for %ds: %s" % (now - f.get("first_seen", now), f.get("cause", "")),
              path=events_path, now=now)
    return sorted(seen.values(), key=lambda f: f["first_seen"])


def read_findings(path=None):
    try:
        with open(path or FINDINGS, encoding="utf-8") as fh:
            return sorted(json.load(fh).values(), key=lambda f: f["first_seen"])
    except (OSError, ValueError, AttributeError):
        return []


# ── Job history ─────────────────────────────────────────────────────────────

def save_job(job_id, job, path=None):
    path = path or JOBS
    row = dict(job, id=job_id)
    row["output"] = (row.get("output") or "")[-JOB_OUTPUT_KEEP:]
    with _lock:
        rows = _tail_json(path, JOBS_KEEP - 1) + [row]
        try:
            os.makedirs(os.path.dirname(path), exist_ok=True)
            tmp = path + ".tmp"
            with open(tmp, "w", encoding="utf-8") as fh:
                fh.write("".join(json.dumps(r) + "\n" for r in rows))
            os.replace(tmp, path)
        except OSError:
            pass


def load_jobs(path=None):
    """Oldest first, as {id: job}."""
    return {r["id"]: r for r in _tail_json(path or JOBS, JOBS_KEEP) if "id" in r}
