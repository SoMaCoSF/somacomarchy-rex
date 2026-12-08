# Ghost Catalog: SOM-DOC-11182 | somacomarchy.rex | SoMaCoSF
"""Exercise for the control bar data layer (SOM-DOC-11182).

Drives bin/rex-act's bar verbs against stub transports on PATH
(omarchy-shell / hyprctl spool files, a fixture rex-desk via
REX_DESK_BIN) and the REAL walkie fixture from
test_walkie_panel's shape: two seats built with the real
walkie-core, cards exchanged, panel-b serving. The video gate
faces ride the SOM-DOC-11177 Blip stand-in's configure lane,
exactly as test_walkie_panel sets its three bridge states up.
"""

import json
import os
import subprocess
import tempfile
import time
import unittest
import wave

HERE = os.path.dirname(os.path.abspath(__file__))
BIN = os.path.join(HERE, "..", "bin")
STANDIN = os.path.join(HERE, "blip-standin")
CORE = os.path.join(HERE, "..", "walkie", "target", "release",
                    "walkie-core")

ADDR_A = "127.0.0.1:18921"
ADDR_B = "127.0.0.1:18922"

PANELS = [
    ("cli", "somacomarchy.cli", "CLI"),
    ("container", "somacomarchy.container", "Container"),
    ("conversation", "somacomarchy.conversation", "Conversation"),
    ("forma", "somacomarchy.forma", "Forma"),
    ("hexapex", "somacomarchy.hexapex", "Hexapex"),
    ("imbuuid-mem", "somacomarchy.imbuuid-mem", "Memory"),
    ("main", "somacomarchy.main", "Main"),
    ("manager", "somacomarchy.manager", "Somacomarchy"),
    ("preflight", "somacomarchy.preflight", "Preflight"),
    ("removeyourdata", "somacomarchy.removeyourdata",
     "Remove Your Data"),
    ("rex", "somacomarchy.rex", "Rex"),
    ("tessera", "somacomarchy.tessera", "Tessera"),
    ("widgets", "somacomarchy.widgets", "Widgets"),
]

SHELL_STUB = r'''#!/usr/bin/env python3
import json, os, sys
fx = os.environ["BAR_FIXTURE_DIR"]
def load(name, default):
    try:
        with open(os.path.join(fx, name)) as fh:
            return json.load(fh)
    except Exception:
        return default
def save(name, data):
    with open(os.path.join(fx, name), "w") as fh:
        json.dump(data, fh)
def record(entry):
    calls = load("calls.json", [])
    calls.append(entry)
    save("calls.json", calls)
TITLES = {pid: title for _s, pid, title in __PANELS__}
args = sys.argv[1:]
if args[:2] == ["shell", "listPlugins"]:
    if os.environ.get("BAR_SHELL_FAIL"):
        sys.stderr.write("stub shell failure\n")
        sys.exit(1)
    print(json.dumps(load("plugins.json", [])))
elif args[:2] == ["shell", "summon"] and len(args) == 3:
    record(["summon", args[2]])
    titles = load("titles.json", [])
    t = TITLES.get(args[2])
    if t and t not in titles:
        titles.append(t)
    save("titles.json", titles)
    print("ok")
elif args[:2] == ["shell", "hide"] and len(args) == 3:
    record(["hide", args[2]])
    titles = load("titles.json", [])
    t = TITLES.get(args[2])
    if t in titles:
        titles.remove(t)
    save("titles.json", titles)
    print("ok")
elif args[:2] == ["nixfred.blip", "app"]:
    record(["blip-app"])
    print("opened")
else:
    sys.stderr.write("stub shell: unhandled %r\n" % (args,))
    sys.exit(1)
'''

HYPR_STUB = r'''#!/usr/bin/env python3
import json, os, sys
fx = os.environ["BAR_FIXTURE_DIR"]
try:
    with open(os.path.join(fx, "titles.json")) as fh:
        titles = json.load(fh)
except Exception:
    titles = []
if sys.argv[1:2] == ["clients"]:
    print(json.dumps([{"class": "org.quickshell", "title": t,
                       "address": "0x1", "mapped": True}
                      for t in titles]))
else:
    sys.exit(1)
'''

