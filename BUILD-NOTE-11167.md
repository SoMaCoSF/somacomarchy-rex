<!-- SOM-DOC-11167-v1.0.0 -->
# BUILD-NOTE-11167 — v0.5.0 the layer-stream seat: the globe as a Rex panel, proven on the box

> **STAMP:** SOM-DOC-11167 (pre-assigned by Prime, ledgered before
> dispatch) · plugin `somacomarchy.rex` **0.5.0** · exercised live
> on OMEN-02 2026-12-08. Thesis under test (founder, 2026-12-08):
> a data layer reaches a display by being multiplexed like any
> other Rex/widget stream; a shaper shapes records
> display-neutrally in the pipe; displays subscribe.
> **BUILDER:** `cd ~/workspace/omarchy-plugin/somacomarchy-rex` —
> Python only, additive files: `bin/rex-stream`,
> `bin/stream_common.py`, `stream/cities.json`,
> `tests/test_stream.py`; manifest 0.4.1 → 0.5.0 (backup
> `manifest.json.bk-11167`); two version pins in
> `tests/test_bridge.py` advanced (backup `.bk-11167`), and its
> pre-staged "newer upstream" fixture moved 0.5.0 → 0.5.1 so it
> stays newer than the installed 0.5.0. Shaper binary:
> `cargo build --release` in the rustgis-geohex crate
> (`~/workspace/rustgis-sprite-stacking/crates/rustgis-geohex`),
> installed to `~/.local/bin/rustgis-geohex` on the box (built
> there from the same source). Install: the four new files +
> manifest copied to
> `~/.config/omarchy/plugins/somacomarchy.rex` on OMEN-02,
> sha256-verified identical to this tree.
> **VALIDATOR:** `python3 -m unittest tests.test_stream
> tests.test_bridge` (40/40 on final bytes, VM) · the exercise
> below, on the installed bytes: `rex-stream publish
> /tmp/nyc-topics.json` → `shape` → `subscribe` → `sync` →
> `render` → `append-one` (valid) → `append-one` (invalid) →
> `shape` → `sync` → `unsubscribe` → `sync` (expect refused) →
> `status` + `receipts` cold from a fresh shell · keepalive
> session id unchanged throughout.
> **THE MATH:** raw stream = 1 `stream.open` + 35 `topic.raw` =
> 36 blocks (watermark 36); +2 appends = **38 blocks, watermark
> 38**. Shaper epoch 1: in 35, valid 35, rejected 0, out 35,
> shaped watermark 35. Epoch 2: in 37 distinct ids, valid 36,
> rejected 1 (`exercise-invalid-11167`, "missing field:
> source_url"), out_new 2 (the live record + one re-seated
> record), shaped watermark 37 = 36 distinct shaped records + 1
> superseding re-seat. Subscriber: replay received 35 → rendered
> 35 @ watermark 35; live sync received 2 → rendered **36**
> (distinct valid ids) @ watermark 37; sync after unsubscribe
> refused. Cross-check: the hottest record (`jacky`, heat 0.98)
> seated at cell **g6-10-1-42** — face 10, q 1, r 42 at L6,
> identical to the seating the SOM-DOC-11157 globe build
> reported for the same record. The pipe reproduces the globe's
> grammar exactly. Receipts: 10 stream-* entries in the plugin
> receipts log, cold-retrieved after the exercise.

## 1. The stream grammar, as built

Envelopes are `rex.control.v1`-shaped, one JSON object per line
in append-only logs — the bridge pattern the fleet already
speaks, carried over files in the plugin state dir
(`${XDG_STATE_HOME:-~/.local/state}/omarchy/rex/streams/<id>/`):

```json
{"v": "rex.control.v1", "kind": "stream.block",
 "stream": "nyc-topics", "seq": 37, "ts": "<iso8601>",
 "block": {"type": "topic.raw", "record": { ... }}}
```

Block types: `stream.open` (source, source sha256, declared
count, anchor grade), `topic.raw` (a producer record, unshaped),
`topic.shaped` (the record replaced by its geohex assignment —
cell, shell index, shell name — plus the shaping epoch). `seq`
is per-stream and monotone; a seat's **watermark** is the last
seq it has consumed. Replay = read from seq 1; live tail = read
past your watermark; both are the same read.

Three seats, one verb binary (`bin/rex-stream`, the rex-act
pattern):

- **Producer** — `publish <topics.json>` appends the open block
  + one raw envelope per record of the x.newyorksays emission
  (SOM-DOC-11156, 35 real topics); `append-one <record.json>`
  appends a single raw envelope. The producer is a dumb pipe:
  it validates nothing.
- **Shaper** — `shape` reads the raw log, validates every
  record (required fields, heat, a stated heat basis, city in
  the cities file), and runs the accumulated valid set through
  **rustgis-geohex emit at assign level 6** — the globe's own
  seating grammar — appending shaped envelopes for records
  whose shaped form is new or changed. Rejections are named by
  id + reason in the output and the receipt. Shaping happens
  here, in the pipe, never in a display.
