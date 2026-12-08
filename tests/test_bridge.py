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
    "server.tailscale.enable": {"tailscale": {
        "state": "starting", "allow_tailnet_members": True,
        "https": {"state": "pending"}}},
    "server.tailscale.login": {"tailscale": {
        "state": "needs_login", "allow_tailnet_members": True,
        "https": {"state": "pending"}}},
    "server.tailscale.disable": {"tailscale": {
        "state": "disabled", "allow_tailnet_members": True}},
    "session.create": {"session_id": "session:fake-new",
                       "initial_windows": [{"window_id": "window:new",
                                            "block_ids": ["block:new"],
                                            "revision": 1}]},
    "session.new_window": {"window_id": "window:fake-2",
                           "block_ids": ["block:fake-2"], "revision": 2},
    "session.destroy": {},
    "block.close": {"block_id": BID, "revision": 7},
    "block_creator.list": {"creators": [
        {"name": "com.superlogical.terminal", "title": "Terminal",
         "description": "Shell sessions.",
         "flavors": [{"flavor": "com.superlogical.terminal.shell",
                      "title": "Shell",
                      "description": "A shell.",
                      "options_schema": {"type": "object",
                                         "properties": {
                                             "shell": {"type": "string"},
                                             "cwd": {"type": "string"}}}}],
         "api": {"methods": {"write": {}, "format": {}},
                 "events": {}}},
        {"name": "com.superlogical.tunnel", "title": "Tunnel",
         "description": "TCP tunnels.",
         "flavors": [{"flavor": "com.superlogical.tunnel.dial",
                      "title": "Dial",
                      "description": "Dial out.",
                      "options_schema": {"type": "object",
                                         "properties": {
                                             "host": {"type": "string"},
                                             "port": {"type": "integer"}}}}],
         "api": {"methods": {"info": {}}, "events": {}}}]},
    "session.list_blocks": {"blocks": [
        {"block_id": BID, "label": "shell",
         "creator_name": "com.superlogical.terminal",
         "flavor": "com.superlogical.terminal.shell",
         "host_id": "local", "placement": "placed",
         "window_id": "window:fake-1"},
        {"block_id": FSBID, "label": "files",
         "creator_name": "com.superlogical.fs",
         "flavor": "com.superlogical.fs.fs",
         "host_id": "local", "placement": "placed",
         "window_id": "window:fake-1"},
        {"block_id": "block:fake-tun", "label": "tun",
         "creator_name": "com.superlogical.tunnel",
         "flavor": "com.superlogical.tunnel.listen",
         "host_id": "local", "placement": "detached"}]},
    "session.new_block": {"block_id": "block:spawned-1", "revision": 3},
    "session.new_split": {"anchor_id": BID,
                          "block_ids": ["block:split-1"],
                          "split_ids": ["split:1"], "revision": 4},
    "session.move_block": {"created_split_id": "split:2",
                           "revision": 5},
    "session.describe_block": {
        "api": {"methods": {
                    "list_dir": {"description": "List a directory."},
                    "info": {"description": "Tunnel info."}},
                "events": {}},
        "actions": [],
        "block": {"block_id": FSBID,
                  "creator_name": "com.superlogical.fs",
                  "flavor": "com.superlogical.fs.fs",
                  "host_id": "local", "label": "files",
                  "placement": "placed",
                  "window_id": "window:fake-1"}},
    "data.connect": {"ticket": "ticket:fake", "expires_in_ms": 60000},
}

# FAKE_REX_TS=needs_login swaps server.status for the full
# needs_login object (the Settings seat's fixture): the device is
# on, waiting for its owner, link issued, HTTPS still pending.
if os.environ.get("FAKE_REX_TS") == "needs_login":
    REPLIES["server.status"] = {
        "pid": 4242, "session_count": 1, "api_revision": 31,
        "instance_id": "inst-fake-1",
        "host_id": "910f2f22-c870-4ce2-a8b6-cfbeb4c89050",
        "started_at": "2026-12-07T00:00:00Z", "exit_empty": True,
        "tailscale": {"state": "needs_login",
                      "auth_url":
                          "https://login.tailscale.com/a/fake123",
                      "allow_tailnet_members": True,
                      "https": {"state": "pending"}},
        "pairing": {"state": "off"},
        "config": {"generation": 7, "hash": "abc123"},
        "listeners": [
            {"endpoint": "unix:///run/rex.sock",
             "transport": "unix", "admission": "peer_credentials",
             "primary": True},
            {"endpoint": "login-server:///run/rex-login.sock",
             "transport": "unix", "admission": "login_server"}]}

# FAKE_REX_DYN=<path>: a mutable status file for the restart
# tests (SOM-DOC-11142). server.status is built from it, and the
# tailscale enable/disable verbs mutate it — the leg actually
# moves, like the real server's.
_dyncfg = os.environ.get("FAKE_REX_DYN")
if _dyncfg:
    try:
        with open(_dyncfg) as fh:
            _dyn = json.load(fh)
    except Exception:
        _dyn = {}
    if method == "server.status":
        _ts = _dyn.get("tailscale_state", "disabled")
        print(json.dumps({
            "pid": _dyn.get("pid", 4242),
            "instance_id": _dyn.get("instance_id"),
            "host_id": "910f2f22-c870-4ce2-a8b6-cfbeb4c89050",
            "started_at": "2026-12-07T00:00:00Z",
            "exit_empty": True, "session_count": 1,
            "api_revision": 31,
            "tailscale": {"state": _ts,
                          "allow_tailnet_members": True,
                          "https": {"state": "available"
                                    if _ts == "running"
                                    else "pending"}},
            "pairing": {"state": "off"},
            "config": {"generation": 1, "hash": ""},
            "listeners": [{"endpoint": "unix:///run/rex.sock",
                           "transport": "unix",
                           "admission": "peer_credentials",
                           "primary": True}]}))
        sys.exit(0)
    if method in ("server.tailscale.enable",
                  "server.tailscale.disable"):
        _dyn["tailscale_state"] = (
            "running" if method.endswith("enable") else "disabled")
        with open(_dyncfg, "w") as fh:
            json.dump(_dyn, fh)
        print(json.dumps({"tailscale": {
            "state": _dyn["tailscale_state"],
            "allow_tailnet_members": True}}))
        sys.exit(0)

