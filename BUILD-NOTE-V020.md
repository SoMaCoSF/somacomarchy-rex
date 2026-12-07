<!-- SOM-DOC-11119-v1.0.0 -->
<!-- Ghost Catalog: SOM-DOC-11119 | somacomarchy.rex | SoMaCoSF -->

# BUILD-NOTE — somacomarchy.rex v0.2.0, the spawn layer

## Top Header

- **STAMP:** SOM-DOC-11119-v1.0.0 · plugin `somacomarchy.rex` ·
  version 0.2.0 · founder order 2026-12-07 ("the plugin should be
  able to spawn panels to the rex server via their api — whatever
  panel/sources they can stream/make we should be able to also —
  enumerate them and build them"). Extends v0.1.0
  (SOM-DOC-11115) in the same repo; nothing from v0.1.0 was
  removed.
- **BUILDER:** the plugin tree plus one compile step — the
  bridge, a std-only Rust crate (zero registry dependencies, so
  the build is identical on the VM and the box):
  ```sh
  cd ~/workspace/omarchy-plugin/somacomarchy-rex
  export PATH="$HOME/.cargo/bin:$PATH"
  cd bridge && cargo test && cargo build --release
  cp target/release/rex-bridge ../bin/rex-bridge && cd ..
  python3 -m unittest discover -s tests -v        # must be green
  # install on OMEN-02 (SSH over the Tailscale tunnel):
  tar czf /tmp/rex-v020.tar.gz --exclude=.git \
    --exclude=bridge/target --exclude=__pycache__ \
    --exclude=tests/__pycache__ --exclude=bin/rex-bridge .
  scp -i /home/hatch/.ssh/id_ed25519 -o IdentitiesOnly=yes \
    -o "ProxyCommand=python3 ~/workspace/tools/ssh-proxy-connect.py %h %p" \
    /tmp/rex-v020.tar.gz vector@100.79.135.28:/tmp/rex-v020.tar.gz
  # then, on the box:
  cd ~/.config/omarchy/plugins/somacomarchy.rex
  tar xzf /tmp/rex-v020.tar.gz
  export PATH="$HOME/.cargo/bin:$PATH"
  cd bridge && cargo build --release
  cp target/release/rex-bridge ../bin/rex-bridge && cd ..
  export OMARCHY_PATH=/usr/share/omarchy WAYLAND_DISPLAY=wayland-1
  omarchy plugin validate ~/.config/omarchy/plugins/somacomarchy.rex
  omarchy plugin enable somacomarchy.rex
  omarchy-shell shell summon somacomarchy.rex
  ```
- **VALIDATOR:** re-derive every claim below with:
  ```sh
  cd ~/workspace/omarchy-plugin/somacomarchy-rex
  python3 -m unittest discover -s tests -v
  #   -> 18 tests OK on the VM (QML load gate runs where the
  #      qml-rig sibling exists; on the box it skips, stated)
  cd bridge && cargo test
  #   -> 9 tests OK (JSON + WS vectors, fake-socket protocol)
  # on the box, against the installed copy, through the BRIDGE:
  cd ~/.config/omarchy/plugins/somacomarchy.rex
  bin/rex-bridge ping            # {"ok":true,"via":"socket",...}
  REX_TRANSPORT=bridge bin/rex-probe | python3 -m json.tool | head -40
  #   -> "transport": {"mode": "bridge", "fallbacks": 0},
  #      "creators": all four creators with flavors + methods
  REX_TRANSPORT=bridge bin/rex-act creators
  omarchy plugin validate ~/.config/omarchy/plugins/somacomarchy.rex  # rc 0
  ```
- **THE MATH — (1) the enumeration** (live from the box,
  2026-12-07, Rex 1.0.1, api_revision 31, `block_creator.list` +
  `session.describe_block` on live instances; the panel renders
  exactly this from the API at runtime — nothing about a creator
  is hardcoded in the panel):

  | Creator | Flavors (option keys) | Block methods (count) |
  |---|---|---|
  | com.superlogical.terminal | shell (shell, command, args, login, interactive, cwd, path_prepend, env, size, theme, initial_input, exit) | 20: blob_read, clear, clipboard_read, download_begin, format, input_mode, list_dir, modes, ports, process, program_resume_records, program_status, pwd, reset, resize, set_theme, size, title, upload_begin, write |
  | com.superlogical.fs | fs (working_dir) | 2: download_begin, upload_begin |
  | com.superlogical.tunnel | dial (host, port, path, client_address); listen (address, port, path, ssh_agent, client_target) | 1: info |
  | com.superlogical.onboarding | onboarding (step) | 2: set_step, state |

  Spawn/placement arithmetic, all verified live: a spawn is one
  call — `session.new_block` (detached: runs, answers methods,
  in no window), `session.new_window` (any flavor as the window
  layout), or `session.new_split` (requires `direction` +
  `side`). A detached block is placed by one
  `session.move_block` beside a placed anchor. Reads:
  `session.view` shows placed blocks only; `session.list_blocks`
  is the read that sees detached ones; `session.describe_block`
  returns a live block's own method/event schemas.

  **(2) the verb → path mapping.** Every panel call rides the
  socket bridge when the bridge answers; the CLI is fallback
  only, and only for transport failures (never for a server
  refusal — the refusal is the answer):

  | Path | What rides it | Why |
  |---|---|---|
  | Socket (`bin/rex-bridge`, rex.control.v1) | Every control verb: server.*, session.* (list/view/create/destroy/new_window/new_block/new_split/move_block/list_blocks/describe_block), block_creator.list, block.method (all block methods incl. format/write/program_status/list_dir/info/state), data.connect (ticket) | The protocol covers the whole control API; verified verb by verb against the live server |
  | CLI (`rex api call`) | (a) Fallback for any control verb when the socket is unreachable; (b) the bridge's own one-shot autostart poke when the server is down (the CLI's `--autostart` route, exactly once); (c) the actual data streams (rex.data.terminal.v1 / rex.data.bytes.v1) if a future surface consumes a ticket | (a) availability; (b) the server exits when empty, so something must restart it — the CLI is the server's own documented starter; (c) the stream client is not built (see Honest gaps) |
  | Refused in the bridge itself | `server.stop` | The panel never stops the server (v0.1.0 law); the refusal now lives one layer down so no bridge caller inherits the verb |

