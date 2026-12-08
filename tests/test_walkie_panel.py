# Ghost Catalog: SOM-DOC-11179 | somacomarchy.rex | SoMaCoSF
"""Exercise for the panel's Walkie seat data layer (SOM-DOC-11179).

Drives bin/rex-act's walkie verbs against the REAL bin/rex-walkie,
the REAL walkie-core, and the SOM-DOC-11177 Blip stand-in (tests/
blip-standin — NOT Blip, NOT a Mac, NOT FaceTime: it implements
the bridge tools' documented shapes and sends nothing).

Two fixture seats in scratch state homes: panel-a (the panel's
seat, driven through rex-act) and panel-b (a serving peer, driven
through rex-walkie directly, the way a second machine would be).
The state machine under test is the panel's: read -> voice call
-> video refused (no gateway) -> video refused (gate off) ->
video live (gate on, stand-in) -> leave -> receipts agree with
the verb's own receipts, entry for entry.

The dictate leg uses a stub conversation-dictate on PATH: the
engine is SOM-DOC-11169's proven lane; here the stub proves the
panel path carries a transcript from the call reply to the seat.
"""

import json
import os
import subprocess
import sys
import tempfile
import time
import unittest
import wave

HERE = os.path.dirname(os.path.abspath(__file__))
BIN = os.path.join(HERE, "..", "bin")
STANDIN = os.path.join(HERE, "blip-standin")
CORE = os.path.join(HERE, "..", "walkie", "target", "release",
                    "walkie-core")

ADDR_A = "127.0.0.1:18911"
ADDR_B = "127.0.0.1:18912"
TARGET = "+15551234567"


def run(argv, env, timeout=60, stdin=None):
    proc = subprocess.run(argv, env=env, capture_output=True,
                          text=True, timeout=timeout, input=stdin)
    obj = None
    text = (proc.stdout or "").strip()
    if text:
        try:
            obj = json.loads(text.splitlines()[-1])
        except Exception:
            obj = None
    return proc.returncode, obj, proc.stderr or ""


def make_wav(path):
    """Half a second of 440 Hz at the walkie's own format."""
    import math
    import struct
    frames = b"".join(
        struct.pack("<h", int(6000 * math.sin(2 * math.pi * 440 * i / 16000)))
        for i in range(8000))
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(16000)
        w.writeframes(frames)


@unittest.skipUnless(os.path.isfile(CORE),
                     "walkie-core not built (cargo build in walkie/)")
