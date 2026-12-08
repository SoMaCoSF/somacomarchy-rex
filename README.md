<!-- SOM-DOC-11115-v1.0.0 -->
<!-- Ghost Catalog: SOM-DOC-11115 | somacomarchy.rex | SoMaCoSF -->

# Rex — the Omarchy interface to the Rex server

Rex (Superlogical) is the multiplexer for all work: one background
server owns every session, window, and terminal, and clients attach
to it. This plugin is the Omarchy interface to that server — a bar
widget that shows the server's state at a glance, and a panel with
five seats:

- **Server** — the server's version, API revision, process,
  listeners, Tailscale and pairing state, and who this machine is
  to it; plus the fleet update group.
- **Sessions** — every session, window, and block with its labels
  (detached blocks included); create a session, open a new window.
  Each session also carries its resume summary: what a server
  restart would find in its terminal blocks (v0.4.0).
- **Blocks** — spawn anything the server can make: every creator
  and flavor is enumerated live from the server
  (`block_creator.list`), and each spawns as a window, a split, or
  a detached block. Below the spawner, an inspector reads any
  block's own described API (`session.describe_block`) and offers
  what that API offers — a directory browser on blocks with a
  `list_dir` method, tunnel info, state reads.
- **Terminal** — one terminal block: its screen as text, a line to
  type into it, what is running in it, the status it reports
  about itself (OSC 7501), and its program-resume records
  (OSC 7577): the command a restart would resume, which record
  is chosen, its trust verdict, and its working directory.
- **Status** — the cross-session board: every terminal block's
  reported program status in one list, blocked first, because a
  program waiting for the person is the thing the panel exists to
  surface.

Since v0.2.0 the panel drives the server through `bin/rex-bridge`,
a small Rust client of the server's own wire protocol
(`rex.control.v1`, a WebSocket over the server's unix socket),
via the plugin's own scripts in `bin/`. The `rex` CLI remains as
the fallback path when the socket cannot be reached. There is no
new daemon — the Rex server is the daemon.

```mermaid
flowchart LR
  BAR[Bar widget] -->|toggle| PANEL[Panel: Server / Sessions / Blocks / Terminal / Status]
  PANEL -->|bin/rex-probe, bin/rex-act| BRIDGE[bin/rex-bridge]
  BRIDGE -->|rex.control.v1 websocket| SERVER[Rex server]
  PANEL -.->|transport fallback| CLI[rex CLI]
  CLI -->|unix socket| SERVER
  SERVER --> SESS[Sessions, windows, blocks]
  SESS --> TERM[Terminal blocks: format / write / process / program_status / program_resume_records]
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

## Program resume (OSC 7577) — and the redaction rule

A program running in a Rex terminal can report how to resume it
(`claude --resume <id>` is the built-in case). The server keeps
one record per reporting program; a restart restores the session
tree from its snapshot and runs the record marked **chosen** —
but only when a **trust rule** covers it. Without a rule the
record is kept as data, the terminal comes back as a shell, and
the server's log says why (`not_trusted`, with the program's
name, never its command).

The panel shows this surface in full: per session in the
Sessions seat, per block in the Terminal seat, and through two
new reads — `bin/rex-bridge resume <session_id> <block_id>` and
`bin/rex-act resume <session_id> <block_id>`.

Resume records can hold secrets — the server's own schema warns
that a command may carry a token passed as a flag, and that the
environment is read only for trusted records because "a value
can hold a secret". So every read this plugin makes is shaped
before anything displays it: secret-bearing arguments are
masked (`•••`), the program-reported fuller command is never
carried (only whether it differs), and the environment rides
as variable **names** only. The raw record never reaches the
panel, a log, or a receipt.

## Destructive actions — read this first

This panel can **destroy a session** and **close a block**. Per
the fleet's capability color law, its header therefore runs
**maroon** (the "?" badge), and each destructive action defaults
to human auth: a first tap arms it (the button says so), a second
tap within five seconds fires it. Nothing destructive runs any
other way.

**Stopping the Rex server is not in this panel** — `server.stop`
is deliberately not a verb in `bin/rex-act`, and `bin/rex-bridge`
refuses the method itself, one layer down. The server belongs to
the box; this plugin never starts or stops it, and never enables
Rex's built-in Tailscale or pairs a device.

## Polling

The panel polls the server every 5 seconds **only while it is
open**. Closed, the plugin is silent: no background heartbeat, no
timer in the service or the bar widget. (The fleet learned this
the hard way; the rule is structural here, not a setting.)

## Honest seams

- The panel is a client of the Rex server, socket first. A call
  the server refuses reads as a failed action with the server's
  own message, never as invented data; a call that cannot reach
  the server falls back to the CLI, and the Server seat says
  which path served the probe.
- Files blocks (`com.superlogical.fs`) describe no directory
  listing method — their API is byte transfer (`download_begin` /
  `upload_begin`). The directory browser therefore appears on
  blocks whose own API describes `list_dir` (the terminal does).
- The Terminal seat reads a block's screen as text (`format`);
  rich rendering (HTML/VT, the live data stream) is not in the
  panel. The bridge can mint a stream ticket (`data.connect`);
  a full `rex.data.terminal.v1` stream client is not built.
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
  tree incl. detached blocks, creator enumeration,
  program-status board, the redacted resume section, counts,
  transport mode).
- `bin/rex-act` — the panel's verbs (reads, the v0.2.0 spawn and
  inspect verbs, the v0.4.0 `resume` read, + the two destructive
  acts; no server-stop verb exists).
- `bin/rex-bridge` — the socket client binary (built from
  `bridge/`; not in git — build it per `BUILD.md`). Its
  subcommands: `call`, `ping`, `config`, and (v0.4.0) `resume` —
  the redacted program-resume read.
- `bridge/` — the bridge's Rust crate (std-only).
- `bin/rex-state` — panel UI state, persisted by the panel.
- `bin/rex-update-check`, `bin/rex-plugin-update` — the
  SOM-DOC-11016 update contract, check and apply.
- `tests/` — the data-layer suite (fake `rex` on PATH + a fake
  wire-protocol socket server) and the QML load gate.
- `BUILD.md`, `BUILD-NOTE.md`, `BUILD-NOTE-V020.md` — how it was
  built and exercised.
