#!/usr/bin/env python3
# Ghost Catalog: SOM-DOC-11167 | somacomarchy.rex | SoMaCoSF
"""Layer-stream seat suite (SOM-DOC-11167).

Exercises the full pipe against a temp state dir: publish ->
shape -> subscribe -> sync (replay) -> append-one -> shape ->
sync (live tail) -> unsubscribe -> sync refused. Shaping runs
the real rustgis-geohex binary when one is findable
($RUSTGIS_GEOHEX_BIN, ~/.local/bin, PATH, or the workspace
release build); the suite skips only if none exists.
"""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
BIN = os.path.join(HERE, "..", "bin", "rex-stream")
WORKSPACE_BIN = os.path.expanduser(
    "~/workspace/rustgis-sprite-stacking/target/release/rustgis-geohex")


def find_geohex():
    for cand in (os.environ.get("RUSTGIS_GEOHEX_BIN"),
                 os.path.expanduser("~/.local/bin/rustgis-geohex"),
                 shutil.which("rustgis-geohex"), WORKSPACE_BIN):
        if cand and os.path.exists(cand):
            return cand
    return None


def rec(rid, heat, **kw):
    base = {"id": rid, "city": "newyork", "topic": f"topic {rid}",
            "gloss": f"gloss {rid}", "heat": heat,
            "heat_basis": "suite fixture",
            "source_url": "https://example.invalid/fixture",
            "place": "Fixture Place", "category": "fixture",
            "lat": 40.7, "lon": -74.0}
    base.update(kw)
    return base


@unittest.skipUnless(find_geohex(), "rustgis-geohex binary not found")
class StreamPipe(unittest.TestCase):
    def setUp(self):
        self.td = tempfile.mkdtemp()
        self.env = dict(os.environ)
        self.env["XDG_STATE_HOME"] = os.path.join(self.td, "state")
        self.env["RUSTGIS_GEOHEX_BIN"] = find_geohex()
        topics = {"emission": "somaco.signal-voxels/1",
                  "geohex": {"anchor_grade": "FOUNDER-STATED-GEOCENTRIC"},
                  "topics": [rec("a", 0.9), rec("b", 0.5),
                             rec("bad", 0.1, source_url="")]}
        self.topics_path = os.path.join(self.td, "topics.json")
        with open(self.topics_path, "w") as fh:
            json.dump(topics, fh)

    def run_verb(self, *args):
        proc = subprocess.run([sys.executable, BIN, *args],
                              capture_output=True, text=True, env=self.env)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        return json.loads(proc.stdout)

    def test_full_pipe(self):
        pub = self.run_verb("publish", self.topics_path)
        self.assertEqual(pub["emitted"], 3)
        self.assertEqual(pub["watermark"], 4)  # open + 3 records

        shape = self.run_verb("shape")
        self.assertEqual(shape["in"], 3)
        self.assertEqual(shape["valid"], 2)
        self.assertEqual(shape["out_new"], 2)
        self.assertEqual(len(shape["rejected"]), 1)
        self.assertEqual(shape["rejected"][0]["id"], "bad")
        self.assertIn("source_url", shape["rejected"][0]["reason"])

        # sync before subscribe is refused
        refused = self.run_verb("sync")
        self.assertFalse(refused["ok"])

        self.run_verb("subscribe")
        sync = self.run_verb("sync")
        self.assertEqual(sync["received"], 2)
        self.assertEqual(sync["rendered"], 2)
        render = self.run_verb("render")
        self.assertEqual(render["count"], 2)
        self.assertTrue(all(r["cell"] for r in render["records"]))
        self.assertTrue(all(r["shell_name"] for r in render["records"]))

        # live tail: one valid + one invalid append
        live = rec("live", 0.99)
        live_path = os.path.join(self.td, "live.json")
        with open(live_path, "w") as fh:
            json.dump(live, fh)
        self.run_verb("append-one", live_path)
        shape2 = self.run_verb("shape")
        # Seating is heat-ranked and batch-claimed: a hotter append
        # re-seats the field, so out_new >= 1 (the whole changed
        # set), and the subscriber converges by record id.
        self.assertGreaterEqual(shape2["out_new"], 1)
        sync2 = self.run_verb("sync")
        self.assertEqual(sync2["received"], shape2["out_new"])
        self.assertEqual(sync2["rendered"], 3)
        render2 = self.run_verb("render")
        self.assertEqual(render2["records"][0]["id"], "live")

        # re-shape with nothing new appends nothing
        shape3 = self.run_verb("shape")
        self.assertEqual(shape3["out_new"], 0)

        self.run_verb("unsubscribe")
        refused2 = self.run_verb("sync")
        self.assertFalse(refused2["ok"])
        status = self.run_verb("status")
        self.assertEqual(status["subscriber"]["rendered"], 3)
        self.assertFalse(status["subscriber"]["subscribed"])
        receipts = self.run_verb("receipts")
        kinds = [e["kind"] for e in receipts["entries"]]
        for kind in ("stream-publish", "stream-shape",
                     "stream-subscribe", "stream-sync",
                     "stream-unsubscribe", "stream-sync-refused"):
            self.assertIn(kind, kinds)


if __name__ == "__main__":
    unittest.main()
