<!--
  SOM-DOC-11131-v1.0.0
  Ghost Catalog · DOC · somacomarchy.rex v0.3.0 ship: settings-seat merged to main, pushed, box loop closed
  Built 2026-12-07 · closes SOM-DOC-11122 (BUILD-NOTE-V030.md); publish precedent SOM-DOC-11124 (PUBLISH-NOTE.md)
-->

# SHIP — somacomarchy.rex v0.3.0 (SOM-DOC-11131)

## TOP HEADER

- **STAMP:** SOM-DOC-11131 (pre-assigned by Prime, ledgered before dispatch; this note does not re-ledger).
- **BUILDER:** Witness (subagent crew), 2026-12-07.
  - Suites (on the branch's final bytes, before merging): `cd ~/workspace/omarchy-plugin/somacomarchy-rex && python3 -m unittest discover -s tests` and `cd bridge && cargo test && cargo build --release` (cargo via `PATH="$HOME/.cargo/bin:$PATH"`).
  - Merge: `git checkout main && git merge --ff-only settings-seat` (main was a direct ancestor; FF is the repo's linear history style).
  - Registry: `~/workspace/omarchy-plugin/fleet-repo-drafts/fleet.json` — rex row `version` only, edited by anchored single-occurrence replace with a parsed-JSON diff assertion; backup at `fleet.json.bk-11131` beside it.
  - Push: `git push origin main` (no force).
  - Box check: SSH (`ssh -i /home/hatch/.ssh/id_ed25519 -o IdentitiesOnly=yes -o ProxyCommand="python3 ~/workspace/tools/ssh-proxy-connect.py %h %p" -o BatchMode=yes -o UserKnownHostsFile=/home/hatch/.ssh/known_hosts vector@100.79.135.28 'bash -s'`, script on stdin) running the installed plugin's `bin/rex-update-check`. The `UserKnownHostsFile` pin is required on this VM; its fingerprint is the founder-confirmed `SHA256:zYaAX0URlJVGvQI/uGmje+BkeDjNZN+YEx9oUmJ0xCQ`.
- **VALIDATOR:** anyone with the repo and box access.
  - `git ls-remote origin refs/heads/main` must equal local `git rev-parse HEAD` on `main` (both `7ccea96…` for the merge; this note lands as a follow-up docs commit on top, per the SOM-DOC-11124 precedent).
  - Re-run the two suites above on `main`: expect Python 27/27 OK, cargo 11/11 passed.
  - On the box: `~/.config/omarchy/plugins/somacomarchy.rex/bin/rex-update-check` must report `"state": "current"` with current 0.3.0 vs upstream 0.3.0.
  - fleet.json: parse both `fleet.json` and `fleet.json.bk-11131`; the only differing field is the `somacomarchy.rex` row's `version` (`0.2.0` → `0.3.0`).
- **THE MATH — the ship invariants:**
  - Lineage: `main(a86dc58) ⊂ settings-seat` with exactly two commits on top — `5a98561` (the seat) + `7ccea96` (its note) — so a fast-forward is exact: no merge commit, no rewritten history, `HEAD_after = 7ccea96` on both sides of the push.
  - Version equality closes the loop: `installed (box manifest) = 0.3.0`, `upstream (GitHub main manifest) = 0.3.0`, `registry (fleet.json rex row) = 0.3.0`. The update check is the equality test executed by the panel's own contract; `"current"` is its true value.
  - Registry diff cardinality: `|{rows differing}| = 1`, `|{fields differing}| = 1`. Asserted programmatically at edit time, not eyeballed.
  - No version was bumped by this run: `0.3.0` was set by the branch (SOM-DOC-11122); this run only moved it.

## Flow

```mermaid
flowchart LR
  A["settings-seat @ 7ccea96<br/>suites 27/27 + 11/11 green"] --> B["main fast-forward<br/>a86dc58 → 7ccea96"]
  B --> C["push origin main<br/>remote HEAD == local HEAD"]
  C --> D["fleet.json rex row<br/>0.2.0 → 0.3.0 (only field)"]
  C --> E["box: rex-update-check<br/>state: current"]
```

## Receipts

- **Pre-merge state (verified):** local `main` = remote `main` = `a86dc58a9f8332d9a197bf5400963255461a85fa`; `settings-seat` = `7ccea96806a9d6a222a9472e04c7edbebb96d5a0`, linear on top of `main`. Working tree clean except untracked sibling notes (left as found, see Gaps).
- **Suites on final branch bytes (HEAD `7ccea96`):** Python `Ran 27 tests in 10.388s — OK` (includes the fleet QML load gate); cargo `11 passed; 0 failed`; `cargo build --release` clean.
- **Merge:** `Updating a86dc58..7ccea96 — Fast-forward`, 10 files changed, +1214/−20 (Panel.qml, Probe.qml, bin/rex-act, bin/rex-probe, bridge, manifest.json, tests, BUILD-NOTE-V030.md created). `manifest.json` reads `"version": "0.3.0"`.
- **Push:** `a86dc58..7ccea96  main -> main`; verify: local `git rev-parse HEAD` = `7ccea96806a9d6a222a9472e04c7edbebb96d5a0` = `git ls-remote origin refs/heads/main`.
- **fleet.json:** md5 `5ec13275c06254672e4d1cc7515c1019` → `c96ddb51e0ba428d69e591f0c315fde5`; parsed diff = the rex row's version only; 8 rows before and after.
- **Box loop (OMEN-02, installed tree):** installed `manifest.json` version `0.3.0`; `rex-update-check` at `2026-12-07T13:11:28-07:00` returned `{"state": "current", "components": [{"name": "plugin", "current": {"version": "0.3.0"}, "upstream": {"version": "0.3.0", "source": "manifest", "graded": "primary"}, "state": "current"}]}`. `rex-plugin-update` was **not** run: the check already read current (the installed tree is the same 0.3.0 the branch shipped), so there was nothing to apply.

## Gaps / honest seams

- **Transport flap, recorded not hidden:** the first three SSH attempts (~12:09–12:12 PT) failed with `proxy closed during CONNECT` in the runtime tunnel proxy. A raw CONNECT probe then returned `200 Connection Established` for the box (and closed for a control peer), the retry succeeded, and the check ran. The box check was delayed by the tunnel, never skipped or simulated.
- **The Settings seat's write verbs remain suite-proven, not live-proven** — unchanged from BUILD-NOTE-V030.md; this ship changes distribution, not that grade. Visual acceptance of the seat is still the founder's on the box.
- **`settings-seat` branch retained** locally (not deleted, never pushed as a branch); deleting it is a founder/Prime call.
- **Untracked sibling notes left as found:** `BUILD-NOTE-11123/11125/11126/11127/11128.md` sit untracked in this tree from the /rex page crews; they belong to that flow, not this merge, and were not committed here.
- This note lands as a follow-up docs commit on `main` and is pushed in the same run, mirroring PUBLISH-NOTE (SOM-DOC-11124); the merge HEAD it records (`7ccea96`) is unchanged by it.
