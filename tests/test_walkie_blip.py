# Ghost Catalog: SOM-DOC-11177 | somacomarchy.rex | SoMaCoSF
"""Tests for the walkie Blip bridge (SOM-DOC-11177).

Two layers:
  - the ported Blip discipline in bin/walkie_blip.py (gate parse,
    strict URL check, target-args validation, failure labels —
    nixfred/blip, MIT, Fred Nix), table-tested;
  - the bridge verbs in bin/rex-walkie, exercised end-to-end as
    subprocesses against the protocol stand-in in
    tests/blip-standin/ (fake imsg-facetime / imsg-send /
    chromium). The stand-in is not a Mac and not FaceTime: these
    tests prove protocol shape — invite, approval, refusal,
    teardown, receipts — never a live call.
"""

import hashlib
import json
import os
import stat
import subprocess
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
BIN = os.path.join(HERE, "..", "bin")
STANDIN = os.path.join(HERE, "blip-standin")
sys.path.insert(0, os.path.abspath(BIN))

import walkie_blip as wb  # noqa: E402

FAKE_CORE = """#!/usr/bin/env python3
import json, sys
args = sys.argv[1:]
if "status" in args:
    print(json.dumps({"ok": True, "verb": "status", "seat": "seat-a",
                      "pin": "%s", "endpoint": "127.0.0.1:18799",
                      "registry_len": 0, "peers": []}))
    sys.exit(0)
print(json.dumps({"ok": False, "error": "unstubbed"}))
""" % ("aa" * 48)

TARGET = "+15551234567"  # Blip's own documentation placeholder


class BlipDisciplineTests(unittest.TestCase):
    def test_gate_parse_matches_blip_shim(self):
        self.assertTrue(wb.facetime_on("facetime=on"))
        self.assertTrue(wb.facetime_on("facetime = yes"))
        self.assertTrue(wb.facetime_on('facetime="true"'))
        self.assertTrue(wb.facetime_on("facetime='1'"))
        self.assertTrue(wb.facetime_on("# facetime=off\nfacetime=on"))
        self.assertFalse(wb.facetime_on("facetime=off"))
        self.assertFalse(wb.facetime_on("facetime=on\nfacetime=off"))
        self.assertFalse(wb.facetime_on("tapbacks=on"))
        self.assertFalse(wb.facetime_on(""))
        self.assertFalse(wb.facetime_on(None))

    def test_url_validation_is_strict(self):
        good = "https://facetime.apple.com/join#AbC-123_x.y%z"
        self.assertTrue(wb.is_facetime_url(good))
        self.assertFalse(wb.is_facetime_url(
            "http://facetime.apple.com/join#abc"))
        self.assertFalse(wb.is_facetime_url(
            "https://example.com/join#abc"))
        self.assertFalse(wb.is_facetime_url(
            "https://facetime.apple.com/join#has space"))
        self.assertFalse(wb.is_facetime_url(
            "https://facetime.apple.com/join#"))
        self.assertFalse(wb.is_facetime_url(
            "https://facetime.apple.com/join#" + "a" * 600))
        self.assertFalse(wb.is_facetime_url(""))
        self.assertFalse(wb.is_facetime_url(None))

    def test_target_args_validation(self):
        self.assertEqual(wb.validate_target_args(["--to", TARGET]),
                         ["--to", TARGET])
        self.assertEqual(
            wb.validate_target_args(
                ["--chat-id", "42", "--service", "iMessage"]),
            ["--chat-id", "42", "--service", "iMessage"])
        for bad in ([], ["--to"], ["--cc", TARGET],
                    ["--to", ""], ["--to", "a\nb"],
                    ["--to", TARGET, "--service"],
                    ["--to", TARGET, "--service", "Pigeon"]):
            with self.assertRaises(wb.BridgeError) as cm:
                wb.validate_target_args(list(bad))
            self.assertEqual(cm.exception.code, 64)

    def test_failure_labels(self):
        self.assertEqual(wb.failure_label(255, ""),
                         "facetime: Mac unreachable")
        self.assertEqual(wb.failure_label(69, "noise"),
                         "facetime: Mac unreachable")
        self.assertEqual(
            wb.failure_label(69, "imsg-facetime: screen locked"),
            "facetime: screen locked")
        self.assertEqual(wb.failure_label(75, ""),
                         "facetime: imsg-facetime exit 75")

    def test_browser_args(self):
        url = "https://facetime.apple.com/join#AbC123"
        args = wb.browser_args("chromium", url, "/tmp/prof")
        self.assertEqual(args[0], "--app=" + url)
        self.assertIn("--class=blip-facetime", args)
        self.assertEqual(wb.browser_args(
            "chromium", "https://example.com/", "/tmp/prof"), [])