- **Subscriber** — `subscribe` / `unsubscribe` are the layer
  toggle, and both are receipted acts; `sync` applies shaped
  envelopes past the subscription watermark into
  `render.json` (the seat's render: records keyed by id, with
  cell + shell) and advances the watermark; `sync` while
  unsubscribed is refused and the refusal is receipted.
  `render` prints what a display shows; `status` and `receipts`
  read all three seats cold.

## 2. The subscriber decision (from the code)

The brief named the Hexapex panel (SOM-DOC-11163) as the
natural subscriber and allowed a dedicated seat if its grammar
fights the stream. It fights, measurably: Hexapex consumes a
**static, validated** contract (`hexapex.content/1`) carried
whole by its probe; its state is a navigation path; it has no
watermark, no subscription state, and its validator's job is to
*reject* mutation-shaped input at build time. A stream seat
needs exactly the opposite properties. So the subscriber is a
dedicated stream seat in this plugin — the fleet's
probe-contract pattern (a display renders what the verbs
carry), with `render.json` as its carried surface. A QML face
over `rex-stream render` is a follow-on, not a redesign.

## 3. Exercise receipts (OMEN-02, installed bytes)

```
publish            emitted 35 · watermark 36
shape (epoch 1)    in 35 · valid 35 · rejected 0 · out 35 · watermark 35
subscribe          watermark 0
sync (replay)      received 35 · rendered 35 · watermark 35
append-one valid   exercise-live-11167 · raw watermark 37
append-one invalid exercise-invalid-11167 · raw watermark 38
shape (epoch 2)    in 37 · valid 36 · out_new 2 · watermark 37
                   rejected: exercise-invalid-11167 — missing field: source_url
sync (live tail)   received 2 · rendered 36 · watermark 37
render             exercise-live-11167 present, cell g6-11-42-3,
                   shell "Surface — WGS84 ellipsoid";
                   the invalid record absent
unsubscribe        watermark 37
sync               REFUSED — not-subscribed (receipted)
status / receipts  cold readback: producer 38/38, shaper 37/37,
                   subscriber rendered 36, 10 stream-* receipts
keepalive          session:01a25202-4bfc-71c8-85d4-f48c1f08223e,
                   the only session, untouched throughout
```

## 4. Seams, at full size

- **Two transports.** This proof multiplexes over append-only
  logs in the plugin state dir on one box — the native seat.
  The web globe's seat is the second transport (relay or
  replayed snapshots of the same envelopes); it is designed in
  the founder's framing and **not built here**. The envelope
  grammar is shared; only the carriage differs.
- **Sync is pull, not push.** The subscriber advances when it
  syncs (the fleet's read-on-open pattern, no heartbeats). A
  live-tail *push* over the bridge socket is the natural next
  step and is unbuilt.
- **Re-seating is a set-valued update.** Seating is heat-ranked
  and batch-claimed (the 11157 grammar), so a hotter append can
  re-seat existing records: epoch 2 emitted 2 shaped blocks for
  1 new record. Subscribers converge by record id (latest
  shaped form wins) — counted in THE MATH, not hidden.
- **The producer's source is a file.** `publish` reads the
  canonical emission file; a producer that *emits* (the Says
  surfaces publishing directly) is the follow-on. The stream
  does not yet carry the globe's other layers (SCPM, cables,
  census) — one layer was the proof.
- **Anchor grade.** Every envelope's lineage traces to the
  emission's `FOUNDER-STATED-GEOCENTRIC` grade; the pins
  (WGS84 ECEF frame, geocentric normal, base size) remain
  unratified and no canonical cell was minted — shaped cells
  are derivation for display, per the geohex tool's own law.
- **Box clock.** Receipt timestamps print the box's local
  offset (-07:00) as the box reports it; the sequence, not the
  offset, is the evidence.
- **QML face.** The seat renders through `render.json` +
  `rex-stream render`; no panel pixels were graded in this
  build (panel rendering remains the founder's grade, as with
  every fleet panel).

```mermaid
flowchart LR
  P["Producer<br/>x.newyorksays emission<br/>publish / append-one"] -->|topic.raw envelopes| RAW[("raw.jsonl<br/>watermark 38")]
  RAW --> S["Shaper<br/>validate + rustgis-geohex emit L6"]
  S -->|topic.shaped envelopes| SH[("shaped.jsonl<br/>watermark 37")]
  S -.->|rejections named| R[("receipts.jsonl<br/>stream-* kinds")]
  SH --> SUB["Subscriber seat<br/>subscribe = the layer toggle"]
  SUB --> REN["render.json<br/>36 records by id, cell + shell"]
  SUB -.-> R
  P -.-> R
```
