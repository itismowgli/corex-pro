import importlib.util
import os
import pathlib
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "agent"))


def load_agent():
    spec = importlib.util.spec_from_file_location("corex_agent_ar", ROOT / "agent" / "corex-agent.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


class AddRemoveActions(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        os.environ["COREX_EVENTS_LOG"] = os.path.join(self.dir.name, "events.log")
        self.agent = load_agent()
        self.agent.SERVICES = {"traefik", "jellyfin"}

    def tearDown(self):
        os.environ.pop("COREX_EVENTS_LOG", None)
        self.dir.cleanup()

    def test_whitelisted_async_and_mutating(self):
        for name in ("add", "remove"):
            _, needs_service, is_async = self.agent.ACTIONS[name]
            self.assertTrue(needs_service)
            self.assertTrue(is_async)
            self.assertIn(name, self.agent.MUTATING)

    def test_remove_never_deletes_data(self):
        argv = self.agent.build_argv("remove", "jellyfin")
        self.assertEqual(argv[-3:], ["remove", "jellyfin", "--yes"])
        self.assertNotIn("--delete-data", argv)

    def test_service_must_be_a_module_and_plain(self):
        self.assertTrue(self.agent.valid_service("jellyfin", "add"))
        self.assertFalse(self.agent.valid_service("nope", "add"))
        self.assertFalse(self.agent.valid_service("jellyfin:web", "remove"))
        self.assertFalse(self.agent.valid_service("all", "remove"))
        self.assertFalse(self.agent.valid_service("jellyfin; rm", "add"))


if __name__ == "__main__":
    unittest.main()
