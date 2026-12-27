import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
MOCK = r'''
import json, os, pathlib, sys
name, args = pathlib.Path(sys.argv[0]).name, sys.argv[1:]
with open(os.environ["MOCK_CALLS"], "a") as log:
    log.write(json.dumps([name, *args]) + "\n")
if name == "setsid":
    os.execvp(args[0], args)
config = json.loads(pathlib.Path(os.environ["MOCK_CONFIG"]).read_text())
reply = config.get(name + " " + (args[0] if args else ""), config.get(name, {"code": 1}))
marker = pathlib.Path(os.environ["MOCK_CONFIG"] + ".started")
if reply.get("start"):
    marker.touch()
if reply.get("needs_start") and not marker.exists():
    sys.exit(1)
sys.stdout.write(reply.get("stdout", ""))
sys.exit(reply.get("code", 0))
'''


class PluginTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.directory = Path(self.temp.name)
        self.bin = self.directory / "bin"
        self.bin.mkdir()
        for name in ("state.sh", "focus-agent.sh"):
            shutil.copy2(ROOT / name, self.directory / name)
        for name in ("herdr-core", "hc", "herdr", "ssh", "herdr-app", "herdr-gui",
                     "hyprctl", "ps", "setsid", "foot", "xdg-terminal-exec"):
            executable = self.bin / name
            executable.write_text(f"#!{sys.executable}\n{MOCK}")
            executable.chmod(0o755)
        self.config = {}
        self.config_path = self.directory / "config.json"
        self.calls_path = self.directory / "calls.jsonl"
        self.env = {**os.environ, "PATH": f"{self.bin}:/usr/bin:/bin",
                    "MOCK_CONFIG": str(self.config_path), "MOCK_CALLS": str(self.calls_path)}

    def reply(self, command, value, **options):
        self.config[command] = {"stdout": json.dumps(value), **options}

    def run_script(self, name, *args):
        self.config_path.write_text(json.dumps(self.config))
        return subprocess.run([str(self.directory / name), *args], env=self.env,
                              capture_output=True, text=True, timeout=10)

    def state(self):
        result = self.run_script("state.sh")
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(result.stdout)

    def calls(self):
        return [json.loads(line) for line in self.calls_path.read_text().splitlines()]

    def test_core_aggregates_remote_agents_and_skips_shells_and_finished_terminals(self):
        self.reply("herdr-core", {"terminals": [
            {"address": "t1", "status": "working", "cwd": "/work/api"},
            {"address": "vps/t2", "status": "blocked", "where": "Remote / Review"},
            {"address": "t3", "agent": "fish", "state": "live"},
            {"address": "t4", "status": "done", "state": "finished"},
        ], "machines": [{"name": "vps", "state": "connected"}]})
        (self.directory / "remote-hosts").write_text("vps\n")
        state = self.state()
        self.assertTrue(state["online"])
        self.assertTrue(state["remoteEnabled"])
        self.assertEqual((state["total"], state["working"], state["blocked"]), (2, 1, 1))
        self.assertEqual(state["agents"][0]["terminalId"], "vps/t2")
        self.assertEqual(state["agents"][0]["host"], "vps")
        self.assertEqual(state["agents"][0]["backend"], "core")
        self.assertFalse(any(call[0] in ("ssh", "herdr") for call in self.calls()))

    def test_core_accepts_full_status_records_and_counts_errors_and_unknown_states(self):
        self.reply("herdr-core", {"terminals": [
            {"address": "t1", "status": {"state": "error"}, "name": "<img src='x'>"},
            {"address": "t2", "status": {"state": "idle"}, "cwd": "/old",
             "foreground": {"cwd": "/work/current"}},
            {"address": "t3", "status": "new-status"},
        ]})
        state = self.state()
        self.assertEqual((state["errors"], state["idle"], state["unknown"]), (1, 1, 1))
        self.assertEqual(state["agents"][0]["name"], "<img src='x'>")
        self.assertEqual(state["agents"][1]["cwd"], "/work/current")

    def test_empty_core_is_online_and_does_not_fall_back_to_stale_legacy_server(self):
        self.reply("herdr-core", {"terminals": [], "machines": []})
        state = self.state()
        self.assertTrue(state["online"])
        self.assertEqual(state["total"], 0)
        self.assertEqual(self.calls(), [["herdr-core", "server", "status", "--json"],
                                       ["herdr-core", "ls", "--json"]])

    def test_polling_does_not_start_a_stopped_core(self):
        self.config["herdr-core server"] = {"code": 1}
        self.reply("herdr-core ls", {"terminals": []})
        self.reply("herdr", {"result": {"agents": []}})
        self.assertTrue(self.state()["online"])
        self.assertFalse(any(call[:2] == ["herdr-core", "ls"] for call in self.calls()))

    def test_hc_only_installation(self):
        (self.bin / "herdr-core").unlink()
        # Hide the real herdr-core binary on this development machine.
        self.env["PATH"] = str(self.bin)
        for name in ("bash", "dirname", "mktemp", "timeout", "jq", "touch", "find", "rm"):
            (self.bin / name).symlink_to(shutil.which(name))
        self.reply("hc", {"terminals": [{"address": "t1", "status": "done"}]})
        self.assertEqual(self.state()["done"], 1)

    def test_malformed_core_response_falls_back_to_legacy(self):
        self.reply("herdr-core", {"error": "unavailable"})
        self.reply("herdr", {"result": {"agents": [
            {"pane_id": "tab1:pane2", "agent_status": "working", "cwd": "/work/api"}
        ]}})
        state = self.state()
        self.assertEqual(state["working"], 1)
        self.assertEqual(state["agents"][0]["paneId"], "tab1:pane2")
        self.assertEqual(state["agents"][0]["backend"], "herdr")

    def test_legacy_remote_hosts_and_offline_local(self):
        (self.directory / "remote-hosts").write_text("# comment\n vps # remote\n")
        self.reply("ssh", {"result": {"agents": [{"pane_id": "a:b", "agent_status": "idle"}]}})
        state = self.state()
        self.assertTrue(state["online"])
        self.assertTrue(state["remoteEnabled"])
        self.assertEqual(state["agents"][0]["host"], "vps")
        self.assertIn("BatchMode=yes", next(call for call in self.calls() if call[0] == "ssh"))

    def test_failed_or_invalid_backends_are_offline(self):
        self.config["herdr"] = {"stdout": "not json"}
        state = self.state()
        self.assertFalse(state["online"])
        self.assertEqual(state["agents"], [])

    def test_legacy_agents_are_named_by_their_pane_title(self):
        self.reply("herdr", {"result": {"agents": [
            {"pane_id": "wZ:p1W", "agent": "mistral-vibe", "agent_status": "working",
             "cwd": "/work/loom", "terminal_title_stripped": ">> weave monitor"},
            {"pane_id": "wZ:p2G", "agent": "mistral-vibe", "agent_status": "idle",
             "cwd": "/work/loom", "terminal_title_stripped": "Legacy queue database topics",
             "foreground_cwd": "/work/loom/sub"},
        ]}})
        state = self.state()
        # Both agents work in the same repository, so the directory name would
        # label them alike; the pane title is what tells them apart.
        self.assertEqual([agent["name"] for agent in state["agents"]],
                         ["weave monitor", "Legacy queue database topics"])
        self.assertEqual(state["agents"][0]["agent"], "mistral-vibe")
        self.assertEqual(state["agents"][1]["cwd"], "/work/loom/sub")

    def test_legacy_prompt_titles_fall_back_to_the_directory_name(self):
        # An agent that never sets a title leaves the shell prompt there.
        self.reply("herdr", {"result": {"agents": [
            {"pane_id": "wZ:p15", "agent": "agy", "agent_status": "idle",
             "cwd": "/home/user/projects/loom", "terminal_title": "user@box:~/projects/loom",
             "terminal_title_stripped": "user@box:~/projects/loom"},
            {"pane_id": "wZ:p2D", "agent": "agy", "agent_status": "idle",
             "cwd": "/home/user/projects/loom/"},
        ]}})
        state = self.state()
        self.assertEqual([agent["name"] for agent in state["agents"]], ["loom", "loom"])
        self.assertEqual([agent["agent"] for agent in state["agents"]], ["agy", "agy"])

    def test_legacy_explicit_rename_wins_over_the_pane_title(self):
        self.reply("herdr", {"result": {"agents": [
            {"pane_id": "wZ:p1", "agent_status": "working", "cwd": "/work/api",
             "name": "reviewer", "terminal_title_stripped": ">> refactor api"},
        ]}})
        self.assertEqual(self.state()["agents"][0]["name"], "reviewer")

    def test_legacy_agents_keep_a_stable_order_without_titles(self):
        self.reply("herdr", {"result": {"agents": [
            {"pane_id": "wZ:p2D", "agent_status": "idle", "cwd": "/work/loom"},
            {"pane_id": "wZ:p15", "agent_status": "idle", "cwd": "/work/loom"},
        ]}})
        state = self.state()
        self.assertEqual([agent["paneId"] for agent in state["agents"]], ["wZ:p15", "wZ:p2D"])

    def test_legacy_agent_without_a_directory_is_named_by_its_pane(self):
        self.reply("herdr", {"result": {"agents": [{"pane_id": "tab1:pane2"}]}})
        state = self.state()
        self.assertEqual(state["agents"][0]["name"], "tab1:pane2")
        self.assertEqual(state["agents"][0]["status"], "unknown")

    def test_legacy_records_carry_the_identity_and_container_fields(self):
        # tests/fixtures/legacy-agents.json keeps the shape of a real capture,
        # with values replaced. It covers the states a live herd rarely shows:
        # blocked, error, done, a status Herdr does not classify, an empty
        # title, a shell-prompt title, and a directory an agent changed into.
        self.config["herdr agent"] = {"stdout": (ROOT / "tests" / "fixtures" / "legacy-agents.json").read_text()}
        state = self.state()
        by_pane = {agent["paneId"]: agent for agent in state["agents"]}

        blocked = by_pane["wZ:p3"]
        self.assertEqual(blocked["status"], "blocked")
        self.assertEqual(blocked["key"], "default/wZ:p3")
        self.assertEqual((blocked["workspace"], blocked["tab"]), ("wZ", "wZ:t2"))
        # The pane title is still the shell prompt, so the repository names it.
        self.assertEqual(blocked["name"], "atlas")
        self.assertEqual(blocked["cwd"], "/home/user/projects/atlas/apps/api")

        working = by_pane["wZ:p1"]
        self.assertEqual(working["name"], "atlas migration")
        self.assertTrue(working["focused"])

        self.assertEqual(by_pane["w16:p1"]["status"], "done")
        self.assertEqual(by_pane["wR:p2"]["status"], "error")
        # No title: the directory the pane started in names it, and that same
        # directory is the group it belongs to.
        self.assertEqual(by_pane["wR:p2"]["name"], "user")
        self.assertEqual(by_pane["wR:p2"]["repo"], "user")
        self.assertEqual(by_pane["wR:p9"]["status"], "waiting-for-input")
        self.assertEqual(by_pane["w16:p5"]["name"], "Legacy queue database topics")
        # Labels and groups stay put when the agent changes directory.
        self.assertEqual(blocked["repo"], "atlas")
        self.assertEqual(working["repo"], "atlas")

    def test_core_records_carry_the_identity_and_skip_finished_terminals(self):
        self.config["herdr-core server"] = {"stdout": "{}"}
        self.config["herdr-core ls"] = {"stdout": (ROOT / "tests" / "fixtures" / "core-terminals.json").read_text()}
        state = self.state()
        by_key = {agent["key"]: agent for agent in state["agents"]}

        self.assertIn("t1", by_key)
        self.assertIn("vps/t2", by_key)
        self.assertNotIn("t4", by_key)  # finished
        self.assertEqual(by_key["vps/t2"]["host"], "vps")
        self.assertEqual(by_key["vps/t2"]["repo"], "beacon")
        self.assertEqual(by_key["t1"]["name"], "atlas migration")
        self.assertEqual(by_key["t1"]["repo"], "atlas")
        self.assertEqual(by_key["t1"]["status"], "working")

    def test_legacy_named_sessions_are_all_polled(self):
        self.reply("herdr session", {"sessions": [
            {"name": "default", "running": True, "default": True},
            {"name": "work", "running": True, "default": False},
            {"name": "old", "running": False, "default": False},
        ]})
        self.config["herdr agent"] = {"stdout": json.dumps({"result": {"agents": [
            {"pane_id": "wZ:p1", "agent_status": "working", "cwd": "/work/api"}]}})}
        self.config["herdr --session"] = {"stdout": json.dumps({"result": {"agents": [
            {"pane_id": "w1:p2", "agent_status": "blocked", "cwd": "/work/web",
             "terminal_title_stripped": ">> fix checkout"}]}})}
        state = self.state()
        self.assertTrue(state["multiSession"])
        # Blocked first, and each agent carries the session it was read from.
        self.assertEqual([agent["session"] for agent in state["agents"]], ["work", "default"])
        self.assertEqual(state["agents"][0]["name"], "fix checkout")
        # A stopped session has no server to answer, so it is not asked.
        self.assertEqual([call for call in self.calls() if call[:2] == ["herdr", "--session"]],
                         [["herdr", "--session", "work", "agent", "list"]])

    def test_single_session_keeps_the_default_poll_and_leaves_names_alone(self):
        self.reply("herdr session", {"sessions": [{"name": "default", "running": True}]})
        self.reply("herdr agent", {"result": {"agents": [
            {"pane_id": "wZ:p1", "agent_status": "idle", "cwd": "/work/api"}]}})
        state = self.state()
        self.assertFalse(state["multiSession"])
        self.assertEqual(state["agents"][0]["session"], "default")
        self.assertFalse(any(call[:2] == ["herdr", "--session"] for call in self.calls()))

    def test_session_listing_failure_falls_back_to_the_default_poll(self):
        self.config["herdr session"] = {"code": 1}
        self.reply("herdr agent", {"result": {"agents": [
            {"pane_id": "wZ:p1", "agent_status": "idle"}]}})
        state = self.state()
        self.assertFalse(state["multiSession"])
        self.assertEqual(state["total"], 1)

    def test_sessions_outside_the_focus_rules_are_skipped(self):
        self.reply("herdr session", {"sessions": [
            {"name": "default", "running": True},
            {"name": "../evil", "running": True},
            {"name": "--force", "running": True},
            {"name": 7, "running": True},
        ]})
        self.reply("herdr agent", {"result": {"agents": []}})
        state = self.state()
        self.assertFalse(state["multiSession"])
        self.assertFalse(any(call[:2] == ["herdr", "--session"] for call in self.calls()))

    def test_core_focus_uses_gui_and_raises_its_window(self):
        self.config["herdr-app do"] = {}
        self.reply("hyprctl clients", [
            {"class": "herdr-app", "address": "0x123", "workspace": {"name": "2"}}
        ])
        result = self.run_script("focus-agent.sh", "vps", "default", "vps/t1", "core")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(["herdr-app", "do", "agent.focus", "--terminal", "vps/t1"], self.calls())
        self.assertIn(["hyprctl", "dispatch", "hl.dsp.focus({ window = 'address:0x123' })"], self.calls())
        self.assertFalse(any(call[0] in ("herdr", "ssh", "foot") for call in self.calls()))

    def test_core_focus_supports_previous_gui_binary_name(self):
        (self.bin / "herdr-app").unlink()
        self.env["PATH"] = str(self.bin)
        for name in ("bash", "timeout", "jq"):
            (self.bin / name).symlink_to(shutil.which(name))
        self.config["herdr-gui do"] = {}
        self.reply("hyprctl clients", [])
        result = self.run_script("focus-agent.sh", "", "default", "t1", "core")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(["herdr-gui", "do", "agent.focus", "--terminal", "t1"], self.calls())

    def test_core_focus_starts_closed_gui_and_retries(self):
        self.config["herdr-app do"] = {"needs_start": True}
        self.config["herdr-app "] = {"start": True}
        self.reply("hyprctl clients", [])
        result = self.run_script("focus-agent.sh", "", "default", "t1", "core")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(["setsid", "herdr-app"], self.calls())

    def test_core_focus_keeps_asking_while_the_gui_starts(self):
        # A GUI that has just been launched answers nothing until its window is
        # up, which outlasts the twenty tries focus used to make: the shim below
        # stays silent for thirty calls. A sleep that returns at once keeps the
        # wait out of the test's runtime.
        attempts = self.directory / "gui-attempts"
        gui = self.bin / "herdr-app"
        gui.write_text("#!/usr/bin/env bash\n"
                       f'count=0\n[[ -r "{attempts}" ]] && count="$(<"{attempts}")"\n'
                       f'count=$((count + 1))\necho "$count" > "{attempts}"\n'
                       "[[ $count -ge 30 ]]\n")
        gui.chmod(0o755)
        (self.bin / "sleep").write_text("#!/usr/bin/env bash\nexit 0\n")
        (self.bin / "sleep").chmod(0o755)
        self.reply("hyprctl clients", [])

        result = self.run_script("focus-agent.sh", "", "default", "t1", "core")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(["setsid", "herdr-app"], self.calls())
        self.assertGreaterEqual(int(attempts.read_text()), 30)

    def test_core_focus_failure_does_not_launch_another_running_gui(self):
        self.config["herdr-app status"] = {}
        result = self.run_script("focus-agent.sh", "", "default", "t1", "core")
        self.assertEqual(result.returncode, 1)
        self.assertFalse(any(call[0] == "setsid" for call in self.calls()))

    def test_focus_rejects_invalid_identifiers(self):
        for address in ("--help", "t1;touch /tmp/bad", "../t1", "vps/../../t2"):
            with self.subTest(address=address):
                self.assertEqual(self.run_script("focus-agent.sh", "", "default", address, "core").returncode, 2)
        self.assertFalse(self.calls_path.exists())

    def test_legacy_focus_keeps_original_three_argument_interface(self):
        self.reply("hyprctl clients", [])
        self.config["ps"] = {}
        self.config["herdr"] = {}
        result = self.run_script("focus-agent.sh", "", "default", "tab1:pane2")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(["herdr", "agent", "focus", "tab1:pane2"], self.calls())

    def test_legacy_focus_reaches_a_named_session(self):
        self.reply("hyprctl clients", [])
        self.config["ps"] = {}
        self.config["herdr"] = {}
        result = self.run_script("focus-agent.sh", "", "work", "tab1:pane2")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(["herdr", "--session", "work", "agent", "focus", "tab1:pane2"], self.calls())

    def test_translation_catalog_covers_static_and_layout_keys(self):
        catalog = json.loads((ROOT / "i18n" / "en.json").read_text())
        required = {
            "hero.summary", "panel.agentsFiltered", "list.clear",
            "list.groupTooltip", "list.layoutTooltip", "list.focused",
            "list.layout.compact", "list.layout.comfortable",
        }
        for name in ("Panel.qml", "AgentList.qml"):
            source = (ROOT / name).read_text()
            static = set(re.findall(r'strings\.t\("([A-Za-z0-9_.-]+)"\s*\)', source))
            required.update(static)
        self.assertEqual(required - set(catalog), set())


if __name__ == "__main__":
    unittest.main()
