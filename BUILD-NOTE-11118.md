<!--
  SOM-DOC-11118-v1.0.0
  Ghost Catalog · DOC · rex-connection enumeration + infographic triple-ship
  Built 2026-12-07 · source of truth: REX-CAPABILITY-ENUMERATION.md (same dir)
-->

# REX x SOMACOMARCHY — the connection (SOM-DOC-11118)

## TOP HEADER

- **STAMP:** SOM-DOC-11118 (pre-assigned by Prime, ledgered before dispatch; this note does not re-ledger).
- **BUILDER:** Witness (subagent crew), 2026-12-07.
  - Enumerate: SSH to OMEN-02 (`ssh -i /home/hatch/.ssh/id_ed25519 -o IdentitiesOnly=yes -o ProxyCommand="python3 ~/workspace/tools/ssh-proxy-connect.py %h %p" -o BatchMode=yes vector@100.79.135.28 'bash -s'`, script on stdin) running `rex api list`, `rex api call block_creator.list`, `rex api describe` (7 pivotal methods), `rex api call server.status`, `rex api call server.version`. Raw pull: `~/workspace/rex-infographic/raw/enumeration.txt`; rendered record: `REX-CAPABILITY-ENUMERATION.md` beside this note.
  - Plate: `python3 ~/workspace/diagrams/rex-connection/build_plate.py` → `rex-plate.svg`.
  - Page: `python3 ~/workspace/diagrams/rex-connection/build_page.py` → `~/workspace/sites/somacomarchy/rex/index.html`.
  - Motion: `python3 ~/workspace/imbue-motion/rex-connection/render.py`, then the ffmpeg lines in `BEATS.md`/`critic.md` there → `rex-connection.mp4` + `rex-connection.gif` (masters); site encodes per the deploy step (960x540 crf 30 MP4; 344w 5fps 64-color GIF).
  - Deploy: `python3 ~/workspace/sites/somacomarchy/deploy-rex.py` (Vercel project `prj_fM2RcD3Hh8HLhF1eGuOJpdf7OcCa`, team `team_MJNSdIKAxPJySa21R8pNNlXZ`, full 18-file set by sha; deployment `dpl_5TgtM4y1CWUxk2vk5PqxQnYDHoBb`, READY first poll).
- **VALIDATOR:** anyone with box access and a browser.
  - Re-derive: re-run the enumeration commands above on OMEN-02 and diff the counts against THE MATH below and `REX-CAPABILITY-ENUMERATION.md`.
  - Re-render: `node ~/workspace/tools/shot/shot.mjs ~/workspace/diagrams/rex-connection/rex-plate.svg /tmp/p.png --width 1440 --height 1304` and the page at widths 1280 and 390; read the PNGs back.
  - Re-probe motion: `ffprobe -v error -show_entries format=duration -show_entries stream=codec_name,width,height rex-connection.mp4` → 24.000 s, h264, 1280x720.
  - Re-verify live: fetch `https://somacomarchy.somacosf.com/rex/` and its three assets; sha256 must equal the files under `~/workspace/sites/somacomarchy/rex/` (verified at ship: all MATCH, plus fleet `index.html` MATCH with the one added Rex tab).
- **THE MATH:** every number traces to the live pull, not to docs.
  - RPC methods: `rex api list` = **82**. By family: session 43 + server 17 + client 10 + block 3 + hosts 3 + target 2 + block_creator 1 + data 1 + focus_history 1 + help 1 = **82**. ✓
  - Block methods (via `help.all` / `block_creator.list`): terminal 20 + fs 2 + onboarding 2 + tunnel 1 = **25**. Total surface: 82 + 25 = **107**.
  - Creators: **4** (terminal, fs, tunnel, onboarding). Flavors: **5** (terminal.shell, fs.fs, tunnel.dial, tunnel.listen, onboarding.onboarding).
  - Block events: terminal 15 + tunnel 1 + onboarding 1 + fs 0 = **17**.
  - Server identity: Rex **1.0.1**, linux_amd64, **api_revision 31**, commit `fd6318a2a8b1aeb29f554dc25d55aaaa8febbdb0`, built 2026-12-03T16:21:45Z, dirty false.
  - Server state at pull: unix socket `/run/user/1000/rex/server.sock`, peer-credential admission, Tailscale disabled, pairing off, session_count 0. No probe session was needed; the server was left untouched (no stop, no tailscale/pairing change, no panel code change).

## What shipped (the triple-ship, one run)

1. **Interactive HTML** — https://somacomarchy.somacosf.com/rex/ : the plate inlined with 19 hover/focus/click groups (4 fleet nodes, the seam, 10 method families, 4 creators), each landing a receipt in the readout bar; the film below the plate; text below the visual. Fleet home index gained one pagetabs link (`rex/`); every other legacy byte carried by sha (augment-only; backup `index.html.bk-11118`).
2. **SVG** — `rex-plate.svg` (1440x1304 poster of the same plate; also served at `/rex/rex-plate.svg`). Gold on exactly two elements: the seam band and the closing line (script-audited at build).
3. **Motion** — `rex-connection.mp4` (24.000 s, 1280x720, 12 fps, h264 crf 20) + `rex-connection.gif` (640w palette master) in `~/workspace/imbue-motion/rex-connection/`; site encodes under `/rex/` (960x540 MP4, 73,155 B; 344w GIF, 87,848 B, both under the 90,000 B upload cap). Critic log: `critic.md` there (two rounds; verdict SHIP).

## The connection

```mermaid
flowchart LR
    P["somacomarchy.rex panel"] --> B["rex-bridge scripts"]
    B -->|"rex api call · unix socket · peer credentials"| A["Rex API · 82 RPC + 25 block methods"]
    A --> S["Rex Server 1.0.1"]
    S --> SES["sessions"]
    SES --> WIN["windows"]
    WIN --> BLK["blocks: terminal · fs · tunnel · onboarding"]
    BLK -->|"data.connect · WebSocket stream"| B
    M["somacomarchy.main"] --> A
```

## Honest gaps

- Panel visual acceptance on the box remains the founder's (UNVERIFIED over SSH); the panel itself is SOM-DOC-11115's record, untouched here.
- Live block streaming through `data.connect` is documented on the page as the v2 route; the v1 panel polls. Nothing on the page claims streaming is built.
- Site media are reduced encodes (upload cap); full masters live in the motion record.
