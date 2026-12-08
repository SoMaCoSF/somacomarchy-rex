<!--
Ghost Catalog: SOM-DOC-11177-v1.0.0
Title: Walkie × Blip — the FaceTime bridge lane for the walkie's video class
Project: somacomarchy.rex (Omarchy plugin) | SoMaCoSF
-->

# SOM-DOC-11177 — Walkie × Blip

## Top Header

- **STAMP:** SOM-DOC-11177-v1.0.0 · plugin `somacomarchy.rex` 0.6.1 → **0.7.0** · built 2026-12-08 (VM seat; box lane §7).
- **BUILDER:** anyone with this tree. Exact commands:
  - Suites: `cd omarchy-plugin/somacomarchy-rex && python3 -m unittest discover -s tests` and `cd walkie && cargo test` (cargo needs `export PATH="$HOME/.cargo/bin:$PATH"` on this VM).
  - Exercise (protocol stand-in, scratch state): copy `tests/blip-standin/{imsg-facetime,imsg-send,chromium}` to a bin dir on PATH, write a `bridge.conf` with `facetime=on`, point `XDG_STATE_HOME` at a scratch dir and `WALKIE_CORE_BIN` at any core answering `status`, then `bin/rex-walkie bridge configure --bin-dir <dir> --chat self --bridge-conf <conf>`, `bin/rex-walkie bridge invite --to +15551234567 --service iMessage` (type `leave` to end), `bin/rex-walkie bridge join` with a join URL on stdin.
- **VALIDATOR:** re-run both suites on final bytes (expect §6 numbers), then re-derive the exercise: the `walkie-bridge-invite` receipt's `url_sha256` must equal `sha256(host-request URL)[:16]` in the stand-in spool, the spool's `send.jsonl` hash must equal the same URL's full SHA-256, and no receipt may contain the target string or any `facetime.apple.com` text (the suite asserts all three; `grep` the receipts file to re-check by hand).
- **THE MATH:**
  - Blip's constants, as sourced: join URL = `^https://facetime\.apple\.com/join#[A-Za-z0-9=&_%+\-./]+$`, length ≤ **512**; host request = `{url, approveLimit: 1, approveSeconds: 90}` (the coordinator's values); exit codes 64 usage · 69 unavailable · 75 tempfail · 78 config/gate (sysexits + blip-shim).
  - Exercise bridge `exercise-seat-blip-1796761050-2662c7`: duration **1.4 s**, approved **1**, ended_by `leave`, host_exit **0**; URL SHA-256[:16] = `422d115749df20e5`, identical in the invite receipt, the stream's `bridge.open` block, and the stand-in's host request; the send record's full SHA-256 equals the hosted URL's.
  - Refusal exits exercised: no-gateway **3** (uniform), gate-off **78**, bad target **64**, bad join URL **64**, bad URL from create **75**, host refusal **69**.
  - Suites on final bytes: plugin **72/72** (14 new in `tests/test_walkie_blip.py`; the count rose from 60 mid-build when the parallel SOM-DOC-11176 landing added its 12 — §8), cargo **4/4**.

## 1. Founder directive

2026-12-08 12:08 PT: "the walkie talkie — @frednix's blip integration" / "@nixfred blip". The 11170 survey had graded Blip's FaceTime surface real in shape and designed the bridge endpoint class (§3 of BUILD-NOTE-11170); this stamp builds that lane. The named gate stands at full size in §9: **no Mac gateway exists in the fleet**, so this build is the walkie-side client plus a protocol-level exercise. No FaceTime call was placed; nothing was installed or run on any Mac.

## 2. The protocol, as sourced

Source: `nixfred/blip` at HEAD `232f632` (the 11170 survey pin; cloned this run to `~/workspace/harvest/blip-src`), **MIT License, Copyright (c) 2026 Fred Nix** — absorb-with-credit territory under the harvest ethic. Files read: `facetime-launch.ts` (the Linux coordinator), `facetime-actions.ts` (gate/URL/browser discipline), `bridge/linux/blip-shim` (the ssh dispatcher + gate enforcement), `bridge/mac/imsg-facetime` (the Mac tool), `source-id.ts` (argv routing).

