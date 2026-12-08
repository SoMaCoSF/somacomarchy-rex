<!-- SOM-DOC-11140-v1.0.0 -->
<!-- Ghost Catalog: SOM-DOC-11140 | somacomarchy.rex | SoMaCoSF -->

# BUILD NOTE — v0.4.0: session resume fully handled

## Top header

- **Stamp:** SOM-DOC-11140 (pre-assigned, ledgered). Plugin
  `somacomarchy.rex` v0.3.0 → **v0.4.0**. Founder directive
  2026-12-07: all session resume is handled in our plugin.
- **BUILDER** (who can build it, exact commands):
  ```sh
  cd ~/workspace/omarchy-plugin/somacomarchy-rex
  cd bridge && cargo build --release && cp target/release/rex-bridge ../bin/
  # install on OMEN-02: copy the tree to
  # ~/.config/omarchy/plugins/somacomarchy.rex, then on the box:
  cd ~/.config/omarchy/plugins/somacomarchy.rex/bridge
  cargo build --release && cp target/release/rex-bridge ../bin/
  OMARCHY_PATH=/usr/share/omarchy omarchy-shell shell rescanPlugins
  ```
- **VALIDATOR** (who can validate it, exact commands):
  ```sh
  cd ~/workspace/omarchy-plugin/somacomarchy-rex
  python3 -m unittest discover -s tests     # data layer + QML gate
  cd bridge && cargo test                    # bridge protocol + shaping
  # on the box: bin/rex-update-check must read "current" (0.4.0 = 0.4.0),
  # and bin/rex-probe's resume section must match the live server.
  ```
- **THE MATH** (the exercise, re-derivable from the receipts
  below): sessions before restart = 3 (keepalive + discovery +
  exercise); sessions after = the same 3 IDs and labels,
  keepalive entry identical. Server instance changed (pid
  1290187 → 3583244, instance 2d7abba1… → fe4f9371…), so the
  identity was proved across a real restart, not a re-read.
  Restore log: `sessions=3 skipped_sessions=0 skipped_blocks=0
  clean_shutdown=true`; `blocks=3 … fresh_blocks=0`. Resume
  records set = 3, chosen = 3, trusted = 0 → relaunches = 0,
  measured two ways: the marker runs log held 2 lines before
  the restart and 2 after, and the server logged each record
  `not trusted … reason=no_rule` at set time. Post-restart
  record reads on the restored blocks = 0 records (records are
  restart-consumed — see seams). Redaction: the exercise token's
  occurrences in the new verbs' output = 0, `command_masked`
  true on the record that carried it. Version equality:
  installed (box manifest) = upstream (GitHub main) = registry
  (fleet.json rex row) = 0.4.0.

## What was built

```mermaid
flowchart LR
  PROG[Program in a Rex terminal] -->|OSC 7577 report| SRV[Rex server: resume record]
  SRV -->|block.method program_resume_records| BR[rex-bridge resume]
  SRV -->|same method| ACT[rex-act resume]
  SRV -->|same method, every probe cycle| PROBE[rex-probe resume section]
  BR --> SHAPE[Shaping: mask secret args, drop reported_command, env as names]
  ACT --> SHAPE
  PROBE --> SHAPE
  SHAPE --> PANEL[Panel: Sessions summary line + Terminal resume section]
```

1. **Bridge** (`bridge/src/main.rs`, crate 0.4.0): new
   subcommand `rex-bridge resume <session_id> <block_id>` —
   one connection, attach-first, `program_resume_records`,
   printed as `{"ok":true,"via":"socket","resume":{...}}`
   with the records shaped redacted. The generic `call` path
   is unchanged (raw, as it already was for program_status).
2. **Probe** (`bin/rex-probe`): new top-level `resume` section
   — one entry per terminal block {session, block, has_record,
   records (shaped), chosen, resume_error} — and counts
   `resume_records` (all records) and `resumable_blocks`
   (blocks whose chosen record is trusted: the only blocks a
   restart would actually run a program in).
3. **Act** (`bin/rex-act`): new verb `resume <session_id>
   <block_id>` returning the same shaped object.