if method == "server.tailscale.enable":
    # Echo the member flag the caller sent, like the real server
    # applies it.
    print(json.dumps({"tailscale": {
        "state": "starting",
        "allow_tailnet_members":
            bool(payload.get("allow_tailnet_members")),
        "https": {"state": "pending"}}}))
    sys.exit(0)

if method == "block.method":
    inner = payload.get("method")
    if inner == "program_resume_records":
        # The resume fixture carries secrets on purpose — the
        # same fixture the bridge's cargo tests grade: an
        # api-key value in the command, a differing
        # reported_command, env values. Shaping must mask or
        # drop every one (SOM-DOC-11140).
        reply = {"records": [
            {"owner": {"pid": 99, "name": "claude"},
             "program": "claude", "cwd": "/home/vector/proj",
             "reported_at": "2026-12-07T00:00:00Z",
             "chosen": True, "trusted": True, "rule": "claude",
             "command": ["claude", "--api-key",
                         "sk-FAKESECRET1234567890abcd",
                         "--resume", "sess-1"],
             "reported_command": ["claude", "--api-key",
                                  "sk-FAKESECRET1234567890abcd",
                                  "--resume", "sess-1", "--extra"],
             "env": ["AWS_SECRET_ACCESS_KEY=FAKESECRETVALUE",
                     "CLAUDE_HOME=/home/vector/.claude"]},
            {"owner": {"pid": 100, "name": "bash"},
             "program": "mytool",
             "reported_at": "2026-12-07T00:01:00Z",
             "untrusted_reason": "no_rule",
             "command": ["mytool",
                         "--token=FAKESECRET0987654321abcd"]}]}
    elif inner == "program_status":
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
    elif inner == "list_dir":
        reply = {"path": payload["args"].get("path", "/home/vector"),
                 "home": "/home/vector", "status": "ok",
                 "entries": [{"name": "docs"}, {"name": "notes.txt"}],
                 "truncated": False}
    elif inner == "info":
        reply = {"flavor": "listen", "address": "127.0.0.1:9999",
                 "connections": []}
    elif inner == "state":
        reply = {"generation": 0}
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
        # The bridge must never reach a real server from a test:
        # its socket path points at a nonexistent file in the tmp
        # dir and autostart is off, so bridge attempts fail fast
        # and the transport falls back to the fake CLI. The
        # socket-path tests override REX_SOCKET per test.
        self.env["REX_SOCKET"] = os.path.join(self.tmp.name,
                                              "no-server.sock")
        self.env["REX_NO_AUTOSTART"] = "1"
        self.env.pop("REX_TRANSPORT", None)
        # The standup's mem write must never reach a real
        # imbuuid-mem install from a test (the probe finds mem as
        # a sibling of this repo): point both verbs at paths that
        # do not exist unless a test installs its fakes.
        self.env["REX_MEM_ADD"] = os.path.join(self.tmp.name,
                                               "no-mem-add")
        self.env["REX_MEM_KIND"] = os.path.join(self.tmp.name,
                                                "no-mem-kind")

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
        # Two placed blocks + the detached tunnel block.
        self.assertEqual(counts["blocks"], 3)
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
        detached = sess["detached_blocks"]
        self.assertEqual(len(detached), 1)
        self.assertEqual(detached[0]["block_id"], "block:fake-tun")
        self.assertEqual(detached[0]["creator_name"],
                         "com.superlogical.tunnel")
        self.assertIsNone(detached[0]["window_id"])
        # The enumeration rides the probe too.
        creators = {c["name"]: c for c in data["creators"]}
        self.assertEqual(sorted(creators),
                         ["com.superlogical.terminal",
                          "com.superlogical.tunnel"])
        term = creators["com.superlogical.terminal"]
        self.assertEqual(term["methods"], ["format", "write"])
        self.assertEqual(term["flavors"][0]["option_keys"],
                         ["cwd", "shell"])
        # The CLI fake served everything (the bridge socket is
        # pointed at a nonexistent path in these tests).
        self.assertEqual(data["transport"]["mode"], "cli")
        if os.path.isfile(os.path.join(BIN, "rex-bridge")):
            self.assertGreater(data["transport"]["fallbacks"], 0)

    def test_probe_degrades_when_server_down(self):
        proc = self.run_bin("rex-probe",
                            env_extra={"FAKE_REX_FAIL": "1"})
        self.assertEqual(proc.returncode, 0, proc.stderr)
        data = json.loads(proc.stdout)
        self.assertEqual(data["server"]["state"], "down")
        self.assertTrue(data["server"]["error"])
        self.assertEqual(data["sessions"], [])

    def test_resume_section_is_redacted(self):
        # The probe's resume section (v0.4.0, SOM-DOC-11140):
        # the fake's secret-bearing fixture, shaped. No secret
        # value may appear anywhere in the probe's output.
        proc = self.run_bin("rex-probe")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertNotIn("FAKESECRET", proc.stdout)
        data = json.loads(proc.stdout)
        self.assertEqual(len(data["resume"]), 1)
        entry = data["resume"][0]
        self.assertEqual(entry["session_id"], "session:fake-1")
        self.assertEqual(entry["block_id"], "block:fake-term")
        self.assertTrue(entry["has_record"])
        self.assertIsNone(entry["resume_error"])
        self.assertEqual(len(entry["records"]), 2)
        first = entry["records"][0]
        self.assertEqual(first["program"], "claude")
        self.assertEqual(first["cwd"], "/home/vector/proj")
        self.assertTrue(first["chosen"])
        self.assertTrue(first["trusted"])
        self.assertEqual(first["rule"], "claude")
        self.assertEqual(first["command"],
                         ["claude", "--api-key", "•••",
                          "--resume", "sess-1"])
        self.assertTrue(first["command_masked"])
        self.assertTrue(first["reported_differs"])
        self.assertNotIn("reported_command", first)
        self.assertEqual(first["env_names"],
                         ["AWS_SECRET_ACCESS_KEY", "CLAUDE_HOME"])
        self.assertEqual(first["env_count"], 2)
        second = entry["records"][1]
        self.assertEqual(second["command"],
                         ["mytool", "--token=•••"])
        self.assertEqual(second["untrusted_reason"], "no_rule")
        self.assertFalse(second["trusted"])
        # The chosen record is lifted for the session-level line.
        self.assertEqual(entry["chosen"]["program"], "claude")
        self.assertEqual(data["counts"]["resume_records"], 2)
        self.assertEqual(data["counts"]["resumable_blocks"], 1)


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

    def test_resume_verb_is_redacted(self):
        proc = self.run_bin("rex-act", "resume", "session:fake-1",
                            "block:fake-term")
        self.assertNotIn("FAKESECRET", proc.stdout)
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"], data)
        resume = data["resume"]
        self.assertEqual(resume["count"], 2)
        self.assertEqual(resume["chosen_index"], 0)
        self.assertEqual(resume["records"][0]["command"],
                         ["claude", "--api-key", "•••",
                          "--resume", "sess-1"])
        self.assertEqual(resume["records"][0]["env_names"],
                         ["AWS_SECRET_ACCESS_KEY", "CLAUDE_HOME"])
        self.assertNotIn("reported_command",
                         resume["records"][0])


