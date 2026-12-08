<!-- SOM-DOC-11115-v1.0.0 -->
<!-- Ghost Catalog: SOM-DOC-11115 | somacomarchy.rex | SoMaCoSF -->

# Rex — the Omarchy interface to the Rex server

Rex (Superlogical) is the multiplexer for all work: one background
server owns every session, window, and terminal, and clients attach
to it. This plugin is the Omarchy interface to that server — a bar
widget that shows the server's state at a glance, and a panel with
seven seats:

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
- **Logs** — the restart's own witness (v0.4.1): the standup
  statement pinned first, then the plugin's append-only receipts
  log (every act, restart detection, Tailscale check, resume
  verdict — filterable), then a masked tail of the server's own
  log. Both tails are read when the seat opens; nothing reads in
  the background.
- **Settings** — the server's connection config (v0.3.0):
  built-in Tailscale (state, sign-in link, enable/disable behind
  the two-tap confirm), pairing state, server identity,
  listeners.

Since v0.2.0 the panel drives the server through `bin/rex-bridge`,
a small Rust client of the server's own wire protocol
(`rex.control.v1`, a WebSocket over the server's unix socket),
via the plugin's own scripts in `bin/`. The `rex` CLI remains as
the fallback path when the socket cannot be reached. There is no
new daemon — the Rex server is the daemon.

```mermaid
flowchart LR
  BAR[Bar widget] -->|toggle| PANEL[Panel: Server / Sessions / Blocks / Terminal / Status / Logs / Settings]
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

## Desks: named seat compositions (v0.6.1)

A desk is a named layout of modules summoned as one unit.
One desk is defined today — **ando**, the comms desk: the
Ando webapp window composed with the Conversation, Main and
Hexapex panels around it, on station 2 (a dedicated yakumy
station row; DP-1 carries the desk, eDP-1 stays clear).

```
bin/rex-desk up [ando]     compose the desk
bin/rex-desk down [ando]   dismiss it: panels hidden, the
                           Ando window returned to the
                           workspace it was taken from, the
                           previous station restored
bin/rex-desk probe [ando]  per-module state, read-only
bin/rex-desk               = probe
```

The composition rides the box's existing grammar only —
`omarchy-shell shell summon`, `yakumy.station
switchStation`, the shell's `setPluginEnabled` (the desk
enables Hexapex through it when the plugin is installed but
disabled, and receipts the act), and hyprctl window moves.
No module is modified. Every up/down fires a standup
statement (SOM-DOC-11143 schema, §4 verdict math) into
`~/.local/state/omarchy/rex/desks/` and lands it in
imbuuid-mem through mem's own verbs, best-effort.
(SOM-DOC-11176.)

## Restarts: the guard, the receipts, the standup (v0.4.1)

A Rex server restart used to be something the panel merely
survived. Since v0.4.1 it is something the plugin accounts for,
in three parts:

- **The Tailscale check is part of the restart.** The probe
  remembers the server's identity and the leg's state. When a
  new instance appears, the check runs as part of that cycle:
  if the leg was running before the restart and the new
  instance reports it down, the plugin restores it through
  `server.tailscale.enable` and verifies `running` — outcome
  **restored**. If the plugin's own record shows the last
  Tailscale act was a deliberate disable from the panel, the
  leg stays down — **held-deliberate**; the guard never undoes
  a deliberate act. If the leg survived (or was never up), the
  outcome is **not-needed**. The outcome stands in the Server
  and Settings seats, next to the Tailscale state itself.
- **The receipts log.** Every `bin/rex-act` invocation, every
  restart detection, Tailscale check, and resume-verdict change
  appends one JSON line to
  `~/.local/state/omarchy/rex/receipts.jsonl`. Details are
  structural — ids, counts, option keys; terminal input is a
  byte count, never text; anything free-form passes through the
  same masker as the resume records. The Logs seat reads this
  log and the server's own log (masked the same way) — on open
  and on Refresh only.
- **The standup statement.** On each restart detection the
  plugin composes a structured statement (schema 1): the
  plugin and its version, the restart (old instance → new),
  prior state, post-restart state, sessions restored, the
  Tailscale check outcome, the resume verdicts standing, and
  what is unknown. It lands in the probe output, pinned at the
  top of the Logs seat, and as a receipts line — and it is
  written to **imbuuid-mem** through mem's own verbs
  (`mem-kind add` once for the `standup` kind, then
  `mem-add --kind standup --source somacomarchy.rex`) whenever
  the box carries that install, so the box's agent can
  self-assess from it. Where mem is absent the statement says
  so, and the write is pending the fleet standup standard
  (SOM-DOC-11143), for which this statement is the reference
  shape.

## The control bar (v0.7.2)

A persistent bar at the bottom of the panel, under every seat.
Its standing line is composed by one read — `bin/rex-act
bar-read` — from the desk probe (`bin/rex-desk probe`), the
fleet panels (the shell's `listPlugins` plus the compositor's
window titles), the walkie read model, Blip's registry standing,
and the Ando standing mirror
(`<plugin state dir>/ando-standing.json`; absent is a normal
state, shown as "no mirror"). Every leg degrades in its own
place on the line.

Its buttons actuate, through `bin/rex-act`: **Desk up / Desk
down** (delegated to `bin/rex-desk`), one **summon/hide toggle**
per allowlisted fleet panel (witnessed by window title), a
**Call** button per enrolled walkie peer, the **video
escalation** (the Walkie seat's own two-tap arm — the gate
state stands on the button's face), **End video** while a
session is live, and **Blip** through Blip's own IPC door
(`omarchy-shell nixfred.blip app`) — when Blip is not installed
the button says so and the verb fails honestly. After every
bar act the bar re-reads, and the act's outcome lands in the
panel notice. (SOM-DOC-11182.)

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
the box; this plugin never starts or stops it. Tailscale
enable/disable lives in the Settings seat behind the same
two-tap confirm (v0.3.0) — and, since v0.4.1, in the restart
guard below. The panel does not pair devices.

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
  transport mode, and the v0.4.1 watch sections: `ts_guard` and
  `standup`). The watch code lives here too — the guard state,
  the receipts log, `mask_text`, the standup composer and the
  mem writer — and `bin/rex-act` imports it, one data path.
- `bin/rex-act` — the panel's verbs (reads, the v0.2.0 spawn and
  inspect verbs, the v0.4.0 `resume` read, the v0.4.1
  `server-log` and `receipts` log reads, + the two destructive
  acts; no server-stop verb exists). Every invocation appends
  its receipt.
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
