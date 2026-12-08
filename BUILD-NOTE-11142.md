<!-- SOM-DOC-11142-v1.0.0 -->
# BUILD-NOTE-11142 — v0.4.1 the Tailscale check joins the restart; the Logs seat; the standup

> **STAMP:** SOM-DOC-11142 (pre-assigned by Prime, ledgered before
> dispatch) · plugin `somacomarchy.rex` **0.4.1** · server Rex
> 1.0.1 (Superlogical), API revision 31 · exercised live on
> OMEN-02 2026-12-07.
> **BUILDER:** `cd ~/workspace/omarchy-plugin/somacomarchy-rex` —
> Python + QML edits only; the bridge is unchanged in this
> version. Bridge (unchanged, rebuilt for the install):
> `cd bridge && cargo build --release && cp target/release/rex-bridge ../bin/`.
> Install: copy the git-tracked tree to
> `~/.config/omarchy/plugins/somacomarchy.rex` on OMEN-02, build
> the bridge there, then
> `OMARCHY_PATH=/usr/share/omarchy omarchy-shell shell rescanPlugins`.
> **VALIDATOR:** `python3 -m unittest discover -s tests` (VM and
> the box's installed tree) · `cd bridge && cargo test` ·
> `sha256sum -c` the tracked file list against the installed
> tree · Exercise A below, on the installed bytes: seed probe →
> `rex server stop` + `rex api call server.version` poke → probe
> (expect outcome **restored**, leg `running`, no manual
> ts-enable) → `bin/rex-act ts-disable` → restart → probe (expect
> **held-deliberate**, leg still `disabled`) → `bin/rex-act ts-enable true`
> → leg `running`, keepalive identical.
> **THE MATH:** restart #1 — instance `fe4f9371…` → `cf5cbd81…`;
> sessions before 1 (witness-keepalive) = after 1, restored 1;
> leg: prior `running`, new instance `disabled` → guard enable →
> verified `running` (outcome **restored**); resume records 0,
> resumable 0 (the keepalive is a bare shell — the 11140
> finding). Restart #2 — deliberate disable on record (panel,
> 2026-12-07T20:04:36-07:00) → outcome **held-deliberate**, leg
> `disabled` → `disabled`, zero enables issued. Receipts after
> restart #1: 7 lines = act 3 + restart 1 + ts-check 1 +
> standup 1 + mem 1. Redaction invariant, suite-graded: 0
> occurrences of the fixture secrets in receipts output or in
> the server-log tail. Install: 32/32 tracked files
> sha256-identical; box bridge build byte-identical to the VM
> build (`b8d3ab2d…`). Version equality: installed = upstream =
> registry = 0.4.1.

Two founder directives (2026-12-07), plus the mid-work standup
steering, built as one version:

- **(A) The Tailscale check is part of the restart.** v0.4.0's
  side finding was that a vendor-CLI restart brought the server
  back with its Tailscale leg disabled, and a human restored it
  by hand. Now the probe persists the server identity and the
  leg's state every cycle; the first cycle that sees a new
  instance runs the check inside that same cycle.
- **(B) Prominent logging.** A first-class Logs seat: the
  standup pinned first, the plugin's append-only receipts log
  (filterable), and a masked tail of the Rex server's own log —
  read on open/refresh only, no background heartbeat (fleet law).
- **The standup statement.** On every restart detection the
  plugin composes a structured statement (schema below) and
  lands it in the probe output, pinned in the Logs seat, as a
  receipts line, and in **imbuuid-mem through mem's own verbs**.

```mermaid
flowchart TD
  P[rex-probe cycle] --> ID{instance_id changed?}
  ID -->|no| PERSIST[persist guard: instance, ts state, session count]
  ID -->|yes| RLOG[receipt: restart detected]
  RLOG --> CHK{check: prior running? last act a panel disable?}
  CHK -->|leg lost by the restart| EN[server.tailscale.enable + poll] --> RES[outcome: restored]
  CHK -->|deliberate disable on record| HELD[outcome: held-deliberate]
  CHK -->|leg survived / never up| NN[outcome: not-needed]
  RES --> STAND[compose standup]
  HELD --> STAND
  NN --> STAND
  STAND --> LAND[probe JSON · Logs seat pin · receipts line · mem-add]
```

## The guard (Part A) — semantics

State lives in the plugin state dir
(`~/.local/state/omarchy/rex/guard-state.json`): the last seen
server `{instance_id, pid, started_at, session_count}`, the last
probed Tailscale state, the persisted allow flag, and
`last_act` — the last Tailscale act **this plugin** performed,
recorded by `bin/rex-act` at the moment it performs it
(`{verb: enable|disable, via: panel|guard}`).