DESK_STUB = r'''#!/usr/bin/env python3
import json, os, sys
fx = os.environ["BAR_FIXTURE_DIR"]
state_path = os.path.join(fx, "desk-state.json")
try:
    with open(state_path) as fh:
        state = json.load(fh)
except Exception:
    state = {"up": False}
verb = sys.argv[1] if len(sys.argv) > 1 else "probe"
calls_path = os.path.join(fx, "desk-calls.json")
try:
    with open(calls_path) as fh:
        calls = json.load(fh)
except Exception:
    calls = []
calls.append(verb)
with open(calls_path, "w") as fh:
    json.dump(calls, fh)
if verb in ("up", "down"):
    state["up"] = verb == "up"
    with open(state_path, "w") as fh:
        json.dump(state, fh)
    print(json.dumps({"ok": True, "desk": "ando", "verb": verb,
                      "state": dict(state)}))
else:
    print(json.dumps({"ok": True, "desk": "ando", "verb": "probe",
                      "station": {"current": 2 if state["up"] else 1,
                                  "desk_station": 2},
                      "desk_state": dict(state), "modules": []}))
'''


def run(argv, env, timeout=60):
    proc = subprocess.run(argv, env=env, capture_output=True,
                          text=True, timeout=timeout)
    obj = None
    text = (proc.stdout or "").strip()
    if text:
        try:
            obj = json.loads(text.splitlines()[-1])
        except Exception:
            obj = None
    return proc.returncode, obj, proc.stderr or "", proc.stdout or ""


