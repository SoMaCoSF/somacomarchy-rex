<!-- SOM-DOC-11120-v1.0.0 -->
<!-- Ghost Catalog: SOM-DOC-11120 | somacomarchy.rex cross-box recipe | SoMaCoSF -->

# CROSSBOX-RECIPE — open a Somacomarchy panel on OMEN-02 from OMEN-01, via Rex

## Top Header

- **STAMP:** SOM-DOC-11120-v1.0.0 · founder order 2026-12-07 ("how
  i can open a somacomarchy panel on the omen-01 box, via rex —
  like from the jevie library") · companion to SOM-DOC-11115
  (the panel) and REX-CAPABILITY-ENUMERATION.md (the API surface,
  SOM-DOC-11118).
- **BUILDER:** anyone with the box's SSH path (Witness/Prime) for
  the BOX steps, the founder for the steps marked FOUNDER, and the
  founder's Rex app on OMEN-01 for the REX steps. No compile step.
  The whole recipe is `rex api call` verbs plus one shell verb
  (`omarchy-shell`), given verbatim in Part C.
- **VALIDATOR:** re-derive every claim with:
  ```sh
  # on OMEN-02 (SSH over the Tailscale tunnel), the proven leg:
  rex api call server.status            # session_count baseline
  rex api call session.create '{"label":"recheck","initial_windows":[{"window_label":"main","layout":{"block":{"flavor":"com.superlogical.terminal.shell"}}}]}'
  #   -> note session_id + block_id from initial_windows[0]
  rex api call block.method '{"session_id":"<sid>","block_id":"<bid>","method":"write","args":{"data":"OMARCHY_PATH=/usr/share/omarchy WAYLAND_DISPLAY=wayland-1 omarchy-shell shell summon somacomarchy.preflight\n"}}'
  rex api call block.method '{"session_id":"<sid>","block_id":"<bid>","method":"format","args":{"format":"text","trim":true}}'
  #   -> the terminal shows the command and the shell's reply: ok
  XDG_RUNTIME_DIR=/run/user/1000 HYPRLAND_INSTANCE_SIGNATURE=$(ls /run/user/1000/hypr | head -1) hyprctl clients
  #   -> a new "org.quickshell | Preflight" window exists; repeat
  #      with "shell hide somacomarchy.preflight" and it is gone
  rex api call session.destroy '{"session_id":"<sid>"}'
  journalctl --user --since "-5 min" | grep -ciE "qml.*(error|warning)"   # 0
  # the stopped leg:
  rex api call server.tailscale.login   # rc 1, the 409 in Part B,
                                        # until enable has run
  ```
- **THE MATH — the protocol.** Twelve steps, each one call. The
  invariants a validator checks: (i) `session_count` after the
  proof equals the count before it; (ii) the compositor's panel
  window set after `hide` equals the set before `summon`;
  (iii) Rex enforces enable → login (a login call before enable
  is a 409, Part B); (iv) a panel verb is the same string local
  and remote — only the transport changes.

  | # | Actor | Call | Carries |
  |---|---|---|---|
  | P1 | BOX | `server.tailscale.enable {allow_tailnet_members, hostname}` | starts OMEN-02 Rex's own Tailscale device, signed out |
  | P2 | BOX | `server.tailscale.login` | asks Tailscale for the sign-in link |
  | P3 | FOUNDER | open the link, sign in | the only credential act in the recipe |
  | P4 | BOX | `server.status` | read back the Rex device name/address + `host_id` |
  | P5 | REX (OMEN-01) | `hosts.put {host:{label, endpoints, host_id}}` | teaches OMEN-01's Rex the OMEN-02 host |
  | P6 | REX | connect to host → `session.list` / `session.create` | pick or make a session on OMEN-02 |
  | P7 | REX | `session.attach {session_id}` | events + current view on the connection |
  | P8 | REX | `block.method write` the summon line into a terminal block | the Jevie-library verb, carried by Rex |
  | P9 | BOX | `omarchy-shell shell summon <id>` executes | the panel window appears on OMEN-02 |
  | P10 | REX | `data.connect {session_id, block_id, data_ref_id:"terminal"}` | one-time ticket → live block stream to OMEN-01 |
  | P11 | REX | `block.method write` the hide line | the panel window closes on OMEN-02 |
  | P12 | REX | `session.detach` / disconnect | session and panel state persist on OMEN-02 |

```mermaid
sequenceDiagram
  participant F as FOUNDER (OMEN-01)
  participant R1 as Rex client (OMEN-01)
  participant R2 as Rex server (OMEN-02)
  participant SH as omarchy-shell (OMEN-02)
  participant D as OMEN-02 display
  Note over R2: P1 enable, P2 login (BOX, local socket only)
  F->>R2: P3 open sign-in link, sign in (browser)
  R2-->>R1: P4 device reachable on tailnet (name + host_id)
  F->>R1: P5 hosts.put label omen-02, endpoint = tailnet name
  R1->>R2: P6 session.create (terminal block)
  R1->>R2: P7 session.attach
  R1->>R2: P8 block.method write: omarchy-shell shell summon somacomarchy.preflight
  R2->>SH: command runs in the block's shell
  SH->>D: P9 panel window opens (org.quickshell | Preflight)
  SH-->>R2: reply "ok" in the terminal
  R2-->>R1: block.method format reads "ok" back
  R1->>R2: P10 data.connect (terminal) - ticket, HELLO, live stream
  R1->>R2: P11 block.method write: shell hide somacomarchy.preflight
  SH->>D: panel window closes
  R1->>R2: P12 detach - session persists on OMEN-02
```

## Part A — the proven leg: a Rex session on OMEN-02 opens a fleet panel

Proven live on OMEN-02, 2026-12-07 ~12:2x PT, against Rex 1.0.1
(api_revision 31), driving the server only through `rex api call`
(the proof script ran on the box at `/tmp/crossbox-proof9.py`;
the validator block above re-derives it by hand). The panel
chosen for the decisive run is `somacomarchy.preflight` — unlike
Widgets it was closed at baseline, so both transitions are real.

```
BASELINE quickshell panel windows (2):
  org.quickshell | Conversation | ws=1 mapped=True visible=True
  org.quickshell | Widgets | ws=1 mapped=True visible=True
STATUS BEFORE: session_count=0
CREATE: {"session_id": "session:01a251f1-c266-7da4-9644-ff46b7f29118", "initial_windows": [{"window_id": "window:01a251f1-c273-79c5-a0cd-ca61c3dc4fb8", "block_ids": ["block:01a251f1-c267-72e1-aa5a-73d71065fd5a"], "revision": 1}]}
SCREEN AFTER SUMMON PREFLIGHT (last 250):
~ ❯ OMARCHY_PATH=/usr/share/omarchy WAYLAND_DISPLAY=wayland-1 omarchy-shell shell summon somacomarchy.preflight
ok
AFTER SUMMON quickshell panel windows (3):
  org.quickshell | Conversation | ws=1 mapped=True visible=True
  org.quickshell | Preflight | ws=1 mapped=True visible=True
  org.quickshell | Widgets | ws=1 mapped=True visible=True
NEW WINDOWS: ['org.quickshell | Preflight | ws=1 mapped=True visible=True']
SCREEN AFTER HIDE PREFLIGHT: (the hide line typed the same way; no reply text)
AFTER HIDE quickshell panel windows (2): Conversation, Widgets
REMAINING vs BASELINE: []
JOURNAL preflight lines in window: 0
JOURNAL QML error/warning lines in window (all sources): 0
DESTROY: ok
STATUS AFTER: session_count=0
```

Supporting runs, same day, same path (sessions
`crossbox-proof-11120`, `…b`, `…c`, `…e`, `…f` — all destroyed,
counts returned to baseline every time):

- The summon line against `somacomarchy.widgets` returned the
  shell's `ok` in the terminal on every run. Widgets was already
  open at baseline (the founder was at the box), so its window
  record is invariant across summon/hide — the preflight run
  above is the transition proof.
- **The close verb is `shell hide <id>`.** Found by elimination
  on this shell build: `shell dismiss / close / unsummon / show
  / open / raise / activate / focus / banish` all answer
  "Function not found." `shell toggle <id>` exists and returns
  rc 0 with an empty reply, but produced no window transition in
  three runs. `hide` transitions: the preflight window is gone
  from `hyprctl clients` after it.
- Panel visibility has **no query verb**: `shell listPanels`,
  `shell openPanels`, `shell state`, `shell windows`,
  `shell visible` are all "Function not found", and
  `listPlugins`' `active` field tracks services, not panels.
  The compositor's window list is the witness.
- Env exports are required over any non-login shell:
  `OMARCHY_PATH=/usr/share/omarchy` and
  `WAYLAND_DISPLAY=wayland-1` (the v0.1.0 build's find, reconfirmed
  in every run here).

## Part B — the Tailscale leg: prepared, stopped at the server's gate

The brief assumed login → sign-in → enable. **The server
enforces the opposite order**, and this leg stops there by
design (enable changes the Rex server's network posture; it is
a founder-gated act, and the prep rules for this build forbade
calling it before sign-in).

Called on OMEN-02, 2026-12-07 ~12:1x PT, over the local socket:

```
$ rex api call server.tailscale.login
rc=1
stderr: Error: stream response "control-1" failed: enable Tailscale before requesting a sign-in link (status=409 code=conflict)
```

`server.status` before and after the call, unchanged:
`tailscale: {"state": "disabled", "allow_tailnet_members": false}`.
**No sign-in link exists** — there is nothing to capture, and no
expiry to state (the API's login schema names no expiry; treat
any minted link as use-promptly, and re-run the login call to
mint a fresh one if it lapses).

What enable actually is, from `rex api describe
server.tailscale.enable` (Local: true — callable only from the
box): it *starts* the server's Tailscale device, signed out.
Required argument: `allow_tailnet_members` (true = anyone the
tailnet's access rules allow may reach the server; false = only
the Tailscale user who signs the device in). Optional:
`hostname` (the device name; the server's configured name, or
`rex`, if left out), `auth_key` (browserless sign-in — not used
here), `control_url`, `advertise_tags`. Only after this call
does `server.tailscale.login` return a link.

**The founder's tap that unblocks the leg:** approve running P1
on OMEN-02, with a hostname choice — the recipe suggests
`omen-02-rex`, because OMEN-01's bundled Rex server will want
its own device name and two devices both defaulting to `rex`
collide on the tailnet. After the tap, P2 mints the link and P3
is the founder's sign-in click.

## Part C — the full recipe (OMEN-01 → OMEN-02)

Phase 1 — OMEN-02's Rex joins the tailnet as its own device:

1. **[BOX]** `rex api call server.tailscale.enable
   '{"allow_tailnet_members": true, "hostname": "omen-02-rex"}'`
   — gated on the founder's tap (Part B). Run on OMEN-02 itself;
   the method is Local-only and refuses remote callers.
2. **[BOX]** `rex api call server.tailscale.login` — the reply's
   `tailscale` object carries the sign-in link.
3. **[FOUNDER]** Open the link and sign in with the tailnet
   account. The only credential act in the recipe.
4. **[BOX]** `rex api call server.status` — confirm
   `tailscale.state` is signed in and read the device name /
   tailnet address from the `tailscale` object. The server's
   `host_id` is `910f2f22-c870-4ce2-a8b6-cfbeb4c89050`
   (verified 2026-12-07; it is how OMEN-01's Rex will know this
   host is this server).

Phase 2 — OMEN-01's Rex learns the host:

5. **[FOUNDER, on OMEN-01]** In the Rex app (or its `rex` CLI
   against OMEN-01's own bundled server):
   `rex api call hosts.put '{"host": {"label": "omen-02",
   "endpoints": ["<omen-02-rex tailnet address from step 4>"],
   "host_id": "910f2f22-c870-4ce2-a8b6-cfbeb4c89050"}}'`
   Endpoints take the forms the `rex -S` option accepts.
   Verify with `rex api call hosts.list` — `omen-02` is listed.
   (OMEN-01's Rex was not answering on the tailnet port during
   prep and Witness has no access path to that box, so the
   Windows app's own Add-Host UI path is UNVERIFIED; `hosts.put`
   is the documented API form of the same record.)

Phase 3 — drive OMEN-02 from OMEN-01:

6. **[REX]** Connect the OMEN-01 client to host `omen-02`.
   `session.list` shows OMEN-02's sessions; or create one:
   `session.create '{"label": "from-omen-01",
   "initial_windows": [{"window_label": "main", "layout":
   {"block": {"flavor": "com.superlogical.terminal.shell"}}}]}'`.
7. **[REX]** `session.attach '{"session_id": "<id>"}'` —
   returns this connection's `client_id` and the session's
   current view; session events stream on the connection.
8. **[REX]** Type the panel verb into the session's terminal
   block: `block.method '{"session_id": "<id>", "block_id":
   "<bid>", "method": "write", "args": {"data":
   "OMARCHY_PATH=/usr/share/omarchy WAYLAND_DISPLAY=wayland-1
   omarchy-shell shell summon somacomarchy.<panel-id>\n"}}'`.
   Read the shell's `ok` back with `block.method` `format`.
   Any fleet panel id works — the Part A proof used
   `somacomarchy.preflight` and `somacomarchy.widgets`.
9. **[REX]** To watch the terminal live instead of polling
   `format`: `data.connect '{"session_id": "<id>", "block_id":
   "<bid>", "data_ref_id": "terminal", "subprotocol":
   "rex.data.terminal.v1"}'` returns a single-use `ticket` and
   `expires_in_ms`; open the data connection sending the ticket
   in its HELLO message. File blocks stream the same way as
   `rex.data.bytes.v1` (the fs/terminal `*_begin` methods mint
   those tickets).
10. **[REX]** Close the panel: the same write path with
    `omarchy-shell shell hide somacomarchy.<panel-id>`.
11. **[REX]** `session.detach` or disconnect. The session, its
    blocks, and OMEN-02's desktop state persist server-side;
    nothing about the panel lived on OMEN-01.

Phase 4 — the API-native variant (surface verified by
`describe`, not exercised — no second Rex client was connected
during prep):

12. **[REX]** `client.list` + `client.inspect` name the clients
    attached to OMEN-02's server and the actions each declares.
    `client.perform '{"client_id": "<id>", "action": "<name>",
    "args": {...}}'` asks that client to perform one of its own
    actions and waits for the answer. `client.action` is the
    mirror verb (perform a config/block action as this client),
    and its `server` / `servers` arguments route an action to
    another server the calling client is connected to — the
    cross-server call form, for when one client holds both boxes.

## Part D — the Jevie parallel

The "jevie library" is the shell's callable verb surface:
`omarchy-shell shell summon <id>`, `shell hide <id>`, `shell
listPlugins`, `shell ping` (and per-plugin `open` where a plugin
registers its own IPC target — `somacomarchy.widgets` does not;
the shell verbs are the universal path). Rex is the carrier:
hosts + attach move the call between boxes, block streams move
the content back. So the founder's sentence resolves to: **pick
the verb from the library, put it in a Rex terminal block (or a
client action), and it lands on OMEN-02's shell unchanged.** The
call is identical local and remote; only the transport differs —
SSH proved the transport's last mile today, Tailscale (Part B)
is the one gate left.

## The honest seam, at full size

Rex moves sessions and block streams. It does not move rendered
surfaces. The QML panel is drawn by OMEN-02's shell on OMEN-02's
display; no method in the ~110-method surface streams a
compositor surface, and the capability enumeration confirms the
only data subprotocols are `rex.data.terminal.v1` (block text)
and `rex.data.bytes.v1` (file bytes). So from OMEN-01 the
founder gets **control** of OMEN-02's panels — summon and hide
any of them, watch the terminal blocks that drive them, stream
files — while the panel itself renders where it always did.
Seeing the panel from OMEN-01 is a screen-sharing problem,
outside Rex entirely.

## Honest gaps

- **Phase 1 is not run.** Enable is founder-gated and the login
  call is refused until it runs (Part B). Everything after P3 is
  written from the API's own `describe` schemas, verified
  2026-12-07, and is UNVERIFIED as a run.
- **OMEN-01 is untouched and untested.** No access path exists
  (its Rex was not answering on the tailnet port during prep);
  Phase 2's UI form and Phase 3's client behavior on Windows are
  documented-API claims, not receipts.
- **Phase 4 (client.perform / client.action cross-server) is
  described, not exercised** — it needs a second connected Rex
  client, which only exists once Phase 1–2 land.
- **Visual acceptance of the summoned panel is the founder's**,
  as with every fleet panel: the proof's witness is the
  compositor's window list plus a clean journal, not a seen
  screen. (A pixel witness was attempted and discarded — the
  founder was live at the desktop during the runs, so the screen
  region changed for reasons unrelated to the proof.)
- `shell toggle` is recorded as observed-inert for panel
  visibility on this shell build; if a later shell build makes
  toggle transition windows, `hide` remains correct but the
  recipe's note should be re-checked.
- This file is left uncommitted in the local repo: the v0.2.0
  build (SOM-DOC-11119) is working the same tree concurrently,
  and its commit sequence owns HEAD until it lands.
