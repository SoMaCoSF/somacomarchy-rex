#!/usr/bin/env python3
# Ghost Catalog: SOM-DOC-11115 | somacomarchy.rex | SoMaCoSF
# Tests for the somacomarchy.rex data layer (bin/rex-probe,
# bin/rex-act, bin/rex-state, bin/rex-update-check) against a fake
# `rex` binary on PATH. The fake answers `rex api call` from canned
# JSON and logs every call, so the tests grade the bridge's shaping
# and verb mapping without a live server. The live exercise against
# the real server is separate (BUILD-NOTE.md receipts).
#
# Run: python3 -m unittest discover -s tests -v   (or run this file)

import json
import os
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
PLUGIN = os.path.dirname(HERE)
BIN = os.path.join(PLUGIN, "bin")

FAKE_REX = r'''#!/usr/bin/env python3
import json, os, sys

log = os.environ.get("FAKE_REX_LOG")
if log:
    with open(log, "a") as fh:
        fh.write(json.dumps(sys.argv[1:]) + "\n")

if os.environ.get("FAKE_REX_FAIL"):
    sys.stderr.write("fake rex: server unreachable\n")
    sys.exit(1)

args = sys.argv[1:]
assert args[0:2] == ["api", "call"], args
method = args[2]
payload = json.loads(args[3]) if len(args) > 3 else {}

SID = "session:fake-1"
BID = "block:fake-term"
FSBID = "block:fake-fs"

REPLIES = {
    "server.version": {"rex_version": "1.0.1", "platform": "linux_amd64",
                       "commit": "fd6318a2", "built_at": "2026-12-03",
                       "dirty": False, "api_revision": 31},
    "server.status": {"pid": 4242, "session_count": 1,
                      "api_revision": 31,
                      "tailscale": {"state": "disabled",
                                    "allow_tailnet_members": False},
                      "pairing": {"state": "off"},
                      "listeners": [{"endpoint": "unix:///run/rex.sock",
                                     "transport": "unix",
                                     "primary": True}]},
    "server.whoami": {"account": "vector",
                      "principal": {"kind": "peer", "uid": 1000}},
    "session.list": {"sessions": [{"session_id": SID, "label": "fake"}]},
    "session.view": {
        "session_id": SID, "label": "fake",
        "active_window_id": "window:fake-1",
        "windows": [{"window_id": "window:fake-1", "label": "main",
                     "focused_block_id": BID,
                     "layers": [{"layer_id": "layer:fake-1",
                                 "kind": "tiled",
                                 "blocks": [
                                     {"block_id": BID, "label": "shell",
                                      "creator_name":
                                          "com.superlogical.terminal",
                                      "flavor":
                                          "com.superlogical.terminal.shell"},
                                     {"block_id": FSBID, "label": "files",
                                      "creator_name":
                                          "com.superlogical.fs",
                                      "flavor": "com.superlogical.fs.fs"}]}]}]},
    "session.create": {"session_id": "session:fake-new",
                       "initial_windows": [{"window_id": "window:new",
                                            "block_ids": ["block:new"],
                                            "revision": 1}]},
    "session.new_window": {"window_id": "window:fake-2",
                           "block_ids": ["block:fake-2"], "revision": 2},
    "session.destroy": {},
    "block.close": {"block_id": BID, "revision": 7},
}

if method == "block.method":
    inner = payload.get("method")
    if inner == "program_status":
        reply = {"records": [
            {"state": "working", "app": "cargo",
             "msg": "building", "updated_at": "2026-12-07T00:00:02Z"},
            {"state": "blocked", "kind": "permission", "app": "terraform",
             "msg": "apply?", "updated_at": "2026-12-07T00:00:01Z"}]}
    elif inner == "format":
        reply = {"content": "hello\nFAKE-SCREEN-MARKER\n$ "}
    elif inner == "process":
        reply = {"last_exit": None,
                 "child": {"pid": 99, "name": "bash",
                           "cwd": "/home/vector"},
                 "foreground": {"pid": 99, "name": "bash"}}
    elif inner == "write":
        reply = {"bytes_written": len(payload["args"]["data"].encode())}
    else:
        sys.stderr.write("fake rex: unknown block method %s" % inner)
        sys.exit(1)
    print(json.dumps(reply))
    sys.exit(0)

if method in REPLIES:
    print(json.dumps(REPLIES[method]))
    sys.exit(0)

sys.stderr.write("fake rex: unknown method %s" % method)
sys.exit(1)
'''