```mermaid
flowchart LR
    subgraph Seat["Walkie seat (Linux)"]
        V["bin/rex-walkie bridge"] --> C["bin/walkie_blip.py<br/>Blip bridge client"]
    end
    subgraph Gateway["Mac gateway (NOT in fleet — §9)"]
        SHIM["blip-shim bin dir<br/>facetime=on gate, exit 78"] --> SSH["ssh"]
        SSH --> FT["imsg-facetime<br/>create / host"]
        SSH --> SEND["imsg-send"]
    end
    C -- "imsg-facetime create --yes" --> SHIM
    SHIM -- "last stdout line {ok, url}" --> C
    C -- "imsg-send targetArgs --yes --text-stdin<br/>URL on stdin, never argv" --> SHIM
    C -- "Chromium --app window (local)" --> W["FaceTime web guest"]
    C -- "imsg-facetime host --url-stdin --yes<br/>{url, approveLimit 1, approveSeconds 90}" --> SHIM
    FT -- "NDJSON events: joined / approved / left" --> C
    C -- "{cmd: leave} or stdin EOF" --> FT
```

- **Coordinator flow** (`facetime-launch.ts --start`): one JSON request on stdin `{chat, targetArgs, sendService?, binDir}` → `imsg-facetime create --yes` → last-line JSON `{url}` → strict URL validation → `imsg-send` delivers the link into the thread → Chromium `--app` window opens locally → `imsg-facetime host --url-stdin --yes` anchors the room on the Mac (cam-off/mic-muted, auto-approves the Linux guest) until `leave`/SIGTERM/window-close. Progress events on stdout: `creating, sending, opening, hosting`, host events re-emitted by name, `ending, ended`.
- **The gate**: `facetime=on` in `~/.config/blip/bridge.conf`, parsed by the shim as data (comments and whitespace dropped, one pair of quotes stripped, last line wins, `on|yes|true|1`); the shim refuses `imsg-facetime` with exit **78** before anything reaches the Mac.
- **URL discipline**: only `https://facetime.apple.com/join#…` (charset above), ≤512 chars; URLs and message text never ride argv — stdin only.
- **Target validation**: `targetArgs` is 2 or 4 items, `--to`/`--chat-id` first, a control-char-free recipient, optional `--service iMessage|SMS|RCS`.
- **Host contract** (`imsg-facetime host`): first stdin line is the request JSON (approveLimit 0–5, approveSeconds 0–600 validated Mac-side); events `{"ok":true,"event":"joined"}`, `{"ok":true,"event":"approved","approved":N}`, final `{"ok":true,"event":"left",…}`; ends on `{"cmd":"leave"}` or stdin EOF. Exits: 0 · 64 · 69 · 70 · 75 · 77.

## 3. What was built