On an instance change the check decides, in order:

1. leg already `running` in the new instance → **not-needed**.
2. `last_act` is a deliberate panel disable → **held-deliberate**
   (the guard never undoes a deliberate act).
3. pre-restart state was `running` → enable through the existing
   path (`server.tailscale.enable`, persisted allow flag) and
   poll to `running` → **restored** (or **restore-failed** with
   the server's error, if the poll never lands).
4. anything else → **not-needed**.

The outcome stands where the Tailscale state already lives: a
line under the Server seat's Tailscale readout, the same line in
the Settings seat, and the probe's `ts_guard` section
(`{last_act, last_check, state_now}`). The Settings seat carries
the semantics in one sentence: the check is part of the restart;
a disable the person chose is never undone.

## The receipts log (Part B)

`~/.local/state/omarchy/rex/receipts.jsonl` — append-only, one
JSON object per line, kinds: `act` (every `bin/rex-act`
invocation: verb, read/write, ok, structural detail),
`restart`, `ts-check`, `resume-verdict` (fires on change only),
`standup` (the full statement), `mem` (the mem write's outcome).
It survives panel and server restarts — it is the restart's own
witness.

Redaction is the 11140 rule family, extended to free text as
`mask_text`: secret-named `KEY=value` pairs masked (quoted
values whole), the value after a secret-named flag masked, and a
bare high-entropy token on a server log line masked. Receipt
details are structural by construction — terminal input is a
byte count, never text; labels and paths pass through the
masker. The server log tail (newest `*.log` in
`~/.local/state/rex/servers/`, `REX_SERVER_LOG` overrides; last
512KiB read, masked line by line) is fetched by
`bin/rex-act server-log [n]`; the receipts by
`bin/rex-act receipts [n]`. The Logs seat filters receipts:
All / Restart + Tailscale / Acts / Resume.

## The standup statement — schema 1 (reference shape for SOM-DOC-11143)

**When it fires:** exactly once per detected server restart, on
the first probe cycle that sees the new instance (a panel-open
cycle, a bar read, or a manual probe — there is no daemon; see
Seams). **Where it lands:** (a) the `standup` section of
`bin/rex-probe` output, where it persists until the next
restart replaces it; (b) pinned at the top of the Logs seat;
(c) a `standup` line in the receipts log; (d) imbuuid-mem, via
mem's own verbs — kind `standup` (registered once through
`mem-kind add`), then
`mem-add --kind standup --source somacomarchy.rex --summary <one structural line> --body <statement JSON, minus the mem field>`.
The mem record's own id lands back in the statement's `mem.id`.

```json
{
  "kind": "standup", "schema": 1, "at": "<local ISO time>",
  "plugin": {"id": "somacomarchy.rex", "version": "0.4.1"},
  "event": "server-restart",
  "restart": {"from_instance": "<uuid>", "to_instance": "<uuid>"},
  "prior": {"tailscale_state": "running", "sessions": 1},
  "now": {"pid": 3772099, "started_at": "<server-reported>",
          "sessions": 1},
  "sessions_restored": 1,
  "tailscale_check": {"outcome": "restored | held-deliberate | not-needed | restore-failed",
                      "prior_state": "...", "state_before": "...",
                      "state_after": "...", "action": "enable | none",
                      "last_act": {"verb": "...", "via": "..."} | null},
  "resume": {"records": 0, "resumable_blocks": 0,
             "verdicts": [{"program": "...", "trusted": false,
                           "untrusted_reason": "no_rule"}]},
  "unknowns": ["<what the API cannot tell us, named>"],
  "mem": {"written": true, "id": "<mem record id>", "error": null}
}
```

Field notes for the standard: `sessions_restored` is the
post-restart session count when it equals the pre-restart count
(the server restores its own sessions; whether each program
relaunched is the resume records' business, and `unknowns` says
so on every statement). `verdicts` carries the redacted chosen
verdicts only — program, trusted, reason; never a command.
`unknowns` is a first-class field, not an apology: a statement
that cannot name what it does not know is not a standup. When
mem is absent from a box, `mem.written` is false and `mem.error`
names the absence; the write is then pending the fleet standard
— the statement is never written into mem's files by hand.

## Live exercise (OMEN-02, installed bytes, 2026-12-07 ~20:03–20:05 -07:00 box time)

- **Seed:** probe on the running server (pid 3583244, instance
  `fe4f9371-547e-440a-b5fa-c743ed0547d3`, the 11140 instance) —
  standup null, guard recorded leg `running`.
- **Restart #1 (positive):** `rex server stop` → "Rex server
  stopped." → `rex api call server.version` autostart poke →
  new instance `cf5cbd81…`, pid 3772099. First probe: outcome
  **restored** (`disabled` → `running`), no manual ts-enable
  anywhere in the sequence; sessions 1 → 1 (keepalive);
  standup written to mem, record
  `45894f45-a3aa-8e1e-a21c-84d0a67029a2`; receipts counter
  {act 3, restart 1, ts-check 1, standup 1, mem 1}.
- **Logs verbs on the box:** `receipts` returned the entries
  above; `server-log 3` returned the tail of
  `~/.local/state/rex/servers/b956719a….log` (the server's live
  log), masked.
- **Restart #2 (negative):** `bin/rex-act ts-disable` (the panel
  path) → guard `last_act = {verb: disable, via: panel}` →
  restart → first probe: outcome **held-deliberate**,
  `disabled` → `disabled`, zero enables; standup #2 in mem
  (`30644485-5de7-…`).