class TestSettings(BridgeCase):
    """The v0.3.0 Settings seat data layer (SOM-DOC-11122): the
    probe's config shaping and rex-act's ts-* verbs, graded
    against the fake CLI. The seat renders exactly this shape."""

    def payload_of(self, method):
        for call in self.calls():
            if call[2] == method:
                return json.loads(call[3]) if len(call) > 3 else {}
        self.fail("method not called: %s" % method)

    def test_probe_config_disabled_default(self):
        proc = self.run_bin("rex-probe")
        data = json.loads(proc.stdout)
        cfg = data["config"]
        ts = cfg["tailscale"]
        self.assertEqual(ts["state"], "disabled")
        self.assertIsNone(ts["auth_url"])
        self.assertFalse(ts["auth_url_present"])
        self.assertFalse(ts["allow_tailnet_members"])
        self.assertIsNone(ts["dns_name"])
        self.assertIsNone(ts["https_state"])
        self.assertEqual(cfg["pairing"]["state"], "off")
        # The default fixture reports no config block and no
        # host id: the shaping renders the absence, not a guess.
        self.assertIsNone(cfg["config"]["generation"])
        self.assertEqual(cfg["config"]["hash"], "")
        self.assertIsNone(cfg["host_id"])
        self.assertEqual(len(cfg["listeners"]), 1)
        self.assertEqual(cfg["whoami"]["account"], "vector")

    def test_probe_config_needs_login_fixture(self):
        proc = self.run_bin(
            "rex-probe", env_extra={"FAKE_REX_TS": "needs_login"})
        self.assertEqual(proc.returncode, 0, proc.stderr)
        data = json.loads(proc.stdout)
        cfg = data["config"]
        ts = cfg["tailscale"]
        # The pending state, rendered truthfully: link present and
        # flagged present, device not yet named, HTTPS pending.
        self.assertEqual(ts["state"], "needs_login")
        self.assertTrue(ts["auth_url_present"])
        self.assertEqual(ts["auth_url"],
                         "https://login.tailscale.com/a/fake123")
        self.assertTrue(ts["allow_tailnet_members"])
        self.assertEqual(ts["https_state"], "pending")
        self.assertIsNone(ts["https_url"])
        self.assertIsNone(ts["dns_name"])
        self.assertIsNone(ts["account"])
        self.assertEqual(cfg["host_id"],
                         "910f2f22-c870-4ce2-a8b6-cfbeb4c89050")
        self.assertEqual(cfg["config"]["generation"], 7)
        self.assertEqual(cfg["config"]["hash"], "abc123")
        self.assertEqual(cfg["pairing"]["state"], "off")
        self.assertEqual(len(cfg["listeners"]), 2)
        self.assertEqual(cfg["listeners"][0]["admission"],
                         "peer_credentials")

    def test_server_config_verb(self):
        proc = self.run_bin("rex-act", "server-config")
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"], data)
        self.assertEqual(data["config"]["tailscale"]["state"],
                         "disabled")
        self.assertEqual(data["config"]["whoami"]["account"],
                         "vector")

    def test_ts_enable_payload_mapping(self):
        proc = self.run_bin("rex-act", "ts-enable", "true",
                            "omen-02-rex")
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"], data)
        self.assertEqual(data["tailscale"]["state"], "starting")
        self.assertTrue(data["tailscale"]["allow_tailnet_members"])
        self.assertEqual(
            self.payload_of("server.tailscale.enable"),
            {"allow_tailnet_members": True,
             "hostname": "omen-02-rex"})

        proc = self.run_bin("rex-act", "ts-enable", "false")
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"], data)
        self.assertFalse(data["tailscale"]["allow_tailnet_members"])
        payloads = [json.loads(c[3]) for c in self.calls()
                    if c[2] == "server.tailscale.enable"]
        self.assertEqual(payloads[-1],
                         {"allow_tailnet_members": False})

    def test_ts_disable_payload(self):
        proc = self.run_bin("rex-act", "ts-disable")
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"], data)
        self.assertEqual(data["tailscale"]["state"], "disabled")
        self.assertEqual(
            self.payload_of("server.tailscale.disable"), {})

    def test_ts_login_polls_status_for_the_link(self):
        # The fake's login reply carries NO auth_url; the link
        # only exists in the needs_login server.status. The verb
        # must poll status and return the link it found there.
        proc = self.run_bin(
            "rex-act", "ts-login",
            env_extra={"FAKE_REX_TS": "needs_login",
                       "REX_TS_POLL_SEC": "0.01"})
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"], data)
        self.assertEqual(data["auth_url"],
                         "https://login.tailscale.com/a/fake123")
        self.assertEqual(data["tailscale"]["state"], "needs_login")
        self.assertGreaterEqual(data["status_polls"], 1)
        methods = self.methods_called()
        self.assertLess(methods.index("server.tailscale.login"),
                        methods.index("server.status"))

    def test_ts_login_link_not_landed_yet(self):
        # Default fixture: status never reports a link. The verb
        # polls its bounded count and says so (auth_url null) —
        # it never invents one.
        proc = self.run_bin(
            "rex-act", "ts-login",
            env_extra={"REX_TS_POLL_SEC": "0.01",
                       "REX_TS_POLLS": "2"})
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"], data)
        self.assertIsNone(data["auth_url"])
        self.assertEqual(data["status_polls"], 2)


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
            json.dump({"version": "0.7.3"}, fh)
        proc = self.run_bin(
            "rex-update-check",
            env_extra={"REX_PLUGIN_RAW_URL": "file://" + up})
        data = json.loads(proc.stdout)
        self.assertEqual(data["state"], "available")
        self.assertEqual(data["components"][0]["current"]["version"],
                         "0.7.2")


