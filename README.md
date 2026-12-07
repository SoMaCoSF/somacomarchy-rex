<!-- SOM-DOC-11115-v1.0.0 -->
<!-- Ghost Catalog: SOM-DOC-11115 | somacomarchy.rex | SoMaCoSF -->

# Rex — the Omarchy interface to the Rex server

Rex (Superlogical) is the multiplexer for all work: one background
server owns every session, window, and terminal, and clients attach
to it. This plugin is the Omarchy interface to that server — a bar
widget that shows the server's state at a glance, and a panel with
four seats:

- **Server** — the server's version, API revision, process,
  listeners, Tailscale and pairing state, and who this machine is
  to it; plus the fleet update group.
- **Sessions** — every session, window, and block with its labels;
  create a session, open a new window.
- **Terminal** — one terminal block: its screen as text, a line to
  type into it, what is running in it, and the status it reports
  about itself (OSC 7501).
- **Status** — the cross-session board: every terminal block's
  reported program status in one list, blocked first, because a
  program waiting for the person is the thing the panel exists to
  surface.

The panel drives the server through the `rex` CLI on this machine
(`rex api call ...`) via the plugin's own scripts in `bin/`. There
is no new daemon and no direct socket client in v1 — the Rex
server is the daemon.

```mermaid
flowchart LR
  BAR[Bar widget] -->|toggle| PANEL[Panel: Server / Sessions / Terminal / Status]
  PANEL -->|bin/rex-probe, bin/rex-act| CLI[rex CLI]
  CLI -->|unix socket| SERVER[Rex server]
  SERVER --> SESS[Sessions, windows, blocks]
  SESS --> TERM[Terminal blocks: format / write / process / program_status]
```

## Open it

Two doors, like every fleet panel:

1. Click the **rex** widget in the bar (it shows the session
   count, and a gold dot with a blocked count when a program is
   waiting for you; right-click re-reads).
2. From a shell:
   `omarchy-shell shell summon somacomarchy.rex`
   (or `omarchy-shell shell toggle somacomarchy.rex {}`).

To bind it to a key in Hyprland, bind a key to the summon command,
for example in `~/.config/hypr/bindings.conf`:

```
bind = SUPER, R, exec, omarchy-shell shell summon somacomarchy.rex
```

## Destructive actions — read this first

This panel can **destroy a session** and **close a block**. Per
the fleet's capability color law, its header therefore runs
**maroon** (the "?" badge), and each destructive action defaults
to human auth: a first tap arms it (the button says so), a second
tap within five seconds fires it. Nothing destructive runs any
other way.

**Stopping the Rex server is not in this panel** — `server.stop`
is deliberately not a verb in `bin/rex-act`. The server belongs to
the box; this plugin never starts or stops it, and never enables
Rex's built-in Tailscale or pairs a device.

## Polling

The panel polls the server every 5 seconds **only while it is
open**. Closed, the plugin is silent: no background heartbeat, no
timer in the service or the bar widget. (The fleet learned this
the hard way; the rule is structural here, not a setting.)

## Honest seams

- The panel is a client of the `rex` CLI. A call the CLI cannot
  make reads as a down state or a failed action, never as invented
  data.
- The Terminal seat reads a block's screen as text (`format`);
  rich rendering (HTML/VT, the live data stream) is not in v1.
- The update group checks the plugin's published repo
  (`SoMaCoSF/somacomarchy-rex`). Until that repo exists, the check
  honestly reports "unknown — no published upstream" and the
  Update button stays disabled.
- Panel state (active tab, terminal selection) persists through
  the plugin's own state verb (`bin/rex-state`), never by editing
  files.

## Layout

- `manifest.json` — plugin identity (id `somacomarchy.rex`).
- `Panel.qml`, `BarWidget.qml`, `Service.qml`, `Probe.qml`,
  `Content.qml` — the surfaces.
- `bin/rex-probe` — the one-JSON status probe (server, session
  tree, program-status board, counts).
- `bin/rex-act` — the panel's verbs (reads + the two destructive
  acts; no server-stop verb exists).
- `bin/rex-state` — panel UI state, persisted by the panel.
- `bin/rex-update-check`, `bin/rex-plugin-update` — the
  SOM-DOC-11016 update contract, check and apply.
- `tests/` — the bridge suite (fake `rex` on PATH) and the QML
  load gate.
- `BUILD.md`, `BUILD-NOTE.md` — how it was built and exercised.