def make_wav(path):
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
class BarExercise(unittest.TestCase):

    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.mkdtemp(prefix="rex-bar-")
        cls.state_a = os.path.join(cls.tmp, "stateA")
        cls.state_b = os.path.join(cls.tmp, "stateB")
        cls.fx = os.path.join(cls.tmp, "fixture")
        os.makedirs(cls.fx)
        cls.stubbin = os.path.join(cls.tmp, "stubbin")
        os.makedirs(cls.stubbin)
        # fixture files
        plugins = [{"id": pid, "enabled": short != "forma"}
                   for short, pid, _t in PANELS]
        plugins.append({"id": "nixfred.blip", "enabled": True})
        cls.write_fx("plugins.json", plugins)
        cls.write_fx("titles.json", ["Conversation"])
        cls.write_fx("desk-state.json", {"up": False})
        cls.write_fx("calls.json", [])
        cls.write_fx("desk-calls.json", [])
        # stubs
        shell = SHELL_STUB.replace("__PANELS__", repr(PANELS))
        for name, body in (("omarchy-shell", shell),
                           ("hyprctl", HYPR_STUB),
                           ("rex-desk-stub", DESK_STUB)):
            path = os.path.join(cls.stubbin, name)
            with open(path, "w") as fh:
                fh.write(body)
            os.chmod(path, 0o755)
        cls.desk_stub = os.path.join(cls.stubbin, "rex-desk-stub")
        base = dict(os.environ)
        path = cls.stubbin + os.pathsep + base["PATH"]
        cls.env_a = dict(base, XDG_STATE_HOME=cls.state_a,
                         HOME=cls.tmp, PATH=path,
                         BAR_FIXTURE_DIR=cls.fx,
                         REX_DESK_BIN=cls.desk_stub)
        cls.env_b = dict(base, XDG_STATE_HOME=cls.state_b,
                         HOME=cls.tmp, PATH=path,
                         BAR_FIXTURE_DIR=cls.fx,
                         REX_DESK_BIN=cls.desk_stub)
        cls.walkie = os.path.join(BIN, "rex-walkie")
        cls.act = os.path.join(BIN, "rex-act")
        for env, seat, addr in ((cls.env_a, "panel-a", ADDR_A),
                                (cls.env_b, "panel-b", ADDR_B)):
            code, obj, err, _raw = run(
                [cls.walkie, "init", "--seat-id", seat,
                 "--endpoint", addr], env)
            assert obj and obj.get("ok"), (seat, obj, err)
        for src_env, dst_env, name in (
                (cls.env_a, cls.env_b, "cardA.json"),
                (cls.env_b, cls.env_a, "cardB.json")):
            code, card, err, _raw = run([cls.walkie, "card"], src_env)
            assert card, (name, err)
            pathf = os.path.join(cls.tmp, name)
            with open(pathf, "w") as fh:
                json.dump(card, fh)
            code, obj, err, _raw = run(
                [cls.walkie, "enroll", pathf], dst_env)
            assert obj and obj.get("ok"), (name, obj, err)
        cls.wav = os.path.join(cls.tmp, "burst.wav")
        make_wav(cls.wav)
        cls.serve_b()
        cls.write_mirror()

    @classmethod
    def write_fx(cls, name, data):
        with open(os.path.join(cls.fx, name), "w") as fh:
            json.dump(data, fh)

    @classmethod
    def read_fx(cls, name):
        with open(os.path.join(cls.fx, name)) as fh:
            return json.load(fh)

    @classmethod
    def mirror_path(cls):
        return os.path.join(cls.state_a, "omarchy", "rex",
                            "ando-standing.json")

    @classmethod
    def write_mirror(cls):
        os.makedirs(os.path.dirname(cls.mirror_path()), exist_ok=True)
        with open(cls.mirror_path(), "w") as fh:
            json.dump({
                "feed_revision": 7,
                "feed_published": "2026-12-08T00:00:00-07:00",
                "mission": {"panels_enabled": 12, "panels_total": 13,
                            "streams": {"walkie": 3}},
                "subscriptions": [
                    {"id": "walkie", "active": True, "watermark": 3},
                    {"id": "nyc-topics", "active": False,
                     "watermark": 0}],
                "composed_at": "2026-12-08T00:00:00-07:00"}, fh)

    @classmethod
    def serve_b(cls):
        run([cls.walkie, "stop"], cls.env_b)
        code, obj, err, _raw = run(
            [cls.walkie, "serve", "--send", cls.wav,
             "--listen", ADDR_B], cls.env_b)
        assert obj and obj.get("ok"), (obj, err)
        deadline = time.time() + 20
        while time.time() < deadline:
            code, obj, err, _raw = run([cls.walkie, "presence"],
                                       cls.env_a)
            seats = (obj or {}).get("seats") or []
            if seats and seats[0].get("reachable"):
                return
            time.sleep(0.5)
        raise AssertionError("panel-b never became reachable")

    @classmethod
    def tearDownClass(cls):
        for env in (cls.env_a, cls.env_b):
            run([cls.walkie, "stop"], env)

    def bar(self, env=None):
        code, obj, err, raw = run([self.act, "bar-read"],
                                  env or self.env_a)
        self.assertIsNotNone(obj, err)
        self.assertTrue(obj.get("ok"), obj)
        return obj["bar"], raw

    # -- cases ------------------------------------------------------

    def test_01_bar_read_composition(self):
        bar, raw = self.bar()
        self.assertEqual(bar["desk"]["verb"], "probe")
        self.assertEqual(len(bar["panels"]), 13)
        by_id = {p["id"]: p for p in bar["panels"]}
        self.assertEqual(by_id["conversation"]["title"], "Conversation")
        self.assertTrue(by_id["conversation"]["open"])
        self.assertTrue(by_id["conversation"]["enabled"])
        self.assertFalse(by_id["forma"]["enabled"])
        self.assertFalse(by_id["main"]["open"])
        self.assertEqual(by_id["manager"]["title"], "Somacomarchy")
        self.assertEqual(by_id["imbuuid-mem"]["title"], "Memory")
        w = bar["walkie"]
        self.assertEqual(w["seat"]["seat"], "panel-a")
        self.assertEqual(len(w["peers"]), 1)
        peer = w["peers"][0]
        self.assertTrue(peer["pin"].endswith("…"))
        self.assertEqual(len(peer["pin"]), 17)
        self.assertEqual(bar["blip"], {"installed": True,
                                       "enabled": True})
        self.assertTrue(bar["ando"]["present"])
        self.assertEqual(bar["ando"]["feed_revision"], 7)
        self.assertEqual(bar["ando"]["subscriptions"][0]["id"],
                         "walkie")
        self.assertNotIn("://", raw)

    def test_02_mirror_absent_and_shell_failure(self):
        os.remove(self.mirror_path())
        try:
            bar, _raw = self.bar()
            self.assertEqual(bar["ando"], {"present": False})
        finally:
            self.write_mirror()
        env = dict(self.env_a, BAR_SHELL_FAIL="1")
        bar, _raw = self.bar(env)
        self.assertIn("error", bar["panels"])
        self.assertEqual(bar["desk"]["verb"], "probe")
        self.assertEqual(bar["walkie"]["seat"]["seat"], "panel-a")
        self.assertFalse(bar["blip"]["installed"])

    def test_03_panel_summon_hide_unknown(self):
        code, obj, err, _r = run([self.act, "panel-summon", "main"],
                                 self.env_a)
        self.assertTrue(obj and obj.get("ok"), (obj, err))
        self.assertEqual(obj["outcome"], "summoned")
        code, obj, err, _r = run([self.act, "panel-summon", "main"],
                                 self.env_a)
        self.assertEqual(obj["outcome"], "already-open")
        code, obj, err, _r = run([self.act, "panel-hide", "main"],
                                 self.env_a)
        self.assertTrue(obj.get("ok"), obj)
        self.assertEqual(obj["outcome"], "hidden")
        code, obj, err, _r = run([self.act, "panel-hide", "main"],
                                 self.env_a)
        self.assertEqual(obj["outcome"], "not-open")
        code, obj, err, _r = run([self.act, "panel-summon", "nosuch"],
                                 self.env_a)
        self.assertFalse(obj.get("ok"))
        self.assertIn("unknown panel", obj.get("error", ""))
        calls = self.read_fx("calls.json")
        self.assertIn(["summon", "somacomarchy.main"], calls)
        self.assertIn(["hide", "somacomarchy.main"], calls)

    def test_04_desk_up_down_delegation(self):
        code, obj, err, _r = run([self.act, "desk-up"], self.env_a)
        self.assertTrue(obj and obj.get("ok"), (obj, err))
        self.assertEqual(self.read_fx("desk-state.json"), {"up": True})
        code, obj, err, _r = run([self.act, "desk-down"], self.env_a)
        self.assertTrue(obj and obj.get("ok"), (obj, err))
        self.assertEqual(self.read_fx("desk-state.json"), {"up": False})
        self.assertEqual(self.read_fx("desk-calls.json")[-2:],
                         ["up", "down"])

    def test_05_video_gate_faces(self):
        bar, _r = self.bar()
        self.assertFalse(bar["walkie"]["bridge"]["configured"])
        self.assertEqual(bar["walkie"]["bridge"]["gate"],
                         "unconfigured")
        conf = os.path.join(self.tmp, "bridge.conf")
        with open(conf, "w") as fh:
            fh.write("# stand-in gateway config\nfacetime=off\n")
        code, obj, err, _r = run(
            [self.walkie, "bridge", "configure",
             "--bin-dir", STANDIN, "--chat", "standin-chat",
             "--bridge-conf", conf, "--no-window"], self.env_a)
        self.assertTrue(obj and obj.get("ok"), (obj, err))
        bar, _r = self.bar()
        self.assertTrue(bar["walkie"]["bridge"]["configured"])
        self.assertEqual(bar["walkie"]["bridge"]["gate"], "off")
        with open(conf, "w") as fh:
            fh.write("facetime=on\n")
        bar, _r = self.bar()
        self.assertEqual(bar["walkie"]["bridge"]["gate"], "on")

    def test_06_blip_open(self):
        code, obj, err, _r = run([self.act, "blip-open"], self.env_a)
        self.assertTrue(obj and obj.get("ok"), (obj, err))
        self.assertIn(["blip-app"], self.read_fx("calls.json"))
        plugins = [p for p in self.read_fx("plugins.json")
                   if p["id"] != "nixfred.blip"]
        self.write_fx("plugins.json", plugins)
        try:
            code, obj, err, _r = run([self.act, "blip-open"],
                                     self.env_a)
            self.assertFalse(obj.get("ok"))
            self.assertEqual(obj.get("error"),
                             "blip is not installed on this machine")
        finally:
            plugins.append({"id": "nixfred.blip", "enabled": True})
            self.write_fx("plugins.json", plugins)


if __name__ == "__main__":
    unittest.main()
