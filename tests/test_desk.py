#!/usr/bin/env python3
# Ghost Catalog: SOM-DOC-11176 | somacomarchy.rex | SoMaCoSF
"""Desk seat suite (SOM-DOC-11176).

The pure half (parsing, snapshots, planning, the standup
verdict math) is exercised on canned box answers; the
orchestrator is then driven end to end against a fake box
whose shell/hyprctl answers mutate like the real ones did in
the live survey: switchStation moves both monitors' active
workspaces, summon lands the panel on the focused workspace,
toggle removes it, setPluginEnabled flips the registry flag.
"""

import importlib.machinery
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
BIN = os.path.join(HERE, "..", "bin", "rex-desk")


def load_verb():
    loader = importlib.machinery.SourceFileLoader("rex_desk", BIN)
    spec = importlib.util.spec_from_loader("rex_desk", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


desk_mod = load_verb()
DESK = desk_mod.DESKS["ando"]


def client(cls, title, ws, monitor=1, address="0x1"):
    return {"class": cls, "title": title, "address": address,
            "monitor": monitor,
            "workspace": {"id": ws} if ws is not None else None}


def monitors(station):
    base = (station - 1) * 2
    return [{"id": 0, "name": "eDP-1",
             "activeWorkspace": {"id": base + 1}},
            {"id": 1, "name": "DP-1",
             "activeWorkspace": {"id": base + 2}}]


class Parse(unittest.TestCase):
    def test_extract_json_tolerates_qt_warning(self):
        raw = ('  WARN: Detected locale "C"\n'
               '{"station": 2, "lanes": {}}')
        self.assertEqual(desk_mod.extract_json(raw)["station"], 2)

    def test_parse_enabled(self):
        raw = [{"id": "somacomarchy.hexapex", "enabled": False},
               {"id": "somacomarchy.main", "enabled": True}]
        got = desk_mod.parse_enabled(raw)
        self.assertEqual(got["somacomarchy.hexapex"], False)
        self.assertEqual(got["somacomarchy.main"], True)


class Snapshot(unittest.TestCase):
    def test_snapshot_from(self):
        clients = [
            client("chrome-app.ando.so__somaco-Default",
                   "ando-feedback - SoMaCo - Ando", 2, address="0xa"),
            client("org.quickshell", "Conversation", 2,
                   address="0xb"),
            client("firefox", "Chat", 1, address="0xc"),
        ]
        enabled = {"somacomarchy.conversation": True,
                   "somacomarchy.main": True,
                   "somacomarchy.hexapex": False}
        snap = desk_mod.snapshot_from(clients, monitors(1), 1,
                                      enabled, DESK)
        self.assertTrue(snap["ando"]["present"])
        self.assertEqual(snap["ando"]["workspace"], 2)
        self.assertTrue(
            snap["panels"]["somacomarchy.conversation"]["up"])
        self.assertFalse(snap["panels"]["somacomarchy.main"]["up"])
        self.assertEqual(snap["enabled"]["somacomarchy.hexapex"],
                         False)

    def test_target_workspace_prefers_named_monitor(self):
        snap = {"monitors": monitors(2),
                "ando": {"monitor": 0}}
        ws, how = desk_mod.target_workspace(snap, DESK)
        self.assertEqual(ws, 4)
        self.assertIn("DP-1", how)


class VerdictMath(unittest.TestCase):
    """SOM-DOC-11143 section 4, the whole table."""

    def test_table(self):
        v = desk_mod.verdict
        self.assertEqual(v(1, 1), "restored")
        self.assertEqual(v(1, 2), "changed")
        self.assertEqual(v("down", None), "lost")
        self.assertEqual(v(None, "down"), "unknown")
        self.assertEqual(v(None, None), "unknown")


class Planning(unittest.TestCase):
    def snap(self, station=1, ando_ws=2, panels=None, enabled=None):
        panels = panels or {}
        base = {"station": station,
                "ando": {"present": ando_ws is not None,
                         "workspace": ando_ws, "monitor": 1,
                         "address": "0xa", "title": "Ando"},
                "monitors": monitors(station),
                "panels": {}, "enabled": enabled or {}}
        for p in DESK["panels"]:
            base["panels"][p["id"]] = panels.get(
                p["id"], {"up": False, "workspace": None,
                          "address": None})
        return base

    def test_stage1_switches_and_launches(self):
        acts = desk_mod.plan_up_stage1(
            self.snap(station=1, ando_ws=None), DESK)
        self.assertEqual([a["act"] for a in acts],
                         ["switch-station", "launch-ando"])
        acts = desk_mod.plan_up_stage1(
            self.snap(station=2, ando_ws=4), DESK)
        self.assertEqual(acts, [])

    def test_place_ando_moves_and_focuses(self):
        acts = desk_mod.plan_place_ando(
            self.snap(station=2, ando_ws=2), DESK, 4)
        self.assertEqual([a["act"] for a in acts],
                         ["move-ando", "focus-workspace"])

    def test_panels_enable_summon_move(self):
        panels = {
            "somacomarchy.conversation":
                {"up": True, "workspace": 3, "address": "0xb"},
            "somacomarchy.hexapex":
                {"up": False, "workspace": None, "address": None},
        }
        enabled = {"somacomarchy.conversation": True,
                   "somacomarchy.main": True,
                   "somacomarchy.hexapex": False}
        acts = desk_mod.plan_up_panels(
            self.snap(station=2, panels=panels, enabled=enabled),
            DESK, 4)
        by_id = {}
        for a in acts:
            by_id.setdefault(a.get("id"), []).append(a["act"])
        self.assertEqual(by_id["somacomarchy.conversation"],
                         ["move-panel"])
        self.assertEqual(by_id["somacomarchy.main"],
                         ["summon-panel"])
        self.assertEqual(by_id["somacomarchy.hexapex"],
                         ["enable-plugin", "summon-panel"])

    def test_plan_down_restores(self):
        panels = {"somacomarchy.main":
                  {"up": True, "workspace": 4, "address": "0xd"}}
        saved = {"up": True, "ando_moved": True,
                 "ando_prior_workspace": 2, "prior_station": 1}
        acts = desk_mod.plan_down(
            self.snap(station=2, ando_ws=4, panels=panels),
            DESK, saved)
        kinds = [a["act"] for a in acts]
        self.assertEqual(kinds, ["hide-panel", "move-ando",
                                 "switch-station"])
        self.assertEqual(acts[1]["to"], 2)
        self.assertEqual(acts[2]["to"], 1)


class Standup(unittest.TestCase):
    def test_compose_and_summary_cap(self):
        prior = {"station": 1, "ando_window": "present",
                 "ando_workspace": 2,
                 "conversation_panel": "down",
                 "main_panel": "down", "hexapex_panel": "down",
                 "hexapex_enabled": False}
        post = {"station": 2, "ando_window": "present",
                "ando_workspace": 4,
                "conversation_panel": "up@ws4",
                "main_panel": "up@ws4", "hexapex_panel": "up@ws4",
                "hexapex_enabled": True}
        st = desk_mod.compose_standup("ando", DESK, "desk-up",
                                      prior, post, [])
        self.assertEqual(st["schema"], "somacomarchy.standup/1")
        verdicts = {c["element"]: c["verdict"]
                    for c in st["checks"]}
        self.assertEqual(verdicts["station"], "changed")
        self.assertEqual(verdicts["ando_window"], "restored")
        self.assertEqual(verdicts["hexapex_enabled"], "changed")
        self.assertEqual(st["unknowns"], [])
        self.assertLessEqual(len(st["summary"]), 160)


class FakeTransport:
    """A scripted box. State mutates the way the real box's did
    in the SOM-DOC-11176 survey."""

    def __init__(self):
        self.station = 1
        self.focused = 1
        self.clients = [
            client("chrome-app.ando.so__somaco-Default",
                   "ando-feedback - SoMaCo - Ando", 2,
                   address="0xa"),
            client("firefox", "Chat", 1, address="0xc"),
        ]
        self.enabled = {"somacomarchy.conversation": True,
                        "somacomarchy.main": True,
                        "somacomarchy.hexapex": False}
        self.titles = {p["id"]: p["title"] for p in DESK["panels"]}

    # -- reads
    def shell_json(self, target, method, *args):
        if target == "yakumy.station":
            return {"station": self.station}
        if target == "shell" and method == "listPlugins":
            return [{"id": k, "enabled": v}
                    for k, v in self.enabled.items()]
        return None

    def hypr_json(self, what):
        if what == "clients":
            return list(self.clients)
        if what == "monitors":
            return monitors(self.station)
        return None

    # -- acts
    def shell(self, target, method, *args):
        if target == "yakumy.station" \
                and method == "switchStation":
            self.station = int(args[0])
            self.focused = (self.station - 1) * 2 + 1
            return "started"
        if target == "shell" and method == "setPluginEnabled":
            self.enabled[args[0]] = args[1] == "true"
            return "ok"
        if target == "shell" and method == "summon":
            pid = args[0]
            self.clients.append(client(
                "org.quickshell", self.titles[pid], self.focused,
                address="0xp" + pid[-2:]))
            return "ok"
        if target == "shell" and method == "toggle":
            pid = args[0]
            self.clients = [
                c for c in self.clients
                if not (c["class"] == "org.quickshell"
                        and c["title"] == self.titles[pid])]
            return "ok"
        return ""

    def focus_workspace(self, workspace):
        self.focused = workspace
        return "ok"

    def move_window(self, address, workspace):
        for c in self.clients:
            if c["address"] == address:
                c["workspace"] = {"id": workspace}
        return "ok"

    def launch_detached(self, cmd):
        self.clients.append(client(
            "chrome-app.ando.so__somaco-Default", "Ando",
            self.focused, address="0xa"))
        return True


class EndToEnd(unittest.TestCase):
    def setUp(self):
        self.td = tempfile.mkdtemp()
        self.old_env = dict(os.environ)
        os.environ["XDG_STATE_HOME"] = self.td
        os.environ["REX_MEM_ADD"] = os.path.join(
            self.td, "no-such-mem-add")

    def tearDown(self):
        os.environ.clear()
        os.environ.update(self.old_env)

    def test_up_then_down_cycle(self):
        fake = FakeTransport()
        desk = desk_mod.Desk(fake, "ando", DESK)
        up = desk.up()
        self.assertTrue(up["ok"], json.dumps(up["actions"]))
        self.assertEqual(fake.station, 2)
        state = desk.load_state()
        self.assertTrue(state["up"])
        self.assertEqual(state["prior_station"], 1)
        self.assertEqual(state["ando_prior_workspace"], 2)
        self.assertTrue(state["ando_moved"])
        verdicts = {c["element"]: c["verdict"]
                    for c in up["standup"]["checks"]}
        self.assertEqual(verdicts["station"], "changed")
        self.assertEqual(verdicts["hexapex_enabled"], "changed")
        self.assertEqual(verdicts["hexapex_panel"], "changed")
        # the mem landing is honestly not-written on this box
        self.assertIsNone(up["standup"]["mem_record"])
        self.assertIn("mem_error", up["standup"])

        probe = desk.probe()
        mods = {m["module"]: m for m in probe["modules"]}
        self.assertTrue(mods["ando"]["on_desk"])
        self.assertTrue(
            mods["somacomarchy.hexapex"]["on_desk"])

        down = desk.down()
        self.assertTrue(down["ok"], json.dumps(down["actions"]))
        self.assertEqual(fake.station, 1)
        snap = desk.snapshot()
        self.assertEqual(snap["ando"]["workspace"], 2)
        self.assertFalse(any(snap["panels"][p["id"]]["up"]
                             for p in DESK["panels"]))
        # the append-only log holds both statements
        log = os.path.join(self.td, "omarchy", "rex", "desks",
                           "ando-standup-log.jsonl")
        with open(log) as fh:
            lines = fh.read().strip().split("\n")
        self.assertEqual(len(lines), 2)


class LuaLane(unittest.TestCase):
    """Window moves ride hyprctl eval with Station's own
    statement shape (SOM-DOC-11176 survey: this build's
    hyprctl dispatch rejects the legacy comma syntax)."""

    def test_move_window_lua(self):
        transport = desk_mod.RealTransport()
        seen = []
        transport.run = lambda cmd, timeout=20: (
            seen.append(cmd), (0, "ok", ""))[1]
        transport.move_window("0xabc", 4)
        self.assertEqual(seen[0][:2], ["hyprctl", "eval"])
        self.assertIn("hl.dsp.window.move", seen[0][2])
        self.assertIn('window = "address:0xabc"', seen[0][2])
        self.assertIn("workspace = 4", seen[0][2])
        self.assertIn("follow = false", seen[0][2])

    def test_focus_workspace_lua(self):
        transport = desk_mod.RealTransport()
        seen = []
        transport.run = lambda cmd, timeout=20: (
            seen.append(cmd), (0, "ok", ""))[1]
        transport.focus_workspace(4)
        self.assertIn("hl.dsp.focus({ workspace = 4 })",
                      seen[0][2])


class Usage(unittest.TestCase):
    def test_unknown_desk_is_usage_error(self):
        proc = subprocess.run([sys.executable, BIN, "probe",
                               "nosuchdesk"],
                              capture_output=True, text=True)
        self.assertEqual(proc.returncode, 2)


if __name__ == "__main__":
    unittest.main()
