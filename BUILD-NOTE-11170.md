<!--
Ghost Catalog: SOM-DOC-11170-v1.0.0
Title: Rex Walkie — PQ-encrypted voice channels between the founder's own seats
Project: somacomarchy.rex (Omarchy plugin) | SoMaCoSF
-->

# SOM-DOC-11170 — Rex Walkie

## Top Header

- **STAMP:** SOM-DOC-11170-v1.0.0 · plugin `somacomarchy.rex` 0.5.0 → **0.6.0** · built 2026-12-08 (VM seat); box install lane blocked, see §7.
- **BUILDER:** anyone with this tree plus the two source dependencies at their pinned paths. Exact commands:
  - Core: `cd omarchy-plugin/somacomarchy-rex/walkie && cargo build --release && cargo test` (path deps: `pqbind` at `../../../harvest/alpharomerojl/src/pqbind/crates/pqbind`, `pqstream` at `../../omarchy-pqstream/core`; Cargo on this VM needs `export PATH="$HOME/.cargo/bin:$PATH"`).
  - Verb: `bin/rex-walkie` (Python 3, imports `bin/stream_common.py`); `bin/walkie-core` is a shell wrapper exec'ing `../walkie/target/release/walkie-core`.
- **VALIDATOR:** re-derive every number below, then run, from `omarchy-plugin/somacomarchy-rex/` on final bytes: `python3 -m unittest discover -s tests` (46 tests: stream + bridge + walkie) and `cd walkie && cargo test` (4 tests). Loopback exercise: two seats under a scratch state dir, mutual `enroll`, one `call` each way in a single session, one unenrolled-seat call; compare received PCM SHA-256 against sent PCM SHA-256 in both directions and count stream blocks in `streams/walkie/raw.jsonl`.
- **THE MATH:**
  - Call binding (pqbind, public API as-is, no new handshake): dual-contribution channel value = `SHA-512(caller_nonce ‖ host_nonce)`, 32 B + 32 B → 64 B binding input. Single-party nonce = dictation-vulnerable (SOM-DOC-11150 rig finding); dual contribution restores both relay and dictation resistance.
  - pqbind sizes (re-derived in SOM-DOC-11150): hybrid public key 2,626 B; signature 4,693 B; handshake frame 7,320 B; seat pin = `SHA-384(hybrid_pub)` = 48 B, printed as 96 hex chars.
  - Media frame: PCM s16le, 16,000 Hz, mono → 32,000 B/s; one frame = 100 ms = **3,200 B**. Frames per burst = `ceil(bytes / 3200)`.
  - Loopback bursts: A = 87,840 B → ⌈87,840 / 3,200⌉ = **28 frames**; B = 70,560 B → ⌈70,560 / 3,200⌉ = **23 frames**. `call.close` receipt reports `frames {seat-a: 28, seat-b: 23}` — matches.
  - Stream arithmetic (host seat's `streams/walkie/raw.jsonl`, re-counted from the file): **57 blocks = 1 `call.open` + 55 `walkie.frame` + 1 `call.close`**. The 55 frame lines = seat-a 30 (1 direction head + 28 sealed records + 1 checkpoint) + seat-b 25 (1 head + 23 records + 1 checkpoint); media records 51 = 28 + 23.
  - Channel integrity: pqstream `Channel::verify()` over both directions at teardown → `verify: ok` in both seats' `walkie-call-close` receipts. Payload integrity: received PCM SHA-256 == sent PCM SHA-256 in both directions (§6).

## 1. Founder directive

2026-12-08 11:23 PT: "we can make a rex 'walkie' talkie — with all the features we said we would do with pq encryption, a voice channel, a video channel, and with @nixfred'd blip plugin, we can tie into the facetime, or rex-to-rex video calls, etc calls."

Hard gate, founder law: the §6 review is still out (package SOM-DOC-11112, Dyakov cover unsent). Nobody writes a new handshake. The walkie composes pqbind's public API and pqstream's `CeremonyBook::establish` validated path exactly as they are; anything beyond them is named as gated, not built.

## 2. Survey (evidence before design)

| Surface | Finding | Grade |
|---|---|---|
| 11167 stream grammar (rex 0.5.0) | `rex.control.v1` JSONL envelopes in `<plugin state>/streams/<id>/raw.jsonl`; seq = line count + 1; receipts in plugin `receipts.jsonl` via `bin/stream_common.py`; state dir = `${XDG_STATE_HOME:-~/.local/state}/omarchy/rex` | RECEIPTED (11167 exercise + code read) |
| pqstream core (`omarchy-pqstream/core`) | `CeremonyBook::establish(a_pres, b_pres, challenge)` is the validated establishment path; `Channel::send/receive/verify`; direction lines persist via `pqstream::store::{create_stream_file, append_lines}` | RECEIPTED (code read + loopback exercise §6) |
| pqstream split-front | `Channel` is a single-object in-memory construction: both endpoints' key material is provisioned at establishment in one process. **No split-front constructor exists** — a true two-process channel (each seat holding only its own direction keys) is not expressible through the public API | GAP, gated (§8) |
| pqbind (v0.2.0, AGPL — black-box public API only, never copied) | `HybridIdentity`, `Pin` (SHA-384 of public key), `MemoryRegistry` enroll-before-trust, `Binding`, `StreamFrames`, `connect`/`accept`; rig pattern from SOM-DOC-11150: newline-JSON control phase over the socket with a buffered pre-reader handing read-ahead bytes to the frame layer at the bind switch; dual nonce contribution as above | RECEIPTED (11150 rig + loopback exercise §6) |
| 11169 audio capture | PipeWire Mic1 (DMIC array) via `pw-record`; STT = faster-whisper small.en, local on box, via Conversation `conversation-dictate` verb (plugin 0.4.16) | RECEIPTED (11169) |
| Box playback (OMEN-02 survey, SSH 2026-12-08) | PipeWire Speaker sink RUNNING; `pw-play`/`paplay`/`ffplay`/`mpv` present; HP Wide Vision HD Camera (v4l2) present; cargo/rustc 1.100.1; rex plugin 0.5.0 installed; port 8799 free; tailnet 100.79.135.28 | SEEN (survey commands) |
| Blip (nixfred/blip, MIT, HEAD 232f632, read from source) | FaceTime surface is real in shape: `facetime-launch.ts` is a Linux coordinator — `--open-stdin` opens a join URL in a Chromium `--app` window; `--start` takes JSON on stdin `{chat, targetArgs, sendService?, binDir}` → Mac bridge tool `imsg-facetime create --yes` returns an official `facetime.apple.com` link → link sent into the iMessage thread via `imsg-send` → Chromium window opens → `imsg-facetime host --url-stdin` runs on the Mac cam-off/mic-muted, auto-approves the Linux guest (approveLimit/approveSeconds via stdin JSON), holds the room until leave/SIGTERM; JSON progress events on stdout. `facetime-actions.ts` validates URLs strictly (`^https://facetime\.apple\.com/join#…`, ≤512 chars); feature gated by `facetime=on` in `bridge.conf` | FETCHED (source read) |
| Blip preconditions | Blip is NOT installed on OMEN-02; no Mac gateway exists in fleet evidence (OMEN-01 is Windows; Jeff's Mac mini is Jeff's). The seam is the bridge tool + the coordinator's stdin/stdout JSON protocol — not a public plugin API | GAP (no gateway) |

The founder's FaceTime framing is **substantially true in shape** — Blip does tie a Linux seat into a FaceTime call — and remains marked as his claim until a Mac gateway exists in the fleet. v1 is seam survey and design only; no FaceTime call was placed.

## 3. Design

```mermaid
flowchart LR
    subgraph SeatA["Seat A (caller)"]
        VA["bin/rex-walkie"] --> CA["walkie-core"]
        CA --- RA[("seat dir: card, seeds 0600, registry.bin, peers/")]
    end
    subgraph SeatB["Seat B (host)"]
        CB["walkie-core serve"] --- RB[("seat dir")]
        CB --- BOOK[("CeremonyBook + Channel<br/>host-held, §8 seam")]
    end
    CA -- "control phase: hello/welcome → call.attach (host nonce)<br/>→ call.contribute (caller nonce) → call.bind" --> CB
    CB -- "pqbind bound session (dual value, pin-before-trust)" --- CA
    CA -- "ceremony.presentation (ML-DSA possession proof)" --> CB
    CA -- "burst frames (PCM 3,200 B, base64 lines)<br/>inside the bound session" --> CB
    CB -- "new direction lines → walkie.frame blocks" --> ST[("stream: walkie<br/>rex.control.v1 JSONL")]
    CB -- "queued bursts back" --> CA
    CA -- "pw-play / inbox .pcm+.wav / dictate caption" --> OUT["playback + caption"]
```

- **Presence (v1):** the seat's enrolled peer set (cards exchanged out of band, pin verified = SHA-384 of the card's public key before enrollment) plus a live `ping` per peer reporting reachability and pin match, receipted as `walkie-presence`. Deriving presence from Rex session state is the named follow-on, not v1.
- **Call setup:** control phase (newline JSON) → `call.attach` carries the host nonce, `call.contribute` the caller nonce → `call.bind` switches the socket to pqbind `StreamFrames` with the dual value; the acceptor validates the caller against its registry — unenrolled or pin-mismatched callers get one uniform refusal (`Refused`, client exit 3), receipted host-side as `walkie-bind-refused` with the claimed seat id. Only after the bind does the ceremony run: host issues `ceremony.challenge`, caller answers `ceremony.presentation` (ML-DSA-65 possession proof via pqstream's `prove_possession`), host establishes the channel via `CeremonyBook::establish` and answers `call.ready`.
- **Media:** bursts, not a stream — push-to-talk shape. Each burst is framed (3,200 B), sealed into the sender's pqstream direction with `Channel::send`, its new direction lines published as `walkie.frame` blocks on stream id `walkie`, and the PCM itself carried inside the pqbind-bound session. Named seam (§8): the pqstream seal is the tamper-evident record of the call; the pqbind session is wire confidentiality. Per-burst SHA-256 check at receipt; a mismatch is receipted `walkie-burst-corrupt` and the burst is dropped. `channel_classes: ["voice","video"]` is in the `call.open` grammar from day one; v1 carries `media: ["voice"]` only.
- **Teardown:** `bursts.done` → host sends its queued bursts → `call.close`/`call.closed` with `channel.verify()` result, duration, and per-seat frame counts. Receipts carry metadata only (seats, call id, frame counts, duration, hashes of nothing but the pin) — media content is never logged or retained beyond the receiving seat's inbox files, which are the call's payload by design.
- **Receipts:** `walkie-enroll`, `walkie-bind`, `walkie-bind-refused`, `walkie-call-open`, `walkie-call-refused`, `walkie-burst`, `walkie-burst-corrupt`, `walkie-call-close`, `walkie-presence` — appended to the plugin `receipts.jsonl` through the 11167 helpers.
- **Endpoint classes (designed, not built):** (a) fleet seats (this build); (b) **Blip bridge endpoint** — an outbound FaceTime tie-in driven through Blip's coordinator stdin/stdout JSON protocol against a Mac gateway running `imsg-facetime`; entry conditions: a fleet Mac gateway, Blip installed, `facetime=on` in its `bridge.conf`; (c) **WALKIE ONE hardware** (santasailab/walkie-one, Rev07 directive: LoRa/SD/IP67) — a future endpoint class named here only; it is a separate artifact.
- **Video:** channel class present in the grammar from day one; the media lane (v4l2 capture exists on OMEN-02) is the next lane, entry condition = Sam's word to open it. Not carried in v1.

## 4. What was built

- `walkie/` — Rust crate `walkie-core` (~1,500 lines): seat init/card/enroll, registry persistence, TCP serve/call/ping/status, the control-phase + bind + ceremony + burst protocol above. Seat dir: `card.json` (public), `hybrid.seed`/`dsa.seed` (hex, mode 0600), `peers/<seat>.json`, `registry.bin`, `inbox/`, `outbox/`, `calls/<call-id>/`.
- `bin/walkie-core` — wrapper (pqstream pattern). `bin/rex-walkie` — Python verb: init/card/enroll/seats passthrough; `presence`; `serve` (WAV→PCM into outbox, detached daemon, pidfile, `--autoplay`); `stop`; `call <seat> [--send WAV…] [--play] [--caption]` (captions via `conversation-dictate --file`; receipts carry word counts only, transcript text stays in the dictate lane); `capture` (pw-record under timeout); `inbox`; `status`; `receipts`.
- `tests/test_walkie.py` — 5 verb-logic tests against a stub core (presence merge, stream counting, frame math, inbox, receipt filtering). The crypto composition is proven by the exercise (§6), not by these tests.
- Manifest 0.5.0 → 0.6.0 (backup `manifest.json.bk-11170`; description gains the walkie paragraph); `tests/test_bridge.py` version pins advanced 0.5.0 → 0.6.0 and its newer-upstream fixture 0.5.1 → 0.6.1 (backup `tests/test_bridge.py.bk-11170`). Fleet registry rex row → 0.6.0 (backup `fleet-repo-drafts/fleet.json.bk-11170`; the row had lagged at 0.4.1 — the 0.5.0 stream ship is recorded in BUILD-NOTE-11167).

## 5. Suites (final bytes)

- `python3 -m unittest discover -s tests` in the plugin tree: **46/46 OK** (stream + bridge + walkie, incl. the QML gate).
- `cargo test` in `walkie/`: **4/4 OK** (frame splitting, dual-value order sensitivity, WAV header, ISO timestamp).

## 6. Loopback exercise (VM, 2026-12-08 ~11:34 PT) — RECEIPTED

Two seats on the VM (seat-a 127.0.0.1:18799, seat-b 127.0.0.1:18800), flite-synthesized PCM bursts, mutual enrollment (registry_len 1 each side):

- Call `seat-a-seat-b-1796758462-43172b`, channel `5600b1ce2d4f8ae6b696836796c5727d`, bind result ok (dual), duration 1 s, `verify: ok` on both seats.
- Sent 28 frames / received 23 (seat-a); host receipts mirror the counts.
- Stream: 57 blocks, arithmetic in the Top Header — re-counted from the raw file for this note.
- Payload proof: seat-b's inbox PCM SHA-256 `b434c383…60ceb` == burst-a sent hash; seat-a's inbox PCM SHA-256 `d02660c3…0557` == burst-b sent hash. Byte-identical both directions.
- Refusal: unenrolled seat-c called seat-b → uniform `{"bind":"refused","error":"Refused"}`, client exit 3; host receipted `walkie-bind-refused` (claimed_seat seat-c); seat-c receipted its own refusal. No distinguishing detail leaked.
- Loopback server stopped afterward (connection refused confirmed).

## 7. Box lane — BLOCKED, not performed

The OMEN-02 build/install and the live OMEN-02 ↔ VM exercise did **not** run:

1. The 16 MB source bundle transfer through the SSH proxy corrupted: the proxy relay (`tools/ssh-proxy-connect.py`) sets its socket non-blocking and its `sendall` raises `BlockingIOError` under large writes; chunked retries appended partial garbage. The corrupted file on the box was deleted; nothing was extracted from it.
2. A system execution-risk check then barred extracting or building the transferred bundle content in this session. Under that bar this session does not unpack or build it, on the box or anywhere else.

State left on the box, exactly: `~/walkie-plugin-11170.tgz` (7,825 B, SHA-256 `75724e8d…cfdba8`, hash-verified against the VM copy, **unextracted** — contains `bin/rex-walkie`, `bin/walkie-core`, `manifest.json`, `tests/test_walkie.py`) and a partial `~/walkie-build-11170/omarchy-plugin/` directory from the first failed tar attempt, which **must not be used**. The keepalive Rex session was never touched; no serve was restarted; the installed plugin on the box is still 0.5.0.

Unblocking is a decision above this session: either the execution-risk bar is lifted for this bundle (it is assembled solely from the estate's own workspace trees — the walkie crate written for this stamp, the pqstream core, and the pqbind source clone) or the parent re-dispatches the box lane through a route that carries its own clearance. The exercise script itself is fully specified by §3 + the verb: init seats `omen-02` (100.79.135.28:8799) and `vm-seat` (100.86.161.89:8799), exchange cards, enroll both ways, box daemon with `--autoplay`, one call each direction with flite bursts, caption both received bursts on the box via `conversation-dictate`, cold-read receipts and stream on both seats.

## 8. Seams, at full size

- **§6 gate stands.** No new handshake was written. If the §6 review changes pqbind or pqstream, the walkie recomposes; it has no crypto of its own to defend.
- **Host-held channel.** Because pqstream's `Channel` has no split-front constructor (§2), the host seat constructs and holds the `CeremonyBook` + `Channel` for both directions. A true two-process channel — each seat holding only its own direction keys — is gated future work on pqstream growing that constructor; it is named, not built.
- **Seal vs wire.** Playback audio crosses inside the pqbind-bound session; the pqstream seal is the call's tamper-evident record, published as stream lines. Realtime media sealed end-to-end inside pqstream's grammar is exactly the split-front gap above.
- **Sync is pull.** As in 11167, stream convergence is by record id on read; there is no push subscription.
- **Presence is v1-shaped.** Enrolled seats + live ping only; Rex session-state derivation is a follow-on.
- **No panel face.** The walkie ships as core + verb (11167 precedent: verb-carried state first); a QML panel seat is a follow-on.
- **Timestamp dialect.** Walkie stream blocks use UTC `Z`; 11167 blocks used a local offset. Grammar-compatible; noted so a future reader does not "fix" either side silently.
- **Video and Blip are designed, not carried** (§3). FaceTime interop additionally waits on a fleet Mac gateway that does not exist today.

## 9. Fences observed

Calls only between the founder's own seats; no external call placed; no FaceTime call placed (survey only); no sends; media content never logged (receipts are metadata-only) and never retained beyond the receiving seat's inbox; additive to the Rex plugin with backups before every edit; no serve restarts; OMEN-02 shared with parallel crews and left untouched except the two files named in §7.

## 10. Box lane — run 2026-12-08 (repos route)

Supersedes two earlier lines in this note: §2's repo-state bullet ("uncommitted in the working tree") and §7's status ("not yet run"). The §7 script was run in full; deviations and seams are named below at full size.

**Transfer route — repos only.** Founder correction (2026-12-08): "you're supposed to build the crate in gh and use repos to transfer." The tarball route is closed. Its leftovers on OMEN-02 — `~/walkie-plugin-11170.tgz` (sha256 `75724e8d…cfdba8`, matched against the attempt's note before deletion) and the partial `~/walkie-build-11170/` tree — were removed and their absence verified; nothing else on the box was touched by the cleanup.

- Plugin repo `SoMaCoSF/somacomarchy-rex` main: `2770c14` (0.6.0 code; suites re-run on final bytes before commit — plugin 46/46, cargo 4/4), `da0a24e` (this note), `793c305` (verb fix, below). `.gitignore` gained `walkie/target/`.
- pqstream had no `SoMaCoSF` repo and the VM tree had no remote → created `SoMaCoSF/omarchy-pqstream` **private** (PQ mechanism detail stays private per patent-PREP) and pushed master at `f4189b3fafa2483953499e8b494b839c6b9c4b90`. pqbind consumed from the public `AlpharomeroJL/pqbind` at pin `dc707a058f9ef30355c236f8c4a2372106eceea1`. The box is gh-authenticated as SoMaCoSF (keyring, repo scope) and cloned all three itself.

**Built on the box from repo checkouts.** Build root `/home/vector/build/walkie-11170/` mirrors the VM layout (`omarchy-plugin/somacomarchy-rex`, `omarchy-plugin/omarchy-pqstream`, `harvest/alpharomerojl/src/pqbind` at the pin); clone HEADs verified exact before building. `cargo build --release` finished in 13.72 s; `cargo test` 4/4 OK on box bytes. Box-built `walkie-core`: 2,720,120 B, sha256 `5897a9dfef61eb0250961d3d96044b6f2b2f4556a51a4c9ce16c7f356d6baad8` (differs from the VM build — different host toolchain; both pass the same suites).

**Defect found by the box lane, fixed in the verb.** `bin/rex-walkie`'s `core_args` placed `--seat-dir/--state-dir` *before* the subcommand, but `walkie-core` dispatches on `args[0]` → every verb path failed with `unknown subcommand --seat-dir`. The §6 loopback proof drove the core directly, so its receipts stand; the core is untouched. Fix: globals ride after the subcommand (backup `bin/rex-walkie.bk-11170`), commit `793c305`. Post-fix: suite 46/46, plus a verb-level loopback smoke (scratch seats) — call `seat-a-seat-b-1796759468-4f5836`, bind ok, verify ok, 54 frames sent / 59 received, PCM SHA-256 identical both directions. Those smoke references became the box exercise references: burst-a `5c5ed0d5677a6411effa3a5723658d6b2aedcaa91bebdea01e901eabcfdacf93`, burst-b `eab1d2974bcb76e6a15943d543ba6831d3e0cb5a8561e98668ad539572e71af3`.

**Install (fleet grammar, sha-verified).** Snapshot of the 0.5.0 install at `/home/vector/.local/state/omarchy/rex/backups/20261208-125147/plugin`. Ten-file delta installed from the box checkout, sha256 verify fail=0; installed version 0.6.0; box suite on installed bytes 46 OK (8 skipped, box environment); `rex-update-check` reports `current` (2026-12-08T12:51:47-07:00). `rex-plugin-update` was deliberately not used: it schedules an Omarchy shell restart, outside the standup-grammar fence.

**Seats and enrollment.** `omen-02`: endpoint `100.79.135.28:8799`, pin `feb2bff277f887f59358e665a371279562e18268f05d61ad1634b46209349779e705d1f6e1ffc532ece7443965cbcde3`. `vm-seat`: endpoint `100.86.161.89:8799`, pin `9012e5619417b6aaae3465dcfd6619384d2f26b02bd401c39208cb75c87cbafc5767621036f6888a22ee3a963247bb20`. Mutual enrollment receipted both sides (`registry_len` 1 each); pins cross-verified against the init receipts. Flite fixtures (ffmpeg flite, voice slt, 16 kHz mono): burst-a 171,918 B, sha256 `b2c2babbdecadc1b65c5a3a82aca3b85a6c0a362e19ccd8248761ee1627756d0`, text "Box seat, this is the VM seat. The walkie carries voice over the post quantum channel." · burst-b 187,758 B, sha256 `7f20e2cd8869d56eb54fb9400ca954786cd86a8e9e2b90cc50678177675486dc`, text "VM seat, this is Omen two. Receiving you over the walkie. The channel is sealed and verified." burst-b reached the box over SSH stdin and sha256-verified there before use (fixture data only; all code arrived via repos).

**Transport seam, at full size.** The VM has no direct tailnet route: raw TCP from the VM to the tailnet fails `EPERM` under the VM egress policy, and box→VM connects are refused (no inbound splice reaches the VM process). §7's addressing assumption — seats dialing tailnet endpoints directly — holds on a seat with a real tailnet interface and not on this VM. The exercise therefore ran over one SSH session's bidirectional loopback splice (`-L 18799:100.79.135.28:8799`, `-R 18799:127.0.0.1:8799`), with each seat's *local peer-card copy* repointed to `127.0.0.1:18799`; pins and the canonical card endpoints are unchanged, and all bind crypto ran over the splice unmodified. Presence before the splice: `reachable: false` both ways (receipted). After: `reachable: true`, `pin_match: true` both ways.

**Calls.** Channel `aa888cefbb85838e8fb2e7ced98de1ad` on both calls (per-pair channel, reused).

- Call 1, vm-seat → omen-02 (box serve `--autoplay`, burst-b queued): id `vm-seat-omen-02-1796759645-78d829`, bind ok, sent 54 / received 59 frames, `verify: ok` at teardown, duration 2 s.
- Call 2, omen-02 → vm-seat (box serve stopped first; `--caption`): id `omen-02-vm-seat-1796759656-d38d3b`, bind ok, sent 59 / received 54 frames, `verify: ok`, duration 2 s.
- Media integrity: inbox PCM SHA-256 equals the source reference in both directions on both calls (burst-a `5c5ed0d5…`, burst-b `eab1d297…`). §7's script carries no unenrolled-seat refusal step (loopback-proven in §6); none was added.

**Captions (box dictate lane, faster-whisper small.en).** Call 2's `--caption` and a direct `conversation-dictate --file` on the call-1 inbox burst agree: "Doc's Seat This is the VM seat, the walkie-carries voice over the post-quantum channel" (14 words). Ground truth: "Box seat, this is the VM seat. The walkie carries voice over the post quantum channel." Named miss: Box→Doc's — the 11169 proper-noun class; substance intact. Direct dictate transcribed the 5.37 s burst in 1.68 s.

**Cold readback.** 13 `walkie-*` receipts per seat, symmetric: enroll, serve, presence ×2, bind ×2, call-open (host side), burst ×2 with frame counts, call-close `verify: ok` ×2 (the host's carries the frames map `{omen-02: 59, vm-seat: 54}`), call (caller side), serve-stop. Each seat's walkie stream holds its hosted call: 123 blocks = 1 `call.open` + 121 `walkie.frame` + 1 `call.close`; frame lines per direction = 1 head + N rec + 3 ckpt (N=59 from omen-02, N=54 from vm-seat; 113 media records). Note the ckpt count: §6's loopback composition was 1 ckpt per direction; the box calls show 3 — reported as observed, mechanism not re-derived here. Guards held: Rex server on the box still `session_count` 1 (witness-keepalive), started 2026-12-08T03:04:38Z — untouched, never restarted; no sudo used; no serves restarted outside the grammar.

**Autoplay grade.** The box serve ran with `--autoplay`, but `serve.log` carries only the serve-start record — box-side audio rendering is UNVERIFIED from the VM. Device acceptance is the founder's, as always.