class WalkiePanelExercise(unittest.TestCase):

    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.mkdtemp(prefix="walkie-panel-")
        cls.state_a = os.path.join(cls.tmp, "stateA")
        cls.state_b = os.path.join(cls.tmp, "stateB")
        base = dict(os.environ)
        cls.env_a = dict(base, XDG_STATE_HOME=cls.state_a,
                         HOME=cls.tmp)
        cls.env_b = dict(base, XDG_STATE_HOME=cls.state_b,
                         HOME=cls.tmp)
        cls.walkie = os.path.join(BIN, "rex-walkie")
        cls.act = os.path.join(BIN, "rex-act")
        for env, seat, addr in ((cls.env_a, "panel-a", ADDR_A),
                                (cls.env_b, "panel-b", ADDR_B)):
            code, obj, err = run([cls.walkie, "init", "--seat-id", seat,
                                  "--endpoint", addr], env)
            assert obj and obj.get("ok"), (seat, obj, err)
        # Card exchange, both directions (out of band, as designed).
        for src_env, dst_env, name in (
                (cls.env_a, cls.env_b, "cardA.json"),
                (cls.env_b, cls.env_a, "cardB.json")):
            code, card, err = run([cls.walkie, "card"], src_env)
            assert card, (name, err)
            path = os.path.join(cls.tmp, name)
            with open(path, "w") as fh:
                json.dump(card, fh)
            code, obj, err = run([cls.walkie, "enroll", path], dst_env)
            assert obj and obj.get("ok"), (name, obj, err)
        cls.wav = os.path.join(cls.tmp, "burst.wav")
        make_wav(cls.wav)
        cls.serve_b()

    @classmethod
    def serve_b(cls):
        # The core's serve defaults its listen to 0.0.0.0:8799;
        # the seat's card endpoint is the address peers dial, so
        # the listen rides it explicitly (the 11170 pattern).
        run([cls.walkie, "stop"], cls.env_b)
        code, obj, err = run([cls.walkie, "serve", "--send", cls.wav,
                              "--listen", ADDR_B], cls.env_b)
        assert obj and obj.get("ok"), (obj, err)
        # Wait until panel-a's presence sees panel-b answering.
        deadline = time.time() + 20
        while time.time() < deadline:
            code, obj, err = run([cls.walkie, "presence"], cls.env_a)
            seats = (obj or {}).get("seats") or []
            if seats and seats[0].get("reachable"):
                return
            time.sleep(0.5)
        raise AssertionError("panel-b never became reachable")

    @classmethod
    def tearDownClass(cls):
        for env in (cls.env_a, cls.env_b):
            run([cls.act, "walkie-video-leave"], env)
            run([cls.walkie, "stop"], env)

    # -- helpers ---------------------------------------------------

    def read(self, env=None):
        code, obj, err = run([self.act, "walkie-read"], env or self.env_a)
        self.assertIsNotNone(obj, err)
        self.assertTrue(obj.get("ok"), obj)
        return obj["walkie"]

    def poll_read(self, pred, timeout=20):
        deadline = time.time() + timeout
        last = None
        while time.time() < deadline:
            last = self.read()
            if pred(last):
                return last
            time.sleep(0.5)
        self.fail("condition not met in %ss; last read: %s"
                  % (timeout, json.dumps(last)[:600]))

    def kinds(self, walkie):
        return [e.get("kind") for e in walkie.get("receipts") or []]

    # -- the state machine ------------------------------------------

    def test_01_read_model(self):
        w = self.read()
        self.assertTrue(w["available"])
        self.assertEqual(w["seat"]["seat"], "panel-a")
        self.assertFalse(w["serving"])
        self.assertEqual(len(w["peers"]), 1)
        peer = w["peers"][0]
        self.assertEqual(peer["seat_id"], "panel-b")
        self.assertTrue(peer["reachable"])
        self.assertTrue(peer["pin_match"])
        # The surface never carries a full pin.
        self.assertTrue(peer["pin"].endswith("…"))
        self.assertEqual(len(peer["pin"]), 17)
        self.assertFalse(w["bridge"]["configured"])
        self.assertEqual(w["bridge"]["gate"], "unconfigured")
        self.assertIsNone(w["video"]["session"])
        self.assertIn("walkie-enroll", self.kinds(w))
        self.assertIn("walkie-presence", self.kinds(w))

    def test_02_voice_call_caption_seam(self):
        # No dictate anywhere: HOME is the fixture (no fleet
        # install) and PATH carries no conversation-dictate, so
        # the caption leg answers with its honest error entry.
        env = dict(self.env_a)
        env["PATH"] = os.pathsep.join(
            p for p in env["PATH"].split(os.pathsep)
            if "omarchy" not in p)
        code, obj, err = run([self.act, "walkie-call", "panel-b",
                              "--caption"], env, timeout=120)
        self.assertIsNotNone(obj, err)
        self.assertTrue(obj.get("ok"), obj)
        call = obj["call"]
        self.assertEqual(call["bind"], "ok")
        self.assertEqual(call["verify"], "ok")
        self.assertGreater(call["received_frames"], 0)
        self.assertTrue(call["captions"])
        self.assertIn("error", call["captions"][0])
        # Now the stub dictate: the transcript rides the reply.
        stub_dir = os.path.join(self.tmp, "stubbin")
        os.makedirs(stub_dir, exist_ok=True)
        stub = os.path.join(stub_dir, "conversation-dictate")
        with open(stub, "w") as fh:
            fh.write("#!/bin/sh\n"
                     "echo '{\"engine\": \"stub\", \"seconds\": 0.5,"
                     " \"transcript\": \"panel exercise burst\"}'\n")
        os.chmod(stub, 0o755)
        self.serve_b()
        env2 = dict(self.env_a)
        env2["PATH"] = stub_dir + os.pathsep + env2["PATH"]
        code, obj, err = run([self.act, "walkie-call", "panel-b",
                              "--caption"], env2, timeout=120)
        self.assertTrue(obj and obj.get("ok"), (obj, err))
        caps = obj["call"]["captions"]
        self.assertEqual(caps[0]["transcript"], "panel exercise burst")
        self.assertEqual(caps[0]["words"], 3)

    def test_03_video_refused_no_gateway(self):
        code, obj, err = run([self.act, "walkie-video-start",
                              "--to", TARGET], self.env_a)
        self.assertTrue(obj and obj.get("ok"), (obj, err))
        w = self.poll_read(
            lambda w: w["video"]["last"] is not None
            and w["video"]["last"]["error"])
        self.assertEqual(w["video"]["last"]["error"], "Refused")
        self.assertIn("walkie-bridge-refused", self.kinds(w))
        refused = [e for e in w["receipts"]
                   if e["kind"] == "walkie-bridge-refused"]
        self.assertEqual(refused[-1]["reason"], "no-gateway")

    def test_04_video_refused_gate_off(self):
        conf = os.path.join(self.tmp, "bridge.conf")
        with open(conf, "w") as fh:
            fh.write("# stand-in gateway config\nfacetime=off\n")
        code, obj, err = run(
            [self.walkie, "bridge", "configure",
             "--bin-dir", STANDIN, "--chat", "standin-chat",
             "--bridge-conf", conf, "--no-window"], self.env_a)
        self.assertTrue(obj and obj.get("ok"), (obj, err))
        w = self.read()
        self.assertTrue(w["bridge"]["configured"])
        self.assertEqual(w["bridge"]["gate"], "off")
        code, obj, err = run([self.act, "walkie-video-start",
                              "--to", TARGET], self.env_a)
        self.assertTrue(obj and obj.get("ok"), (obj, err))
        w = self.poll_read(
            lambda w: w["video"]["last"] is not None
            and w["video"]["last"]["error"])
        self.assertIn("facetime gate is off",
                      w["video"]["last"]["error"])
        refused = [e for e in w["receipts"]
                   if e["kind"] == "walkie-bridge-refused"]
        self.assertEqual(refused[-1]["reason"], "gate-off")

    def test_05_video_round_trip_and_receipts_agree(self):
        conf = os.path.join(self.tmp, "bridge.conf")
        with open(conf, "w") as fh:
            fh.write("facetime=on\n")
        spool = os.path.join(self.tmp, "spool")
        env = dict(self.env_a, BLIP_STANDIN_SPOOL=spool)
        code, obj, err = run([self.act, "walkie-video-start",
                              "--to", TARGET], env)
        self.assertTrue(obj and obj.get("ok"), (obj, err))
        self.assertTrue(obj["video"]["started"])
        # A second start while one is live refuses at the panel.
        code, obj2, err = run([self.act, "walkie-video-start",
                               "--to", TARGET], env)
        self.assertFalse(obj2.get("ok"))
        self.assertIn("already live", obj2.get("error", ""))
        # The stand-in host approves its guest: phase reaches it.
        w = self.poll_read(
            lambda w: w["video"]["session"] is not None
            and w["video"]["session"]["phase"] == "approved")
        self.assertIn("walkie-bridge-invite", self.kinds(w))
        self.assertIn("walkie-bridge-approved", self.kinds(w))
        # Protocol artifacts: the send leg hashed its payload,
        # the host leg recorded its request — hashes only.
        self.assertTrue(os.path.exists(
            os.path.join(spool, "send.jsonl")))
        self.assertTrue(os.path.exists(
            os.path.join(spool, "host-request.json")))
        # Leave: the panel's end act, the invite's own grammar.
        code, obj, err = run([self.act, "walkie-video-leave"], env)
        self.assertTrue(obj and obj.get("ok"), (obj, err))
        w = self.poll_read(
            lambda w: w["video"]["session"] is None
            and w["video"]["last"] is not None
            and w["video"]["last"]["ended"])
        self.assertIn("walkie-bridge-close", self.kinds(w))
        close = [e for e in w["receipts"]
                 if e["kind"] == "walkie-bridge-close"]
        self.assertEqual(close[-1]["ended_by"], "leave")
        # The stream carries the bridge's open/close envelopes.
        raw = os.path.join(self.state_a, "omarchy", "rex",
                           "streams", "walkie", "raw.jsonl")
        types = []
        with open(raw) as fh:
            for line in fh:
                types.append(json.loads(line)["block"]["type"])
        self.assertIn("bridge.open", types)
        self.assertIn("bridge.close", types)
        # Agreement: the panel's receipts are the verb's receipts,
        # same entries, same order.
        code, verb_r, err = run([self.walkie, "receipts", "14"],
                                self.env_a)
        mine = [(e.get("ts"), e.get("kind"))
                for e in w["receipts"]]
        theirs = [(e.get("ts"), e.get("kind"))
                  for e in verb_r["entries"]]
        self.assertEqual(mine, theirs)

    def test_06_leave_idempotent(self):
        code, obj, err = run([self.act, "walkie-video-leave"],
                             self.env_a)
        self.assertTrue(obj and obj.get("ok"), (obj, err))
        self.assertFalse(obj["video"]["live"])


if __name__ == "__main__":
    unittest.main()
