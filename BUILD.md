<!-- SOM-DOC-11115-v1.0.0 -->
<!-- Ghost Catalog: SOM-DOC-11115 | somacomarchy.rex | SoMaCoSF -->

# BUILD — somacomarchy.rex

How this plugin is built, installed, and verified. The full build
record (exercise receipts, honest gaps) is `BUILD-NOTE.md`.

## Shape

A standard fleet plugin (panel standard SOM-DOC-11033): a
manifest, three entry points (service, bar widget, panel), a
shared probe, and the plugin's own scripts under `bin/`. The data
path is the `rex` CLI — no new daemon.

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
  RP --> CLI[rex api call]
  RA --> CLI
  CLI --> SOCK[unix:///run/user/1000/rex/server.sock]
```

## Install (on the box)

The plugin is one directory under the fleet plugin root:

```sh
cp -a somacomarchy-rex ~/.config/omarchy/plugins/somacomarchy.rex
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
```

Two suites:

- `tests/test_bridge.py` — the bridge against a fake `rex` CLI on
  PATH: probe shape and board ordering, down-state degradation,
  every `rex-act` verb (including the destructive pair), the
  absence of a server-stop verb, the state roundtrip, and the
  update check's unknown/available states.
- `tests/test_rex_qml_gate.py` — the fleet QML load gate: loads
  Panel.qml, Service.qml, and Content.qml under the fleet qml-rig
  and fails on any surface error or invalid property assignment.
  Rig location: `$REX_QML_RIG`, else the sibling `../qml-rig`.

## Conformance notes (v1)

- Panel standard seats shipped: the task's four (Server, Sessions,
  Terminal, Status). The standard's State and Docs seats
  (SOM-DOC-11033 Part 2a / Part 4) are the next conformance step;
  the Server seat carries the state readouts in v1.
- The container content (`Content.qml`, SOM-DOC-11056) ships
  read-only: server state and the status board, gloss-first.
- Destructive capability is declared by construction: the maroon
  header marker, the two-tap confirm on both destructive verbs,
  and `server.stop` excluded from the verb set entirely.
