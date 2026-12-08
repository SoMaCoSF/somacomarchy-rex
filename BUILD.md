<!-- SOM-DOC-11115-v1.0.0 -->
<!-- Ghost Catalog: SOM-DOC-11115 | somacomarchy.rex | SoMaCoSF -->

# BUILD — somacomarchy.rex

How this plugin is built, installed, and verified. The full build
record (exercise receipts, honest gaps) is `BUILD-NOTE.md`.

## Shape

A standard fleet plugin (panel standard SOM-DOC-11033): a
manifest, three entry points (service, bar widget, panel), a
shared probe, and the plugin's own scripts under `bin/`. Since
v0.2.0 (SOM-DOC-11119) the data path is `bin/rex-bridge` — a
small std-only Rust client (`bridge/`) that speaks the server's
own `rex.control.v1` WebSocket protocol over its unix socket —
with the `rex` CLI as fallback on a transport failure. No new
daemon.

```mermaid
flowchart TD
  M[manifest.json] --> S[Service.qml]
  M --> B[BarWidget.qml]
  M --> P[Panel.qml]
  P --> PR[Probe.qml]
  B --> PR
  S --> PR
  PR -->|subprocess| RP[bin/rex-probe]
  P -->|subprocess| RA[bin/rex-act]
  P -->|subprocess| RS[bin/rex-state]
  P -->|subprocess| UC[bin/rex-update-check / bin/rex-plugin-update]
  RP --> BR[bin/rex-bridge]
  RA --> BR
  BR -->|rex.control.v1 websocket| SOCK[unix:///run/user/1000/rex/server.sock]
  RP -.->|transport fallback| CLI[rex api call]
  RA -.->|transport fallback| CLI
  CLI --> SOCK
```

## Install (on the box)

The plugin is one directory under the fleet plugin root:

```sh
cp -a somacomarchy-rex ~/.config/omarchy/plugins/somacomarchy.rex
# Build the bridge on the target machine (std-only Rust, no
# registry dependencies) and stage the binary the scripts call:
cd ~/.config/omarchy/plugins/somacomarchy.rex/bridge
cargo build --release && cp target/release/rex-bridge ../bin/
omarchy-shell shell rescanPlugins
```

Once the GitHub repo exists (`SoMaCoSF/somacomarchy-rex`), the
fleet route applies: `omarchy plugin add
SoMaCoSF/somacomarchy-rex`, and the panel's own Update button
keeps it current per SOM-DOC-11016.

## Verify

```sh
cd somacomarchy-rex
python3 -m unittest discover -s tests -v
cd bridge && cargo test && cargo build --release
```

Suites:

- `tests/test_bridge.py` — the data layer against a fake `rex`
  CLI on PATH: probe shape and board ordering, down-state
  degradation, every `rex-act` verb (including the destructive
  pair and the v0.2.0 spawn/inspect verbs, payload-graded against
  the fake's call log), the absence of a server-stop verb, the
  state roundtrip, and the update check's unknown/available
  states. The same file carries a fake of the real wire protocol
  (a WebSocket server on a unix socket) grading the bridge path
  end to end: probe transport mode, attach ordering, spawn over
  the socket, the bridge binary's own server.stop refusal. The
  v0.4.0 additions grade the resume surface against one
  secret-bearing fixture in all three fakes (CLI, wire socket,
  cargo): the probe's resume section and counts, the `rex-act
  resume` verb, the probe's resume read over the socket, and the
  `rex-bridge resume` subcommand — every one asserting no secret
  value survives the shaping. All tests pin
  `REX_SOCKET`/`REX_NO_AUTOSTART` so no test can reach a real
  server.
- `bridge/` cargo tests — JSON and WebSocket framing vectors
  plus the protocol against an in-process fake socket server
  (attach gate, event skipping, error mapping, and the v0.4.0
  resume read: attach-first ordering plus the redaction shaping
  graded against the secret-bearing fixture). The v0.4.1
  additions grade the watch against a mutable fake (FAKE_REX_DYN:
  instance identity + Tailscale leg in a state file the fake's
  enable/disable verbs move): the restart guard's three named
  outcomes (restored / held-deliberate / not-needed), the
  deliberate-act record rex-act writes, the receipts log's
  structural detail and its redaction of terminal input, the
  server-log tail's masking against the secret-bearing fixture,
  resume-verdict receipts firing on change only, and the
  standup's mem write through fake mem-add/mem-kind verbs
  (kind registration, body shape, the record id landing back in
  the statement). Tests pin REX_MEM_ADD/REX_MEM_KIND at
  nonexistent paths by default, so no test can write to a real
  mem install.
- `tests/test_rex_qml_gate.py` — the fleet QML load gate: loads
  Panel.qml, Service.qml, and Content.qml under the fleet qml-rig
  and fails on any surface error or invalid property assignment.
  Rig location: `$REX_QML_RIG`, else the sibling `../qml-rig`.

## Conformance notes

- Panel seats shipped: v0.1.0's four (Server, Sessions, Terminal,
  Status), v0.2.0's Blocks seat (spawn + inspect), v0.3.0's
  Settings seat (connection config), and v0.4.1's Logs seat
  (standup, receipts, server log). The standard's State and
  Docs seats (SOM-DOC-11033 Part 2a / Part 4) are the next
  conformance step; the Server seat carries the state readouts.
- The container content (`Content.qml`, SOM-DOC-11056) ships
  read-only: server state and the status board, gloss-first.
- Destructive capability is declared by construction: the maroon
  header marker, the two-tap confirm on both destructive verbs,
  and `server.stop` excluded from the verb set entirely.