class BridgeVerbTests(unittest.TestCase):
    def setUp(self):
        self.td = tempfile.TemporaryDirectory()
        self.root = self.td.name
        self.state = os.path.join(self.root, "state")
        self.spool = os.path.join(self.root, "spool")
        os.makedirs(self.spool)
        self.conf = os.path.join(self.root, "bridge.conf")
        self.old_env = dict(os.environ)
        fake = os.path.join(self.root, "fake-core")
        with open(fake, "w") as fh:
            fh.write(FAKE_CORE)
        os.chmod(fake, os.stat(fake).st_mode | stat.S_IEXEC)
        os.environ.update({
            "XDG_STATE_HOME": self.state,
            "WALKIE_CORE_BIN": fake,
            "BLIP_STANDIN_SPOOL": self.spool,
            "PATH": STANDIN + os.pathsep + os.environ["PATH"],
        })

    def tearDown(self):
        os.environ.clear()
        os.environ.update(self.old_env)
        self.td.cleanup()

    # -- helpers ---------------------------------------------------

    def run_verb(self, args, stdin_text=None, env_extra=None,
                 timeout=30):
        env = dict(os.environ)
        if env_extra:
            env.update(env_extra)
        proc = subprocess.run(
            [sys.executable, os.path.join(BIN, "rex-walkie")] + args,
            input=stdin_text, capture_output=True, text=True,
            env=env, timeout=timeout)
        return proc

    def write_conf(self, text):
        with open(self.conf, "w") as fh:
            fh.write(text)

    def configure(self, gate="facetime=on\n"):
        self.write_conf(gate)
        proc = self.run_verb(["bridge", "configure",
                              "--bin-dir", STANDIN, "--chat", "self",
                              "--bridge-conf", self.conf])
        self.assertEqual(proc.returncode, 0, proc.stderr)
        return proc

    def receipts(self):
        path = os.path.join(self.state, "omarchy", "rex",
                            "receipts.jsonl")
        if not os.path.exists(path):
            return []
        with open(path) as fh:
            return [json.loads(ln) for ln in fh if ln.strip()]

    def receipt_kinds(self):
        return [r["kind"] for r in self.receipts()]

    def stream_blocks(self):
        path = os.path.join(self.state, "omarchy", "rex", "streams",
                            "walkie", "raw.jsonl")
        if not os.path.exists(path):
            return []
        with open(path) as fh:
            return [json.loads(ln)["block"] for ln in fh if ln.strip()]

    # -- configuration ----------------------------------------------

    def test_configure_writes_0600_and_status_reports_gate(self):
        self.configure()
        path = os.path.join(self.state, "omarchy", "rex",
                            "walkie-seat", "bridge.json")
        self.assertEqual(stat.S_IMODE(os.stat(path).st_mode), 0o600)
        proc = self.run_verb(["bridge", "status"])
        obj = json.loads(proc.stdout.strip().splitlines()[-1])
        self.assertTrue(obj["configured"])
        self.assertEqual(obj["gate"], "on")
        self.assertIn("walkie-bridge-configure", self.receipt_kinds())

    def test_configure_refuses_missing_tools(self):
        empty = os.path.join(self.root, "empty-bin")
        os.makedirs(empty)
        proc = self.run_verb(["bridge", "configure", "--bin-dir",
                              empty, "--chat", "self"])
        self.assertEqual(proc.returncode, 2)

    # -- refusals -----------------------------------------------------

    def test_no_gateway_refuses_uniformly(self):
        proc = self.run_verb(["bridge", "invite", "--to", TARGET],
                             stdin_text="")
        self.assertEqual(proc.returncode, 3)
        obj = json.loads(proc.stdout.strip().splitlines()[-1])
        self.assertEqual(obj, {"bridge": "refused",
                               "error": "Refused"})
        refused = [r for r in self.receipts()
                   if r["kind"] == "walkie-bridge-refused"]
        self.assertEqual(refused[-1]["reason"], "no-gateway")

    def test_gate_off_refuses_before_any_tool_runs(self):
        self.configure(gate="facetime=off\n")
        proc = self.run_verb(["bridge", "invite", "--to", TARGET],
                             stdin_text="")
        self.assertEqual(proc.returncode, 78)
        self.assertIn("facetime=on", proc.stderr)
        refused = [r for r in self.receipts()
                   if r["kind"] == "walkie-bridge-refused"]
        self.assertEqual(refused[-1]["reason"], "gate-off")
        # nothing reached the gateway: no send, no host request
        self.assertFalse(os.path.exists(
            os.path.join(self.spool, "send.jsonl")))
        self.assertFalse(os.path.exists(
            os.path.join(self.spool, "host-request.json")))

    def test_bad_target_refused_64(self):
        self.configure()
        proc = self.run_verb(["bridge", "invite", "--to", TARGET,
                              "--service", "Pigeon"], stdin_text="")
        self.assertEqual(proc.returncode, 64)

    # -- the full escalation, against the stand-in --------------------

    def test_invite_round_trip(self):
        self.configure()
        env = dict(os.environ)
        proc = subprocess.Popen(
            [sys.executable, os.path.join(BIN, "rex-walkie"),
             "bridge", "invite", "--to", TARGET,
             "--service", "iMessage"],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=subprocess.PIPE, text=True, env=env)
        lines = []
        deadline = time.time() + 25
        try:
            while time.time() < deadline:
                line = proc.stdout.readline()
                if not line:
                    break
                lines.append(json.loads(line))
                if lines[-1].get("event") == "approved":
                    break
            self.assertTrue(
                any(ln.get("event") == "approved" for ln in lines),
                f"no approval event in {lines}")
            proc.stdin.write("leave\n")
            proc.stdin.flush()
            rest = proc.stdout.read()
            code = proc.wait(timeout=15)
        finally:
            if proc.poll() is None:
                proc.kill()
        self.assertEqual(code, 0, proc.stderr.read())
        events = [ln.get("event") for ln in lines]
        self.assertEqual(events[:4], ["creating", "sending",
                                      "opening", "hosting"])
        tail = [json.loads(ln) for ln in rest.strip().split("\n") if ln]
        summary = tail[-1]
        self.assertTrue(summary["ok"])
        self.assertEqual(summary["approved"], 1)
        self.assertEqual(summary["ended_by"], "leave")
        # receipts: invite, approved, close — metadata only
        kinds = self.receipt_kinds()
        for kind in ("walkie-bridge-invite", "walkie-bridge-approved",
                     "walkie-bridge-close"):
            self.assertIn(kind, kinds)
        blob = json.dumps(self.receipts())
        self.assertNotIn(TARGET, blob)
        self.assertNotIn("facetime.apple.com", blob)
        # stream blocks mirror the call grammar
        types = [b["type"] for b in self.stream_blocks()]
        self.assertEqual(types, ["bridge.open", "bridge.close"])
        # the URL sent is the URL hosted is the URL opened
        with open(os.path.join(self.spool, "host-request.json")) as fh:
            req = json.loads(fh.read().strip().splitlines()[-1])
        url = req["url"]
        self.assertEqual(req["approveLimit"], 1)
        self.assertEqual(req["approveSeconds"], 90)
        digest = hashlib.sha256(url.encode()).hexdigest()
        with open(os.path.join(self.spool, "send.jsonl")) as fh:
            sent = json.loads(fh.read().strip().splitlines()[-1])
        self.assertEqual(sent["text_sha256"], digest)
        self.assertIn("--text-stdin", sent["argv"])
        self.assertNotIn(url, " ".join(sent["argv"]))
        with open(os.path.join(self.spool, "browser.jsonl")) as fh:
            browser = json.loads(fh.read().strip().splitlines()[-1])
        self.assertIn("--app=" + url, browser["argv"])
        self.assertIn("--class=blip-facetime", browser["argv"])

    def test_invite_host_refusal(self):
        self.configure()
        proc = self.run_verb(
            ["bridge", "invite", "--to", TARGET], stdin_text="",
            env_extra={"BLIP_STANDIN_HOST_MODE": "refuse"})
        self.assertEqual(proc.returncode, 69)
        kinds = self.receipt_kinds()
        self.assertIn("walkie-bridge-error", kinds)
        self.assertNotIn("walkie-bridge-approved", kinds)

    def test_invite_bad_url_from_create(self):
        self.configure()
        proc = self.run_verb(
            ["bridge", "invite", "--to", TARGET], stdin_text="",
            env_extra={"BLIP_STANDIN_BAD_URL": "1"})
        self.assertEqual(proc.returncode, 75)
        errors = [r for r in self.receipts()
                  if r["kind"] == "walkie-bridge-error"]
        self.assertEqual(errors[-1]["reason"], "bad-url")
        # the bad link was never sent anywhere
        self.assertFalse(os.path.exists(
            os.path.join(self.spool, "send.jsonl")))

    # -- join ------------------------------------------------------------

    def test_join_valid_and_invalid(self):
        self.configure()
        url = "https://facetime.apple.com/join#AbC123"
        proc = self.run_verb(["bridge", "join"], stdin_text=url + "\n")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        obj = json.loads(proc.stdout.strip().splitlines()[-1])
        self.assertEqual(obj["window"], "opened")
        proc = self.run_verb(["bridge", "join"],
                             stdin_text="https://example.com/x\n")
        self.assertEqual(proc.returncode, 64)
        refused = [r for r in self.receipts()
                   if r["kind"] == "walkie-bridge-refused"]
        self.assertEqual(refused[-1]["reason"], "bad-url")
        # the URL itself is never receipted, only its hash
        self.assertNotIn("AbC123", json.dumps(self.receipts()))


if __name__ == "__main__":
    unittest.main()
