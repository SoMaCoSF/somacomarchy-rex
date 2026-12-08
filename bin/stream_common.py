#!/usr/bin/env python3
# Ghost Catalog: SOM-DOC-11167 | somacomarchy.rex | SoMaCoSF
"""Shared layer-stream helpers (SOM-DOC-11167).

The stream grammar, as built:

  Envelope (one JSON object per line, rex.control.v1-shaped):
    {"v": "rex.control.v1", "kind": "stream.block",
     "stream": <stream-id>, "seq": <int, per-stream, from 1>,
     "ts": <iso8601>, "block": {<typed block>}}

  Block types:
    stream.open    {source, source_sha256, declared_count}
    topic.raw      {record}   — a producer record, unshaped
    topic.shaped   {record, shell_index, shell_name, epoch}
                   — the shaper's output: the raw record's fields
                     replaced by the geohex assignment (cell,
                     shell), display-neutral

  Logs (append-only, under the plugin state dir):
    streams/<id>/raw.jsonl       producer envelopes
    streams/<id>/shaped.jsonl    shaper envelopes
    streams/<id>/subscription.json   subscriber state + watermark
    streams/<id>/render.json     subscriber's current render
    streams/<id>/shaped-state.json   shaper dedup state

  Receipts ride the plugin's own receipts log (receipts.jsonl in
  the rex state dir) with kinds stream-* — the 11148 standard:
  durable, cold-retrievable, structural fields only.
"""

import hashlib
import json
import os
from datetime import datetime

GRAMMAR = "rex.control.v1"
STREAM_ID = "nyc-topics"

HERE = os.path.dirname(os.path.abspath(__file__))
PLUGIN_DIR = os.path.dirname(HERE)
CITIES_PATH = os.path.join(PLUGIN_DIR, "stream", "cities.json")


def now_iso():
    return datetime.now().astimezone().isoformat(timespec="seconds")


def plugin_state_dir():
    base = os.environ.get("XDG_STATE_HOME") or os.path.join(
        os.path.expanduser("~"), ".local", "state")
    return os.path.join(base, "omarchy", "rex")


def stream_dir(stream_id=STREAM_ID):
    path = os.path.join(plugin_state_dir(), "streams", stream_id)
    os.makedirs(path, exist_ok=True)
    return path


def receipts_path():
    return os.path.join(plugin_state_dir(), "receipts.jsonl")


def log_receipt(kind, fields=None):
    """Append one entry to the plugin receipts log. Never raises."""
    entry = {"ts": now_iso(), "kind": kind}
    if fields:
        entry.update(fields)
    try:
        os.makedirs(plugin_state_dir(), exist_ok=True)
        with open(receipts_path(), "a") as fh:
            fh.write(json.dumps(entry) + "\n")
    except Exception:
        pass
    return entry


def read_jsonl(path):
    if not os.path.exists(path):
        return []
    out = []
    with open(path) as fh:
        for line in fh:
            line = line.strip()
            if line:
                out.append(json.loads(line))
    return out


def append_envelope(path, stream_id, block):
    """Append one envelope; seq = prior line count + 1. Returns it."""
    seq = 0
    if os.path.exists(path):
        with open(path) as fh:
            seq = sum(1 for _ in fh)
    env = {"v": GRAMMAR, "kind": "stream.block", "stream": stream_id,
           "seq": seq + 1, "ts": now_iso(), "block": block}
    with open(path, "a") as fh:
        fh.write(json.dumps(env) + "\n")
    return env


def raw_path(stream_id=STREAM_ID):
    return os.path.join(stream_dir(stream_id), "raw.jsonl")


def shaped_path(stream_id=STREAM_ID):
    return os.path.join(stream_dir(stream_id), "shaped.jsonl")


def load_json(path, default):
    try:
        with open(path) as fh:
            data = json.load(fh)
        return data if isinstance(data, type(default)) else default
    except Exception:
        return default


def save_json(path, data):
    tmp = path + ".tmp"
    with open(tmp, "w") as fh:
        json.dump(data, fh, indent=1, sort_keys=True)
        fh.write("\n")
    os.replace(tmp, path)


def sha256_bytes(raw):
    return hashlib.sha256(raw).hexdigest()