- **Final state:** `bin/rex-act ts-enable true` → leg polled to
  `running`; sessions exactly
  `[session:01a25202-4bfc-71c8-85d4-f48c1f08223e witness-keepalive]`
  — identical before, between, and after both restarts.
- **The fleet is already converging:** mem holds 6 `standup`
  records — 2 from this plugin (above) and 4 from
  `somacomarchy.tessera` (the parallel SOM-DOC-11143 work),
  written through the same verbs during the same window. The
  kind was registered once; both writers share it.

## Suites

- VM Python: **40 OK** (31 prior + 9 new: the guard's three
  outcomes against a mutable fake whose instance and leg move,
  the deliberate-act record, receipts structure + redaction,
  server-log masking, verdict receipts on change only, the mem
  write through fake mem verbs — kind registration, body shape,
  id returned). Tests pin `REX_MEM_ADD`/`REX_MEM_KIND` at
  nonexistent paths by default: no test can write to a real mem.
- Cargo: **13/13** on the VM and on the box (bridge unchanged).
- QML load gate green inside the Python suite (all seven seats,
  the Logs seat's bindings included).
- Install: **32/32** tracked files sha256-identical on the box;
  update-check after publish: **current** (0.4.1 = 0.4.1).

## Publish

- Code: commit `87580de` on `SoMaCoSF/somacomarchy-rex` main
  (this note follows as its own docs commit, the 11140 pattern).
- Fleet registry: rex row → 0.4.1 (backup
  `fleet.json.bk-11142`).
- README folded in the same act: the seat list now names all
  seven seats (the "five seats" line 11140 flagged as stale),
  and the pre-0.3.0 clause claiming the panel "never enables
  Rex's built-in Tailscale" is corrected — the Settings seat has
  carried enable/disable since v0.3.0, and the guard since this
  version.

## Honest seams

- **Detection rides the probe cycle.** There is no daemon and
  no background heartbeat (fleet law), so the check runs on the
  first probe after a restart — panel open, bar read, or a
  manual run. A restart nobody probes is a restore that waits.
  The check is part of that cycle, not a separate user action;
  that is the strongest form the fleet's no-heartbeat rule
  allows, and it is stated here rather than smoothed over.
- **The guard's authority is the plugin's own record.** A
  disable performed outside the panel (the vendor CLI) writes no
  act record; if it happens after the last probe and before a
  restart, the guard cannot distinguish it from a leg the
  restart lost, and will restore it. Disables the panel can see
  — its own acts, and any state a probe cycle observes — are
  always held. Closing this fully would need the server to
  report *why* the leg is down; 1.0.1 does not.
- **The receipts log is append-only and unbounded** by design
  (the server's own log is bounded by the server at 50MiB; the
  receipts file is small JSON lines — the exercise day produced
  a few dozen). Read verbs bound what they return, not the
  file. Read verbs also log their own `act` entries; a
  `receipts` read therefore appears in the log just after its
  own answer.
- **Standup counts, not dispositions.** `sessions_restored` is
  count equality across the restart. Whether a restored
  terminal's program relaunched is the server's resume record —
  the statement carries the verdicts standing after the restart
  and names the limit in `unknowns`, every time.
- **Server log discovery is by newest file** in the server's
  state dir (one log per server host configuration). A box
  running a second Rex host config would interleave the choice;
  `REX_SERVER_LOG` pins it.
- **The bridge did not change.** Crate stays 0.4.0; every new
  surface in this version is Python + QML over the existing
  verbs.
- **Visual rendering of the Logs seat (and the new Server /
  Settings lines) is UNVERIFIED** — the QML load gate proves the
  seat builds and binds; how it renders on the box is Sam's
  grade, as with every seat before it.
