# Ghost Catalog: SOM-DOC-11170 | somacomarchy.rex | SoMaCoSF
"""Tests for bin/rex-walkie (SOM-DOC-11170).

The verb's own logic only: presence merging over a stubbed
walkie-core, stream counting over a fixture log, PCM frame math,
and the inbox listing. The crypto composition itself is proven
by the walkie-core loopback exercise (BUILD-NOTE-11170), not by
these tests — they never touch pqbind or pqstream.
"""

import importlib.util
import json
import os
import stat
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
BIN = os.path.join(HERE, "..", "bin")

PIN_A = "aa" * 48
PIN_B = "bb" * 48

FAKE_CORE = """#!/usr/bin/env python3
import json, sys
args = sys.argv[1:]
if "ping" in args:
    addr = args[args.index("--addr") + 1] if "--addr" in args else ""
    if addr.endswith(":18800"):
        print(json.dumps({"reachable": True, "seat": "seat-b",
                          "pin": "%s", "addr": addr}))
    else:
        print(json.dumps({"reachable": False, "addr": addr,
                          "error": "refused"}))
    sys.exit(0)
if "status" in args:
    print(json.dumps({"ok": True, "verb": "status", "seat": "seat-a",
        "pin": "%s", "endpoint": "127.0.0.1:18799",
        "registry_len": 2,
        "peers": [
            {"seat_id": "seat-b", "pin": "%s",
             "endpoint": "127.0.0.1:18800"},
            {"seat_id": "seat-c", "pin": "%s",
             "endpoint": "127.0.0.1:18801"}]}))
    sys.exit(0)
print(json.dumps({"ok": False, "error": "unstubbed"}))
""" % (PIN_B, PIN_A, PIN_B, "cc" * 48)


def load_verb():
    from importlib.machinery import SourceFileLoader
    loader = SourceFileLoader("rex_walkie", os.path.join(BIN, "rex-walkie"))
    spec = importlib.util.spec_from_loader("rex_walkie", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


class WalkieVerbTests(unittest.TestCase):
    def setUp(self):
        self.td = tempfile.TemporaryDirectory()
        self.root = self.td.name
        self.state = os.path.join(self.root, "state")
        os.makedirs(os.path.join(self.state, "omarchy", "rex",
                                 "streams", "walkie"))
        self.old_env = dict(os.environ)
        os.environ["XDG_STATE_HOME"] = self.state
        fake = os.path.join(self.root, "fake-core")
        with open(fake, "w") as fh:
            fh.write(FAKE_CORE)
        os.chmod(fake, os.stat(fake).st_mode | stat.S_IEXEC)
        os.environ["WALKIE_CORE_BIN"] = fake
        self.verb = load_verb()

    def tearDown(self):
        os.environ.clear()
        os.environ.update(self.old_env)
        self.td.cleanup()

    def capture(self, fn, *args):
        import io
        from contextlib import redirect_stdout
        buf = io.StringIO()
        with redirect_stdout(buf):
            code = fn(*args)
        return code, json.loads(buf.getvalue().strip().splitlines()[-1])

    def test_frame_math(self):
        self.assertEqual(self.verb.pcm_frames(0), 0)
        self.assertEqual(self.verb.pcm_frames(1), 1)
        self.assertEqual(self.verb.pcm_frames(3200), 1)
        self.assertEqual(self.verb.pcm_frames(3201), 2)
        self.assertEqual(self.verb.pcm_frames(87840), 28)

    def test_presence_merges_ping_and_pin(self):
        code, obj = self.capture(self.verb.cmd_presence)
        self.assertEqual(code, 0)
        seats = {s["seat_id"]: s for s in obj["seats"]}
        self.assertTrue(seats["seat-b"]["reachable"])
        self.assertTrue(seats["seat-b"]["pin_match"])
        self.assertFalse(seats["seat-c"]["reachable"])
        self.assertFalse(seats["seat-c"]["pin_match"])
        # the presence act is receipted, metadata only
        receipts = self.verb.sc.read_jsonl(self.verb.sc.receipts_path())
        kinds = [r["kind"] for r in receipts]
        self.assertIn("walkie-presence", kinds)

    def test_status_counts_stream_blocks(self):
        raw = os.path.join(self.state, "omarchy", "rex", "streams",
                           "walkie", "raw.jsonl")
        blocks = ([{"type": "call.open"}] +
                  [{"type": "walkie.frame"}] * 53 +
                  [{"type": "call.close"}])
        with open(raw, "w") as fh:
            for i, b in enumerate(blocks):
                fh.write(json.dumps({
                    "v": "rex.control.v1", "kind": "stream.block",
                    "stream": "walkie", "seq": i + 1,
                    "ts": "2026-12-08T00:00:00Z", "block": b}) + "\n")
        code, obj = self.capture(self.verb.cmd_status)
        self.assertEqual(code, 0)
        self.assertEqual(obj["stream"]["blocks"], 55)
        self.assertEqual(obj["stream"]["by_type"]["walkie.frame"], 53)
        self.assertEqual(obj["stream"]["by_type"]["call.open"], 1)
        self.assertEqual(obj["stream"]["by_type"]["call.close"], 1)

    def test_inbox_lists_bursts_with_durations(self):
        sd = self.verb.seat_dir()
        os.makedirs(os.path.join(sd, "inbox"), exist_ok=True)
        with open(os.path.join(sd, "inbox", "c1-burst1.pcm"), "wb") as fh:
            fh.write(b"\0" * 64000)
        code, obj = self.capture(self.verb.cmd_inbox)
        self.assertEqual(code, 0)
        self.assertEqual(obj["count"], 1)
        self.assertEqual(obj["bursts"][0]["frames"], 20)
        self.assertEqual(obj["bursts"][0]["seconds"], 2.0)

    def test_receipts_filters_walkie_kinds(self):
        self.verb.sc.log_receipt("walkie-bind", {"result": "ok"})
        self.verb.sc.log_receipt("stream-sync", {"received": 3})
        self.verb.sc.log_receipt("walkie-call-close", {"verify": "ok"})
        code, obj = self.capture(self.verb.cmd_receipts, 50)
        self.assertEqual(code, 0)
        self.assertEqual(obj["count"], 2)
        self.assertTrue(all(
            e["kind"].startswith("walkie-") for e in obj["entries"]))


if __name__ == "__main__":
    unittest.main()