- **`bin/walkie_blip.py`** (new) — the bridge client. Ports of Blip's discipline, re-implemented in Python under MIT with credit in the header: `facetime_on()` (gate parse), `is_facetime_url()` (strict check), `validate_target_args()`, `failure_label()`, `browser_args()`/`pick_browser()`. `BlipClient` drives the seam: `create_link()` (parses + validates; an unusable link is EX_TEMPFAIL 75, the coordinator's own verdict), `send_link()` (URL on stdin), `open_window()` (Chromium `--app`, dedicated profile under the seat dir, `--class=blip-facetime`), `host_session()` → `HostSession` (request JSON in, NDJSON events out on a reader thread, `leave()` writes `{"cmd":"leave"}` then closes stdin).
- **`bin/rex-walkie bridge …`** (backup `bin/rex-walkie.bk-11177`):
  - `bridge configure --bin-dir D --chat ID [--bridge-conf P] [--no-window] [--approve-seconds N]` — writes `<seat dir>/bridge.json` (mode **0600**); refuses (exit 2) unless both bridge tools exist and are executable in `bin_dir`. `bridge clear` removes it. `bridge status` reports configured/gate/bin-dir/window with the chat id hashed.
  - `bridge invite --to T [--service S] | --chat-id ID` — the escalation: gate check → create → send → window → host, coordinator-shaped event lines on stdout (`creating…hosting`, host events by name, `ending/ended`), a final summary object; control via stdin lines (`leave`/`stop`), SIGTERM/SIGINT, host exit, or window close, each named in `ended_by`.
  - `bridge join` — reads a join URL from **stdin** (never argv, Blip's rule), validates strictly, opens the local window. Like Blip's `--open-stdin`, it works with the gate off and no gateway configured: opening a local URL touches nothing on the Mac.
- **Receipts** (plugin `receipts.jsonl`, kinds `walkie-bridge-*`, metadata only): `walkie-bridge-configure`, `walkie-bridge-clear`, `walkie-bridge-refused` (reason), `walkie-bridge-invite` (target + URL as SHA-256 tags, phases), `walkie-bridge-approved`, `walkie-bridge-close` (duration, approved, ended_by, host_exit), `walkie-bridge-join` (URL hash, window outcome), `walkie-bridge-error` (stage, code, reason). Neither the target nor any URL ever appears in a receipt — the suite asserts both absences. Stream: `bridge.open` / `bridge.close` blocks on stream `walkie`, mirroring `call.open`/`call.close`; `rex-walkie status` counts them.
- **The stand-in** (`tests/blip-standin/`, every file header-labeled STAND-IN): `imsg-facetime` (create/host in the Mac tool's shapes; env modes for bad-URL and host refuse/silent), `imsg-send` (records hash+length only — Blip's no-message-text-on-disk rule kept in the fake), `chromium` (records argv, sleeps — the window lifetime shape). It creates nothing real and sends nothing.
- **Tests** (`tests/test_walkie_blip.py`, 14): the ported discipline table-tested; the verbs exercised as subprocesses against the stand-in — configure/status, uniform no-gateway refusal, gate-off refusal before any tool runs, bad target, the full invite round-trip (event ladder order, leave teardown, receipt set, stream pair, and the three-way URL hash equality: sent == hosted == opened), host refusal (69, no approval receipt), bad URL from create (75, send never invoked), join valid/invalid.
- **Version** 0.6.1 → **0.7.0**: manifest (bridge sentence appended to the description; backups `manifest.json.bk-11177` — taken at 0.6.0 before the parallel landing, see §8), `tests/test_bridge.py` pins (current 0.7.0, newer-upstream fixture 0.7.1; backup `.bk-11177`), fleet registry rex row → 0.7.0 (backup `fleet.json.bk-11177`).

## 4. Refusal shape — whose discipline, where

- **No gateway configured** → uniform `{"bridge": "refused", "error": "Refused"}`, exit **3** — the walkie's own unenrolled-seat discipline, per the brief: the video class simply does not exist on such a seat, and the refusal says nothing about why.
- **Gateway configured, gate off** → Blip's discipline: the shim's own words on stderr (`imsg-facetime: FaceTime is off — set facetime=on in bridge.conf to enable`), exit **78**, before any tool is spawned. The inviter here is the seat's own operator at their own terminal; Blip answers them specifically, and so do we.
- **Validation** (target, join URL) → exit **64**; **unusable link from create** → **75**; **tool failures** propagate the tool's exit code with Blip's `failure_label()` line on stderr. Every refusal and failure is receipted with its reason code.

## 5. Exercise (VM, 2026-12-08) — RECEIPTED, stand-in gateway

Scratch seat `exercise-seat`, stand-in bin dir, `facetime=on`:

- `bridge configure` → `{gate: "on", window: true}`; `bridge status` → configured, gate on, chat shown as `chat_sha256 06c604b332b3`.
- `bridge invite --to +15551234567 --service iMessage` (the target is Blip's own documentation placeholder) → event ladder `creating, sending, opening, hosting, joined, approved, ending, left, ended`; summary `{ok: true, bridge: exercise-seat-blip-1796761050-2662c7, approved: 1, duration_s: 1.4, ended_by: "leave"}`, exit **0**.
- Hash chain verified by hand: hosted URL `https://facetime.apple.com/join#STANDIN761050762` (a syntactically valid token that resolves nowhere) → SHA-256[:16] `422d115749df20e5` == invite receipt == `bridge.open` block; send record's full SHA-256 == hosted URL's; the URL appears in **no** argv (send argv carries flags only) and in **no** receipt. Host request as specified: `{approveLimit: 1, approveSeconds: 90}`. Browser argv: `--app=<url>`, `--user-data-dir=<seat>/blip-facetime-browser`, `--class=blip-facetime`.
- `bridge join` with a valid URL → `{window: "opened"}`, exit 0; with a non-FaceTime URL → exit **64**, receipted `bad-url`.
- Gate flipped to `facetime=off` → invite exits **78** with the shim's wording; gateway cleared → invite exits **3** with the uniform refusal. Cold readback: 9 `walkie-bridge-*` receipts in order (configure, invite, approved, close, join, refused×3 with reasons gate-off/no-gateway/bad-url, clear) and stream blocks `1 bridge.open, 2 bridge.close`.

## 6. Suites (final bytes)

- `python3 -m unittest discover -s tests`: **72/72 OK** (bridge + stream + walkie + blip + desk + QML gate).
- `cargo test` in `walkie/`: **4/4 OK** (the Rust core is untouched by this stamp).

## 7. Box lane — run 2026-12-08 (repos route)

Transfer was repos-only (founder law): commits `05a5e41` (the lane) and `2efe186` (repair, below) pushed to `SoMaCoSF/somacomarchy-rex` main; OMEN-02 pulled its own checkout at `~/build/walkie-11170/omarchy-plugin/somacomarchy-rex` (HEAD verified `2efe186`) and installed the delta itself. SSH leg: the founder-pinned host key, fingerprint re-verified this run (`SHA256:zYaAX0URlJVGvQI/uGmje+BkeDjNZN+YEx9oUmJ0xCQ`).

- **Snapshot before install:** `~/.local/state/omarchy/rex/backups/20261208-132040/plugin` (the 0.6.1 install).
- **Delta (8 files):** `bin/rex-walkie`, `bin/walkie_blip.py`, `manifest.json`, `tests/test_bridge.py`, `tests/test_walkie_blip.py`, `tests/blip-standin/{imsg-facetime,imsg-send,chromium}` — sha256 verify fail=0 against the checkout.
- **Defect found by the box lane, repaired:** the first pull carried manifest version **0.6.1**, not 0.7.0. The bump's description sentence and test pins had landed in `05a5e41`, but the version field itself had been clobbered back to 0.6.1 by a parallel crew's manifest write sharing this worktree before the commit was staged — and the suite could not see it, because its version assertions read test fixtures, not the shipped manifest. Repair: the single field re-applied on final bytes (backup `manifest.json.bk-11177b`), `tests.test_bridge` re-run green, commit `2efe186` pushed, box re-pulled and re-installed the manifest (sha ok). Installed manifest now reads **0.7.0**.
- **Update check:** `rex-update-check` reports state `ahead`, current 0.7.0 — the check's upstream view reads older than the installed bytes; installed bytes are sha-identical to repo HEAD, which is the fact this lane stands on. `rex-plugin-update` was not used (it schedules a shell restart, outside the standup fence — the 11170 precedent).
- **Box suite on installed bytes:** `python3 -m unittest discover -s tests` in the install dir — **73 tests, OK (1 skipped, box environment)**.
- **Box exercise (stand-in, scratch state):** a scratch seat `box-exercise` was init'd through the real box `walkie-core` (pin `69a59d6c…`), configured against a box-local copy of the stand-in, and `bridge invite --to +15551234567 --service iMessage` ran the full ladder — `creating, sending, opening, hosting, joined, approved, ending, left, ended` — summary `{ok: true, bridge: box-exercise-blip-1796761316-e9d1d7, approved: 1, duration_s: 1.5, ended_by: "leave"}`, exit 0. Receipts on the box mirror the VM set (configure / invite / approved / close, hashes only; invite `url_sha256 fe7f8c3f6849f5ce`). The real `omen-02` seat's receipts and stream were not touched — the exercise ran entirely under the scratch state dir. Witness-keepalive untouched; no serves restarted.

## 8. Sequencing note

A parallel crew's SOM-DOC-11176 (rex-desk) landed in this tree mid-build (commit `93ec54a`, plugin 0.6.0 → 0.6.1, its own 12 tests), between this build's first survey and its version bump. Nothing collided: 11176 touched the desk seat, README, manifest, and its test pins; 11177 touched the walkie verb, the new client module, and its own tests. This stamp's bump was rebased onto theirs (0.6.1 → 0.7.0, pins re-derived from final bytes), and the manifest's 11170 sentence ("the media lane is designed, not yet carried") stands as written — §9 states precisely what this lane does and does not carry.

## 9. Seams and THE GATE, at full size

- **THE GATE — a Mac gateway is the one remaining act.** A live bridged call needs a machine running macOS with Blip installed (`scripts/blip-setup`, the bridge tools in `~/.blip/bin`, the shim bin dir on the seat, `facetime=on` in its `bridge.conf`, and the two macOS consent prompts a human must click — Blip's own AGENTS.md is explicit that TCC consent cannot be granted programmatically). **No such machine exists in the fleet.** OMEN-01 is Windows; OMEN-02 is Linux; **Jeff's Mac mini is Jeff's** — nothing was installed, run, or probed on it under this stamp. Choosing and provisioning the gateway machine is the founder's call; until then the video class is proven at protocol level only, and every surface must keep saying so.
- **Protocol proof ≠ a call.** The stand-in implements the documented shapes of the bridge tools; it is not Blip, not a Mac, not FaceTime. The first live run may still surface shape drift between the stand-in and the real tools (the create output's last-line JSON and the host's NDJSON are the two seams to re-verify first).
- **Escalation is its own act, not in-call media.** The walkie's `call` grammar is unchanged: a bridge invite is a separate, foreground verb act that creates a *new* FaceTime room and delivers its link to an iMessage target — it does not tunnel the PQ channel's media into FaceTime, and it does not carry the walkie's channel binding with it. What crosses is an invitation, receipted; the PQ call and the FaceTime room are two rooms. Rex-to-rex video (the other half of the founder's framing) remains the unbuilt media lane of §3/11170.
- **The host anchors on the Mac.** For the room to live, the gateway Mac stays in it cam-off/mic-muted until leave (Blip's measured reason: an empty web-only room is torn down ~12–15 s after the host leaves). A bridged call therefore occupies the gateway for its duration.
- **Window act on headless seats.** `bridge invite` opens the local Chromium window when a Chromium-family browser exists; on a seat without one it proceeds host-only (the link still reaches the target, who joins from their own device) — Blip's `xdg-open` fallback behaves the same way in shape.
- **§6 gate unchanged.** This lane adds no handshake and no crypto; it composes Blip's public bridge seam exactly as the §6 review boundary allows.

## 10. Credit and fences

**Credit:** the bridge protocol, the gate, the URL discipline, and the coordinator flow are **Fred Nix's Blip** (`nixfred/blip`, MIT License, Copyright (c) 2026 Fred Nix), named here, in `bin/walkie_blip.py`'s header, and in the manifest. The port is a re-implementation in Python of the documented shapes and validation rules; no Blip code or assets are vendored in this tree, and the source is left whole — the harvest is the seam, absorbed with its author's name on it.

**Fences observed:** no FaceTime call placed; no message sent to anyone (the stand-in sends nothing; the exercise target is Blip's documentation placeholder `+15551234567`); no Mac touched, probed, or installed on; no changes on OMEN-02 except through the repos route (§7); witness-keepalive untouched; no serve restarts; additive only, with `.bk-11177` backups before every edit to a pre-existing file.
