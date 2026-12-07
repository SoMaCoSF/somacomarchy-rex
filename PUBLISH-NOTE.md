<!-- SOM-DOC-11124-v1.0.0 -->
<!-- Ghost Catalog: SOM-DOC-11124 | somacomarchy.rex publication | SoMaCoSF -->

# PUBLISH-NOTE — somacomarchy.rex is a real fleet plugin (SOM-DOC-11124)

## Top Header

- **STAMP:** SOM-DOC-11124-v1.0.0 · pre-assigned by Prime, ledgered
  before dispatch (this note does not re-ledger) · founder order
  2026-12-07 ("we want a real omarchy plugin").
- **BUILDER:** Witness (subagent crew), 2026-12-07. Exact commands:
  ```sh
  cd ~/workspace/omarchy-plugin/somacomarchy-rex
  git add CROSSBOX-RECIPE.md
  git commit -m "docs: CROSSBOX-RECIPE — open a Somacomarchy panel from OMEN-01 via Rex (SOM-DOC-11120)"
  git add BUILD-NOTE-11118.md REX-CAPABILITY-ENUMERATION.md
  git commit -m "docs: Rex capability enumeration + connection build note (SOM-DOC-11118)"
  gh repo create SoMaCoSF/somacomarchy-rex --public \
    --description "Somacomarchy fleet plugin: the Omarchy interface to the Rex server (Superlogical Rex) — sessions, windows, blocks, spawning, program-status board."
  git remote add origin https://github.com/SoMaCoSF/somacomarchy-rex.git
  git push -u origin main        # main only; no other branch pushed
  ```
- **VALIDATOR:** re-derive every claim with:
  ```sh
  gh auth status                 # must show SoMaCoSF, scopes incl. repo
  cd ~/workspace/omarchy-plugin/somacomarchy-rex
  git rev-parse HEAD             # local HEAD
  git ls-remote origin refs/heads/main   # must equal local HEAD
  gh repo view SoMaCoSF/somacomarchy-rex --json url,visibility,defaultBranchRef
  # registry row:
  python3 -c "import json; print([r for r in json.load(open('../fleet-repo-drafts/fleet.json')) if r['id']=='somacomarchy.rex'])"
  # the loop closes, on OMEN-02 (SSH over the Tailscale tunnel):
  ~/.config/omarchy/plugins/somacomarchy.rex/bin/rex-update-check
  #   -> state "current", checked true (was "unknown" before publication)
  ```
- **THE MATH:**
  - Repo: `https://github.com/SoMaCoSF/somacomarchy-rex` (PUBLIC —
    matches the sibling fleet convention: omarchy-tessera and
    omarchy-remove-your-data are both PUBLIC per `gh repo view`).
    Repo name is the one `bin/rex-update-check` already hardcodes
    (`REPO = "SoMaCoSF/somacomarchy-rex"`, raw manifest URL
    `https://raw.githubusercontent.com/SoMaCoSF/somacomarchy-rex/main/manifest.json`).
  - Published HEAD (the v0.2.0 tree + docs, verified after push):
    local `b3d5ef2762b1c93788ed5abb2c08cbf45658e77d` ==
    remote `refs/heads/main` `b3d5ef2762b1c93788ed5abb2c08cbf45658e77d`.
    This note lands in the immediately following docs commit; the
    equality claim is about the published tree, re-checkable with the
    VALIDATOR commands (the note commit only adds this file).
  - Registry row added to `~/workspace/omarchy-plugin/fleet-repo-drafts/fleet.json`
    (appended; all 7 pre-existing rows byte-preserved in content and
    order — verified by JSON diff against the pre-edit copy):
    ```json
    {"canonicalRepo":"https://github.com/SoMaCoSF/somacomarchy-rex","dir":"somacomarchy-rex","id":"somacomarchy.rex","name":"Rex","status":"device-proven","version":"0.2.0"}
    ```
    Version 0.2.0 is the version in the pushed `manifest.json` and in
    the manifest installed on OMEN-02 — both read this run, not assumed.
  - Loop closure: installed `rex-update-check` on OMEN-02 returned
    `state: "current"`, `checked: true`, current 0.2.0 vs upstream
    0.2.0, at 2026-12-07T12:30:30-07:00. Before this publication the
    same script returned `unknown` ("plugin repo not published yet").

## What shipped

```mermaid
flowchart LR
    A[local repo<br/>somacomarchy-rex v0.2.0] -->|git push main| B[GitHub<br/>SoMaCoSF/somacomarchy-rex PUBLIC]
    B -->|raw manifest fetch| C[rex-update-check<br/>on OMEN-02]
    C -->|state: current| D[update loop closed]
    A -->|registry row| E[fleet.json<br/>somacomarchy.rex 0.2.0]
```

- Docs committed before the push: CROSSBOX-RECIPE.md (SOM-DOC-11120,
  commit `837641b`) — left uncommitted on purpose by its crew, now on
  main; BUILD-NOTE-11118.md + REX-CAPABILITY-ENUMERATION.md
  (SOM-DOC-11118, commit `b3d5ef2`) — the infographic crew's records,
  committed in the same act so the published repo carries the full
  Rex record. No plugin code changed.
- Only `main` was pushed. No other local branch exists in this repo
  at publish time; nothing was force-pushed.
- The box's installed copy reports manifest 0.2.0 (same as main), so
  the update check above ran from the installed plugin itself, not a
  substitute script.

## Stale rows in the drafts registry — flagged, NOT rewritten

The drafts `fleet.json` predates the current fleet. Box-verified
installed versions (main-probe on OMEN-02, this run, 2026-12-07
~12:30 PT) prove these rows stale on version:

| registry row | fleet.json says | box installed | verdict |
|---|---|---|---|
| somacomarchy.tessera | 0.12.0 | 0.13.1 | STALE |
| somacomarchy.removeyourdata | 0.5.0 | 0.5.6 | STALE |
| somacomarchy.conversation | 0.1.0 | 0.4.13 | STALE |
| somacomarchy.forma | 0.2.0 | 0.5.7 | STALE |
| somacomarchy.imbuuid-mem | 0.1.0 | 0.2.2 | STALE |

Not flagged (no proof of error): somacomarchy.imbue-seat row says
1.0.0, which matches the probe's registry seed; the plugin is simply
not installed on OMEN-02. somacomarchy.imbue-theme (version null,
status design) is consistent with the probe's info state.

Coverage gap, stated not fixed: the drafts file also has no rows at
all for cli 0.2.9, container 0.5.3, container-redo 0.1.0, main 0.1.1,
manager 0.1.5, preflight 0.4.7, widgets 0.1.1 — all installed and
CURRENT on the box. Rewriting the registry beyond the rex row is a
separate act; this note is the flag.

## Honest gaps

- The rex row's `dir` ("somacomarchy-rex") names the real local repo
  directory; sibling rows name older draft directories that no longer
  exist under fleet-repo-drafts/. The row follows the fleet.json field
  shape exactly; if the registry's `dir` semantics are redefined, this
  row moves with the others.
- Main-probe's fleet list does not yet include somacomarchy.rex (its
  bundled registry seed predates this registration). The rex row above
  stands on the installed manifest + rex-probe (transport bridge,
  0 fallbacks) + the verified GitHub HEAD, not on main-probe.
- Panel visual acceptance on the box remains the founder's grade, as
  with every fleet panel (UNVERIFIED here, unchanged by publication).