class BridgeCase(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.fakebin = os.path.join(self.tmp.name, "bin")
        os.makedirs(self.fakebin)
        fake = os.path.join(self.fakebin, "rex")
        with open(fake, "w") as fh:
            fh.write(FAKE_REX)
        os.chmod(fake, 0o755)
        self.log = os.path.join(self.tmp.name, "calls.jsonl")
        self.env = dict(os.environ)
        self.env["PATH"] = self.fakebin + os.pathsep + self.env["PATH"]
        self.env["FAKE_REX_LOG"] = self.log
        self.env["XDG_STATE_HOME"] = os.path.join(self.tmp.name, "state")

    def tearDown(self):
        self.tmp.cleanup()

    def run_bin(self, name, *args, env_extra=None):
        env = dict(self.env)
        if env_extra:
            env.update(env_extra)
        proc = subprocess.run(
            [sys.executable, os.path.join(BIN, name)] + list(args),
            capture_output=True, text=True, env=env, timeout=60)
        return proc

    def calls(self):
        if not os.path.isfile(self.log):
            return []
        with open(self.log) as fh:
            return [json.loads(line) for line in fh if line.strip()]

    def methods_called(self):
        out = []
        for call in self.calls():
            if call[0:2] == ["api", "call"]:
                out.append(call[2])
        return out


class TestProbe(BridgeCase):
    def test_probe_shape_and_board_order(self):
        proc = self.run_bin("rex-probe")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        data = json.loads(proc.stdout)
        self.assertEqual(data["server"]["state"], "up")
        self.assertEqual(data["server"]["version"]["rex_version"],
                         "1.0.1")
        counts = data["counts"]
        self.assertEqual(counts["sessions"], 1)
        self.assertEqual(counts["windows"], 1)
        self.assertEqual(counts["blocks"], 2)
        self.assertEqual(counts["terminal_blocks"], 1)
        self.assertEqual(counts["blocked"], 1)
        self.assertEqual(counts["working"], 1)
        board = data["board"]
        # Only the terminal block is on the board; blocked sorts first.
        self.assertEqual(len(board), 2)
        self.assertEqual(board[0]["state"], "blocked")
        self.assertEqual(board[0]["kind"], "permission")
        self.assertEqual(board[1]["state"], "working")
        sess = data["sessions"][0]
        self.assertEqual(sess["label"], "fake")
        blocks = sess["windows"][0]["blocks"]
        self.assertEqual(blocks[0]["window_id"], "window:fake-1")

    def test_probe_degrades_when_server_down(self):
        proc = self.run_bin("rex-probe",
                            env_extra={"FAKE_REX_FAIL": "1"})
        self.assertEqual(proc.returncode, 0, proc.stderr)
        data = json.loads(proc.stdout)
        self.assertEqual(data["server"]["state"], "down")
        self.assertTrue(data["server"]["error"])
        self.assertEqual(data["sessions"], [])


class TestAct(BridgeCase):
    def test_screen_write_procs(self):
        proc = self.run_bin("rex-act", "screen",
                            "session:fake-1", "block:fake-term")
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"])
        self.assertIn("FAKE-SCREEN-MARKER", data["content"])

        proc = self.run_bin("rex-act", "write", "session:fake-1",
                            "block:fake-term", "echo hi\n")
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"])
        self.assertEqual(data["bytes_written"], 8)

        proc = self.run_bin("rex-act", "procs",
                            "session:fake-1", "block:fake-term")
        data = json.loads(proc.stdout)
        self.assertEqual(data["process"]["child"]["name"], "bash")

    def test_create_new_window_destroy_close(self):
        proc = self.run_bin("rex-act", "create-session", "probe-x")
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"])
        self.assertEqual(data["session_id"], "session:fake-new")
        create_call = [c for c in self.calls()
                       if c[2] == "session.create"][0]
        payload = json.loads(create_call[3])
        self.assertEqual(payload["label"], "probe-x")
        self.assertEqual(
            payload["initial_windows"][0]["layout"]["block"]["flavor"],
            "com.superlogical.terminal.shell")

        proc = self.run_bin("rex-act", "new-window",
                            "session:fake-1", "w2")
        data = json.loads(proc.stdout)
        self.assertEqual(data["window_id"], "window:fake-2")

        proc = self.run_bin("rex-act", "destroy-session",
                            "session:fake-1")
        self.assertTrue(json.loads(proc.stdout)["ok"])
        self.assertIn("session.destroy", self.methods_called())

        proc = self.run_bin("rex-act", "close-block",
                            "session:fake-1", "block:fake-term")
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"])
        self.assertEqual(data["revision"], 7)
        self.assertIn("block.close", self.methods_called())

    def test_act_failure_is_json_not_crash(self):
        proc = self.run_bin("rex-act", "screen", "session:fake-1",
                            "block:fake-term",
                            env_extra={"FAKE_REX_FAIL": "1"})
        self.assertEqual(proc.returncode, 0)
        data = json.loads(proc.stdout)
        self.assertFalse(data["ok"])
        self.assertTrue(data["error"])

    def test_no_server_stop_verb(self):
        proc = self.run_bin("rex-act", "server-stop")
        self.assertNotEqual(proc.returncode, 0)
        self.assertFalse(json.loads(proc.stdout)["ok"])


class TestState(BridgeCase):
    def test_state_roundtrip(self):
        proc = self.run_bin("rex-state", "get")
        self.assertEqual(json.loads(proc.stdout), {})
        proc = self.run_bin("rex-state", "set", "activeTab", "terminal")
        self.assertEqual(json.loads(proc.stdout)["activeTab"],
                         "terminal")
        proc = self.run_bin("rex-state", "get")
        self.assertEqual(json.loads(proc.stdout)["activeTab"],
                         "terminal")


class TestUpdateCheck(BridgeCase):
    def test_unpublished_repo_is_unknown_with_reason(self):
        missing = "file://" + os.path.join(self.tmp.name, "nope.json")
        proc = self.run_bin("rex-update-check",
                            env_extra={"REX_PLUGIN_RAW_URL": missing})
        self.assertEqual(proc.returncode, 0, proc.stderr)
        data = json.loads(proc.stdout)
        self.assertEqual(data["pluginId"], "somacomarchy.rex")
        self.assertEqual(data["state"], "unknown")
        self.assertTrue(data["components"][0]["reason"])

    def test_newer_upstream_is_available(self):
        up = os.path.join(self.tmp.name, "manifest.json")
        with open(up, "w") as fh:
            json.dump({"version": "0.2.0"}, fh)
        proc = self.run_bin(
            "rex-update-check",
            env_extra={"REX_PLUGIN_RAW_URL": "file://" + up})
        data = json.loads(proc.stdout)
        self.assertEqual(data["state"], "available")
        self.assertEqual(data["components"][0]["current"]["version"],
                         "0.1.0")


if __name__ == "__main__":
    unittest.main()