class TestActSpawn(BridgeCase):
    """The v0.2.0 spawn/inspect verbs and their payload mapping,
    graded against the fake CLI's call log."""

    def payload_of(self, method):
        for call in self.calls():
            if call[2] == method:
                return json.loads(call[3]) if len(call) > 3 else {}
        self.fail("method not called: %s" % method)

    def test_creators_verb(self):
        proc = self.run_bin("rex-act", "creators")
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"])
        names = [c["name"] for c in data["creators"]]
        self.assertEqual(names, ["com.superlogical.terminal",
                                 "com.superlogical.tunnel"])

    def test_spawn_block_label_and_options(self):
        proc = self.run_bin(
            "rex-act", "spawn-block", "session:fake-1",
            "com.superlogical.tunnel.dial", "tun1",
            '{"host": "127.0.0.1", "port": 9}')
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"], data)
        self.assertEqual(data["block_id"], "block:spawned-1")
        self.assertEqual(
            self.payload_of("session.new_block"),
            {"session_id": "session:fake-1",
             "flavor": "com.superlogical.tunnel.dial",
             "label": "tun1",
             "options": {"host": "127.0.0.1", "port": 9}})

    def test_spawn_block_options_without_label(self):
        proc = self.run_bin(
            "rex-act", "spawn-block", "session:fake-1",
            "com.superlogical.tunnel.dial", '{"host": "127.0.0.1"}')
        self.assertTrue(json.loads(proc.stdout)["ok"])
        payload = self.payload_of("session.new_block")
        self.assertNotIn("label", payload)
        self.assertEqual(payload["options"], {"host": "127.0.0.1"})

    def test_spawn_window_and_split_payloads(self):
        proc = self.run_bin(
            "rex-act", "spawn-window", "session:fake-1",
            "com.superlogical.fs.fs", "files2", '{"working_dir": "/tmp"}')
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"], data)
        self.assertEqual(data["window_id"], "window:fake-2")
        payload = self.payload_of("session.new_window")
        self.assertEqual(payload["window_label"], "files2")
        self.assertEqual(payload["layout"]["block"],
                         {"flavor": "com.superlogical.fs.fs",
                          "label": "files2",
                          "options": {"working_dir": "/tmp"}})

        proc = self.run_bin(
            "rex-act", "spawn-split", "session:fake-1",
            "com.superlogical.terminal.shell")
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"], data)
        self.assertEqual(data["block_ids"], ["block:split-1"])
        payload = self.payload_of("session.new_split")
        self.assertEqual(payload["direction"], "horizontal")
        self.assertEqual(payload["side"], "after")
        self.assertEqual(payload["layout"]["block"],
                         {"flavor": "com.superlogical.terminal.shell"})

    def test_place_describe_browse_info_state_ticket(self):
        proc = self.run_bin("rex-act", "place-block", "session:fake-1",
                            "block:fake-tun", "block:fake-term")
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"], data)
        self.assertEqual(data["created_split_id"], "split:2")
        self.assertEqual(
            self.payload_of("session.move_block"),
            {"session_id": "session:fake-1",
             "block_id": "block:fake-tun",
             "anchor_block_id": "block:fake-term",
             "direction": "horizontal", "side": "after"})

        proc = self.run_bin("rex-act", "describe-block",
                            "session:fake-1", "block:fake-fs")
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"])
        self.assertIn("list_dir",
                      data["description"]["api"]["methods"])

        proc = self.run_bin("rex-act", "list-dir", "session:fake-1",
                            "block:fake-term", "/home/vector/docs")
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"], data)
        self.assertEqual(data["listing"]["path"], "/home/vector/docs")
        bm = [c for c in self.calls() if c[2] == "block.method"]
        inner = json.loads(bm[-1][3])
        self.assertEqual(inner["method"], "list_dir")
        self.assertEqual(inner["args"],
                         {"include_files": True,
                          "path": "/home/vector/docs"})

        proc = self.run_bin("rex-act", "tunnel-info",
                            "session:fake-1", "block:fake-tun")
        data = json.loads(proc.stdout)
        self.assertEqual(data["info"]["address"], "127.0.0.1:9999")

        proc = self.run_bin("rex-act", "block-state",
                            "session:fake-1", "block:fake-fs")
        data = json.loads(proc.stdout)
        self.assertEqual(data["state"], {"generation": 0})

        proc = self.run_bin("rex-act", "data-ticket",
                            "session:fake-1", "block:fake-term")
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"], data)
        self.assertEqual(data["ticket"], "ticket:fake")
        self.assertEqual(
            self.payload_of("data.connect"),
            {"session_id": "session:fake-1",
             "block_id": "block:fake-term",
             "data_ref_id": "terminal",
             "subprotocol": "rex.data.terminal.v1"})


# ----------------------------------------------------------------
# A fake Rex server on a unix socket: the real wire protocol
# (rex.control.v1 WebSocket) with canned replies, so the suite
# grades the bridge path end to end — the compiled bin/rex-bridge
# binary included — without a live server.

import base64
import hashlib
import socket
import struct
import threading

WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"


def _ws_accept(key):
    digest = hashlib.sha1((key + WS_GUID).encode()).digest()
    return base64.b64encode(digest).decode()


def _ws_read_frame(conn):
    def readn(n):
        buf = b""
        while len(buf) < n:
            chunk = conn.recv(n - len(buf))
            if not chunk:
                raise ConnectionError("closed")
            buf += chunk
        return buf
    hdr = readn(2)
    opcode = hdr[0] & 0x0F
    masked = hdr[1] & 0x80
    length = hdr[1] & 0x7F
    if length == 126:
        length = struct.unpack(">H", readn(2))[0]
    elif length == 127:
        length = struct.unpack(">Q", readn(8))[0]
    mask = readn(4) if masked else b""
    payload = bytearray(readn(length))
    if masked:
        for i in range(length):
            payload[i] ^= mask[i % 4]
    return opcode, bytes(payload)