4. **Redaction, one rule in both implementations** (Rust
   `redact_command`/`shape_resume_records`, Python mirror):
   the program element is never masked; the value after a
   secret flag (`--token`, `--api-key`, `--password`,
   `--auth*`, `--*secret*`, `--*credential*`, `*-key`) is
   masked; a `KEY=value` argument with a secret key keeps the
   key and masks the value; a bare opaque token (≥20 chars of
   the credential alphabet with letters and digits, or a known
   provider prefix) is masked. Mask = `•••`.
   `reported_command` is never carried — only
   `reported_differs`. Env rides as `env_names` + `env_count`;
   values never leave the shaping. This binds panel display,
   logs, and receipts, per the enumeration's warning and the
   server schema's own "don't log it".
5. **Panel**: Sessions seat — one resume summary line per
   session (record count, chosen program, trust verdict, cwd;
   or "no program has reported how to resume it"). Terminal
   seat — a Program resume (OSC 7577) section per block:
   per-record lines (program, chosen, trusted/rule or
   untrusted reason, redacted command, cwd, reported_at; env
   as "restart would set: NAME, NAME (values never shown)"),
   and an explicit no-record line. `Probe.qml` exposes the
   section; `refreshTerminal()` reads the resume verb beside
   screen/procs/status.
6. **Panel reconnect**: nothing new to build and nothing
   cached — the probe's existing open-only 5 s cycle re-reads
   sessions, records, and the board from the live server, and
   `onProbeLanded` clears a dead selection. After a restart
   the panel shows the restored tree and the records' true
   post-restart state (empty — see seams), never a stale copy.
   Closed, the panel stays silent (fleet law, unchanged).

## Audit table — the resume surface, every method and event

| Surface | Where handled | State |
|---|---|---|
| `session.list` / `session.view` / `session.list_blocks` (restore read path) | rex-probe, since v0.1.0 | exercised live before/after the restart |
| `session.attach` / `attach_all` / `bootstrap` (reattach) | bridge attach-transparent call path | graded in cargo + socket suites (attach precedes session-scoped calls) |
| `session.detach` | server semantics: the session keeps running server-side; the panel never detaches explicitly | covered by restore; no verb needed |
| `client.undo_close` | **gap, recorded**: no panel surface. The server keeps blocks a client closed with `undoable` for ~1 min; our close-block path (v0.1.0, unchanged) does not set it | open, named |
| `block.method program_resume_records` (OSC 7577) | **new in v0.4.0**: bridge `resume`, rex-act `resume`, probe `resume` section, Sessions + Terminal seats | built, suite-graded, exercised live |
| event `program_resume_changed` | not subscribed — the panel polls by fleet law; the event is server-redacted by design (command and env omitted), so the poll read is strictly richer | by design |
| `block.method program_status` (OSC 7501) | board + `rex-act status`, since v0.1.0 | re-verified live in this exercise (verb answered on the exercise block; board counts consistent) |
| events `program_status_changed` / `program_status_removed` | same polling posture as v0.1.0 | unchanged |
| terminal `process` method | `rex-act procs`, since v0.1.0 | unchanged |
| fs blocks: `download_begin` / `upload_begin`, 0 events | **n/a with evidence**: byte transfer has no resume record (enumeration: 2 methods, 0 events) | n/a |
| tunnel blocks: `info`; event `connection_requested` | **n/a with evidence**: connections are made per connection by the connecting side; no server-side resume record exists | n/a |
| onboarding blocks: `set_step` / `state`; event `step_changed` | **n/a with evidence**: its step is server-side state read through `state`, not a resume record | n/a |
| `server.stop` | refused by the bridge, absent from rex-act (fence held) | the exercise restart used the vendor CLI from the operator shell, never the plugin |

## Live exercise receipts (OMEN-02, installed v0.4.0 bytes)

- Before: server pid 1290187, instance
  2d7abba1-8f90-41d0-ae85-efbbfb48c7c4, tailscale running;
  sessions = witness-keepalive
  `session:01a25202-4bfc-71c8-85d4-f48c1f08223e` +
  resume-discovery `session:01a25380-af59-7903-8c60-f49c78ff1dcf`.
- Exercise session `session:01a2538d-c1fe-70c9-bfb7-0b7b09380bcc`
  created through the installed `rex-act create-session`. In
  its terminal, a marker program (`/tmp/rex-probe-program.sh`,
  appends one line per run to `/tmp/rex-resume-runs.log`)
  reported its resume record by OSC 7577; in a second terminal,
  an emitter reported a command carrying a fake `--api-key`
  value.
