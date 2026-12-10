import importlib
import json
import pathlib
import sys
import tempfile
import time
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "agent"))
cl = importlib.import_module("corex_ledger")


class LedgerTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        d = pathlib.Path(self.dir.name)
        self.findings, self.events, self.jobs = (str(d / "f.json"), str(d / "e.log"), str(d / "j.jsonl"))

    def tearDown(self):
        self.dir.cleanup()

    def fold(self, sigs, now):
        return cl.fold(sigs, path=self.findings, now=now, events_path=self.events)

    def test_a_finding_keeps_its_first_start_time(self):
        self.fold([("kuma:Nextcloud", "down", "Repair")], now=100)
        open_ = self.fold([("kuma:Nextcloud", "still down", "Repair")], now=160)
        self.assertEqual(len(open_), 1)
        self.assertEqual(open_[0]["first_seen"], 100)
        self.assertEqual(open_[0]["last_seen"], 160)
        self.assertEqual(open_[0]["cause"], "still down")

    def test_a_finding_closes_itself_and_both_ends_are_recorded(self):
        self.fold([("disk:/", "OS disk is 91% full", "Run cleanup")], now=100)
        self.assertEqual(self.fold([], now=400), [])
        ev = cl.read_events(path=self.events)
        self.assertEqual([(e["subject"], e["result"]) for e in ev],
                         [("disk:/", "closed"), ("disk:/", "opened")])
        self.assertIn("open for 300s", ev[0]["detail"])

    def test_an_unchanged_finding_writes_no_event(self):
        self.fold([("dpkg:packages", "x", "")], now=100)
        self.fold([("dpkg:packages", "x", "")], now=160)
        self.assertEqual(len(cl.read_events(path=self.events)), 1)

    def test_signals_name_what_was_measured(self):
        now = time.time()
        stamp = time.strftime("%Y-%m-%dT%H:%M:%S+0000", time.localtime(now - 30))
        old = time.strftime("%Y-%m-%dT%H:%M:%S+0000", time.localtime(now - 3600))
        m = {
            "cpu": {"temp_c": 86.0}, "thermal": {"shed_c": 85.0, "shed": ["immich"]},
            "monitors": [{"name": "Vault", "active": True, "status": "down", "message": "timeout"},
                         {"name": "Off", "active": False, "status": "down"}],
            "smart": [{"device": "/dev/sda", "status": "PASSED"}],
            "dpkg": {"clean": True, "packages": []},
            "disks": [{"path": "/", "label": "OS disk", "pct": 93.0}],
            "watchdog": [{"t": stamp, "level": "down", "text": "memory DOWN: 95% used"},
                         {"t": old, "level": "down", "text": "swap DOWN: 80% used"}],
        }
        ids = [s[0] for s in cl.signals(m, now=now)]
        self.assertEqual(ids, ["thermal:cpu", "thermal:immich", "kuma:Vault", "disk:/", "watchdog:memory"])

    def test_a_manual_service_with_a_new_version_opens_a_finding(self):
        m = {"updates": {
            "ai": {"policy": "manual", "state": "update", "images": [{"newer": "0.9.1"}]},
            "monitoring": {"policy": "manual", "state": "newer-release", "images": []},
            "n8n": {"policy": "auto", "state": "update", "images": []},
            "coolify": {"policy": "manual", "state": "current", "images": []},
            "traefik": {"policy": "manual", "state": "held", "images": []},
        }}
        self.assertEqual(cl.signals(m), [
            ("update:ai", "A new version needs you to start it: 0.9.1", "Update"),
            ("update:monitoring", "A new version needs you to start it", "Update"),
        ])

    def test_update_policy_is_read_from_the_module(self):
        up = importlib.import_module("corex_updates")
        up.REPO_ROOT = str(ROOT)
        self.assertEqual(up.update_policy("vaultwarden"), "auto")
        self.assertEqual(up.update_policy("nextcloud"), "backup-first")
        self.assertEqual(up.update_policy("ai"), "manual")
        self.assertEqual(up.update_policy("nonexistent"), "manual")

    def test_job_history_survives_a_restart_and_is_bounded(self):
        for i in range(cl.JOBS_KEEP + 5):
            cl.save_job("j%d" % i, {"action": "restart", "actor": "parth", "output": "x" * 30000}, path=self.jobs)
        jobs = cl.load_jobs(path=self.jobs)
        self.assertEqual(len(jobs), cl.JOBS_KEEP)
        self.assertIn("j%d" % (cl.JOBS_KEEP + 4), jobs)
        self.assertNotIn("j0", jobs)
        self.assertEqual(len(jobs["j10"]["output"]), cl.JOB_OUTPUT_KEEP)

    def test_a_torn_line_is_skipped_not_fatal(self):
        cl.event("job", "n8n", "done", actor="parth", path=self.events)
        with open(self.events, "a") as fh:
            fh.write('{"t": "half')
        self.assertEqual(len(cl.read_events(path=self.events)), 1)


class AgentActorTests(unittest.TestCase):
    """Every way into a job carries who asked."""

    SRC = (ROOT / "agent" / "corex-agent.py").read_text()

    def test_every_job_records_an_actor(self):
        self.assertIn("start_job(action, service, _actor(req))", self.SRC)
        self.assertIn("actor=_actor(req), started=time.time()", self.SRC)
        self.assertEqual(self.SRC.count("    finish(job_id)\n"), 2)

    def test_every_caller_names_itself(self):
        self.assertIn('payload.setdefault("actor", "telegram")', (ROOT / "agent" / "corex-telegram.py").read_text())
        self.assertIn('payload.setdefault("actor", "cli")', (ROOT / "agent" / "corex-agentctl.py").read_text())
        go = (ROOT / "dashboard" / "main.go").read_text()
        for call in ('"action": "update-everything", "actor": actorOf(r)',
                     '"service": svcName, "actor": actorOf(r)',
                     '"action": action, "actor": actorOf(r)',
                     '"task": task, "actor": actorOf(r)'):
            self.assertIn(call, go)

    def test_the_ledger_module_is_installed(self):
        self.assertIn('corex_ledger.py"  "${AGENT_LIB_DIR}/corex_ledger.py"', (ROOT / "lib" / "agent.sh").read_text())


if __name__ == "__main__":
    unittest.main()