def _ws_send_frame(conn, payload):
    data = payload.encode()
    if len(data) < 126:
        hdr = struct.pack("BB", 0x81, len(data))
    elif len(data) < 65536:
        hdr = struct.pack(">BBH", 0x81, 126, len(data))
    else:
        hdr = struct.pack(">BBQ", 0x81, 127, len(data))
    conn.sendall(hdr + data)


class FakeWsServer:
    REPLIES = {
        "server.version": {"rex_version": "1.0.1",
                           "platform": "linux_amd64",
                           "commit": "fd6318a2",
                           "built_at": "2026-12-03", "dirty": False,
                           "api_revision": 31},
        "server.status": {"pid": 4242, "session_count": 1,
                          "api_revision": 31},
        "server.whoami": {"account": "vector",
                          "principal": {"kind": "peer", "uid": 1000}},
        "session.list": {"sessions": [
            {"session_id": "session:fake-1", "label": "fake"}]},
        "session.view": {
            "session_id": "session:fake-1", "label": "fake",
            "active_window_id": "window:fake-1",
            "windows": [{"window_id": "window:fake-1",
                         "label": "main",
                         "focused_block_id": "block:fake-term",
                         "layers": [{"layer_id": "layer:fake-1",
                                     "kind": "tiled",
                                     "blocks": [
                                         {"block_id": "block:fake-term",
                                          "label": "shell",
                                          "creator_name":
                                              "com.superlogical.terminal",
                                          "flavor":
                                              "com.superlogical.terminal.shell"}]}]}]},
        "session.list_blocks": {"blocks": [
            {"block_id": "block:fake-term", "label": "shell",
             "creator_name": "com.superlogical.terminal",
             "flavor": "com.superlogical.terminal.shell",
             "host_id": "local", "placement": "placed",
             "window_id": "window:fake-1"},
            {"block_id": "block:fake-tun", "label": "tun",
             "creator_name": "com.superlogical.tunnel",
             "flavor": "com.superlogical.tunnel.listen",
             "host_id": "local", "placement": "detached"}]},
        "block_creator.list": {"creators": [
            {"name": "com.superlogical.terminal", "title": "Terminal",
             "description": "Shell sessions.",
             "flavors": [{"flavor": "com.superlogical.terminal.shell",
                          "title": "Shell", "description": "A shell.",
                          "options_schema": {
                              "type": "object",
                              "properties": {
                                  "shell": {"type": "string"}}}}],
             "api": {"methods": {"write": {}, "format": {}},
                     "events": {}}}]},
        "session.new_block": {"block_id": "block:spawned-1",
                              "revision": 3},
        "server.tailscale.enable": {"tailscale": {
            "state": "starting", "allow_tailnet_members": True,
            "https": {"state": "pending"}}},
        "server.tailscale.login": {"tailscale": {
            "state": "needs_login",
            "auth_url": "https://login.tailscale.com/a/ws-fake",
            "allow_tailnet_members": True,
            "https": {"state": "pending"}}},
        "server.tailscale.disable": {"tailscale": {
            "state": "disabled", "allow_tailnet_members": True}},
    }

    def __init__(self, sock_path):
        self.sock_path = sock_path
        self.requests = []  # (method, payload) in arrival order
        self._lock = threading.Lock()
        self._listener = socket.socket(socket.AF_UNIX,
                                       socket.SOCK_STREAM)
        self._listener.bind(sock_path)
        self._listener.listen(16)
        self._thread = threading.Thread(target=self._serve,
                                        daemon=True)
        self._thread.start()

    def _serve(self):
        while True:
            try:
                conn, _ = self._listener.accept()
            except OSError:
                return
            threading.Thread(target=self._handle, args=(conn,),
                             daemon=True).start()

    def _handle(self, conn):
        try:
            head = b""
            while b"\r\n\r\n" not in head:
                chunk = conn.recv(4096)
                if not chunk:
                    return
                head += chunk
            key = ""
            for line in head.decode("utf-8", "replace").split("\r\n"):
                if line.lower().startswith("sec-websocket-key:"):
                    key = line.split(":", 1)[1].strip()
            conn.sendall((
                "HTTP/1.1 101 Switching Protocols\r\n"
                "Upgrade: websocket\r\nConnection: Upgrade\r\n"
                "Sec-WebSocket-Accept: %s\r\n"
                "Sec-WebSocket-Protocol: rex.control.v1\r\n\r\n"
                % _ws_accept(key)).encode())
            attached = False
            while True:
                opcode, payload = _ws_read_frame(conn)
                if opcode == 0x8:
                    return
                msg = json.loads(payload.decode())
                if msg.get("type") == "hello":
                    _ws_send_frame(conn, json.dumps({
                        "type": "welcome",
                        "protocol": "rex.control.v1",
                        "limits": {"max_message_bytes": 1048576},
                        "client": {"id": "client:fake-1",
                                   "reconnect_token": "tok"},
                        "api_revision": 31,
                        "api_server_revision": 31}))
                    continue
                if msg.get("type") != "request":
                    continue
                method = msg.get("method")
                args = msg.get("payload") or {}
                with self._lock:
                    self.requests.append((method, args))
                if method == "session.attach":
                    attached = True
                    reply = {"client_id": "client:fake-1",
                             "view": {"session_id":
                                      args.get("session_id"),
                                      "windows": []}}
                elif method == "session.view" and not attached:
                    _ws_send_frame(conn, json.dumps({
                        "type": "response", "id": msg.get("id"),
                        "error": {"code": "conflict",
                                  "message": "stream is not attached",
                                  "status": 409}}))
                    continue
                elif method == "block.method":
                    inner = args.get("method")
                    if inner == "program_status":
                        reply = {"records": []}
                    elif inner == "program_resume_records":
                        reply = {"records": [
                            {"owner": {"pid": 99, "name": "claude"},
                             "program": "claude",
                             "cwd": "/home/vector/proj",
                             "reported_at": "2026-12-07T00:00:00Z",
                             "chosen": True, "trusted": True,
                             "rule": "claude",
                             "command": ["claude", "--api-key",
                                         "sk-FAKESECRET1234567890abcd",
                                         "--resume", "sess-1"],
                             "reported_command": [
                                 "claude", "--api-key",
                                 "sk-FAKESECRET1234567890abcd",
                                 "--resume", "sess-1", "--extra"],
                             "env": [
                                 "AWS_SECRET_ACCESS_KEY=FAKESECRETVALUE",
                                 "CLAUDE_HOME=/home/vector/.claude"]},
                            {"owner": {"pid": 100, "name": "bash"},
                             "program": "mytool",
                             "reported_at": "2026-12-07T00:01:00Z",
                             "untrusted_reason": "no_rule",
                             "command": ["mytool",
                                         "--token=FAKESECRET0987654321abcd"]}]}
                    else:
                        reply = {}
                elif method in self.REPLIES:
                    reply = self.REPLIES[method]
                else:
                    _ws_send_frame(conn, json.dumps({
                        "type": "response", "id": msg.get("id"),
                        "error": {"code": "method_not_found",
                                  "message": "no handler",
                                  "status": 404}}))
                    continue
                _ws_send_frame(conn, json.dumps({
                    "type": "response", "id": msg.get("id"),
                    "seq": 0, "payload": reply}))
        except (ConnectionError, OSError, ValueError):
            return
        finally:
            try:
                conn.close()
            except OSError:
                pass

    def methods(self):
        with self._lock:
            return [m for m, _ in self.requests]

    def payload_of(self, method):
        with self._lock:
            for m, payload in self.requests:
                if m == method:
                    return payload
        return None

    def close(self):
        try:
            self._listener.close()
        except OSError:
            pass