```mermaid
flowchart TD
  P[Panel.qml — Blocks seat] -->|spawn / inspect / browse| RA[bin/rex-act]
  PR[Probe.qml] --> RP[bin/rex-probe]
  RA --> T{transport}
  RP --> T
  T -->|socket first| BR[bin/rex-bridge — Rust, rex.control.v1]
  T -.->|transport failure only| CLI[rex CLI]
  BR -->|websocket over unix socket| S[Rex server 1.0.1]
  CLI --> S
  S --> C[block_creator.list — 4 creators]
  S --> SP[session.new_block / new_window / new_split / move_block]
  S --> D[session.describe_block — per-block API]
```

## What v0.2.0 adds

1. **`bridge/` + `bin/rex-bridge`** — the wire protocol,
   discovered from the box (the CLI is the reference; the framing
   was pinned by observing the CLI's own socket traffic shape and
   confirming each envelope against the live server): WebSocket
   upgrade on `/api/control` with subprotocol `rex.control.v1`,
   a JSON hello/welcome handshake (api_revision 31), request
   envelopes `{"type":"request","id":"control-N","method":M,
   "payload":{...}}` (the arguments ride in `payload`), responses
   matched by id with `{"type":"event",...}` frames skipped, and
   a mandatory `session.attach` before session-scoped methods
   (the server answers 409 otherwise) which the bridge performs
   transparently. The crate is std-only: hand-rolled JSON,
   WebSocket framing, SHA-1/base64 for the handshake. Exit
   contract: 0 = the server answered (success or refusal, the
   JSON says which), 3 = transport failure, 2 = bad usage.
2. **Probe/act transport switch** — `rex-probe`'s `rex_call`
   (which `rex-act` imports, so both switch together) tries the
   bridge first, falls back to the CLI on transport failure
   only, and reports the serving path in the probe object's new
   `transport` field. `REX_TRANSPORT=bridge|cli` forces a path.
3. **Enumeration in the contract** — the probe calls
   `block_creator.list` and shapes it as `creators` (names,
   titles, descriptions, flavors with sorted option keys, sorted
   method names); per session it also calls
   `session.list_blocks` and merges the blocks no window holds
   as `detached_blocks` (board and counts include them).
4. **New `rex-act` verbs** — `creators`, `describe-block`,
   `spawn-block`, `spawn-window`, `spawn-split`, `place-block`,
   `block-method`, `list-dir`, `tunnel-info`, `block-state`,
   `data-ticket`. Spawn trailing args: label unless the arg
   starts with `{`, then it is the options JSON.
5. **The Blocks tab** — fifth seat. Creators render live from
   the probe's enumeration; each flavor spawns into the picked
   session as a window, a split, or a detached block, with an
   optional shared label and options-JSON field (the tab states
   plainly that e.g. tunnel.dial needs a host or a path). The
   inspector lists every block (placed + detached), describes
   the picked one, and offers only what its own API describes:
   no-arg method calls (info and state route to their named
   verbs), and a directory browser when the described methods
   include `list_dir`. A detached inspected block can be placed
   beside any placed block of its session. The Sessions tree
   shows detached blocks with a Terminal shortcut for detached
   terminals and an Inspect shortcut into the Blocks tab; the
   Terminal tab's picker includes detached terminals.

