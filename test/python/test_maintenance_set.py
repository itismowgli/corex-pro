import importlib.util
import os
import pathlib
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "agent"))


def load_agent():
    spec = importlib.util.spec_from_file_location("corex_agent", ROOT / "agent" / "corex-agent.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


CONF = """# Backup
MAINTENANCE_BACKUP_ENABLED=true
MAINTENANCE_BACKUP_INTERVAL_H=24
MAINTENANCE_BACKUP_HOUR=3
MAINTENANCE_OS_UPGRADE_ENABLED=false
MAINTENANCE_OS_UPGRADE_INTERVAL_H=720
"""


class MaintenanceSet(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        os.environ["COREX_EVENTS_LOG"] = os.path.join(self.dir.name, "events.log")
        self.agent = load_agent()
        self.conf = os.path.join(self.dir.name, "maintenance.conf")
        open(self.conf, "w").write(CONF)
        self.agent.MAINT_CONF = self.conf
        self.agent.cl.EVENTS = os.environ["COREX_EVENTS_LOG"]

    def tearDown(self):
        os.environ.pop("COREX_EVENTS_LOG", None)
        self.dir.cleanup()

    def set(self, **req):
        return self.agent.handle_maintenance_set(dict(req, actor="t"), self.conf)

    def test_changes_only_the_named_lines(self):
        r = self.set(task="backup", enabled=False, hour=2)
        self.assertTrue(r["ok"], r)
        text = open(self.conf).read()
        self.assertIn("MAINTENANCE_BACKUP_ENABLED=false\n", text)
        self.assertIn("MAINTENANCE_BACKUP_HOUR=2\n", text)
        self.assertIn("MAINTENANCE_BACKUP_INTERVAL_H=24\n", text)
        self.assertIn("# Backup\n", text)

    def test_appends_a_missing_line(self):
        self.assertTrue(self.set(task="os-upgrade", hour="*")["ok"])
        self.assertIn("MAINTENANCE_OS_UPGRADE_HOUR=*\n", open(self.conf).read())

    def test_refuses_anything_a_shell_would_run(self):
        for bad in ("$(id)", "`id`", "3\nX=1", 24.5, True, -1, 9999, "3"):
            self.assertFalse(self.set(task="backup", interval_h=bad)["ok"], bad)
            self.assertFalse(self.set(task="backup", hour=bad)["ok"], bad)
        self.assertFalse(self.set(task="backup", enabled="true")["ok"])
        self.assertFalse(self.set(task="nope", enabled=True)["ok"])
        self.assertFalse(self.set(task="backup")["ok"])
        self.assertEqual(open(self.conf).read(), CONF)

    def test_records_who_changed_it(self):
        self.set(task="backup", interval_h=12)
        self.assertIn('"actor": "t"', open(os.environ["COREX_EVENTS_LOG"]).read())


if __name__ == "__main__":
    unittest.main()