@unittest.skipUnless(os.path.isfile(os.path.join(BIN, "rex-bridge")),
                     "bin/rex-bridge not built (cargo build in "
                     "bridge/, copy to bin/) — socket-path tests skip")
class TestBridgeSocket(BridgeCase):
    def setUp(self):
        super().setUp()
        self.sock = os.path.join(self.tmp.name, "server.sock")
        self.server = FakeWsServer(self.sock)
        self.bridge_env = {"REX_SOCKET": self.sock,
                           "REX_TRANSPORT": "bridge"}

    def tearDown(self):
        self.server.close()
        super().tearDown()

    def test_probe_rides_the_socket(self):
        proc = self.run_bin("rex-probe", env_extra=self.bridge_env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        data = json.loads(proc.stdout)
        self.assertEqual(data["server"]["state"], "up")
        self.assertEqual(data["transport"]["mode"], "bridge")
        self.assertEqual(data["transport"]["fallbacks"], 0)
        # The CLI fake was never invoked: every call rode the
        # socket, and session.view was preceded by an attach.
        self.assertEqual(self.calls(), [])
        methods = self.server.methods()
        self.assertIn("block_creator.list", methods)
        self.assertLess(methods.index("session.attach"),
                        methods.index("session.view"))
        sess = data["sessions"][0]
        self.assertEqual([b["block_id"] for b in sess["detached_blocks"]],
                         ["block:fake-tun"])
        creators = data["creators"]
        self.assertEqual(creators[0]["name"],
                         "com.superlogical.terminal")
        self.assertEqual(creators[0]["flavors"][0]["option_keys"],
                         ["shell"])

    def test_spawn_over_the_socket(self):
        proc = self.run_bin(
            "rex-act", "spawn-block", "session:fake-1",
            "com.superlogical.terminal.shell", "ws-shell",
            env_extra=self.bridge_env)
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"], data)
        self.assertEqual(data["block_id"], "block:spawned-1")
        self.assertEqual(self.calls(), [])
        self.assertEqual(
            self.server.payload_of("session.new_block"),
            {"session_id": "session:fake-1",
             "flavor": "com.superlogical.terminal.shell",
             "label": "ws-shell"})

    def test_ts_verbs_ride_the_socket(self):
        # Enable: hostname + the required member flag, verbatim.
        proc = self.run_bin("rex-act", "ts-enable", "true",
                            "omen-02-rex", env_extra=self.bridge_env)
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"], data)
        self.assertEqual(data["tailscale"]["state"], "starting")
        self.assertEqual(
            self.server.payload_of("server.tailscale.enable"),
            {"allow_tailnet_members": True,
             "hostname": "omen-02-rex"})

        # Login: the fake's reply already carries the link, so
        # the verb must NOT poll server.status for it.
        proc = self.run_bin("rex-act", "ts-login",
                            env_extra=self.bridge_env)
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"], data)
        self.assertEqual(data["auth_url"],
                         "https://login.tailscale.com/a/ws-fake")
        self.assertEqual(data["status_polls"], 0)
        self.assertIsNone(self.server.payload_of("server.status"))

        proc = self.run_bin("rex-act", "ts-disable",
                            env_extra=self.bridge_env)
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"], data)
        self.assertEqual(data["tailscale"]["state"], "disabled")

        # Everything rode the socket; the CLI fake never ran, and
        # no attach was needed (no session_id in any payload).
        self.assertEqual(self.calls(), [])
        self.assertEqual(self.server.methods(),
                         ["server.tailscale.enable",
                          "server.tailscale.login",
                          "server.tailscale.disable"])

    def test_bridge_config_subcommand(self):
        proc = subprocess.run(
            [os.path.join(BIN, "rex-bridge"), "config"],
            capture_output=True, text=True, timeout=30,
            env=dict(self.env, REX_SOCKET=self.sock,
                     REX_NO_AUTOSTART="1"))
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"], data)
        self.assertEqual(data["via"], "socket")
        self.assertEqual(data["config"]["status"]["pid"], 4242)
        self.assertEqual(data["config"]["whoami"]["account"],
                         "vector")
        self.assertEqual(self.server.methods(),
                         ["server.status", "server.whoami"])

    def test_bridge_binary_refuses_server_stop(self):
        proc = subprocess.run(
            [os.path.join(BIN, "rex-bridge"), "call", "server.stop"],
            capture_output=True, text=True, env=self.env, timeout=30)
        data = json.loads(proc.stdout)
        self.assertFalse(data["ok"])
        self.assertIn("refused", data["error"])
        self.assertEqual(self.server.methods(), [])

    def test_probe_resume_rides_the_socket_redacted(self):
        proc = self.run_bin("rex-probe", env_extra=self.bridge_env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertNotIn("FAKESECRET", proc.stdout)
        data = json.loads(proc.stdout)
        self.assertEqual(data["transport"]["mode"], "bridge")
        self.assertEqual(self.calls(), [])
        self.assertEqual(len(data["resume"]), 1)
        entry = data["resume"][0]
        self.assertTrue(entry["has_record"])
        self.assertEqual(entry["chosen"]["program"], "claude")
        self.assertEqual(entry["records"][0]["command"],
                         ["claude", "--api-key", "•••",
                          "--resume", "sess-1"])
        self.assertEqual(data["counts"]["resume_records"], 2)
        self.assertEqual(data["counts"]["resumable_blocks"], 1)

    def test_bridge_resume_subcommand(self):
        proc = subprocess.run(
            [os.path.join(BIN, "rex-bridge"), "resume",
             "session:fake-1", "block:fake-term"],
            capture_output=True, text=True, timeout=30,
            env=dict(self.env, REX_SOCKET=self.sock,
                     REX_NO_AUTOSTART="1"))
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertNotIn("FAKESECRET", proc.stdout)
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"], data)
        self.assertEqual(data["via"], "socket")
        resume = data["resume"]
        self.assertEqual(resume["count"], 2)
        self.assertEqual(resume["chosen_index"], 0)
        self.assertEqual(resume["records"][0]["command"],
                         ["claude", "--api-key", "•••",
                          "--resume", "sess-1"])
        self.assertEqual(resume["records"][0]["env_names"],
                         ["AWS_SECRET_ACCESS_KEY", "CLAUDE_HOME"])
        self.assertNotIn("reported_command", resume["records"][0])
        # Attach preceded the block.method call.
        self.assertEqual(self.server.methods(),
                         ["session.attach", "block.method"])


# ---------------------------------------------------------------
# v0.4.1 (SOM-DOC-11142): the watch — Tailscale restart guard,
# receipts log, server-log masking, standup + mem write.

FAKE_MEM_ADD = r'''#!/usr/bin/env python3
import json, os, sys

log = os.environ.get("FAKE_MEM_LOG")
if log:
    with open(log, "a") as fh:
        fh.write(json.dumps(sys.argv[1:]) + "\n")
marker = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                      "kind-registered")
args = sys.argv[1:]
kind = args[args.index("--kind") + 1] if "--kind" in args else ""
if kind == "standup" and not os.path.exists(marker):
    print(json.dumps({"error": "kind 'standup' is not registered"}))
    sys.exit(1)
print(json.dumps({"id": "mem-fake-1", "kind": kind}))
'''

FAKE_MEM_KIND = r'''#!/usr/bin/env python3
import json, os, sys

log = os.environ.get("FAKE_MEM_LOG")
if log:
    with open(log, "a") as fh:
        fh.write(json.dumps(sys.argv[1:]) + "\n")
if sys.argv[1:2] == ["add"]:
    marker = os.path.join(os.path.dirname(
        os.path.abspath(__file__)), "kind-registered")
    with open(marker, "w") as fh:
        fh.write(sys.argv[2])
    print(json.dumps({"name": sys.argv[2]}))
else:
    print(json.dumps({"kinds": []}))
'''


class DynCase(BridgeCase):
    """The fake server with a mutable identity + Tailscale leg
    (FAKE_REX_DYN), so a test can restart it between probes."""

    def setUp(self):
        super().setUp()
        self.dyn = os.path.join(self.tmp.name, "dyn.json")
        self.set_dyn("inst-1", "running")
        self.env["FAKE_REX_DYN"] = self.dyn

    def set_dyn(self, instance, ts_state):
        with open(self.dyn, "w") as fh:
            json.dump({"instance_id": instance, "pid": 4242,
                       "tailscale_state": ts_state}, fh)

    def dyn_state(self):
        with open(self.dyn) as fh:
            return json.load(fh)["tailscale_state"]

    def probe(self):
        proc = self.run_bin("rex-probe")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        return json.loads(proc.stdout)

    def state_file(self, name):
        path = os.path.join(self.env["XDG_STATE_HOME"],
                            "omarchy", "rex", name)
        if not os.path.isfile(path):
            return None
        with open(path) as fh:
            return fh.read()

    def receipts(self):
        raw = self.state_file("receipts.jsonl") or ""
        return [json.loads(ln) for ln in raw.splitlines()
                if ln.strip()]

    def kinds(self):
        return [e["kind"] for e in self.receipts()]


class TestTsGuard(DynCase):
    def test_restores_leg_lost_in_restart(self):
        first = self.probe()
        self.assertIsNone(first["standup"])
        self.assertIsNone(first["ts_guard"]["last_check"])
        self.set_dyn("inst-2", "disabled")
        out = self.probe()
        self.assertEqual(out["ts_guard"]["last_check"]["outcome"],
                         "restored")
        self.assertEqual(self.dyn_state(), "running")
        self.assertIn("server.tailscale.enable",
                      self.methods_called())
        standup = out["standup"]
        self.assertIsNotNone(standup)
        self.assertEqual(standup["schema"], 1)
        self.assertEqual(standup["plugin"]["version"], "0.7.2")
        self.assertEqual(standup["restart"]["from_instance"],
                         "inst-1")
        self.assertEqual(standup["restart"]["to_instance"],
                         "inst-2")
        self.assertEqual(standup["prior"]["tailscale_state"],
                         "running")
        self.assertEqual(standup["sessions_restored"], 1)
        self.assertEqual(
            standup["tailscale_check"]["outcome"], "restored")
        self.assertEqual(
            standup["tailscale_check"]["state_after"], "running")
        # No mem in the test env: the statement says so, plainly.
        self.assertFalse(standup["mem"]["written"])
        self.assertIn("imbuuid-mem", standup["mem"]["error"])
        for kind in ("restart", "ts-check", "standup", "mem"):
            self.assertIn(kind, self.kinds())

    def test_holds_deliberate_disable(self):
        self.probe()
        proc = self.run_bin("rex-act", "ts-disable")
        self.assertTrue(json.loads(proc.stdout)["ok"])
        guard = json.loads(self.state_file("guard-state.json"))
        self.assertEqual(guard["last_act"]["verb"], "disable")
        self.assertEqual(guard["last_act"]["via"], "panel")
        before = len(self.methods_called())
        self.set_dyn("inst-2", "disabled")
        out = self.probe()
        self.assertEqual(out["ts_guard"]["last_check"]["outcome"],
                         "held-deliberate")
        self.assertEqual(self.dyn_state(), "disabled")
        new_calls = self.methods_called()[before:]
        self.assertNotIn("server.tailscale.enable", new_calls)
        self.assertEqual(
            out["standup"]["tailscale_check"]["outcome"],
            "held-deliberate")

    def test_not_needed_when_leg_survives(self):
        self.probe()
        before = len(self.methods_called())
        self.set_dyn("inst-2", "running")
        out = self.probe()
        self.assertEqual(out["ts_guard"]["last_check"]["outcome"],
                         "not-needed")
        self.assertNotIn("server.tailscale.enable",
                         self.methods_called()[before:])

    def test_no_restart_no_check(self):
        self.probe()
        out = self.probe()
        self.assertIsNone(out["ts_guard"]["last_check"])
        self.assertIsNone(out["standup"])
        self.assertNotIn("restart", self.kinds())


class TestReceipts(DynCase):
    def test_act_receipts_are_structural_and_redacted(self):
        secret = "sk-FAKESECRET1234567890abcd"
        proc = self.run_bin("rex-act", "write", "session:fake-1",
                            "block:fake-term",
                            "echo " + secret + "\n")
        self.assertTrue(json.loads(proc.stdout)["ok"])
        raw = self.state_file("receipts.jsonl")
        self.assertNotIn(secret, raw)
        self.assertNotIn("FAKESECRET", raw)
        acts = [e for e in self.receipts() if e["kind"] == "act"]
        write = [e for e in acts if e["verb"] == "write"]
        self.assertEqual(len(write), 1)
        self.assertEqual(write[0]["op"], "write")
        self.assertTrue(write[0]["ok"])
        self.assertEqual(write[0]["detail"]["bytes"],
                         len(("echo " + secret + "\n").encode()))
        self.assertNotIn("echo", json.dumps(write[0]["detail"]))

    def test_receipts_verb_reads_the_log(self):
        self.run_bin("rex-act", "ts-enable", "true")
        proc = self.run_bin("rex-act", "receipts")
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"])
        verbs = [e.get("verb") for e in data["entries"]
                 if e["kind"] == "act"]
        self.assertIn("ts-enable", verbs)

    def test_resume_verdict_receipts_change_only(self):
        self.probe()
        verdicts = [e for e in self.receipts()
                    if e["kind"] == "resume-verdict"]
        self.assertEqual(len(verdicts), 1)
        self.assertEqual(verdicts[0]["change"], "observed")
        self.assertEqual(verdicts[0]["program"], "claude")
        self.assertTrue(verdicts[0]["trusted"])
        raw = self.state_file("receipts.jsonl")
        self.assertNotIn("FAKESECRET", raw)
        self.probe()
        verdicts = [e for e in self.receipts()
                    if e["kind"] == "resume-verdict"]
        self.assertEqual(len(verdicts), 1)


class TestServerLog(DynCase):
    def test_server_log_tail_is_masked(self):
        logpath = os.path.join(self.tmp.name, "server.log")
        with open(logpath, "w") as fh:
            fh.write("2026/12/07 10:00:00 INFO boot marker-line\n")
            fh.write("run --api-key sk-FAKESECRET1234567890abcd"
                     " --mode fast\n")
            fh.write("env AWS_SECRET_ACCESS_KEY=FAKESECRETVALUE"
                     " set\n")
            fh.write("bare token FAKESECRET0987654321abcdwxyz"
                     " seen\n")
        proc = self.run_bin(
            "rex-act", "server-log",
            env_extra={"REX_SERVER_LOG": logpath})
        data = json.loads(proc.stdout)
        self.assertTrue(data["ok"])
        self.assertEqual(data["source"], logpath)
        joined = "\n".join(data["lines"])
        self.assertIn("marker-line", joined)
        self.assertNotIn("FAKESECRET", joined)
        self.assertIn("•••", joined)
        self.assertIn("AWS_SECRET_ACCESS_KEY=•••", joined)


class TestStandupMem(DynCase):
    def setUp(self):
        super().setUp()
        membin = os.path.join(self.tmp.name, "membin")
        os.makedirs(membin)
        for name, body in (("mem-add", FAKE_MEM_ADD),
                           ("mem-kind", FAKE_MEM_KIND)):
            path = os.path.join(membin, name)
            with open(path, "w") as fh:
                fh.write(body)
            os.chmod(path, 0o755)
        self.memlog = os.path.join(self.tmp.name, "mem.jsonl")
        self.env["REX_MEM_ADD"] = os.path.join(membin, "mem-add")
        self.env["REX_MEM_KIND"] = os.path.join(membin, "mem-kind")
        self.env["FAKE_MEM_LOG"] = self.memlog

    def mem_calls(self):
        if not os.path.isfile(self.memlog):
            return []
        with open(self.memlog) as fh:
            return [json.loads(ln) for ln in fh if ln.strip()]

    def test_standup_written_via_mem_verbs(self):
        self.probe()
        self.set_dyn("inst-2", "disabled")
        out = self.probe()
        standup = out["standup"]
        self.assertTrue(standup["mem"]["written"])
        self.assertEqual(standup["mem"]["id"], "mem-fake-1")
        calls = self.mem_calls()
        # The kind was registered through mem's own verb, once,
        # after the first add was refused for it.
        kind_adds = [c for c in calls if c[:2] == ["add", "standup"]]
        self.assertEqual(len(kind_adds), 1)
        adds = [c for c in calls if "--kind" in c]
        self.assertEqual(len(adds), 2)
        final = adds[-1]
        self.assertEqual(final[final.index("--kind") + 1],
                         "standup")
        self.assertEqual(final[final.index("--source") + 1],
                         "somacomarchy.rex")
        body = json.loads(final[final.index("--body") + 1])
        self.assertEqual(body["schema"], 1)
        self.assertEqual(body["tailscale_check"]["outcome"],
                         "restored")
        self.assertNotIn("mem", body)
        mem_receipts = [e for e in self.receipts()
                        if e["kind"] == "mem"]
        self.assertEqual(len(mem_receipts), 1)
        self.assertTrue(mem_receipts[0]["written"])
        self.assertEqual(mem_receipts[0]["id"], "mem-fake-1")


if __name__ == "__main__":
    unittest.main()