## Correction recorded

The task brief assumed fs blocks would carry a `list_dir`
browser. They do not: a live fs block describes exactly
`download_begin` + `upload_begin` (verified live, and
`list_dir` on one answers `method not found`, 404). `list_dir`
is a **terminal** method. The browser is therefore method-driven
— it appears for any block whose described API includes
`list_dir` — and the exercise below exercises it on a terminal
block. Fs content access rides `download_begin` tickets on the
`rex.data.bytes.v1` stream (the seam under Honest gaps).

## Live exercise receipts (OMEN-02, 2026-12-07, all through the bridge)

Installed v0.2.0 over v0.1.0 at
`~/.config/omarchy/plugins/somacomarchy.rex/` (8 files
sha256-verified against the repo tree; `omarchy plugin validate`
rc 0; enable rc 0; summon rc 0; no new QML warnings in the shell
journal on final bytes — one anchors warning during install was
from the shell loading the tree mid-extraction). The bridge was
built on the box from the installed `bridge/` and
`bin/rex-bridge ping` answered over the socket
(`rex_version 1.0.1`, api_revision 31).

Exercise (every call with `REX_TRANSPORT=bridge`; the probe
reported `transport: {mode: bridge, fallbacks: 0}` at every
checkpoint):

- `create-session bridge-exercise` →
  `session:01a251f8-385e-77b9-a446-e0948da4b609`, one initial
  terminal window.
- Spawned **every enumerated creator**: terminal via
  `spawn-window` (ex-term), fs via `spawn-block` detached
  (ex-fs), tunnel dial via `spawn-block` detached with options
  `{"host":"127.0.0.1","port":9}` (ex-dial), tunnel listen via
  `spawn-split` (ex-listen), onboarding via `spawn-window`
  (ex-onb). Probe then read: 3 windows, 6 blocks, 2 terminal
  blocks; placed = shell, ex-term, ex-listen, ex-onb; detached =
  ex-fs, ex-dial; creators = fs (2 methods), onboarding (2),
  terminal (20), tunnel (1).
- `describe-block` on ex-fs → methods `[download_begin,
  upload_begin]`, placement detached (the correction above). On
  ex-term → 20 methods, `list_dir` present.
- `list-dir` on ex-term: root listing of `/home/vector`
  (`.config`, `.local`, `Downloads`, …), then
  `/home/vector/.config` (`alacritty`, `autostart`, `btop`, …).
- `tunnel-info` on ex-listen → `{flavor: listen, address:
  127.0.0.1:43027, connections: 0}`. `block-state` on ex-onb →
  `{generation: 0}`.
- `place-block` ex-fs beside ex-term → created split
  `split:01a251f8-5516-7969-b8fe-a30f72347467`; the next probe
  showed detached = only ex-dial.
- Terminal write + readback: `write` of `echo
  BRIDGE-EXERCISE-OK\n` → 24 bytes; `screen` contained the
  marker.
- `data-ticket` on ex-term → ticket issued, `expires_in_ms`
  60000.
- `destroy-session` → ok; final probe: 0 sessions, transport
  still bridge with 0 fallbacks.

Suites on final bytes: VM — Python 18/18 OK (incl. the QML load
gate, rig present), cargo 9/9 OK. Box — Python 18 tests OK with
the QML gate skipped (no qml-rig beside the installed tree;
stated skip), cargo 9/9 OK.

## Honest gaps

- **Visual acceptance UNVERIFIED.** The panel loads on the box
  (validate rc 0, summon ok, journal clean on final bytes) and
  the QML load gate passes under the rig, but no one has seen
  the Blocks tab rendered. That grade is the founder's, on his
  box, as with v0.1.0.
- **Stream client not built.** The bridge mints data tickets
  (`data.connect` → `{ticket, expires_in_ms: 60000}`, verified
  live), but a full `rex.data.terminal.v1` / `rex.data.bytes.v1`
  stream client is not implemented: the ticket is the seam, and
  anything consuming a stream still rides the CLI path. The
  panel's terminal remains the server's text `format` read.
- **The directory browser is read-only and name-driven.** It
  lists entries and descends by name; clicking a file's name
  asks the server to list it and surfaces the server's refusal
  as the notice. Entry kind is not in the `list_dir` reply the
  server gives, so the browser does not pretend to know files
  from directories.
- **Spawn errors are the server's.** A flavor spawned without
  options it needs (e.g. tunnel.dial with neither host nor path)
  fails at the server with its message (`dialer needs a host or
  a path`, 400) and the panel shows that message verbatim; the
  panel does not pre-validate options against the flavor schema
  in v0.2.0.
- **Detached terminal board reads** ride `program_status` like
  placed ones; a detached block in a session the panel has not
  attached to is still read through the same probe path — no
  separate handling was needed, and none was invented.