- Read back through the NEW installed verbs: marker record —
  program `rex-probe-program.sh`, chosen true, cwd
  `/home/vector`, owner pid 3576229 (matches the runs log),
  untrusted_reason `no_rule`. Redaction record — command
  `[/tmp/emit-resume.sh, --api-key, •••, --mode, fast]`,
  `command_masked: true`, and the fake token appears 0 times
  in the output. `rex-act resume` and `rex-bridge resume`
  agree; `rex-act status` (OSC 7501) answered on the same
  block; the installed probe reported `resume_records: 3`,
  `resumable_blocks: 0`.
- Restart: `rex server stop` from the operator shell (vendor
  CLI; the bridge and panel refuse this by construction),
  socket gone, one `rex api call server.version` autostart
  poke → new instance pid 3583244 /
  fe4f9371-547e-440a-b5fa-c743ed0547d3.
- After: `session.list` = the same 3 sessions, IDs and labels
  identical, keepalive untouched. Server log:
  `restored saved sessions sessions=3 skipped_sessions=0
  skipped_blocks=0 kept_blocks=0 clean_shutdown=true`;
  `started restored blocks blocks=3 skipped_blocks=0
  fresh_blocks=0`. Runs log: 2 lines before, 2 after —
  no relaunch, exactly what trusted = 0 predicts. The
  restored marker terminal's screen reads as a fresh shell
  prompt.
- Record fate, measured: post-restart
  `program_resume_records` on the restored blocks returns [].
- Tailscale: the fresh CLI-autostarted instance came up
  `disabled` (it does not self-restore the leg in this run
  posture); restored with the installed `rex-act ts-enable
  true` → `running`, `allow_tailnet_members: true`. Final
  box state = initial box state: one session (keepalive),
  tailscale running.
- Cleanup: both exercise sessions destroyed through the
  installed verb; final `session.list` = witness-keepalive
  only.

## Suites (final bytes)

- VM: `python3 -m unittest discover -s tests` — 31 tests OK
  (incl. the QML load gate on the edited Panel.qml/Probe.qml,
  run against the fleet rig). `cargo test` — 13/13.
- Box: `cargo test` — 13/13 on the box-built bridge.
- Install: 38/38 installed files sha256-identical to the
  shipped tree; staged `bin/rex-bridge` identical to the
  box-built release binary (sha256
  3fe1fee9cfbdd9da39549cda26c74aeb241fedb2f5c769eb75f3143886a4342a).
- Publish: code commit `6a0434e` on SoMaCoSF/somacomarchy-rex
  main; box `rex-update-check` at 2026-12-07T19:51:06-07:00
  returned `"state": "current"` (installed 0.4.0, upstream
  0.4.0). Fleet registry rex row → 0.4.0 (backup
  `fleet.json.bk-11140`).

## Honest seams

- **The relaunch half is proven to its boundary, not through
  it.** No trust rule exists on the box, and this build did
  not manufacture one: writing a `resume.trust` rule into
  `~/.config/rex/init.lua` changes the server's security
  posture to make the exercise pass. What is proven: report →
  record → verdict → restart → restore, with the server's own
  log giving the disposition (`not_trusted`, `no_rule`) for
  every record. Built-in trusted coverage today is Claude
  Code via the hook `rex skill setup` installs; a live
  trusted relaunch still needs a real Claude Code session in
  Rex across a restart, or the founder's word to add a rule.
- **Resume records do not survive as readable data.** They
  are restart-consumed: evaluated at restore, run if trusted,
  and the restored block starts with an empty record set (a
  relaunched program reports a fresh one). The panel shows
  this truthfully — a restored block reads "no program has
  reported" — which is the server's semantics, measured, not
  a panel gap.
- **Tailscale does not self-restore** on a CLI-autostarted
  instance (measured `disabled` after this restart; the
  running server is CLI-autostarted, the systemd user units
  are inactive). The plugin's Settings verbs restore it; the
  posture itself is a box decision, not this build's.
- **Visual rendering of the new UI is UNVERIFIED** — the
  Sessions resume line and the Terminal resume section load
  under the QML gate and read the graded data shapes; how
  they render on the box is the founder's grade.
- Pre-existing, flagged not fixed: the README's seat list
  still says "five seats" and omits the Settings seat
  (stale since v0.3.0).
