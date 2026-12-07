<!-- SOM-DOC-11115-v1.0.0 -->
<!-- Ghost Catalog: SOM-DOC-11115 | somacomarchy.rex | SoMaCoSF -->

# BUILD-NOTE — somacomarchy.rex, the Omarchy interface to the Rex server

## Top Header

- **STAMP:** SOM-DOC-11115-v1.0.0 · plugin `somacomarchy.rex` ·
  version 0.1.0 · founder order 2026-12-07 ("build the omarchy
  interface to rex server").
- **BUILDER:** the plugin is its own tree — there is no compile
  step. Build = author the tree, then install it on the box:
  ```sh
  cd ~/workspace/omarchy-plugin/somacomarchy-rex
  python3 -m unittest discover -s tests -v        # must be green first
  # install on OMEN-02 (SSH over the Tailscale tunnel):
  tar --exclude=.git --exclude=__pycache__ -cf - . | \
    ssh -i /home/hatch/.ssh/id_ed25519 -o IdentitiesOnly=yes \
      -o ProxyCommand="python3 ~/workspace/tools/ssh-proxy-connect.py %h %p" \
      vector@100.79.135.28 \
      'mkdir -p ~/.config/omarchy/plugins/somacomarchy.rex && \
       tar -xf - -C ~/.config/omarchy/plugins/somacomarchy.rex'
  # then, on the box:
  export OMARCHY_PATH=/usr/share/omarchy WAYLAND_DISPLAY=wayland-1
  omarchy plugin enable somacomarchy.rex
  omarchy-shell shell rescanPlugins
  ```
- **VALIDATOR:** re-derive every claim below with:
  ```sh
  cd ~/workspace/omarchy-plugin/somacomarchy-rex
  python3 -m unittest discover -s tests -v
  #   -> bridge suite (fake rex) + QML load gate: 10 tests, OK
  # on the box, against the installed copy:
  ~/.config/omarchy/plugins/somacomarchy.rex/bin/rex-probe | head -c 600
  ~/.config/omarchy/plugins/somacomarchy.rex/bin/rex-update-check
  omarchy plugin validate ~/.config/omarchy/plugins/somacomarchy.rex   # rc 0
  omarchy-shell shell summon somacomarchy.rex   # replies "ok"; journal
  journalctl --user --since "-1 min" | grep somacomarchy.rex   # no QML warnings
  ```
- **THE MATH — the panel-action → Rex-method mapping.** Every
  panel act is exactly one `rex api call` (or one read of the
  probe's single JSON object). Nothing else touches the server.

  | Panel act | Script | Rex method(s) |
  |---|---|---|
  | Probe (all seats' data) | `bin/rex-probe` | `server.version`, `server.status`, `server.whoami`, then per session `session.list` → `session.view`, then per terminal block `block.method program_status` |
  | Server seat render | probe object | (the four server calls above) |
  | Sessions seat render | probe object | `session.list` + `session.view` per session |
  | Status board render | probe object | one `block.method … program_status` per terminal block, sorted blocked > error > working > done > idle > none |
  | Create session | `rex-act create-session` | `session.create {label?, initial_windows:[{window_label:"main", layout: block flavor com.superlogical.terminal.shell}]}` |
  | New window | `rex-act new-window` | `session.new_window {session_id, window_label?, layout: terminal block}` |
  | Read screen | `rex-act screen` | `block.method {method:"format", args:{format:"text", trim:true}}` |
  | Type input | `rex-act write` | `block.method {method:"write", args:{data}}` (the panel appends `\n` on Enter/Send) |
  | Processes line | `rex-act procs` | `block.method {method:"process"}` |
  | Block status chips | `rex-act status` | `block.method {method:"program_status"}` |
  | Destroy session ⚠ | `rex-act destroy-session` | `session.destroy {session_id}` — panel: two-tap confirm only |
  | Close block ⚠ | `rex-act close-block` | `block.close {session_id, block_id}` — panel: two-tap confirm only |
  | Stop server | — | **not a verb anywhere in this plugin** (`server.stop` excluded by design; the bridge suite asserts the verb set refuses it) |
  | Update check | `bin/rex-update-check` | no Rex call — reads own `manifest.json` version vs the published repo's (SOM-DOC-11016 contract) |
  | Panel state | `bin/rex-state` | no Rex call — `~/.local/state/omarchy/rex/ui-state.json` |

  Invariants: the probe emits exactly one JSON object and exits 0
  on every handled path (failures are fields, never crashes); the
  probe timer runs only while the panel is open (5s); the Update
  button enables only when the check's roll-up state is
  `available`.

## Shape

```mermaid
flowchart LR
  BAR[BarWidget.qml] -->|left click: toggle| PANEL[Panel.qml]
  PANEL --> PROBE[Probe.qml]
  SVC[Service.qml] --> PROBE
  PROBE -->|subprocess| RP[bin/rex-probe]
  PANEL -->|subprocess| RA[bin/rex-act]
  PANEL -->|subprocess| RS[bin/rex-state]
  PANEL -->|subprocess| UC[bin/rex-update-check + rex-plugin-update]
  RP --> CLI[rex CLI: rex api call]
  RA --> CLI
  CLI -->|unix:///run/user/1000/rex/server.sock| SERVER[Rex server 1.0.1, api_revision 31]
```

Files: `manifest.json`, `Panel.qml`, `BarWidget.qml`,
`Service.qml`, `Probe.qml`, `Content.qml`, `bin/rex-probe`,
`bin/rex-act`, `bin/rex-state`, `bin/rex-update-check`,
`bin/rex-plugin-update`, `tests/test_bridge.py`,
`tests/test_rex_qml_gate.py`, `tests/qml_load_gate.py`,
`README.md`, `BUILD.md`, `LICENSE` (Apache-2.0), this note.
Local git: `e0627e7` (0.1.0) + `a43ae94` (layout fix) + this
note's commit. Not pushed; the GitHub repo
`SoMaCoSF/somacomarchy-rex` is not created yet (Prime/founder
flow).

## Design calls, on the record

- **Studied both, mirrored RYD** (`somacomarchy.removeyourdata`):
  same manifest shape, same shell contract, same Probe pattern,
  same SOM-DOC-11016 update wiring. Tessera contributed the
  read-only-selectable-text pattern (in `Content.qml`).
- **Data path is the `rex` CLI only** — the task's v1 ruling. The
  Rex HTTP listener / `data.connect` WebSocket stream is the
  named v2 route if a screen ever needs to be live rather than
  polled.
- **Poll discipline is structural:** `Probe.active` defaults
  false; the Panel binds it to its own visibility; the Service
  never activates it; the BarWidget has no timer at all (reads on
  load and on right-click). The SPOC heartbeat failure mode has
  no code path here.
- **Destructive law (H4):** header carries the maroon "?" badge
  and a maroon caption naming the two destructive verbs; both sit
  behind a two-tap in-panel confirm (arm expires in 5s);
  `server.stop` is excluded from the verb set entirely, and the
  bridge suite tests that exclusion.
- **Update button** points at the intended repo
  `SoMaCoSF/somacomarchy-rex`; until it exists the check returns
  the contract's `unknown` state with the reason on its face, and
  the button stays disabled.

## Verification receipts

Local suite, run on the final bytes (after the layout fix):

```
Ran 10 tests in 4.312s
OK
```

- Bridge suite 9/9: probe shape + board ordering (blocked first),
  down-state degradation (exit 0, state field), screen/write/procs
  verbs, create/new-window/destroy/close against the fake's call
  log, `server-stop` refused, state roundtrip, update-check
  unknown-with-reason and available-on-newer.
- QML load gate 1/1: Panel.qml, Service.qml, Content.qml created
  under the fleet qml-rig with zero surface errors and zero
  invalid property assignments.

Live exercise on OMEN-02 (2026-12-07 ~12:00 PT), against Rex
1.0.1 (api_revision 31) on the live server, using the INSTALLED
plugin's own scripts:

- Install: tree copied to
  `~/.config/omarchy/plugins/somacomarchy.rex/` (13th plugin dir).
- `omarchy plugin validate ~/.config/omarchy/plugins/somacomarchy.rex`
  → rc 0, no complaints.
- `omarchy plugin enable somacomarchy.rex` → "Enabled
  somacomarchy.rex", rc 0. (Note: `omarchy-shell` over SSH needs
  `OMARCHY_PATH=/usr/share/omarchy` and `WAYLAND_DISPLAY=wayland-1`
  exported; without them it fails with "OMARCHY_PATH is not set".)
- `omarchy-shell shell summon somacomarchy.rex` → "ok". First
  summon surfaced one QML warning (anchors on a layout-managed
  item, the maroon dots); fixed to `Layout.alignment`, suite
  re-run green, file re-copied (sha256 of box copy ==
  local: `4b83c1be…`), fresh summon window shows **zero**
  somacomarchy.rex warnings in the shell journal.
- Data-layer exercise (`/tmp/rex-exercise.py` on the box, driving
  the installed `bin/rex-act` / `bin/rex-probe`):
  ```
  PROBE BEFORE: state=up sessions=0 counts={'sessions': 0, 'windows': 0, 'blocks': 0, 'terminal_blocks': 0, 'blocked': 0, 'working': 0}
  CREATE: {"ok": true, "session_id": "session:01a251e1-5a50-7664-b0ad-ebe8a2e1c9b3", "initial_windows": [{"window_id": "window:01a251e1-5a5d-7c21-83cd-ec266ba6bce0", "block_ids": ["block:01a251e1-5a50-7a58-99ae-6330ff3dd4c4"], "revision": 1}]}
  TERMINAL BLOCK: block:01a251e1-5a50-7a58-99ae-6330ff3dd4c4
  WRITE: {"ok": true, "bytes_written": 27}
  SCREEN (last 300 chars): \n~ ❯ echo REX-PANEL-PROBE-11115\nREX-PANEL-PROBE-11115\n\n~ ❯
  MARKER FOUND IN SCREEN: yes
  PROGRAM_STATUS: {"ok": true, "records": []}
  PROCESS: child=bash pid=688382 cwd=/home/vector
  DESTROY: {"ok": true}
  PROBE AFTER: state=up sessions=0 board=0
  UPDATE-CHECK: state=unknown component=unknown reason=plugin repo not published yet: SoMaCoSF/somacomarchy-rex does not exist, so there is no published build to compare against
  EXERCISE RESULT: PASS
  ```
  The probe session was destroyed by the same run; the server is
  back to 0 sessions. An earlier rehearsal pair (wit-probe /
  wit-view) exercised `session.new_window` the same way and was
  likewise destroyed; no stray sessions remain.
- `program_status` returned zero records for a plain shell — the
  honest state (nothing in the terminal had reported OSC 7501).
  The blocked/working board ordering is proven by the bridge
  suite's fixtures, not by a live blocked program.

## Honest gaps

- **Visual acceptance is UNVERIFIED.** The panel was summoned on
  the real shell and loaded with no QML errors or warnings on the
  final bytes (journal receipt), but no one has SEEN it render —
  SSH cannot show the founder's screen. Box-side visual acceptance
  is the founder's, as with every fleet panel.
- **Update flow is unexercised past the check.** The GitHub repo
  does not exist yet, so check = `unknown` (by design) and apply
  has never run. When the repo is created, the first real update
  is the exercise that closes this.
- **`seat validate` does not exist** on this shell build
  ("Function not found"); manifest validation used
  `omarchy plugin validate` instead (rc 0).
- **Panel-standard seats deferred:** the task fixed four tabs for
  v1. The standard's State and Docs seats (SOM-DOC-11033 Part
  2a / Part 4) are not in v1; the Server seat carries the state
  readouts. Noted here rather than silently non-conformant.
- **fleet.json registration is pending** — the registry of record
  gains a `somacomarchy.rex` entry when the GitHub repo is
  created and pushed (Prime/founder flow); nothing was pushed.
- The bar widget's blocked-gold state has never been seen against
  a live blocked program (none existed during the exercise); its
  logic is covered by the probe contract and the load gate only.
