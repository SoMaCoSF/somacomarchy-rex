<!-- SOM-DOC-11122-v1.0.0 -->
<!-- Ghost Catalog: SOM-DOC-11122 | somacomarchy.rex | SoMaCoSF -->

# BUILD-NOTE — somacomarchy.rex v0.3.0, the Settings seat

## Top Header

- **STAMP:** SOM-DOC-11122-v1.0.0 · plugin `somacomarchy.rex` ·
  version 0.3.0 · founder order 2026-12-07 ("lets get the
  tailscale tail nets working — that should be in the settings
  panel for somacomarchy in the rex panel, with current config").
  Extends v0.2.0 (SOM-DOC-11119) in the same repo; nothing from
  v0.1.0/v0.2.0 was removed. **Built on the local branch
  `settings-seat` (commit `5a98561`), NOT merged to main, NOT
  pushed** — main was being published concurrently by a sibling
  crew (SOM-DOC-11124 sits under this branch as its parent).
- **BUILDER:** the plugin tree on the branch plus the bridge
  compile (std-only Rust, zero registry dependencies):
  ```sh
  cd ~/workspace/omarchy-plugin/somacomarchy-rex
  git checkout settings-seat
  export PATH="$HOME/.cargo/bin:$PATH"
  cd bridge && cargo test && cargo build --release
  cp target/release/rex-bridge ../bin/rex-bridge && cd ..
  python3 -m unittest discover -s tests -v        # must be green
  # install on OMEN-02 (SSH over the Tailscale tunnel):
  tar czf /tmp/rex-v030.tar.gz --exclude=.git \
    --exclude=bridge/target --exclude=__pycache__ \
    --exclude=tests/__pycache__ --exclude=bin/__pycache__ \
    --exclude=bin/rex-bridge .
  scp -i /home/hatch/.ssh/id_ed25519 -o IdentitiesOnly=yes \
    -o "ProxyCommand=python3 ~/workspace/tools/ssh-proxy-connect.py %h %p" \
    /tmp/rex-v030.tar.gz vector@100.79.135.28:/tmp/rex-v030.tar.gz
  # then, on the box:
  cd ~/.config/omarchy/plugins/somacomarchy.rex
  tar xzf /tmp/rex-v030.tar.gz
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
  cd ~/workspace/omarchy-plugin/somacomarchy-rex   # branch settings-seat
  python3 -m unittest discover -s tests -v
  #   -> 27 tests OK on the VM (incl. the QML load gate, rig present)
  cd bridge && cargo test
  #   -> 11 tests OK (JSON + WS vectors, fake-socket protocol,
  #      tailscale verbs, config read)
  # on the box, against the installed copy, READ-ONLY:
  cd ~/.config/omarchy/plugins/somacomarchy.rex
  bin/rex-bridge config          # status+whoami over one connection
  REX_TRANSPORT=bridge bin/rex-probe | python3 -m json.tool
  #   -> "config": the shaped read model (tailscale/pairing/config/
  #      listeners/host identity), transport bridge, 0 fallbacks
  REX_TRANSPORT=bridge bin/rex-act server-config   # same shaping
  bin/rex-bridge call server.stop
  #   -> {"ok":false,"error":"refused: server.stop is not a
  #      bridge verb ..."} — the exclusion, one layer down
  omarchy plugin validate ~/.config/omarchy/plugins/somacomarchy.rex  # rc 0
  ```
- **THE MATH — the config field → API source mapping.** The seat
  renders ONE shaped object, the probe's `config`
  (`bin/rex-probe: shape_config(server.status, server.whoami)`);
  the bridge's `config` read returns the same pair unshaped over
  one connection. Every field's source:

  | Seat field | API source |
  |---|---|
  | Tailscale state | `server.status` → `tailscale.state` (`disabled` / `starting` / `needs_login` / `needs_machine_approval` / `running`) |
  | Sign-in link + present flag | `status.tailscale.auth_url` — rendered **only while state is `needs_login`**, from the freshest read that carries it (probe, else the login reply the panel stashed); any other state retires it, so a stale link is never presented as live |
  | Who may connect | `status.tailscale.allow_tailnet_members` |
  | Device name | `status.tailscale.dns_name` (null until the device is known — rendered as absence, never a guess) |
  | Tailnet name | `status.tailscale.tailnet_name` |
  | HTTPS state / address | `status.tailscale.https.state` / `.url` |
  | Signed-in account | `status.tailscale.account.login_name` |
  | Error / tags / control server | `status.tailscale.error` / `.tags` / `.control_url` |
  | Pairing state | `status.pairing.state` — the status object carries **no pairing code or TTL**; codes ride `server.pairing.open`'s reply, a write path this seat does not take, and the seat says so |
  | Config generation / hash | `status.config.generation` / `.hash` |
  | Host id / instance / pid / started / exit-when-empty | `server.status` top level |
  | Listeners | `status.listeners`, verbatim (endpoint, transport, admission, primary) |
  | You, to this server | `server.whoami`, verbatim |
  | Device-name field | **Not a status field.** `hostname` is an enable-time input (`server.tailscale.enable` payload; ignored once the device runs). The seat's field is that input, prefilled `omen-02-rex` — never dressed as a readback |

  The writes, all behind the panel's existing two-tap confirm
  (first tap arms, second within five seconds fires):

  | Verb (bin/rex-act) | Method + payload | Notes |
  |---|---|---|
  | `ts-enable <allow:true\|false> [hostname]` | `server.tailscale.enable {allow_tailnet_members, hostname?}` | `allow_tailnet_members` is schema-required; on a running device the call only applies the flag |
  | `ts-login` | `server.tailscale.login {}` then `server.status` polls (≤ 6 reads, `REX_TS_POLL_SEC` apart, default 0.75 s) until `auth_url` shows | Login is documented idempotent — re-asking starts nothing new; the link may land after the login reply, hence the bounded poll; the verb returns the freshest tailscale object it saw |
  | `ts-disable` | `server.tailscale.disable {}` | Idempotent; keeps the device's sign-in for the next enable; closes tailnet connections, sessions keep running |

  `server.tailscale.*` are **local-only** methods: the server
  accepts them only over its own unix socket (403 over TCP or
  Tailscale) — which is exactly the bridge's path. `server.stop`
  remains excluded at every layer: no act verb, and the bridge
  refuses it by name before any connection (tests assert both).

```mermaid
flowchart TD
  S[Panel.qml — Settings seat] -->|reads| PR[Probe.qml]
  PR --> RP[bin/rex-probe]
  RP --> SC[shape_config: status + whoami]
  S -->|two-tap confirm| RA[bin/rex-act ts-enable / ts-login / ts-disable]
  RP --> T{transport}
  RA --> T
  SC --> T
  T -->|socket first| BR[bin/rex-bridge — Rust, rex.control.v1]
  T -.->|transport failure only| CLI[rex CLI]
  BR -->|websocket over unix socket| SV[Rex server 1.0.1]
  CLI --> SV
  SV --> TS[server.tailscale.enable / login / disable — local-only]
  SV --> ST[server.status / server.whoami]
  BR --> CFG[rex-bridge config — the same pair, one connection]
```

## What v0.3.0 adds

1. **The Settings seat** — sixth tab. Built-in Tailscale group
   (state, HTTPS, who-may-connect, account, tags, control server,
   last error; the `needs_login` block with the sign-in link as a
   selectable read-only field, or the not-yet-issued wording when
   no link has landed; the `needs_machine_approval` line), the
   enable inputs (device-name field prefilled `omen-02-rex`,
   tailnet-members checkbox default on), the three confirmed
   writes, a Pairing group (state + the no-code-in-status note),
   a Server identity group (host id as a selectable field,
   instance/pid/started/exit-when-empty, config generation +
   hash, whoami), and a Listeners group. Poll discipline is
   unchanged: the seat reads the panel probe, which polls only
   while the panel is open; there is no daemon and no new timer
   (the login poll lives inside the act verb, bounded and
   action-scoped). The update group stays on the Server seat.
   The header's maroon text now names the Settings seat's
   config-changing verbs alongside the destructive pair; the
   maroon "?" marker stays — the panel still carries destroy
   session and close block.
2. **Probe `config` shaping** (`shape_config`) — additive key on
   the contract-1 probe object, derived only from
   `server.status` + `server.whoami`; a field the server left
   out stays null/`[]`/`""` per the shape.
3. **rex-act config verbs** — `server-config` (the read model,
   for the seat's checks and validators), `ts-enable`,
   `ts-login` (with the bounded status poll), `ts-disable`.
4. **Bridge** — a `config` subcommand (status + whoami over one
   connection, merged) and fake-socket coverage of the
   `server.tailscale.*` verbs; the tailscale verbs themselves
   ride the generic `call` like every other method. Bridge
   version 0.3.0 (it is the version the hello states).

## Live exercise receipts (OMEN-02, 2026-12-07, READ-ONLY)

Installed the branch build over v0.2.0 at
`~/.config/omarchy/plugins/somacomarchy.rex/` — six changed
files sha256-verified against the branch tree (Panel.qml
`aafed527…`, Probe.qml `c9688111…`, bin/rex-probe `acefade2…`,
bin/rex-act `c580a4f2…`, bridge/src/main.rs `4dd77ad1…`,
manifest.json `595d7b05…`); bridge rebuilt on the box;
`omarchy plugin validate` rc 0; enable rc 0; summon rc 0.

- `bin/rex-bridge ping` → ok over the socket (rex 1.0.1,
  api_revision 31).
- `bin/rex-bridge config` → the merged pair: pid 1239969,
  instance `b47fba03…`, host_id
  `910f2f22-c870-4ce2-a8b6-cfbeb4c89050`, config generation 1,
  hash `""`, two listeners (control socket, peer_credentials,
  primary; login-server socket), whoami account `vector`, peer
  over unix.
- `REX_TRANSPORT=bridge bin/rex-probe` → transport
  `{mode: bridge, fallbacks: 0}`; the `config` section renders
  the live state (below) with every not-yet-known field null.
- `REX_TRANSPORT=bridge bin/rex-act server-config` → the same
  shaping through the act path.
- Suites on the box, final bytes: Python 27 OK (1 stated skip —
  the QML load gate, no rig beside the installed tree), cargo
  11/11 OK. On the VM: Python 27/27 OK incl. the load gate,
  cargo 11/11 OK.

**No write verb was exercised against the live server.** Per the
task, enable/disable were not called, and no login was requested
either — see the state discrepancy below: with Tailscale off,
`server.tailscale.login` fails with `conflict` by design, so
there was no safe login re-request to make. The write path is
graded by the fake-socket and fake-CLI suites (payload mapping,
the login poll, the disable path, the stop exclusion) and by the
bridge's Rust fake-server round-trips.

## The live-state discrepancy, at full size

The task brief stated the box's live state as Tailscale
**enabled, `needs_login`, an auth_url pending**. What the server
actually reported at exercise time — three reads across the
session (the raw CLI status, then the bridge config read, then
the probe) — was **`disabled`, `allow_tailnet_members: false`,
no auth_url**, on a fresh server instance each time (the server
exits when empty; the instances seen started 19:30:03Z and
19:34:36Z, config generation 1). The earlier enable evidently
did not survive the server's exit-when-empty restarts: the
device keeps its sign-in server-side, but a restarted server
reports built-in Tailscale off until `server.tailscale.enable`
is called again. Re-enabling is now a two-tap act in this seat —
it was not performed here (the task forbade enable/disable
against the real server, and the founder's sign-in flow owns
that tap). The seat renders both states truthfully; the
`needs_login` render (link present and flagged, HTTPS pending,
device unnamed) is proven by the probe fixture test
(`FAKE_REX_TS=needs_login`) and the fake-socket login reply, not
by a live read.

## A pre-existing warning, proven not ours

Summoning the panel logs one QML warning — "Detected anchors on
an item that is managed by a layout" at Panel.qml[1177:15]. It
reproduces identically with v0.2.0's Panel.qml swapped into the
installed tree (same warning, same reported position), and the
v0.3.0 tree was then restored and sha-verified. The warning is a
standing artifact of the earlier seats (the v0.2.0 note's
"mid-extraction" attribution does not hold — it fires on clean
loads of final bytes); v0.3.0 introduces no new QML warning, and
the load gate (errors + invalid assignments) is green. Fixing
the legacy item is outside this task's fence; it is recorded
here so it stops being re-attributed.

## Honest gaps

- **Visual acceptance UNVERIFIED.** The panel loads on the box
  (validate rc 0, summon ok, load gate green under the rig), but
  no one has seen the Settings seat rendered. That grade is the
  founder's, on his box, as with v0.1.0 and v0.2.0.
- **The `needs_login` render is fixture-proven, not live-proven**
  — the live state at exercise time was `disabled` (see the
  discrepancy above). When the founder next enables Tailscale
  from the seat, the seat's pending-link block gets its first
  live read.
- **The write verbs are suite-proven, not live-proven** — by
  the task's own fence (no enable/disable against the real
  server; no safe login to re-request while off). Their payloads
  are graded against the fake CLI's call log and the fake
  socket server, and the schemas against the server's own
  `rex api describe` output, read live before building.
- **Pairing is read-only here, state only.** The status object
  exposes no pairing code or expiry; opening pairing
  (`server.pairing.open`) is a config change the founder did not
  ask this seat to carry.
- **The device name is not a readback.** Until the device is
  known to Tailscale (`dns_name`), the seat cannot show what
  name a past enable requested; the field is the next enable's
  input. Recorded in the mapping, not papered over.
