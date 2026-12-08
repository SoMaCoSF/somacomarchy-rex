// Ghost Catalog: SOM-DOC-11115 | somacomarchy.rex | SoMaCoSF
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons

// somacomarchy.rex panel: the Omarchy interface to the Rex server.
//
// Summoned via `omarchy-shell shell summon somacomarchy.rex` (or a
// click on the bar widget, which toggles it). The shell contract,
// mirrored from somacomarchy.tessera / somacomarchy.removeyourdata:
// a panel entry point is an Item exposing open(payloadJson) and
// close(), and the Item must own its own FloatingWindow; a
// user-initiated window close is reported back through the injected
// `shell` facade so the host's open-state stays consistent.
//
// Everything shown comes from this plugin's own scripts, which
// shell to the Rex CLI (`rex api call ...`): bin/rex-probe (one
// JSON status object: server, session tree, program-status board)
// and bin/rex-act (the panel's verbs). No new daemon: the Rex
// server is the daemon, and this panel never starts or stops it.
//
// Tab seats (founder order 2026-12-07): Server (version / status /
// whoami, plus the SOM-DOC-11016 update group), Sessions (the
// session tree; create session, new window), Blocks (spawn and
// inspect any block the server enumerates — v0.2.0), Terminal (one
// block's screen, input, processes, program status, and its
// OSC 7577 program-resume records — v0.4.0, SOM-DOC-11140),
// Status (the cross-session OSC 7501 board, blocked first),
// Logs (the restart standup pinned first, then the plugin's own
// receipts log and the server's log tail, both read on open —
// v0.4.1, SOM-DOC-11142), Walkie (the walkie native in the
// panel: PQ voice call state and per-peer calls with dictate
// captions, the video class as a bridge escalation whose
// gateway and FaceTime gate stand on the seat's face, and the
// walkie receipts — SOM-DOC-11179), Settings (the server's
// connection config — built-in Tailscale first — v0.3.0,
// SOM-DOC-11122).
// The active tab and the terminal selection persist through
// bin/rex-state, so the panel reopens as it was left (panel
// standard B3/B5).
//
// DESTRUCTIVE ACTIONS (panel standard H4 — capability color law):
// this panel carries two destructive verbs — destroy session and
// close block (bin/rex-act) — and, on the Settings seat, three
// config-changing verbs (Tailscale enable / sign-in link /
// disable). Its header therefore runs MAROON (the "?" badge), and
// each such action defaults to human auth: a first tap arms it, a
// second tap within five seconds fires it, and nothing
// destructive or config-changing runs any other way. The Walkie
// seat adds one external send — a FaceTime invitation to a named
// person, through the seat's bridge gateway — armed behind the
// same two-tap confirm; ending a video session is a plain tap
// (hanging up is the safe direction).
// server.stop is excluded entirely — it is not a verb in
// bin/rex-act, bin/rex-bridge refuses it, and it never will be in
// this panel.
//
// Polling: the probe polls every 5s ONLY while this panel is open
// (Probe.active). Closed, the panel is silent — no heartbeat.
Item {
  id: root

  property var settings: ({})

  // Host-injected by the panel Loader (shell.pluginShellFor facade):
  // summon/hide/toggle scoped to this plugin. Null until injected.
  property var shell: null
  property bool closingFromHost: false

  readonly property bool opened: window.visible
  property string notice: ""

  readonly property string pluginDir: {
    var url = String(Qt.resolvedUrl("."))
    return url.replace(/^file:\/\//, "")
  }
  readonly property string actPath: pluginDir + "bin/rex-act"
  readonly property string statePath: pluginDir + "bin/rex-state"
  readonly property string updateCheckPath: pluginDir + "bin/rex-update-check"
  readonly property string pluginUpdatePath: pluginDir + "bin/rex-plugin-update"

  // Maroon, the capability color for a panel carrying destructive
  // actions (H4). Blocked programs wear it too: a program waiting
  // on the person is the other thing that must not be missed.
  readonly property color maroon: "#800000"

  // Tab seats.
  property string activeTab: "server"
  readonly property var tabIds: ["server", "sessions", "blocks", "terminal", "status", "logs", "walkie", "settings"]

  // Settings seat state (v0.3.0): the freshest sign-in link a
  // ts-login reply carried. The probe's config is the standing
  // read; this only bridges the moments between the login reply
  // and the next probe landing. It is cleared the moment the
  // probed state leaves needs_login, and the seat never shows a
  // link under any other state — a stale link is never presented
  // as live.
  property string settingsAuthUrl: ""

  // The tailscale object the Settings seat renders (null until
  // the first probe lands).
  readonly property var cfgTs: probe.config && probe.config.tailscale
    ? probe.config.tailscale : null

  // The sign-in link to show while needs_login: the probe's when
  // it carries one, else the login reply's.
  readonly property string settingsAuthUrlShown: {
    if (cfgTs && cfgTs.auth_url) return String(cfgTs.auth_url)
    return root.settingsAuthUrl
  }

  // UI state (bin/rex-state): loaded once per open; the active tab
  // and the terminal selection are panel controls persisted there.
  property bool uiStateLoaded: false
  property string stateOp: ""

  // Terminal seat state.
  property string selectedSessionId: ""
  property string selectedBlockId: ""
  property string screenText: ""
  property var procs: null
  property var blockRecords: []
  // The selected block's shaped resume object (v0.4.0):
  // {records, count, chosen_index} from rex-act resume — already
  // redacted by the data layer; null until the read lands.
  property var blockResume: null

  // Blocks seat state (v0.2.0): the spawn target session, the
  // block under inspection (session.describe_block's reply), and
  // the directory browser's current listing.
  property string blocksSessionId: ""
  property string inspectSessionId: ""
  property string inspectBlockId: ""
  property var inspectInfo: null
  property var browseListing: null
  property string browsePath: ""
  property string methodNote: ""

  // Destructive confirm arm: {kind, sessionId, blockId, label}.
  // Set by a first tap, cleared by the timer or by firing.
  property var confirmArm: null

  // Update group state (SOM-DOC-11016).
  property var updateInfo: null
  property bool updateChecked: false
  property string updateVerdict: ""

  readonly property bool busy: actProcess.running || screenProcess.running
    || procsProcess.running || statusProcess.running
    || resumeProcess.running || blocksProcess.running
    || logsProcess.running || barProcess.running
    || updateCheckProcess.running || pluginUpdateProcess.running

  // Every terminal block on the server, flattened for the picker
  // — placed blocks per window, then the session's detached ones
  // (a detached terminal answers format/write exactly like a
  // placed one; the picker says which it is).
  readonly property var terminalBlocks: {
    var out = []
    var ss = probe.sessions || []
    for (var i = 0; i < ss.length; i++) {
      var wins = ss[i].windows || []
      for (var w = 0; w < wins.length; w++) {
        var blks = wins[w].blocks || []
        for (var b = 0; b < blks.length; b++) {
          if (blks[b].creator_name === "com.superlogical.terminal") {
            out.push({ sessionId: ss[i].session_id,
                       sessionLabel: ss[i].label,
                       windowLabel: wins[w].label,
                       blockId: blks[b].block_id,
                       blockLabel: blks[b].label })
          }
        }
      }
      var det = ss[i].detached_blocks || []
      for (var d = 0; d < det.length; d++) {
        if (det[d].creator_name === "com.superlogical.terminal") {
          out.push({ sessionId: ss[i].session_id,
                     sessionLabel: ss[i].label,
                     windowLabel: "(detached)",
                     blockId: det[d].block_id,
                     blockLabel: det[d].label })
        }
      }
    }
    return out
  }

  // Every block on the server, flattened for the Blocks tab's
  // inspector picker: {sessionId, sessionLabel, blockId,
  // blockLabel, creatorName, flavor, placed}.
  readonly property var allBlocks: {
    var out = []
    var ss = probe.sessions || []
    for (var i = 0; i < ss.length; i++) {
      var wins = ss[i].windows || []
      for (var w = 0; w < wins.length; w++) {
        var blks = wins[w].blocks || []
        for (var b = 0; b < blks.length; b++) {
          out.push({ sessionId: ss[i].session_id,
                     sessionLabel: ss[i].label,
                     blockId: blks[b].block_id,
                     blockLabel: blks[b].label,
                     creatorName: blks[b].creator_name,
                     flavor: blks[b].flavor,
                     placed: true })
        }
      }
      var det = ss[i].detached_blocks || []
      for (var d = 0; d < det.length; d++) {
        out.push({ sessionId: ss[i].session_id,
                   sessionLabel: ss[i].label,
                   blockId: det[d].block_id,
                   blockLabel: det[d].label,
                   creatorName: det[d].creator_name,
                   flavor: det[d].flavor,
                   placed: false })
      }
    }
    return out
  }

  // The Blocks tab's spawn target: the picked session, or the
  // first session when the pick is stale.
  readonly property var blocksSession: {
    var ss = probe.sessions || []
    for (var i = 0; i < ss.length; i++)
      if (ss[i].session_id === blocksSessionId) return ss[i]
    return ss.length > 0 ? ss[0] : null
  }

  // The inspected block's described method names ([] until a
  // describe lands) — the browser and info/state buttons key off
  // what the block itself reports, never a hardcoded list.
  readonly property var inspectMethods: {
    if (!inspectInfo || !inspectInfo.api || !inspectInfo.api.methods)
      return []
    return Object.keys(inspectInfo.api.methods).sort()
  }

  // The allBlocks entry for the block under inspection (null
  // when nothing is picked or the pick went stale).
  readonly property var inspectEntry: {
    var all = root.allBlocks
    for (var i = 0; i < all.length; i++)
      if (all[i].sessionId === inspectSessionId
          && all[i].blockId === inspectBlockId) return all[i]
    return null
  }

  function open(payloadJson) {
    window.visible = true
    probe.active = true
    probe.refresh()
    root.loadUiState()
    root.refreshBar()
  }

  // Host-initiated close (`shell hide`): flip visibility without
  // notifying the host back; it already knows.
  function close() {
    closingFromHost = true
    window.visible = false
    closingFromHost = false
    probe.active = false
  }

  // User-initiated close (window chrome / Esc): tell the shell so
  // its open-state map stays consistent.
  function requestClose() {
    if (shell && typeof shell.hide === "function") shell.hide("somacomarchy.rex")
    else window.visible = false
    probe.active = false
  }

  // ------------------------------------------------------------
  // UI state (bin/rex-state).

  function loadUiState() {
    if (uiStateLoaded || stateProcess.running) return
    stateOp = "get"
    stateProcess.command = [root.statePath, "get"]
    stateProcess.running = true
  }

  function applyUiState(text) {
    try {
      var s = JSON.parse(String(text || ""))
      if (stateOp === "get") {
        if (s.activeTab && root.tabIds.indexOf(s.activeTab) >= 0)
          root.activeTab = s.activeTab
        if (s.termSession) root.selectedSessionId = String(s.termSession)
        if (s.termBlock) root.selectedBlockId = String(s.termBlock)
        root.uiStateLoaded = true
        root.onTabShown(root.activeTab)
      }
    } catch (e) { /* defaults stand; the state verb is the store */ }
    stateOp = ""
  }

  function saveUiSetting(key, value) {
    if (stateProcess.running) return
    stateOp = "set"
    stateProcess.command = [root.statePath, "set", key, String(value)]
    stateProcess.running = true
  }

  function selectTab(name) {
    if (root.tabIds.indexOf(name) < 0) return
    if (root.activeTab !== name) {
      root.activeTab = name
      root.saveUiSetting("activeTab", name)
    }
    root.onTabShown(name)
  }

  function onTabShown(name) {
    if (name === "terminal") root.refreshTerminal()
    if (name === "logs") root.refreshLogs()
    if (name === "walkie") root.refreshWalkie()
  }

  // ------------------------------------------------------------
  // Actions (bin/rex-act). One generic process; the op name rides
  // in pendingOp and the reply is dispatched on it.

  property string pendingOp: ""

  function runAct(op, argv) {
    if (actProcess.running) {
      root.notice = "busy — one action at a time"
      return
    }
    root.pendingOp = op
    actProcess.command = [root.actPath].concat(argv)
    actProcess.running = true
  }

  function applyAct(text) {
    var r = null
    try { r = JSON.parse(String(text || "")) } catch (e) { r = null }
    var op = root.pendingOp
    root.pendingOp = ""
    if (!r || r.ok !== true) {
      root.notice = "action failed: "
        + (r && r.error ? String(r.error) : "no answer from rex-act")
      // A refused walkie act is state the seat should show (the
      // refusal is receipted in the walkie log) — re-read it.
      if (op.indexOf("walkie-") === 0 && root.activeTab === "walkie")
        root.refreshWalkie()
      if (op === "panel-summon" || op === "panel-hide"
          || op === "desk-up" || op === "desk-down"
          || op === "blip-open")
        root.refreshBar()
      return
    }
    if (op === "create-session")
      root.notice = "session created: " + String(r.session_id || "")
    else if (op === "new-window")
      root.notice = "window created: " + String(r.window_id || "")
    else if (op === "spawn-block")
      root.notice = "block spawned (detached): " + String(r.block_id || "")
    else if (op === "spawn-window")
      root.notice = "window spawned: " + String(r.window_id || "")
    else if (op === "spawn-split")
      root.notice = "split spawned: " + String((r.block_ids || []).join(", "))
    else if (op === "place-block")
      root.notice = "block placed in the window"
    else if (op === "destroy-session")
      root.notice = "session destroyed"
    else if (op === "close-block")
      root.notice = "block closed"
    else if (op === "ts-enable")
      root.notice = "tailscale enable answered — state: "
        + String((r.tailscale || {}).state || "unknown")
    else if (op === "ts-login") {
      if (r.auth_url) {
        root.settingsAuthUrl = String(r.auth_url)
        root.notice = "sign-in link ready — it is shown in the Settings seat, waiting for the box owner"
      } else {
        root.notice = "sign-in requested — the link has not landed yet; the Settings seat shows it when the server reports it"
      }
    }
    else if (op === "ts-disable")
      root.notice = "tailscale disabled — the device keeps its sign-in for the next enable"
    else if (op === "write")
      root.notice = ""
    else if (op === "walkie-call") {
      root.walkieCall = r.call || null
      var wc = r.call || {}
      root.notice = "call " + String(wc.call || "")
        + " — bind " + String(wc.bind || "?")
        + " · sent " + String(wc.sent_frames || 0) + " frames"
        + " · received " + String(wc.received_frames || 0)
        + " · verify " + String(wc.verify || "?")
    }
    else if (op === "walkie-video-start")
      root.notice = "video escalation started — the bridge is hosting; this seat shows its phase as it moves"
    else if (op === "walkie-video-leave")
      root.notice = "video session ended"
    else if (op === "panel-summon")
      root.notice = "panel " + String(r.panel || "") + ": " + String(r.outcome || "")
    else if (op === "panel-hide")
      root.notice = "panel " + String(r.panel || "") + ": " + String(r.outcome || "")
    else if (op === "desk-up")
      root.notice = "desk up answered — ok: " + String(r.ok)
    else if (op === "desk-down")
      root.notice = "desk down answered — ok: " + String(r.ok)
    else if (op === "blip-open")
      root.notice = "blip opened through its own IPC door"
    if (op === "panel-summon" || op === "panel-hide"
        || op === "desk-up" || op === "desk-down"
        || op === "blip-open" || op === "walkie-call"
        || op === "walkie-video-start" || op === "walkie-video-leave")
      root.refreshBar()
    probe.refresh()
    if (root.activeTab === "terminal") root.refreshTerminal()
    if (root.activeTab === "walkie") root.refreshWalkie()
  }

  function createSession() {
    var label = newSessionField.text.trim()
    var argv = ["create-session"]
    if (label !== "") argv.push(label)
    root.runAct("create-session", argv)
    newSessionField.text = ""
  }

  function newWindow(sessionId) {
    var label = newWindowField.text.trim()
    var argv = ["new-window", sessionId]
    if (label !== "") argv.push(label)
    root.runAct("new-window", argv)
    newWindowField.text = ""
  }

  // ------------------------------------------------------------
  // Blocks seat (v0.2.0): spawn any flavor the server enumerates
  // into the picked session, inspect any block's own described
  // API, browse directories on blocks that describe list_dir.

  function spawnFlavor(verb, flavor) {
    var sess = root.blocksSession
    if (!sess) {
      root.notice = "no session to spawn into — create one on the Sessions tab first"
      return
    }
    var argv = [verb, sess.session_id, flavor]
    var label = spawnLabelField.text.trim()
    var opts = spawnOptionsField.text.trim()
    if (label !== "") argv.push(label)
    if (opts !== "") argv.push(opts)
    root.runAct(verb, argv)
  }

  property string blocksPendingOp: ""

  function runBlocksRead(op, argv) {
    if (blocksProcess.running) {
      root.notice = "busy — one read at a time"
      return
    }
    root.blocksPendingOp = op
    blocksProcess.command = [root.actPath].concat(argv)
    blocksProcess.running = true
  }

  function applyBlocksRead(text) {
    var r = null
    try { r = JSON.parse(String(text || "")) } catch (e) { r = null }
    var op = root.blocksPendingOp
    root.blocksPendingOp = ""
    if (!r || r.ok !== true) {
      root.notice = "read failed: "
        + (r && r.error ? String(r.error) : "no answer from rex-act")
      return
    }
    if (op === "describe-block") {
      root.inspectInfo = r.description || null
      root.browseListing = null
      root.browsePath = ""
      root.methodNote = ""
      // A block that describes list_dir opens its browser at the
      // root listing right away.
      if (root.inspectMethods.indexOf("list_dir") >= 0)
        root.browseDir("")
    } else if (op === "list-dir") {
      root.browseListing = r.listing || null
      if (r.listing) root.browsePath = String(r.listing.path || "")
    } else if (op === "tunnel-info") {
      root.methodNote = JSON.stringify(r.info || {}, null, 1)
    } else if (op === "block-state") {
      root.methodNote = JSON.stringify(r.state || {}, null, 1)
    } else if (op === "block-method") {
      root.methodNote = JSON.stringify(r.result || {}, null, 1)
    }
  }

  function inspectBlock(sessionId, blockId) {
    root.inspectSessionId = sessionId
    root.inspectBlockId = blockId
    root.inspectInfo = null
    root.browseListing = null
    root.browsePath = ""
    root.methodNote = ""
    root.runBlocksRead("describe-block",
      ["describe-block", sessionId, blockId])
  }

  function browseDir(path) {
    var argv = ["list-dir", root.inspectSessionId, root.inspectBlockId]
    if (path) argv.push(path)
    root.runBlocksRead("list-dir", argv)
  }

  function browseUp() {
    var p = root.browsePath
    if (!p || p === "/") return
    var cut = p.replace(/\/+$/, "").lastIndexOf("/")
    root.browseDir(cut <= 0 ? "/" : p.substring(0, cut))
  }

  function callDescribedMethod(name) {
    root.runBlocksRead("block-method",
      ["block-method", root.inspectSessionId, root.inspectBlockId, name])
  }

  function placeInspected(anchorBlockId) {
    root.runAct("place-block", ["place-block", root.inspectSessionId,
      root.inspectBlockId, anchorBlockId])
  }

  // The two-tap confirm (H4 human auth): first tap arms, second
  // tap inside the window fires. The arm names its target in full.
  function armOrFire(kind, sessionId, blockId) {
    var a = root.confirmArm
    if (a && a.kind === kind && a.sessionId === sessionId
        && (a.blockId || "") === (blockId || "")) {
      root.confirmArm = null
      if (kind === "destroy-session")
        root.runAct("destroy-session", ["destroy-session", sessionId])
      else if (kind === "close-block")
        root.runAct("close-block", ["close-block", sessionId, blockId])
      else if (kind === "ts-enable")
        root.runAct("ts-enable", ["ts-enable",
          tsAllowCheck.checked ? "true" : "false",
          tsHostnameField.text.trim()])
      else if (kind === "ts-login")
        root.runAct("ts-login", ["ts-login"])
      else if (kind === "ts-disable")
        root.runAct("ts-disable", ["ts-disable"])
      else if (kind === "walkie-invite")
        root.walkieEscalate()
      return
    }
    root.confirmArm = { kind: kind, sessionId: sessionId,
                        blockId: blockId || "" }
    armTimer.restart()
  }

  function armed(kind, sessionId, blockId) {
    var a = root.confirmArm
    return !!a && a.kind === kind && a.sessionId === sessionId
      && (a.blockId || "") === (blockId || "")
  }

  // ------------------------------------------------------------
  // Terminal seat reads (screen / processes / program status run
  // on their own processes so they never block an action).

  function selectBlock(sessionId, blockId, switchTab) {
    root.selectedSessionId = sessionId
    root.selectedBlockId = blockId
    root.screenText = ""
    root.procs = null
    root.blockRecords = []
    root.blockResume = null
    root.saveUiSetting("termSession", sessionId)
    root.saveUiSetting("termBlock", blockId)
    if (switchTab) root.selectTab("terminal")
    else root.refreshTerminal()
  }

  function refreshTerminal() {
    if (!root.selectedBlockId) return
    if (!screenProcess.running) {
      screenProcess.command = [root.actPath, "screen",
        root.selectedSessionId, root.selectedBlockId]
      screenProcess.running = true
    }
    if (!procsProcess.running) {
      procsProcess.command = [root.actPath, "procs",
        root.selectedSessionId, root.selectedBlockId]
      procsProcess.running = true
    }
    if (!statusProcess.running) {
      statusProcess.command = [root.actPath, "status",
        root.selectedSessionId, root.selectedBlockId]
      statusProcess.running = true
    }
    if (!resumeProcess.running) {
      resumeProcess.command = [root.actPath, "resume",
        root.selectedSessionId, root.selectedBlockId]
      resumeProcess.running = true
    }
  }

  function sendInput() {
    if (!root.selectedBlockId) return
    var text = inputField.text
    if (text === "") return
    inputField.text = ""
    root.runAct("write", ["write", root.selectedSessionId,
                          root.selectedBlockId, text + "\n"])
  }

  // The probe landed: if the terminal seat is showing, its reads
  // ride the same 5s cycle. A selection that no longer exists is
  // cleared rather than left pointing at a dead block.
  function onProbeLanded() {
    // A sign-in link is shown only while the probed state is
    // needs_login; any other state retires the stashed link.
    if (root.cfgTs && root.cfgTs.state !== "needs_login")
      root.settingsAuthUrl = ""
    if (root.selectedBlockId) {
      var found = false
      var tb = root.terminalBlocks
      for (var i = 0; i < tb.length; i++)
        if (tb[i].blockId === root.selectedBlockId) found = true
      if (!found) {
        root.selectedSessionId = ""
        root.selectedBlockId = ""
        root.screenText = ""
        root.procs = null
        root.blockRecords = []
        root.blockResume = null
      }
    }
    if (root.activeTab === "terminal") root.refreshTerminal()
  }

  // ------------------------------------------------------------
  // Update group (SOM-DOC-11016).

  function checkUpdates() {
    if (updateCheckProcess.running) return
    updateCheckProcess.command = [root.updateCheckPath]
    updateCheckProcess.running = true
  }

  function applyUpdateCheck(text) {
    try {
      root.updateInfo = JSON.parse(String(text || ""))
      root.updateChecked = true
    } catch (e) {
      root.updateInfo = null
      root.updateChecked = true
    }
  }

  function updatePlugin() {
    if (pluginUpdateProcess.running) return
    root.updateVerdict = ""
    root.notice = "updating the plugin…"
    pluginUpdateProcess.command = [root.pluginUpdatePath]
    pluginUpdateProcess.running = true
  }

  function applyPluginUpdate(text) {
    var lines = String(text || "").split("\n")
    for (var i = lines.length - 1; i >= 0; i--) {
      if (lines[i].indexOf("verdict:") === 0) {
        root.updateVerdict = lines[i]
        break
      }
    }
    if (root.updateVerdict === "")
      root.updateVerdict = "verdict: the apply produced no verdict line"
    root.notice = ""
    probe.refresh()
  }

  function updateLine() {
    if (!root.updateChecked) return "Checks this plugin against its published repo. Nothing installs without the button."
    if (!root.updateInfo) return "Could not check — the check itself produced no answer."
    var c = (root.updateInfo.components || [])[0] || {}
    var cur = c.current && c.current.version ? String(c.current.version) : "?"
    if (c.state === "available")
      return "plugin: update available (" + cur + " → "
        + String((c.upstream || {}).version || "?") + ")"
    if (c.state === "current") return "plugin: up to date (" + cur + ")"
    if (c.state === "ahead")
      return "plugin: this build (" + cur + ") is ahead of the published one — nothing to install"
    return "plugin: could not check — " + (c.reason || "no answer")
  }

  // ------------------------------------------------------------
  // Small helpers.

  function val(obj, key) {
    if (!obj || obj[key] === undefined || obj[key] === null) return "—"
    return String(obj[key])
  }

  // The session that owns a block, read off the probe tree (the
  // block rows in the Sessions seat are nested too deep to carry
  // the session id down through the delegates).
  function sessionIdOfBlock(blockId) {
    var ss = probe.sessions || []
    for (var i = 0; i < ss.length; i++) {
      var wins = ss[i].windows || []
      for (var w = 0; w < wins.length; w++) {
        var blks = wins[w].blocks || []
        for (var b = 0; b < blks.length; b++)
          if (blks[b].block_id === blockId) return ss[i].session_id
      }
      var det = ss[i].detached_blocks || []
      for (var d = 0; d < det.length; d++)
        if (det[d].block_id === blockId) return ss[i].session_id
    }
    return ""
  }

  function shortId(id) {
    var s = String(id || "")
    var colon = s.indexOf(":")
    if (colon >= 0) s = s.substring(colon + 1)
    return s.substring(0, 8)
  }

  function stateColor(state) {
    if (state === "blocked") return root.maroon
    if (state === "error") return Color.urgent
    if (state === "working") return Color.accent
    return Qt.darker(Color.foreground, 1.6)
  }

  function procLine() {
    var p = root.procs
    if (!p) return ""
    var bits = []
    var fg = p.foreground || p.child || null
    if (fg) bits.push(String(fg.name || "?") + " · pid " + String(fg.pid || "?"))
    if (fg && fg.cwd) bits.push(String(fg.cwd))
    if (p.last_exit) bits.push("exited " + String(p.last_exit.exit_code))
    return bits.join("  ·  ")
  }

  // The trust verdict of one shaped resume record, in the
  // server's own terms: trusted names the rule that covers it;
  // untrusted names the reason the restart would skip it.
  function resumeTrustLine(rec) {
    if (!rec) return ""
    if (rec.trusted) return "trusted · rule " + String(rec.rule || "?")
    return "not trusted"
      + (rec.untrusted_reason
        ? " (" + String(rec.untrusted_reason) + ")" : "")
  }

  // One record as a display line. The record arrives already
  // redacted from the data layer — the command may carry the
  // mask, env shows as names only.
  function resumeRecordLine(rec) {
    var bits = [String(rec.program || "?")]
    if (rec.chosen) bits.push("chosen")
    bits.push(root.resumeTrustLine(rec))
    var cmd = (rec.command || []).join(" ")
    if (cmd) bits.push(cmd)
    if (rec.cwd) bits.push(String(rec.cwd))
    if (rec.reported_at) bits.push(String(rec.reported_at))
    var line = bits.join("  ·  ")
    if (rec.env_names && rec.env_names.length)
      line += "\nrestart would set: " + rec.env_names.join(", ")
        + " (values never shown)"
    if (rec.reported_differs)
      line += "\nthe program reported a fuller command than the"
        + " one on record — the fuller form is never shown"
    return line
  }

  // The per-session resume summary for the Sessions seat, read
  // from the probe's resume section: what a restart would find
  // in this session's terminal blocks.
  function resumeLineForSession(sessionId) {
    var entries = probe.resume || []
    var mine = []
    for (var i = 0; i < entries.length; i++)
      if (entries[i].session_id === sessionId) mine.push(entries[i])
    if (!mine.length) return ""
    var records = 0
    var chosen = null
    var err = null
    for (var j = 0; j < mine.length; j++) {
      records += (mine[j].records || []).length
      if (mine[j].chosen && !chosen) chosen = mine[j].chosen
      if (mine[j].resume_error && !err) err = mine[j].resume_error
    }
    if (err && !records) return "resume: could not read (" + err + ")"
    if (!records)
      return "resume: no program has reported how to resume it"
    var line = "resume: " + records + (records === 1
      ? " record" : " records")
    if (chosen) {
      line += " · chosen: " + String(chosen.program || "?")
        + " · " + root.resumeTrustLine(chosen)
      if (chosen.cwd) line += " · " + String(chosen.cwd)
    }
    return line
  }

  // ------------------------------------------------------------
  // Logs seat (v0.4.1): the standup pinned first (it rides the
  // probe), then two tails read through bin/rex-act on open and
  // on Refresh — the plugin's receipts log and the Rex server's
  // own log. No background reads: the seat reads when shown,
  // like every other seat in this panel.

  property var receiptEntries: []
  property string receiptsSource: ""
  property var serverLogLines: []
  property string serverLogSource: ""
  // "all" | "restart" | "acts" | "resume"
  property string logsFilter: "all"
  property string logsPendingOp: ""

  function refreshLogs() {
    if (logsProcess.running) return
    root.logsPendingOp = "receipts"
    logsProcess.command = [root.actPath, "receipts", "300"]
    logsProcess.running = true
  }

  function applyLogs(text) {
    var r = null
    try { r = JSON.parse(String(text || "")) } catch (e) { r = null }
    var op = root.logsPendingOp
    root.logsPendingOp = ""
    if (op === "receipts") {
      if (r && r.ok === true) {
        root.receiptEntries = r.entries || []
        root.receiptsSource = String(r.source || "")
      }
      // Chain the server log read on the same process.
      root.logsPendingOp = "server-log"
      logsProcess.command = [root.actPath, "server-log", "200"]
      logsProcess.running = true
      return
    }
    if (op === "server-log" && r && r.ok === true) {
      root.serverLogLines = r.lines || []
      root.serverLogSource = String(r.source || "")
    }
  }

  // The receipts the current filter shows, newest last (the log
  // file's own order). Restart + Tailscale gathers the kinds a
  // restart is made of; Acts shows the panel's own write verbs
  // (reads ride "all" only — a 5-second screen poll is not an
  // event worth a line of its own in the filtered view).
  readonly property var filteredReceipts: {
    var out = []
    var all = root.receiptEntries || []
    for (var i = 0; i < all.length; i++) {
      var e = all[i]
      if (root.logsFilter === "all") out.push(e)
      else if (root.logsFilter === "restart"
        && (e.kind === "restart" || e.kind === "ts-check"
            || e.kind === "standup" || e.kind === "mem"))
        out.push(e)
      else if (root.logsFilter === "acts"
        && e.kind === "act" && e.op === "write") out.push(e)
      else if (root.logsFilter === "resume"
        && e.kind === "resume-verdict") out.push(e)
    }
    return out
  }

  // One receipts entry as one display line. Entries arrive
  // already redacted from the data layer.
  function receiptLine(e) {
    var bits = [String(e.ts || "")]
    if (e.kind === "act") {
      bits.push("act " + String(e.verb || "?")
        + (e.ok ? "" : " — FAILED"))
      var d = e.detail || {}
      if (d.method) bits.push(String(d.method))
      if (d.flavor) bits.push(String(d.flavor))
      if (d.bytes !== undefined && d.bytes !== null)
        bits.push(d.bytes + " bytes in (text never logged)")
      if (e.error) bits.push(String(e.error))
    } else if (e.kind === "restart") {
      bits.push("server restart detected · instance "
        + root.shortId(e.to_instance)
        + " · prior tailscale " + String(e.prior_tailscale_state || "?")
        + " · prior sessions " + String(e.prior_sessions))
    } else if (e.kind === "ts-check") {
      bits.push("tailscale check: " + String(e.outcome || "?")
        + " · " + String(e.state_before || "?")
        + " → " + String(e.state_after || "?")
        + (e.action ? " · via " + String(e.action) : "")
        + (e.error ? " · " + String(e.error) : ""))
    } else if (e.kind === "resume-verdict") {
      bits.push("resume verdict " + String(e.change || "?")
        + " · " + String(e.program || "?")
        + " · " + (e.trusted ? "trusted"
            : "not trusted"
              + (e.untrusted_reason
                ? " (" + String(e.untrusted_reason) + ")" : "")))
    } else if (e.kind === "standup") {
      bits.push("standup statement composed — pinned at the top of this seat")
    } else if (e.kind === "mem") {
      bits.push(e.written
        ? "standup written to imbuuid-mem · " + String(e.id || "")
        : "standup NOT in mem — " + String(e.error || ""))
    } else {
      bits.push(String(e.kind || "?"))
    }
    return bits.join("  ·  ")
  }

  // The Tailscale restart guard's standing line, shared by the
  // Server and Settings seats: what the last restart's check
  // did, in the outcome's own name.
  function tsGuardLine() {
    var g = probe.tsGuard
    if (!g) return ""
    var bits = []
    var chk = g.last_check
    if (chk) {
      bits.push("restart check: " + String(chk.outcome || "?")
        + " (" + String(chk.state_before || "?")
        + " → " + String(chk.state_after || "?") + ")")
      if (chk.at) bits.push(String(chk.at))
    }
    var act = g.last_act
    if (act) {
      bits.push("last tailscale act: " + String(act.verb || "?")
        + " via " + String(act.via || "?"))
    }
    return bits.join("  ·  ")
  }

  // The pinned standup as display lines (the Logs seat's head).
  function standupLines() {
    var s = probe.standup
    if (!s) return []
    var out = []
    var p = s.plugin || {}
    out.push(String(p.id || "somacomarchy.rex") + " "
      + String(p.version || "?") + " · " + String(s.at || ""))
    var r = s.restart || {}
    out.push("server restarted: instance "
      + root.shortId(r.from_instance) + " → "
      + root.shortId(r.to_instance))
    var prior = s.prior || {}
    var now = s.now || {}
    out.push("sessions restored: " + String(s.sessions_restored)
      + " (before: " + String(prior.sessions)
      + " · server now reports " + String(now.sessions) + ")")
    var tc = s.tailscale_check || {}
    out.push("tailscale check: " + String(tc.outcome || "?")
      + " · was " + String(tc.prior_state || "?")
      + " · found " + String(tc.state_before || "?")
      + " · now " + String(tc.state_after || "?")
      + (tc.action ? " · acted via " + String(tc.action) : ""))
    var rs = s.resume || {}
    var vbits = []
    var vs = rs.verdicts || []
    for (var i = 0; i < vs.length; i++)
      vbits.push(String(vs[i].program || "?") + " "
        + (vs[i].trusted ? "trusted"
          : "not trusted (" + String(vs[i].untrusted_reason || "?") + ")"))
    out.push("resume: " + String(rs.records) + " records · "
      + String(rs.resumable_blocks) + " resumable"
      + (vbits.length ? " · " + vbits.join(", ") : ""))
    var mem = s.mem || {}
    out.push(mem.written
      ? "in imbuuid-mem: " + String(mem.id || "")
      : "not in imbuuid-mem: " + String(mem.error || ""))
    var un = s.unknowns || []
    for (var j = 0; j < un.length; j++)
      out.push("unknown: " + String(un[j]))
    return out
  }

  // ------------------------------------------------------------
  // Walkie seat (SOM-DOC-11179): the walkie (SOM-DOC-11170) as
  // a native panel citizen — voice call state, the video class
  // as a bridge escalation (SOM-DOC-11177), and the walkie
  // receipts. The read model arrives through bin/rex-act
  // walkie-read when the seat is shown and after every walkie
  // act — no background reads, like every other seat. While a
  // video session is live the seat re-reads on a short timer,
  // only while it is shown, so the phase on its face is fresh.

  property var walkie: null
  property var walkieCall: null
  property bool walkieCaption: false
  property string walkieService: ""

  readonly property var wkSeat: root.walkie && root.walkie.seat
    ? root.walkie.seat : null
  readonly property var wkBridge: root.walkie
    ? (root.walkie.bridge || null) : null
  readonly property var wkVideo: root.walkie
    ? (root.walkie.video || null) : null

  function refreshWalkie() {
    if (walkieProcess.running) return
    walkieProcess.command = [root.actPath, "walkie-read"]
    walkieProcess.running = true
  }

  function applyWalkie(text) {
    var r = null
    try { r = JSON.parse(String(text || "")) } catch (e) { r = null }
    if (r && r.ok === true) {
      root.walkie = r.walkie || null
    } else {
      root.notice = "walkie read failed: "
        + (r && r.error ? String(r.error) : "no answer from rex-act")
    }
  }

  function walkieCallPeer(seatId) {
    var argv = ["walkie-call", seatId]
    if (root.walkieCaption) argv.push("--caption")
    root.runAct("walkie-call", argv)
  }

  function walkieEscalate() {
    var target = videoTargetField.text.trim()
    if (target === "") {
      root.notice = "name the invitation's target first — a phone number or an email the gateway's iMessage can reach"
      return
    }
    var argv = ["walkie-video-start", "--to", target]
    if (root.walkieService !== "")
      argv.push("--service", root.walkieService)
    root.runAct("walkie-video-start", argv)
  }

  function walkieLeave() {
    root.runAct("walkie-video-leave", ["walkie-video-leave"])
  }

  // The gateway's standing, on the seat's face in its own terms:
  // unconfigured and gate-off are both refusals-in-waiting, and
  // the seat says so before anyone taps Escalate.
  function walkieGateLine() {
    var b = root.wkBridge
    if (!b) return ""
    if (!b.configured)
      return "No gateway configured — the video class refuses until one is set (bin/rex-walkie bridge configure). Voice is unaffected."
    if (b.gate !== "on")
      return "Gateway configured · FaceTime gate OFF in bridge.conf — invitations refuse until facetime=on."
    return "Gateway configured · FaceTime gate ON — invitations are live. The call itself runs on the gateway's FaceTime, never through this panel."
  }

  function walkieVideoLine() {
    var v = root.wkVideo
    if (!v) return ""
    if (v.session) {
      var s = v.session
      return "video live — phase " + String(s.phase || "starting")
        + " · target " + String(s.target_sha256 || "?")
        + " · since " + String(s.started || "")
    }
    if (v.last) {
      var l = v.last
      if (l.error)
        return "last video attempt refused — " + String(l.error)
      return "last video session ended · phase "
        + String(l.phase || "?") + " · target "
        + String(l.target_sha256 || "?")
    }
    return "no video session yet"
  }

  // One walkie receipt as one display line. Entries arrive
  // shaped from the data layer (pins truncated, errors masked);
  // the walkie log itself is metadata-only by construction —
  // hashes, counts, seat ids; never audio, never a URL, never a
  // transcript.
  function walkieReceiptLine(e) {
    var bits = [String(e.ts || "")]
    var k = String(e.kind || "?")
    if (k === "walkie-call") {
      bits.push("call " + String(e.call || "")
        + " · peer " + String(e.peer || "?")
        + " · bind " + String(e.bind || "?")
        + " · sent " + String(e.sent_frames || 0) + "f"
        + " · received " + String(e.received_frames || 0) + "f"
        + " · verify " + String(e.verify || "?"))
      if (e.captioned) bits.push("captioned " + String(e.captioned))
    } else if (k === "walkie-presence") {
      var ps = e.peers || []
      var pl = []
      for (var i = 0; i < ps.length; i++)
        pl.push(String(ps[i].seat_id || "?") + " "
          + (ps[i].reachable
            ? (ps[i].pin_match ? "reachable · pin ok"
               : "reachable · PIN MISMATCH")
            : "unreachable"))
      bits.push("presence — " + (pl.length ? pl.join(", ") : "no peers"))
    } else if (k === "walkie-bridge-invite") {
      bits.push("video invite " + String(e.bridge || "")
        + " · phases " + ((e.phases || []).join(" → ")))
    } else if (k === "walkie-bridge-approved") {
      bits.push("video guest approved · " + String(e.approved || 0))
    } else if (k === "walkie-bridge-close") {
      bits.push("video closed · " + String(e.duration_s || 0)
        + "s · ended by " + String(e.ended_by || "?")
        + " · approved " + String(e.approved || 0))
    } else if (k === "walkie-bridge-refused") {
      bits.push("video REFUSED · " + String(e.reason || "?")
        + (e.stage ? " · at " + String(e.stage) : ""))
    } else if (k === "walkie-bridge-configure") {
      bits.push("gateway configured · gate " + String(e.gate || "?"))
    } else if (k === "walkie-bridge-clear") {
      bits.push("gateway configuration removed")
    } else if (k === "walkie-bridge-error") {
      bits.push("video ERROR · stage " + String(e.stage || "?")
        + " · " + String(e.reason || e.code || ""))
    } else if (k === "walkie-bridge-join") {
      bits.push("video join · window " + String(e.window || "?"))
    } else if (k === "walkie-bind") {
      bits.push("bind ok · " + String(e.call || ""))
    } else if (k === "walkie-bind-refused") {
      bits.push("bind REFUSED · claimed " + String(e.claimed_seat || "?"))
    } else if (k === "walkie-call-open") {
      bits.push("call open · " + String(e.call || ""))
    } else if (k === "walkie-call-close") {
      bits.push("call close · verify " + String(e.verify || "?"))
    } else if (k === "walkie-enroll") {
      bits.push("enrolled " + String(e.seat || e.peer || "?"))
    } else {
      bits.push(k)
    }
    return bits.join("  ·  ")
  }

  // ------------------------------------------------------------
  // Control bar (SOM-DOC-11182): the persistent bottom bar. Its
  // standing comes from bin/rex-act bar-read (barProcess), read
  // when the panel is shown and after every bar act; its buttons
  // fire the bar verbs through the same runAct process as every
  // other act, and the video send rides the Walkie seat's own
  // two-tap arm (armOrFire "walkie-invite") — no second arm.

  property var barRead: null

  function refreshBar() {
    if (barProcess.running) return
    barProcess.command = [root.actPath, "bar-read"]
    barProcess.running = true
  }

  function applyBar(text) {
    var r = null
    try { r = JSON.parse(String(text || "")) } catch (e) { r = null }
    if (r && r.ok === true) root.barRead = r.bar || null
  }

  function barVideoPhrase() {
    var w = root.barRead ? root.barRead.walkie : null
    if (!w) return "video: —"
    if (w.video && w.video.session) return "video: LIVE"
    var b = w.bridge || {}
    if (!b.configured) return "video: no gateway"
    if (b.gate !== "on") return "video: gate off"
    return "video: live-ready"
  }

  function barVideoCanFire() {
    var w = root.barRead ? root.barRead.walkie : null
    if (!w || !w.bridge) return false
    return !!w.bridge.configured && w.bridge.gate === "on"
  }

  function barMirrorAge() {
    var a = root.barRead ? root.barRead.ando : null
    if (!a || !a.present) return "no mirror"
    if (!a.composed_at) return "mirror age —"
    var t = Date.parse(String(a.composed_at))
    if (isNaN(t)) return "mirror age —"
    var mins = Math.max(0, Math.floor((Date.now() - t) / 60000))
    if (mins < 1) return "mirror just now"
    if (mins < 60) return "mirror " + mins + "m old"
    return "mirror " + Math.floor(mins / 60) + "h old"
  }

  function barStandingLine() {
    var b = root.barRead
    if (!b) return "control bar: reading…"
    var bits = []
    var d = b.desk || {}
    if (d.error) bits.push("desk —")
    else if (d.desk_state && d.desk_state.up)
      bits.push("desk up@station "
        + String((d.station || {}).current !== undefined
            && (d.station || {}).current !== null
          ? (d.station || {}).current : "?"))
    else bits.push("desk down")
    if (b.panels && b.panels.length !== undefined) {
      var open = 0
      for (var i = 0; i < b.panels.length; i++)
        if (b.panels[i].open) open++
      bits.push("panels " + open + "/" + b.panels.length + " open")
    } else bits.push("panels —")
    var w = b.walkie || {}
    if (w.error && !w.stream) bits.push("walkie —")
    else bits.push("walkie stream "
      + String(((w.stream || {}).blocks !== undefined)
        ? (w.stream || {}).blocks : "—"))
    bits.push(root.barVideoPhrase())
    var bl = b.blip || {}
    if (!bl.installed) bits.push("blip absent")
    else bits.push(bl.enabled ? "blip seated" : "blip seated-disabled")
    var a = b.ando || {}
    bits.push(a.present && a.feed_revision !== undefined
      ? "feed rev " + String(a.feed_revision) : "feed —")
    var subs = []
    var sl = a.subscriptions || []
    for (var j = 0; j < sl.length; j++)
      if (sl[j].active) subs.push(String(sl[j].id || "?"))
    bits.push("subscriptions: " + (subs.length ? subs.join(", ") : "none"))
    bits.push(root.barMirrorAge())
    return bits.join("  ·  ")
  }

  function barTogglePanel(panel) {
    if (!panel) return
    if (panel.open)
      root.runAct("panel-hide", ["panel-hide", String(panel.id)])
    else
      root.runAct("panel-summon", ["panel-summon", String(panel.id)])
  }

  function barBlip() {
    var bl = root.barRead ? root.barRead.blip : null
    if (bl && !bl.installed) {
      root.notice = "blip is not installed on this machine"
      return
    }
    root.runAct("blip-open", ["blip-open"])
  }


  Probe {
    id: probe
    intervalSec: 5
    onLanded: root.onProbeLanded()
  }

  Timer {
    id: armTimer
    interval: 5000
    onTriggered: root.confirmArm = null
  }

  // The Walkie seat's live-video pulse: runs only while the
  // seat is shown AND a video session is live.
  Timer {
    id: walkieLiveTimer
    interval: 2000
    repeat: true
    running: root.activeTab === "walkie" && !!root.wkVideo
      && !!root.wkVideo.session
    onTriggered: root.refreshWalkie()
  }

  Process {
    id: actProcess
    running: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: function (text) { root.applyAct(text) }
    }
  }

  Process {
    id: screenProcess
    running: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: function (text) {
        try {
          var r = JSON.parse(String(text || ""))
          if (r && r.ok === true) root.screenText = String(r.content || "")
        } catch (e) { /* the next cycle reads again */ }
      }
    }
  }

  Process {
    id: procsProcess
    running: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: function (text) {
        try {
          var r = JSON.parse(String(text || ""))
          if (r && r.ok === true) root.procs = r.process || null
        } catch (e) { /* the next cycle reads again */ }
      }
    }
  }

  Process {
    id: statusProcess
    running: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: function (text) {
        try {
          var r = JSON.parse(String(text || ""))
          if (r && r.ok === true) root.blockRecords = r.records || []
        } catch (e) { /* the next cycle reads again */ }
      }
    }
  }

  Process {
    id: resumeProcess
    running: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: function (text) {
        try {
          var r = JSON.parse(String(text || ""))
          if (r && r.ok === true) root.blockResume = r.resume || null
        } catch (e) { /* the next cycle reads again */ }
      }
    }
  }

  Process {
    id: blocksProcess
    running: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: function (text) { root.applyBlocksRead(text) }
    }
  }

  Process {
    id: logsProcess
    running: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: function (text) { root.applyLogs(text) }
    }
  }

  Process {
    id: walkieProcess
    running: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: function (text) { root.applyWalkie(text) }
    }
  }

  Process {
    id: barProcess
    running: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: function (text) { root.applyBar(text) }
    }
  }

  Process {
    id: stateProcess
    running: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: function (text) { root.applyUiState(text) }
    }
  }

  Process {
    id: updateCheckProcess
    running: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: function (text) { root.applyUpdateCheck(text) }
    }
  }

  Process {
    id: pluginUpdateProcess
    running: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: function (text) { root.applyPluginUpdate(text) }
    }
  }

  FloatingWindow {
    id: window
    title: "Rex"
    color: Color.popups.background
    implicitWidth: Math.min(660, Screen.width > 0 ? Screen.width - 40 : 660)
    implicitHeight: Math.min(720, Screen.height > 0 ? Screen.height - 60 : 720)
    visible: false

    onVisibleChanged: {
      if (!visible && !root.closingFromHost) root.requestClose()
    }

    Rectangle {
      anchors.fill: parent
      color: Color.popups.background
      radius: Style.cornerRadius
      focus: true
      Keys.onEscapePressed: root.requestClose()

      Flickable {
        id: flick
        anchors.fill: parent
        anchors.margins: Style.space(16)
        contentWidth: width
        contentHeight: panelCol.implicitHeight
        clip: true
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        ColumnLayout {
          id: panelCol
          width: flick.width
          spacing: Style.space(10)

          // Header: hex mark (gold only when a program is blocked
          // — live and needing the person), the KPI line, the
          // MAROON badge this panel's destructive verbs earn it,
          // and a manual refresh.
          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(10)

            Canvas {
              id: hexMark
              width: 22
              height: 22
              property bool live: probe.alert
              property bool spinning: root.busy
              onLiveChanged: requestPaint()
              onPaint: {
                var ctx = getContext("2d")
                ctx.reset()
                var cx = width / 2, cy = height / 2
                var r = Math.min(width, height) / 2 - 1
                ctx.beginPath()
                for (var i = 0; i < 6; i++) {
                  var a = Math.PI / 3 * i - Math.PI / 2
                  var x = cx + r * Math.cos(a)
                  var y = cy + r * Math.sin(a)
                  if (i === 0) ctx.moveTo(x, y); else ctx.lineTo(x, y)
                }
                ctx.closePath()
                ctx.fillStyle = live ? Color.accent
                  : Qt.darker(Color.foreground, 1.7)
                ctx.fill()
              }
              RotationAnimator on rotation {
                from: 0
                to: 360
                duration: 1400
                loops: Animation.Infinite
                running: hexMark.spinning
              }
            }

            ColumnLayout {
              spacing: 0
              Text {
                text: "Rex"
                color: Color.foreground
                font.pixelSize: Style.font.title
                font.bold: true
              }
              Text {
                text: probe.kpiLine !== "" ? probe.kpiLine
                  : "the multiplexer for all work, on this machine"
                color: Qt.darker(Color.foreground, 1.5)
                font.pixelSize: Style.font.caption
              }
            }

            Item { Layout.fillWidth: true }

            // The maroon marker (panel standard H4): this panel
            // can destroy sessions and close blocks, so its header
            // says so, in maroon, before anything is pressed.
            Rectangle {
              width: 20
              height: 20
              radius: 10
              color: root.maroon
              Text {
                anchors.centerIn: parent
                text: "?"
                color: "white"
                font.bold: true
                font.pixelSize: Style.font.body
              }
            }

            Button {
              text: "Refresh"
              onClicked: {
                probe.refresh()
                if (root.activeTab === "terminal") root.refreshTerminal()
              }
            }
          }

          Text {
            Layout.fillWidth: true
            text: "Destructive actions aboard: destroy session and close block. The Settings seat changes the server's connection config (built-in Tailscale on/off, sign-in link). The Walkie seat's video escalation sends a FaceTime invitation to the person you name. Each asks first — a first tap arms it, a second tap fires it. Stopping the Rex server is not in this panel. The control bar at the bottom adds panel summons and desk composition (desk up/down, every fleet panel, Blip) — plain taps that witness their own outcome."
            color: root.maroon
            font.pixelSize: Style.font.caption
            wrapMode: Text.Wrap
          }

          Text {
            Layout.fillWidth: true
            visible: root.notice !== ""
            text: root.notice
            color: Qt.darker(Color.foreground, 1.5)
            font.pixelSize: Style.font.caption
            wrapMode: Text.Wrap
          }

          Text {
            Layout.fillWidth: true
            visible: probe.error !== "" && probe.state === "up"
            text: probe.error
            color: Color.urgent
            font.pixelSize: Style.font.bodySmall
            wrapMode: Text.Wrap
          }

          // Honest down-states (panel standard A4): one line, and
          // the route that fixes it. This panel never starts the
          // server, so the route is the person's own Rex.
          GroupBox {
            Layout.fillWidth: true
            title: "Rex server"
            visible: probe.state === "missing" || probe.state === "down"

            Text {
              anchors.fill: parent
              text: probe.state === "missing"
                ? "Rex is not installed on this machine. Install Rex (Superlogical) and this panel lights up — it drives the server over the server's own socket protocol (bin/rex-bridge), with the rex CLI as fallback."
                : "The Rex server is not answering. Start Rex on this machine; this panel never starts or stops the server itself."
              color: Color.foreground
              font.pixelSize: Style.font.body
              wrapMode: Text.Wrap
            }
          }

          // Tab bar: bold marks the active seat; the choice is a
          // panel control, persisted on the switch.
          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(6)

            Button {
              text: "Server"
              font.bold: root.activeTab === "server"
              onClicked: root.selectTab("server")
            }
            Button {
              text: "Sessions"
              font.bold: root.activeTab === "sessions"
              onClicked: root.selectTab("sessions")
            }
            Button {
              text: "Blocks"
              font.bold: root.activeTab === "blocks"
              onClicked: root.selectTab("blocks")
            }
            Button {
              text: "Terminal"
              font.bold: root.activeTab === "terminal"
              onClicked: root.selectTab("terminal")
            }
            Button {
              text: "Status"
              font.bold: root.activeTab === "status"
              onClicked: root.selectTab("status")
            }
            Button {
              text: "Logs"
              font.bold: root.activeTab === "logs"
              onClicked: root.selectTab("logs")
            }
            Button {
              text: "Walkie"
              font.bold: root.activeTab === "walkie"
              onClicked: root.selectTab("walkie")
            }
            Button {
              text: "Settings"
              font.bold: root.activeTab === "settings"
              onClicked: root.selectTab("settings")
            }

            Item { Layout.fillWidth: true }
          }

          // --------------------------------------------------
          // SERVER seat: what the server is, plainly.
          GroupBox {
            Layout.fillWidth: true
            title: "Server"
            visible: root.activeTab === "server" && probe.state === "up"

            ColumnLayout {
              anchors.fill: parent
              spacing: Style.space(6)

              Text {
                Layout.fillWidth: true
                text: "The Rex server on this machine: the background process that owns every session, window, and terminal. This panel is a client of it — over the server's own socket protocol via bin/rex-bridge, with the rex CLI as fallback (this probe rode: " + (probe.transport ? String(probe.transport.mode || "?") : "?") + ")."
                color: Qt.darker(Color.foreground, 1.5)
                font.pixelSize: Style.font.caption
                wrapMode: Text.Wrap
              }
              Text {
                Layout.fillWidth: true
                text: "version: rex " + root.val(probe.version, "rex_version")
                  + " · " + root.val(probe.version, "platform")
                  + " · api revision " + root.val(probe.version, "api_revision")
                color: Color.foreground
                font.pixelSize: Style.font.body
              }
              Text {
                Layout.fillWidth: true
                text: "build: commit " + root.val(probe.version, "commit")
                  + " · built " + root.val(probe.version, "built_at")
                  + (probe.version && probe.version.dirty ? " · dirty" : "")
                color: Color.foreground
                font.pixelSize: Style.font.bodySmall
              }
              Text {
                Layout.fillWidth: true
                text: "process: pid " + root.val(probe.serverStatus, "pid")
                  + " · started " + root.val(probe.serverStatus, "started_at")
                  + " · instance " + root.shortId(root.val(probe.serverStatus, "instance_id"))
                color: Color.foreground
                font.pixelSize: Style.font.bodySmall
              }
              Text {
                Layout.fillWidth: true
                text: "sessions: " + root.val(probe.serverStatus, "session_count")
                  + " · config generation " + (probe.serverStatus && probe.serverStatus.config
                      ? root.val(probe.serverStatus.config, "generation") : "—")
                  + " · exit when empty: " + root.val(probe.serverStatus, "exit_empty")
                color: Color.foreground
                font.pixelSize: Style.font.bodySmall
              }
              Text {
                Layout.fillWidth: true
                text: "tailscale: " + (probe.serverStatus && probe.serverStatus.tailscale
                      ? root.val(probe.serverStatus.tailscale, "state") : "—")
                  + " · pairing: " + (probe.serverStatus && probe.serverStatus.pairing
                      ? root.val(probe.serverStatus.pairing, "state") : "—")
                color: Color.foreground
                font.pixelSize: Style.font.bodySmall
              }
              Text {
                Layout.fillWidth: true
                visible: root.tsGuardLine() !== ""
                text: root.tsGuardLine()
                color: Color.foreground
                font.pixelSize: Style.font.bodySmall
                wrapMode: Text.Wrap
              }
              Text {
                Layout.fillWidth: true
                text: "you, to this server: account "
                  + root.val(probe.whoami, "account")
                  + (probe.whoami && probe.whoami.principal
                      ? " · " + root.val(probe.whoami.principal, "kind")
                        + " over " + root.val(probe.whoami.principal, "transport")
                      : "")
                color: Color.foreground
                font.pixelSize: Style.font.bodySmall
              }
            }
          }

          GroupBox {
            Layout.fillWidth: true
            title: "Listeners"
            visible: root.activeTab === "server" && probe.state === "up"

            ColumnLayout {
              anchors.fill: parent
              spacing: Style.space(4)

              Repeater {
                model: (probe.serverStatus && probe.serverStatus.listeners)
                  ? probe.serverStatus.listeners : []
                delegate: Text {
                  required property var modelData
                  Layout.fillWidth: true
                  text: String(modelData.endpoint || "")
                    + " · " + String(modelData.transport || "")
                    + (modelData.primary ? " · primary" : "")
                  color: Color.foreground
                  font.pixelSize: Style.font.bodySmall
                  elide: Text.ElideRight
                }
              }
            }
          }

          // The update group (SOM-DOC-11016): check, read the
          // state in plain words, press Update only when an update
          // is actually available, read one verdict.
          GroupBox {
            Layout.fillWidth: true
            title: "Updates"
            visible: root.activeTab === "server"

            ColumnLayout {
              anchors.fill: parent
              spacing: Style.space(8)

              RowLayout {
                Layout.fillWidth: true
                spacing: Style.space(8)

                Button {
                  text: updateCheckProcess.running ? "Checking…" : "Check for updates"
                  enabled: !updateCheckProcess.running
                  onClicked: root.checkUpdates()
                }

                Button {
                  // Contract: enabled only when the roll-up state
                  // is "available" — never on ahead, never on
                  // unknown.
                  text: pluginUpdateProcess.running ? "Updating…" : "Update plugin"
                  enabled: !pluginUpdateProcess.running
                    && !!(root.updateInfo
                          && root.updateInfo.state === "available")
                  onClicked: root.updatePlugin()
                }
              }

              Text {
                Layout.fillWidth: true
                text: root.updateLine()
                color: Color.foreground
                font.pixelSize: Style.font.body
                wrapMode: Text.Wrap
              }

              Text {
                Layout.fillWidth: true
                visible: root.updateVerdict !== ""
                text: root.updateVerdict
                color: Qt.darker(Color.foreground, 1.5)
                font.pixelSize: Style.font.bodySmall
                wrapMode: Text.Wrap
              }
            }
          }

          // --------------------------------------------------
          // SESSIONS seat: the tree, and the acts that grow it.
          ColumnLayout {
            Layout.fillWidth: true
            spacing: Style.space(10)
            visible: root.activeTab === "sessions"

            Text {
              Layout.fillWidth: true
              visible: probe.state === "up"
              text: "Sessions are Rex's units of work: each holds windows, each window holds blocks. Creating a session here makes one with a terminal window in it."
              color: Qt.darker(Color.foreground, 1.5)
              font.pixelSize: Style.font.caption
              wrapMode: Text.Wrap
            }

            RowLayout {
              Layout.fillWidth: true
              spacing: Style.space(8)
              visible: probe.state === "up"

              TextField {
                id: newSessionField
                Layout.fillWidth: true
                placeholderText: "new session label (blank = the server names it)"
                onAccepted: root.createSession()
              }
              Button {
                text: "Create session"
                enabled: !actProcess.running
                onClicked: root.createSession()
              }
            }

            RowLayout {
              Layout.fillWidth: true
              spacing: Style.space(8)
              visible: probe.state === "up"

              TextField {
                id: newWindowField
                Layout.fillWidth: true
                placeholderText: "new window label (used by the per-session button below)"
                onAccepted: {
                  if (probe.sessions.length > 0)
                    root.newWindow(probe.sessions[0].session_id)
                }
              }
            }

            Text {
              Layout.fillWidth: true
              visible: probe.state === "up" && probe.sessions.length === 0
              text: "No sessions on this server yet. Create one above."
              color: Color.foreground
              font.pixelSize: Style.font.body
            }

            Repeater {
              model: root.activeTab === "sessions" ? probe.sessions : []
              delegate: GroupBox {
                required property var modelData
                Layout.fillWidth: true
                title: (modelData.label || "(unnamed)")
                  + "  ·  session " + root.shortId(modelData.session_id)

                ColumnLayout {
                  anchors.fill: parent
                  spacing: Style.space(6)

                  Repeater {
                    model: modelData.windows || []
                    delegate: ColumnLayout {
                      required property var modelData
                      Layout.fillWidth: true
                      spacing: Style.space(2)

                      Text {
                        Layout.fillWidth: true
                        text: "window: " + (modelData.label || "(unnamed)")
                          + (modelData.active ? " · active" : "")
                        color: Qt.darker(Color.foreground, 1.4)
                        font.pixelSize: Style.font.caption
                      }

                      Repeater {
                        model: modelData.blocks || []
                        delegate: RowLayout {
                          required property var modelData
                          Layout.fillWidth: true
                          spacing: Style.space(8)

                          Text {
                            Layout.fillWidth: true
                            text: (modelData.label || "(unnamed)")
                              + " · " + String(modelData.creator_name || "")
                                  .replace("com.superlogical.", "")
                            color: Color.foreground
                            font.pixelSize: Style.font.bodySmall
                            elide: Text.ElideRight
                          }

                          Button {
                            visible: modelData.creator_name
                              === "com.superlogical.terminal"
                            text: "Terminal"
                            onClicked: root.selectBlock(
                              root.sessionIdOfBlock(modelData.block_id),
                              modelData.block_id, true)
                          }
                        }
                      }
                    }
                  }

                  Repeater {
                    model: modelData.detached_blocks || []
                    delegate: RowLayout {
                      required property var modelData
                      Layout.fillWidth: true
                      spacing: Style.space(8)

                      Text {
                        Layout.fillWidth: true
                        text: (modelData.label || "(unnamed)")
                          + " · " + String(modelData.creator_name || "")
                              .replace("com.superlogical.", "")
                          + " · detached"
                        color: Qt.darker(Color.foreground, 1.3)
                        font.pixelSize: Style.font.bodySmall
                        elide: Text.ElideRight
                      }

                      Button {
                        visible: modelData.creator_name
                          === "com.superlogical.terminal"
                        text: "Terminal"
                        onClicked: root.selectBlock(
                          root.sessionIdOfBlock(modelData.block_id),
                          modelData.block_id, true)
                      }
                      Button {
                        text: "Inspect"
                        onClicked: {
                          root.blocksSessionId =
                            root.sessionIdOfBlock(modelData.block_id)
                          root.inspectBlock(
                            root.sessionIdOfBlock(modelData.block_id),
                            modelData.block_id)
                          root.selectTab("blocks")
                        }
                      }
                    }
                  }

                  // The session's resume summary (v0.4.0): what
                  // a restart would find in its terminal blocks —
                  // record count, the chosen command, its trust
                  // verdict, its directory. From the probe's
                  // resume section, re-read on every probe cycle.
                  Text {
                    Layout.fillWidth: true
                    text: root.resumeLineForSession(
                      modelData.session_id)
                    visible: text.length > 0
                    color: Qt.darker(Color.foreground, 1.3)
                    font.pixelSize: Style.font.bodySmall
                    wrapMode: Text.WordWrap
                  }

                  RowLayout {
                    Layout.fillWidth: true
                    spacing: Style.space(8)

                    Button {
                      text: "New window"
                      enabled: !actProcess.running
                      onClicked: root.newWindow(modelData.session_id)
                    }

                    Item { Layout.fillWidth: true }

                    Rectangle {
                      width: 10
                      height: 10
                      radius: 5
                      color: root.maroon
                      Layout.alignment: Qt.AlignVCenter
                    }
                    Button {
                      text: root.armed("destroy-session",
                              modelData.session_id, "")
                        ? "Tap again to destroy this session"
                        : "Destroy session"
                      enabled: !actProcess.running
                      onClicked: root.armOrFire("destroy-session",
                        modelData.session_id, "")
                    }
                  }
                }
              }
            }
          }

          // --------------------------------------------------
          // BLOCKS seat: spawn anything the server enumerates;
          // inspect any block's own described API.
          ColumnLayout {
            Layout.fillWidth: true
            spacing: Style.space(10)
            visible: root.activeTab === "blocks"

            Text {
              Layout.fillWidth: true
              visible: probe.state === "up"
              text: "Everything spawnable here is enumerated live from the server (block_creator.list) — the panel hardcodes no creator, flavor, or method. A detached block runs in its session with no window until it is placed; a window or split spawn lands placed."
              color: Qt.darker(Color.foreground, 1.5)
              font.pixelSize: Style.font.caption
              wrapMode: Text.Wrap
            }

            RowLayout {
              Layout.fillWidth: true
              spacing: Style.space(8)
              visible: probe.state === "up"

              Text {
                text: "Spawn into:"
                color: Color.foreground
                font.pixelSize: Style.font.body
              }
              Repeater {
                model: probe.sessions
                delegate: Button {
                  required property var modelData
                  text: modelData.label || root.shortId(modelData.session_id)
                  font.bold: root.blocksSession
                    && root.blocksSession.session_id === modelData.session_id
                  onClicked: root.blocksSessionId = modelData.session_id
                }
              }
            }

            Text {
              Layout.fillWidth: true
              visible: probe.state === "up" && probe.sessions.length === 0
              text: "No sessions yet — create one on the Sessions tab, then spawn into it here."
              color: Color.foreground
              font.pixelSize: Style.font.body
            }

            RowLayout {
              Layout.fillWidth: true
              spacing: Style.space(8)
              visible: probe.state === "up"

              TextField {
                id: spawnLabelField
                Layout.fillWidth: true
                placeholderText: "label for the spawned block (optional)"
              }
              TextField {
                id: spawnOptionsField
                Layout.fillWidth: true
                placeholderText: "options JSON (optional) — keys are listed per flavor below"
              }
            }
            Text {
              Layout.fillWidth: true
              visible: probe.state === "up"
              text: "Some flavors need options to start: a tunnel.dial block needs a host or a path, for example {\"host\":\"127.0.0.1\",\"port\":8765}."
              color: Qt.darker(Color.foreground, 1.5)
              font.pixelSize: Style.font.caption
              wrapMode: Text.Wrap
            }

            Repeater {
              model: root.activeTab === "blocks" ? probe.creators : []
              delegate: GroupBox {
                required property var modelData
                Layout.fillWidth: true
                title: (modelData.title || modelData.name)
                  + "  ·  " + String((modelData.methods || []).length)
                  + " methods"

                ColumnLayout {
                  anchors.fill: parent
                  spacing: Style.space(6)

                  Text {
                    Layout.fillWidth: true
                    visible: !!modelData.description
                    text: String(modelData.description || "")
                    color: Qt.darker(Color.foreground, 1.5)
                    font.pixelSize: Style.font.caption
                    wrapMode: Text.Wrap
                  }
                  Text {
                    Layout.fillWidth: true
                    text: String(modelData.name || "")
                    color: Qt.darker(Color.foreground, 1.5)
                    font.pixelSize: Style.font.caption
                  }

                  Repeater {
                    model: modelData.flavors || []
                    delegate: ColumnLayout {
                      required property var modelData
                      Layout.fillWidth: true
                      spacing: Style.space(2)

                      Text {
                        Layout.fillWidth: true
                        text: (modelData.title || modelData.flavor)
                          + "  ·  " + String(modelData.flavor || "")
                            .replace("com.superlogical.", "")
                        color: Color.foreground
                        font.pixelSize: Style.font.bodySmall
                        wrapMode: Text.Wrap
                      }
                      Text {
                        Layout.fillWidth: true
                        text: (modelData.option_keys || []).length > 0
                          ? "options: " + (modelData.option_keys || []).join(", ")
                          : "options: none"
                        color: Qt.darker(Color.foreground, 1.5)
                        font.pixelSize: Style.font.caption
                        wrapMode: Text.Wrap
                      }
                      RowLayout {
                        Layout.fillWidth: true
                        spacing: Style.space(8)

                        Button {
                          text: "Spawn window"
                          enabled: !actProcess.running
                          onClicked: root.spawnFlavor("spawn-window",
                            modelData.flavor)
                        }
                        Button {
                          text: "Spawn split"
                          enabled: !actProcess.running
                          onClicked: root.spawnFlavor("spawn-split",
                            modelData.flavor)
                        }
                        Button {
                          text: "Spawn detached"
                          enabled: !actProcess.running
                          onClicked: root.spawnFlavor("spawn-block",
                            modelData.flavor)
                        }
                      }
                    }
                  }
                }
              }
            }

            GroupBox {
              Layout.fillWidth: true
              title: "Inspect a block"
              visible: probe.state === "up"

              ColumnLayout {
                anchors.fill: parent
                spacing: Style.space(6)

                Text {
                  Layout.fillWidth: true
                  text: "Pick a block to read the API it describes for itself (session.describe_block). The directory browser and the method buttons below appear only when the block's own API offers them."
                  color: Qt.darker(Color.foreground, 1.5)
                  font.pixelSize: Style.font.caption
                  wrapMode: Text.Wrap
                }

                Repeater {
                  model: root.allBlocks
                  delegate: Button {
                    required property var modelData
                    Layout.fillWidth: true
                    text: (modelData.blockLabel || "(unnamed)")
                      + " · " + String(modelData.creatorName || "")
                          .replace("com.superlogical.", "")
                      + (modelData.placed ? "" : " · detached")
                      + " · in " + (modelData.sessionLabel || "")
                    font.bold: root.inspectBlockId === modelData.blockId
                    onClicked: root.inspectBlock(modelData.sessionId,
                      modelData.blockId)
                  }
                }

                Text {
                  Layout.fillWidth: true
                  visible: root.inspectInfo !== null
                  text: root.inspectInfo
                    ? "methods (" + root.inspectMethods.length + "): "
                      + root.inspectMethods.join(", ")
                    : ""
                  color: Color.foreground
                  font.pixelSize: Style.font.bodySmall
                  wrapMode: Text.Wrap
                }
                Text {
                  Layout.fillWidth: true
                  visible: root.inspectInfo !== null
                    && root.inspectInfo.api
                    && root.inspectInfo.api.events
                    && Object.keys(root.inspectInfo.api.events).length > 0
                  text: root.inspectInfo && root.inspectInfo.api
                    && root.inspectInfo.api.events
                    ? "events: " + Object.keys(root.inspectInfo.api.events).join(", ")
                    : ""
                  color: Qt.darker(Color.foreground, 1.5)
                  font.pixelSize: Style.font.caption
                  wrapMode: Text.Wrap
                }

                Repeater {
                  model: root.inspectMethods
                  delegate: RowLayout {
                    required property var modelData
                    Layout.fillWidth: true
                    spacing: Style.space(8)
                    visible: {
                      var m = root.inspectInfo && root.inspectInfo.api
                        ? (root.inspectInfo.api.methods || {})[modelData]
                        : null
                      var req = m && m.input_schema
                        ? (m.input_schema.required || []) : ["x"]
                      return req.length === 0
                    }

                    Text {
                      Layout.fillWidth: true
                      text: String(modelData)
                      color: Color.foreground
                      font.pixelSize: Style.font.bodySmall
                      elide: Text.ElideRight
                    }
                    Button {
                      text: "Call"
                      enabled: !blocksProcess.running
                      onClicked: {
                        if (modelData === "info")
                          root.runBlocksRead("tunnel-info",
                            ["tunnel-info", root.inspectSessionId,
                             root.inspectBlockId])
                        else if (modelData === "state")
                          root.runBlocksRead("block-state",
                            ["block-state", root.inspectSessionId,
                             root.inspectBlockId])
                        else
                          root.callDescribedMethod(modelData)
                      }
                    }
                  }
                }

                ColumnLayout {
                  Layout.fillWidth: true
                  spacing: Style.space(4)
                  visible: root.inspectMethods.indexOf("list_dir") >= 0

                  RowLayout {
                    Layout.fillWidth: true
                    spacing: Style.space(8)

                    Text {
                      Layout.fillWidth: true
                      text: "Directory: " + (root.browsePath || "—")
                      color: Color.foreground
                      font.pixelSize: Style.font.bodySmall
                      elide: Text.ElideMiddle
                    }
                    Button {
                      text: "Up"
                      enabled: !blocksProcess.running
                        && root.browsePath !== ""
                        && root.browsePath !== "/"
                      onClicked: root.browseUp()
                    }
                    Button {
                      text: "Reload"
                      enabled: !blocksProcess.running
                      onClicked: root.browseDir(root.browsePath)
                    }
                  }
                  Text {
                    Layout.fillWidth: true
                    visible: root.browseListing
                      && root.browseListing.truncated === true
                    text: "listing truncated by the server"
                    color: Qt.darker(Color.foreground, 1.5)
                    font.pixelSize: Style.font.caption
                  }
                  Repeater {
                    model: root.browseListing
                      ? (root.browseListing.entries || []) : []
                    delegate: Button {
                      required property var modelData
                      Layout.fillWidth: true
                      text: String(modelData.name || "")
                        + (modelData.is_dir === true ? "/" : "")
                      onClicked: root.browseDir(
                        (root.browsePath === "/"
                          ? "" : root.browsePath)
                        + "/" + String(modelData.name || ""))
                    }
                  }
                }

                ColumnLayout {
                  Layout.fillWidth: true
                  spacing: Style.space(4)
                  visible: root.inspectEntry !== null
                    && root.inspectEntry.placed === false

                  Text {
                    Layout.fillWidth: true
                    text: "This block is detached. Place it beside:"
                    color: Color.foreground
                    font.pixelSize: Style.font.bodySmall
                  }
                  Repeater {
                    model: {
                      var out = []
                      var all = root.allBlocks
                      for (var i = 0; i < all.length; i++)
                        if (all[i].placed
                            && all[i].sessionId === root.inspectSessionId)
                          out.push(all[i])
                      return out
                    }
                    delegate: Button {
                      required property var modelData
                      Layout.fillWidth: true
                      text: "beside " + (modelData.blockLabel || "(unnamed)")
                      enabled: !actProcess.running
                      onClicked: root.placeInspected(modelData.blockId)
                    }
                  }
                }

                Text {
                  Layout.fillWidth: true
                  visible: root.methodNote !== ""
                  text: root.methodNote
                  color: Color.foreground
                  font.pixelSize: Style.font.bodySmall
                  font.family: "monospace"
                  wrapMode: Text.Wrap
                }
              }
            }
          }

          // --------------------------------------------------
          // TERMINAL seat: one block's screen, input, processes,
          // and reported status.
          ColumnLayout {
            Layout.fillWidth: true
            spacing: Style.space(8)
            visible: root.activeTab === "terminal"

            Text {
              Layout.fillWidth: true
              visible: probe.state === "up"
              text: "One terminal block, live: its screen as text, what is running in it, what it reports about itself (OSC 7501), the command a restart would resume in it (OSC 7577), and a line to type into it."
              color: Qt.darker(Color.foreground, 1.5)
              font.pixelSize: Style.font.caption
              wrapMode: Text.Wrap
            }

            Flow {
              Layout.fillWidth: true
              spacing: Style.space(6)
              visible: probe.state === "up"

              Repeater {
                model: root.terminalBlocks
                delegate: Button {
                  required property var modelData
                  text: (modelData.sessionLabel || "?") + " / "
                    + (modelData.blockLabel || "?")
                  font.bold: root.selectedBlockId === modelData.blockId
                  onClicked: root.selectBlock(modelData.sessionId,
                    modelData.blockId, false)
                }
              }
            }

            Text {
              Layout.fillWidth: true
              visible: probe.state === "up" && root.terminalBlocks.length === 0
              text: "No terminal blocks on this server yet. Create a session in the Sessions tab."
              color: Color.foreground
              font.pixelSize: Style.font.body
            }

            Text {
              Layout.fillWidth: true
              visible: root.selectedBlockId !== ""
                && root.procLine() !== ""
              text: root.procLine()
              color: Qt.darker(Color.foreground, 1.4)
              font.pixelSize: Style.font.caption
              elide: Text.ElideRight
            }

            // This block's own OSC 7501 records, as chips.
            Flow {
              Layout.fillWidth: true
              spacing: Style.space(6)
              visible: root.selectedBlockId !== ""
                && root.blockRecords.length > 0

              Repeater {
                model: root.blockRecords
                delegate: RowLayout {
                  required property var modelData
                  spacing: Style.space(6)

                  Rectangle {
                    implicitWidth: chipText.implicitWidth + 14
                    implicitHeight: 20
                    radius: 10
                    color: root.stateColor(String(modelData.state || "idle"))
                    Text {
                      id: chipText
                      anchors.centerIn: parent
                      text: String(modelData.state || "idle")
                        + (modelData.kind ? " · " + String(modelData.kind) : "")
                      color: "white"
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }
                  }
                  Text {
                    text: (modelData.app ? String(modelData.app) + " — " : "")
                      + (modelData.msg || modelData.title || "")
                    color: Color.foreground
                    font.pixelSize: Style.font.bodySmall
                    elide: Text.ElideRight
                  }
                }
              }
            }

            // This block's OSC 7577 program-resume records
            // (v0.4.0): the command a restart would resume, the
            // chosen record, its trust verdict and directory —
            // shaped and redacted by the data layer (rex-act
            // resume); secret-bearing arguments arrive masked
            // and env arrives as names only.
            ColumnLayout {
              Layout.fillWidth: true
              spacing: Style.space(4)
              visible: root.selectedBlockId !== ""

              Text {
                text: "Program resume (OSC 7577)"
                color: Color.foreground
                font.pixelSize: Style.font.body
                font.bold: true
              }

              Text {
                Layout.fillWidth: true
                visible: root.blockResume !== null
                  && (root.blockResume.records || []).length === 0
                text: "No program in this terminal has reported"
                  + " how to resume it — after a restart it comes"
                  + " back as a shell."
                color: Qt.darker(Color.foreground, 1.3)
                font.pixelSize: Style.font.bodySmall
                wrapMode: Text.WordWrap
              }

              Repeater {
                model: root.blockResume
                  ? (root.blockResume.records || []) : []
                delegate: Text {
                  required property var modelData
                  Layout.fillWidth: true
                  text: root.resumeRecordLine(modelData)
                  color: Color.foreground
                  font.family: "monospace"
                  font.pixelSize: Style.font.bodySmall
                  wrapMode: Text.WordWrap
                }
              }
            }

            Rectangle {
              Layout.fillWidth: true
              Layout.preferredHeight: 250
              visible: root.selectedBlockId !== ""
              color: Qt.darker(Color.popups.background, 1.25)
              radius: Style.cornerRadius

              Flickable {
                id: screenFlick
                anchors.fill: parent
                anchors.margins: 6
                contentWidth: screenEdit.implicitWidth
                contentHeight: screenEdit.implicitHeight
                clip: true

                TextEdit {
                  id: screenEdit
                  width: Math.max(implicitWidth, screenFlick.width)
                  text: root.screenText
                  readOnly: true
                  selectByMouse: true
                  color: Color.foreground
                  font.family: "monospace"
                  font.pixelSize: Style.font.bodySmall
                  wrapMode: TextEdit.NoWrap
                }
              }
            }

            RowLayout {
              Layout.fillWidth: true
              spacing: Style.space(8)
              visible: root.selectedBlockId !== ""

              TextField {
                id: inputField
                Layout.fillWidth: true
                placeholderText: "type into the terminal — Enter sends it with a newline"
                onAccepted: root.sendInput()
              }
              Button {
                text: "Send"
                enabled: !actProcess.running
                onClicked: root.sendInput()
              }
              Button {
                text: "Enter"
                enabled: !actProcess.running
                onClicked: root.runAct("write", ["write",
                  root.selectedSessionId, root.selectedBlockId, "\n"])
              }
            }

            RowLayout {
              Layout.fillWidth: true
              spacing: Style.space(8)
              visible: root.selectedBlockId !== ""

              Item { Layout.fillWidth: true }

              Rectangle {
                width: 10
                height: 10
                radius: 5
                color: root.maroon
                Layout.alignment: Qt.AlignVCenter
              }
              Button {
                text: root.armed("close-block", root.selectedSessionId,
                        root.selectedBlockId)
                  ? "Tap again to close this block"
                  : "Close block"
                enabled: !actProcess.running
                onClicked: root.armOrFire("close-block",
                  root.selectedSessionId, root.selectedBlockId)
              }
            }
          }

          // --------------------------------------------------
          // STATUS seat: every terminal block's reported status,
          // blocked first (the probe sorts; this seat renders).
          ColumnLayout {
            Layout.fillWidth: true
            spacing: Style.space(6)
            visible: root.activeTab === "status"

            Text {
              Layout.fillWidth: true
              visible: probe.state === "up"
              text: "What every program in every terminal says it is doing (OSC 7501), blocked first. A block that has reported nothing reads as no status."
              color: Qt.darker(Color.foreground, 1.5)
              font.pixelSize: Style.font.caption
              wrapMode: Text.Wrap
            }

            Text {
              Layout.fillWidth: true
              visible: probe.state === "up" && probe.board.length === 0
              text: "No terminal blocks on this server yet."
              color: Color.foreground
              font.pixelSize: Style.font.body
            }

            Repeater {
              model: root.activeTab === "status" ? probe.board : []
              delegate: RowLayout {
                required property var modelData
                Layout.fillWidth: true
                spacing: Style.space(8)

                Rectangle {
                  implicitWidth: boardChipText.implicitWidth + 14
                  implicitHeight: 20
                  radius: 10
                  color: root.stateColor(String(modelData.state || "none"))
                  Text {
                    id: boardChipText
                    anchors.centerIn: parent
                    text: String(modelData.state || "none")
                      + (modelData.kind ? " · " + String(modelData.kind) : "")
                    color: "white"
                    font.pixelSize: Style.font.caption
                    font.bold: true
                  }
                }

                Text {
                  Layout.fillWidth: true
                  text: (modelData.session_label || "?") + " / "
                    + (modelData.block_label || "?")
                    + (modelData.state === "none"
                        ? " — no status reported"
                        : (modelData.app ? " — " + String(modelData.app) : "")
                          + (modelData.msg
                              ? " — " + String(modelData.msg)
                              : (modelData.title
                                  ? " — " + String(modelData.title) : "")))
                    + (modelData.status_error
                        ? " (status read failed: "
                          + String(modelData.status_error) + ")"
                        : "")
                  color: Color.foreground
                  font.pixelSize: Style.font.bodySmall
                  wrapMode: Text.Wrap
                }
              }
            }
          }

          // --------------------------------------------------
          // LOGS seat (v0.4.1): the restart's own witness. The
          // standup pins at the top (it rides the probe, so it
          // is here even when the server is down); below it, the
          // plugin's receipts log and the server's own log tail,
          // read through bin/rex-act when the seat is shown or
          // refreshed — never in the background.
          ColumnLayout {
            Layout.fillWidth: true
            spacing: Style.space(10)
            visible: root.activeTab === "logs"

            RowLayout {
              Layout.fillWidth: true
              spacing: Style.space(8)

              Text {
                Layout.fillWidth: true
                text: "What this plugin did, what the server did, and — pinned first — what the last restart looked like from here. Secrets are masked in both streams before they are shown."
                color: Qt.darker(Color.foreground, 1.5)
                font.pixelSize: Style.font.caption
                wrapMode: Text.Wrap
              }
              Button {
                text: logsProcess.running ? "Reading…" : "Refresh"
                enabled: !logsProcess.running
                onClicked: root.refreshLogs()
              }
            }

            GroupBox {
              Layout.fillWidth: true
              title: "Standup — the last restart, in the plugin's own words"
              visible: !!probe.standup

              ColumnLayout {
                anchors.fill: parent
                spacing: Style.space(4)

                Repeater {
                  model: root.standupLines()
                  delegate: Text {
                    required property var modelData
                    Layout.fillWidth: true
                    text: String(modelData)
                    color: Color.foreground
                    font.pixelSize: Style.font.bodySmall
                    wrapMode: Text.Wrap
                  }
                }
              }
            }

            GroupBox {
              Layout.fillWidth: true
              title: "Plugin receipts"

              ColumnLayout {
                anchors.fill: parent
                spacing: Style.space(6)

                RowLayout {
                  Layout.fillWidth: true
                  spacing: Style.space(6)

                  Button {
                    text: "All"
                    font.bold: root.logsFilter === "all"
                    onClicked: root.logsFilter = "all"
                  }
                  Button {
                    text: "Restart + Tailscale"
                    font.bold: root.logsFilter === "restart"
                    onClicked: root.logsFilter = "restart"
                  }
                  Button {
                    text: "Acts"
                    font.bold: root.logsFilter === "acts"
                    onClicked: root.logsFilter = "acts"
                  }
                  Button {
                    text: "Resume"
                    font.bold: root.logsFilter === "resume"
                    onClicked: root.logsFilter = "resume"
                  }
                }

                Text {
                  Layout.fillWidth: true
                  visible: root.receiptsSource !== ""
                  text: "source: " + root.receiptsSource
                  color: Qt.darker(Color.foreground, 1.5)
                  font.pixelSize: Style.font.caption
                  elide: Text.ElideRight
                }
                Text {
                  Layout.fillWidth: true
                  visible: root.filteredReceipts.length === 0
                  text: "Nothing here yet — receipts land as the panel acts, the server restarts, and resume verdicts change."
                  color: Color.foreground
                  font.pixelSize: Style.font.bodySmall
                  wrapMode: Text.Wrap
                }
                Repeater {
                  model: root.filteredReceipts
                  delegate: Text {
                    required property var modelData
                    Layout.fillWidth: true
                    text: root.receiptLine(modelData)
                    color: Color.foreground
                    font.pixelSize: Style.font.bodySmall
                    wrapMode: Text.Wrap
                  }
                }
              }
            }

            GroupBox {
              Layout.fillWidth: true
              title: "Rex server log"

              ColumnLayout {
                anchors.fill: parent
                spacing: Style.space(4)

                Text {
                  Layout.fillWidth: true
                  visible: root.serverLogSource !== ""
                  text: "source: " + root.serverLogSource
                    + " · masked before display"
                  color: Qt.darker(Color.foreground, 1.5)
                  font.pixelSize: Style.font.caption
                  elide: Text.ElideRight
                }
                Text {
                  Layout.fillWidth: true
                  visible: root.serverLogLines.length === 0
                  text: "No server log read yet — it is read when this seat opens."
                  color: Color.foreground
                  font.pixelSize: Style.font.bodySmall
                  wrapMode: Text.Wrap
                }
                Repeater {
                  model: root.serverLogLines
                  delegate: Text {
                    required property var modelData
                    Layout.fillWidth: true
                    text: String(modelData)
                    color: Color.foreground
                    font.pixelSize: Style.font.bodySmall
                    wrapMode: Text.WrapAnywhere
                  }
                }
              }
            }
          }

          // WALKIE seat (SOM-DOC-11179): the walkie native in
          // the panel. Voice: this seat's PQ channels — who is
          // enrolled, who answers, and the call act itself, with
          // dictate captions on the received bursts when asked.
          // Video: the bridge escalation (SOM-DOC-11177) — its
          // gateway and FaceTime gate stand on the seat's face,
          // the escalation is a two-tap external send, and the
          // session's phase is read from the bridge's own event
          // stream. Receipts: the walkie's tail of the one
          // plugin log — the same log the Logs seat reads whole.
          ColumnLayout {
            Layout.fillWidth: true
            spacing: Style.space(10)
            visible: root.activeTab === "walkie"

            RowLayout {
              Layout.fillWidth: true
              spacing: Style.space(8)

              Text {
                Layout.fillWidth: true
                text: "PQ voice between your own seats, and video as an escalation to a FaceTime call through the seat's bridge gateway. The video itself never crosses this panel — the bridge carries a link; the PQ channel carries voice."
                color: Qt.darker(Color.foreground, 1.5)
                font.pixelSize: Style.font.caption
                wrapMode: Text.Wrap
              }
              Button {
                text: walkieProcess.running ? "Reading…" : "Refresh"
                enabled: !walkieProcess.running
                onClicked: root.refreshWalkie()
              }
            }

            Text {
              Layout.fillWidth: true
              visible: root.walkie === null
              text: "No walkie read yet — it is read when this seat opens."
              color: Color.foreground
              font.pixelSize: Style.font.bodySmall
              wrapMode: Text.Wrap
            }
            Text {
              Layout.fillWidth: true
              visible: root.walkie !== null && !root.walkie.available
              text: "The walkie verb (bin/rex-walkie) is not beside this panel, so this seat has nothing to drive."
              color: Color.foreground
              font.pixelSize: Style.font.bodySmall
              wrapMode: Text.Wrap
            }
            Text {
              Layout.fillWidth: true
              visible: root.walkie !== null && root.walkie.available
                && !root.wkSeat
              text: "No walkie seat on this machine yet. Create one from a terminal — bin/rex-walkie init — exchange cards with your other seats, and this seat fills in. " + String((root.walkie && root.walkie.error) || "")
              color: Color.foreground
              font.pixelSize: Style.font.bodySmall
              wrapMode: Text.Wrap
            }

            GroupBox {
              Layout.fillWidth: true
              title: "Voice — PQ channels"
              visible: !!root.wkSeat

              ColumnLayout {
                anchors.fill: parent
                spacing: Style.space(6)

                Text {
                  Layout.fillWidth: true
                  text: "seat " + String((root.wkSeat || {}).seat || "?")
                    + " · " + String((root.wkSeat || {}).endpoint || "")
                    + ((root.walkie && root.walkie.serving) ? " · serving (accepting calls)" : " · not serving")
                    + " · stream: " + String(((root.walkie || {}).stream || {}).blocks || 0) + " blocks ("
                    + String((((root.walkie || {}).stream || {}).by_type || {})["call.open"] || 0) + " call opens · "
                    + String((((root.walkie || {}).stream || {}).by_type || {})["walkie.frame"] || 0) + " frames · "
                    + String((((root.walkie || {}).stream || {}).by_type || {})["call.close"] || 0) + " closes)"
                  color: Color.foreground
                  font.pixelSize: Style.font.bodySmall
                  wrapMode: Text.Wrap
                }
                Text {
                  Layout.fillWidth: true
                  visible: !!root.walkie && !!root.walkie.presence_error
                  text: "presence not read: " + String((root.walkie || {}).presence_error || "")
                  color: Qt.darker(Color.foreground, 1.5)
                  font.pixelSize: Style.font.caption
                  wrapMode: Text.Wrap
                }
                Text {
                  Layout.fillWidth: true
                  visible: !!root.walkie && (root.walkie.peers || []).length === 0
                  text: "No enrolled peers — enrollment is card exchange, out of band, pin verified before trust (bin/rex-walkie enroll)."
                  color: Color.foreground
                  font.pixelSize: Style.font.bodySmall
                  wrapMode: Text.Wrap
                }

                Repeater {
                  model: root.walkie ? (root.walkie.peers || []) : []
                  delegate: RowLayout {
                    required property var modelData
                    Layout.fillWidth: true
                    spacing: Style.space(8)

                    Text {
                      Layout.fillWidth: true
                      text: String(modelData.seat_id || "?")
                        + " · " + String(modelData.endpoint || "")
                        + " · pin " + String(modelData.pin || "?")
                        + " · " + (modelData.reachable === null || modelData.reachable === undefined
                          ? "presence not read"
                          : modelData.reachable
                            ? (modelData.pin_match ? "reachable · pin matches" : "reachable · PIN MISMATCH")
                            : "unreachable")
                      color: Color.foreground
                      font.pixelSize: Style.font.bodySmall
                      wrapMode: Text.Wrap
                    }
                    Button {
                      text: "Call"
                      onClicked: root.walkieCallPeer(String(modelData.seat_id || ""))
                    }
                  }
                }

                CheckBox {
                  id: walkieCaptionCheck
                  text: "Caption received bursts (Conversation dictate)"
                  checked: root.walkieCaption
                  onToggled: root.walkieCaption = checked
                }

                Text {
                  Layout.fillWidth: true
                  visible: !!root.walkieCall
                  text: root.walkieCall
                    ? "last call " + String(root.walkieCall.call || "")
                      + " · bind " + String(root.walkieCall.bind || "?")
                      + " · sent " + String(root.walkieCall.sent_frames || 0) + " frames"
                      + " · received " + String(root.walkieCall.received_frames || 0)
                      + " · verify " + String(root.walkieCall.verify || "?")
                    : ""
                  color: Color.foreground
                  font.pixelSize: Style.font.bodySmall
                  wrapMode: Text.Wrap
                }
                Repeater {
                  model: root.walkieCall ? (root.walkieCall.captions || []) : []
                  delegate: Text {
                    required property var modelData
                    Layout.fillWidth: true
                    text: modelData.transcript
                      ? "caption · " + String(modelData.burst_file || "") + " — " + String(modelData.transcript)
                      : "caption unavailable — " + String(modelData.error || "the dictate lane did not answer")
                    color: Qt.darker(Color.foreground, 1.3)
                    font.pixelSize: Style.font.bodySmall
                    wrapMode: Text.Wrap
                  }
                }
              }
            }

            GroupBox {
              Layout.fillWidth: true
              title: "Video — the FaceTime bridge"

              ColumnLayout {
                anchors.fill: parent
                spacing: Style.space(6)

                Text {
                  Layout.fillWidth: true
                  text: root.walkieGateLine()
                  color: Color.foreground
                  font.pixelSize: Style.font.bodySmall
                  wrapMode: Text.Wrap
                }
                Text {
                  Layout.fillWidth: true
                  visible: !!root.wkBridge && root.wkBridge.configured
                  text: "gateway bin " + String((root.wkBridge || {}).bin_dir || "?")
                    + " · chat " + String((root.wkBridge || {}).chat_sha256 || "?")
                    + " · hosting window " + ((root.wkBridge || {}).window ? "opens on this seat" : "off")
                  color: Qt.darker(Color.foreground, 1.5)
                  font.pixelSize: Style.font.caption
                  wrapMode: Text.Wrap
                }
                Text {
                  Layout.fillWidth: true
                  text: root.walkieVideoLine()
                  color: Color.foreground
                  font.pixelSize: Style.font.bodySmall
                  wrapMode: Text.Wrap
                }

                RowLayout {
                  Layout.fillWidth: true
                  spacing: Style.space(6)
                  visible: !root.wkVideo || !root.wkVideo.session

                  TextField {
                    id: videoTargetField
                    Layout.fillWidth: true
                    placeholderText: "phone or email for the invitation"
                  }
                  Button {
                    text: "iMessage"
                    font.bold: root.walkieService === "iMessage"
                    onClicked: root.walkieService = root.walkieService === "iMessage" ? "" : "iMessage"
                  }
                  Button {
                    text: "SMS"
                    font.bold: root.walkieService === "SMS"
                    onClicked: root.walkieService = root.walkieService === "SMS" ? "" : "SMS"
                  }
                  Button {
                    text: "RCS"
                    font.bold: root.walkieService === "RCS"
                    onClicked: root.walkieService = root.walkieService === "RCS" ? "" : "RCS"
                  }
                }
                Button {
                  Layout.fillWidth: true
                  visible: !root.wkVideo || !root.wkVideo.session
                  text: root.armed("walkie-invite", videoTargetField.text.trim(), "")
                    ? "Tap again — send the FaceTime invitation to " + videoTargetField.text.trim()
                    : "Escalate to video (FaceTime invitation)"
                  onClicked: root.armOrFire("walkie-invite", videoTargetField.text.trim(), "")
                }
                Button {
                  Layout.fillWidth: true
                  visible: !!root.wkVideo && !!root.wkVideo.session
                  text: "End video"
                  onClicked: root.walkieLeave()
                }
                Text {
                  Layout.fillWidth: true
                  text: "A bridged call's audio lives on the gateway and in the guest's FaceTime — there is no local recording on this seat to caption. Captions ride the voice lane above, where the bursts are."
                  color: Qt.darker(Color.foreground, 1.5)
                  font.pixelSize: Style.font.caption
                  wrapMode: Text.Wrap
                }
              }
            }

            GroupBox {
              Layout.fillWidth: true
              title: "Walkie receipts"
              visible: root.walkie !== null

              ColumnLayout {
                anchors.fill: parent
                spacing: Style.space(4)

                Text {
                  Layout.fillWidth: true
                  text: "the walkie's own entries in the plugin's one receipts log — the Logs seat reads the same log whole. Metadata only: hashes, counts, seat ids."
                  color: Qt.darker(Color.foreground, 1.5)
                  font.pixelSize: Style.font.caption
                  wrapMode: Text.Wrap
                }
                Text {
                  Layout.fillWidth: true
                  visible: !!root.walkie && !!root.walkie.receipts_error
                  text: "receipts not read: " + String((root.walkie || {}).receipts_error || "")
                  color: Qt.darker(Color.foreground, 1.5)
                  font.pixelSize: Style.font.caption
                  wrapMode: Text.Wrap
                }
                Text {
                  Layout.fillWidth: true
                  visible: !!root.walkie && (root.walkie.receipts || []).length === 0
                  text: "Nothing yet — receipts land as seats enroll, calls bind, and the bridge acts."
                  color: Color.foreground
                  font.pixelSize: Style.font.bodySmall
                  wrapMode: Text.Wrap
                }
                Repeater {
                  model: root.walkie ? (root.walkie.receipts || []) : []
                  delegate: Text {
                    required property var modelData
                    Layout.fillWidth: true
                    text: root.walkieReceiptLine(modelData)
                    color: Color.foreground
                    font.pixelSize: Style.font.bodySmall
                    wrapMode: Text.Wrap
                  }
                }
              }
            }
          }

          // SETTINGS seat (v0.3.0): the server's connection
          // config, Tailscale first. Everything read here comes
          // from the probe's config object (server.status +
          // server.whoami, shaped by bin/rex-probe); the writes
          // ride bin/rex-act's ts-* verbs over the bridge, each
          // behind the two-tap confirm. server.tailscale.* are
          // local-only methods — the server accepts them only
          // over its own socket, which is the path this panel
          // already uses.
          ColumnLayout {
            Layout.fillWidth: true
            spacing: Style.space(10)
            visible: root.activeTab === "settings"

            Text {
              Layout.fillWidth: true
              visible: probe.state === "up"
              text: "How this server can be reached: its built-in Tailscale device, its pairing state, and the listeners it answers on. The panel is a local client — these settings are the server's own, read and changed over its socket."
              color: Qt.darker(Color.foreground, 1.5)
              font.pixelSize: Style.font.caption
              wrapMode: Text.Wrap
            }

            Text {
              Layout.fillWidth: true
              visible: probe.state !== "up"
              text: "The server is not answering, so there is no config to read. Start Rex on this machine and this seat fills in."
              color: Color.foreground
              font.pixelSize: Style.font.body
              wrapMode: Text.Wrap
            }

            GroupBox {
              Layout.fillWidth: true
              title: "Built-in Tailscale"
              visible: probe.state === "up"

              ColumnLayout {
                anchors.fill: parent
                spacing: Style.space(6)

                Text {
                  Layout.fillWidth: true
                  text: "A copy of Tailscale inside Rex: the server joins the tailnet as a device of its own (no system Tailscale needed), and other devices reach it over HTTPS once the listener is available."
                  color: Qt.darker(Color.foreground, 1.5)
                  font.pixelSize: Style.font.caption
                  wrapMode: Text.Wrap
                }
                Text {
                  Layout.fillWidth: true
                  text: "state: " + root.val(root.cfgTs, "state")
                    + ((root.cfgTs && root.cfgTs.tailnet_name)
                        ? " · tailnet " + String(root.cfgTs.tailnet_name) : "")
                    + ((root.cfgTs && root.cfgTs.dns_name)
                        ? " · device " + String(root.cfgTs.dns_name) : "")
                  color: Color.foreground
                  font.pixelSize: Style.font.body
                }
                Text {
                  Layout.fillWidth: true
                  text: "https: " + root.val(root.cfgTs, "https_state")
                    + ((root.cfgTs && root.cfgTs.https_url)
                        ? " · " + String(root.cfgTs.https_url) : "")
                  color: Color.foreground
                  font.pixelSize: Style.font.bodySmall
                }
                Text {
                  Layout.fillWidth: true
                  visible: root.tsGuardLine() !== ""
                  text: root.tsGuardLine()
                    + " — the check is part of the restart: a leg the restart lost is restored and verified; a disable you chose is never undone."
                  color: Color.foreground
                  font.pixelSize: Style.font.bodySmall
                  wrapMode: Text.Wrap
                }
                Text {
                  Layout.fillWidth: true
                  text: "who may connect: "
                    + (root.cfgTs
                        ? (root.cfgTs.allow_tailnet_members === true
                            ? "tailnet members (the tailnet's access rules apply)"
                            : (root.cfgTs.allow_tailnet_members === false
                                ? "only the Tailscale user who signed the device in"
                                : "—"))
                        : "—")
                    + ((root.cfgTs && root.cfgTs.account)
                        ? " · signed in as " + String(root.cfgTs.account) : "")
                  color: Color.foreground
                  font.pixelSize: Style.font.bodySmall
                  wrapMode: Text.Wrap
                }
                Text {
                  Layout.fillWidth: true
                  visible: !!(root.cfgTs && root.cfgTs.tags
                    && root.cfgTs.tags.length > 0)
                  text: "tags: " + (root.cfgTs
                    ? (root.cfgTs.tags || []).join(", ") : "")
                  color: Color.foreground
                  font.pixelSize: Style.font.bodySmall
                }
                Text {
                  Layout.fillWidth: true
                  visible: !!(root.cfgTs && root.cfgTs.control_url)
                  text: "control server: " + (root.cfgTs
                    ? String(root.cfgTs.control_url) : "")
                  color: Color.foreground
                  font.pixelSize: Style.font.bodySmall
                }
                Text {
                  Layout.fillWidth: true
                  visible: !!(root.cfgTs && root.cfgTs.error)
                  text: "last error: " + (root.cfgTs
                    ? String(root.cfgTs.error) : "")
                  color: Color.urgent
                  font.pixelSize: Style.font.bodySmall
                  wrapMode: Text.Wrap
                }

                // needs_login: the device is waiting on the box
                // owner. The link is shown only under this state,
                // from the freshest read that carries it — never
                // presented as live under any other state.
                ColumnLayout {
                  Layout.fillWidth: true
                  spacing: Style.space(4)
                  visible: !!(root.cfgTs
                    && root.cfgTs.state === "needs_login")

                  Text {
                    Layout.fillWidth: true
                    text: root.settingsAuthUrlShown !== ""
                      ? "Sign-in link pending: the device is waiting for the box owner to open this link and sign it in. It stays live until the sign-in completes."
                      : "Sign-in link pending: Tailscale has not issued the link yet. Requesting it again is safe — it starts nothing new."
                    color: Color.foreground
                    font.pixelSize: Style.font.body
                    wrapMode: Text.Wrap
                  }
                  TextField {
                    Layout.fillWidth: true
                    visible: root.settingsAuthUrlShown !== ""
                    text: root.settingsAuthUrlShown
                    readOnly: true
                    selectByMouse: true
                    font.pixelSize: Style.font.bodySmall
                  }
                }

                Text {
                  Layout.fillWidth: true
                  visible: !!(root.cfgTs
                    && root.cfgTs.state === "needs_machine_approval")
                  text: "The device is signed in and waiting for a tailnet admin to approve it in the Tailscale console."
                  color: Color.foreground
                  font.pixelSize: Style.font.body
                  wrapMode: Text.Wrap
                }

                RowLayout {
                  Layout.fillWidth: true
                  spacing: Style.space(8)

                  TextField {
                    id: tsHostnameField
                    Layout.fillWidth: true
                    text: "omen-02-rex"
                    placeholderText: "device name when Tailscale first starts"
                  }
                  CheckBox {
                    id: tsAllowCheck
                    text: "tailnet members may connect"
                    checked: true
                  }
                }
                Text {
                  Layout.fillWidth: true
                  text: "The device name names the device when an enable first starts it; on a running device, enable only applies the member setting."
                  color: Qt.darker(Color.foreground, 1.5)
                  font.pixelSize: Style.font.caption
                  wrapMode: Text.Wrap
                }

                RowLayout {
                  Layout.fillWidth: true
                  spacing: Style.space(8)
                  visible: !!(root.cfgTs && root.cfgTs.state)

                  Rectangle {
                    width: 10
                    height: 10
                    radius: 5
                    color: root.maroon
                    Layout.alignment: Qt.AlignVCenter
                  }
                  Button {
                    text: root.armed("ts-enable", "", "")
                      ? "Tap again to enable Tailscale"
                      : "Enable Tailscale"
                    enabled: !actProcess.running
                    onClicked: root.armOrFire("ts-enable", "", "")
                  }
                  Button {
                    visible: !!(root.cfgTs
                      && root.cfgTs.state === "needs_login")
                    text: root.armed("ts-login", "", "")
                      ? "Tap again to request the link"
                      : "Request sign-in link"
                    enabled: !actProcess.running
                    onClicked: root.armOrFire("ts-login", "", "")
                  }
                  Button {
                    visible: !!(root.cfgTs
                      && root.cfgTs.state !== "disabled")
                    text: root.armed("ts-disable", "", "")
                      ? "Tap again to disable Tailscale"
                      : "Disable Tailscale"
                    enabled: !actProcess.running
                    onClicked: root.armOrFire("ts-disable", "", "")
                  }
                }
                Text {
                  Layout.fillWidth: true
                  text: "Disabling closes every connection that came in over the tailnet; sessions keep running, and the device keeps its sign-in for the next enable."
                  color: Qt.darker(Color.foreground, 1.5)
                  font.pixelSize: Style.font.caption
                  wrapMode: Text.Wrap
                }
              }
            }

            GroupBox {
              Layout.fillWidth: true
              title: "Pairing"
              visible: probe.state === "up"

              ColumnLayout {
                anchors.fill: parent
                spacing: Style.space(4)

                Text {
                  Layout.fillWidth: true
                  text: "pairing: " + (probe.config && probe.config.pairing
                    ? root.val(probe.config.pairing, "state") : "—")
                  color: Color.foreground
                  font.pixelSize: Style.font.body
                }
                Text {
                  Layout.fillWidth: true
                  text: "Pairing links are issued by the server when pairing is opened for a new device; the status this panel reads carries the state only, no live code or expiry. This seat reads pairing — it does not open it."
                  color: Qt.darker(Color.foreground, 1.5)
                  font.pixelSize: Style.font.caption
                  wrapMode: Text.Wrap
                }
              }
            }

            GroupBox {
              Layout.fillWidth: true
              title: "Server identity"
              visible: probe.state === "up"

              ColumnLayout {
                anchors.fill: parent
                spacing: Style.space(4)

                Text {
                  Layout.fillWidth: true
                  text: "host id:"
                  color: Qt.darker(Color.foreground, 1.4)
                  font.pixelSize: Style.font.caption
                }
                TextField {
                  Layout.fillWidth: true
                  text: probe.config
                    ? String(probe.config.host_id || "—") : "—"
                  readOnly: true
                  selectByMouse: true
                  font.pixelSize: Style.font.bodySmall
                }
                Text {
                  Layout.fillWidth: true
                  text: "instance " + (probe.config
                      ? root.shortId(probe.config.instance_id) : "—")
                    + " · pid " + root.val(probe.config, "pid")
                    + " · started " + root.val(probe.config, "started_at")
                    + " · exits when empty: "
                    + root.val(probe.config, "exit_empty")
                  color: Color.foreground
                  font.pixelSize: Style.font.bodySmall
                  wrapMode: Text.Wrap
                }
                Text {
                  Layout.fillWidth: true
                  text: "config: generation "
                    + (probe.config && probe.config.config
                        ? root.val(probe.config.config, "generation") : "—")
                    + " · hash "
                    + ((probe.config && probe.config.config
                        && probe.config.config.hash)
                        ? String(probe.config.config.hash) : "(none reported)")
                  color: Color.foreground
                  font.pixelSize: Style.font.bodySmall
                  wrapMode: Text.Wrap
                }
                Text {
                  Layout.fillWidth: true
                  text: "you, to this server: account "
                    + (probe.config && probe.config.whoami
                        ? root.val(probe.config.whoami, "account") : "—")
                    + ((probe.config && probe.config.whoami
                        && probe.config.whoami.principal)
                        ? " · " + root.val(probe.config.whoami.principal, "kind")
                          + " over "
                          + root.val(probe.config.whoami.principal, "transport")
                        : "")
                  color: Color.foreground
                  font.pixelSize: Style.font.bodySmall
                  wrapMode: Text.Wrap
                }
              }
            }

            GroupBox {
              Layout.fillWidth: true
              title: "Listeners"
              visible: probe.state === "up"

              ColumnLayout {
                anchors.fill: parent
                spacing: Style.space(4)

                Repeater {
                  model: (probe.config && probe.config.listeners)
                    ? probe.config.listeners : []
                  delegate: Text {
                    required property var modelData
                    Layout.fillWidth: true
                    text: String(modelData.endpoint || "")
                      + " · " + String(modelData.transport || "")
                      + (modelData.admission
                          ? " · " + String(modelData.admission) : "")
                      + (modelData.primary ? " · primary" : "")
                    color: Color.foreground
                    font.pixelSize: Style.font.bodySmall
                    elide: Text.ElideRight
                  }
                }
              }
            }
          }


          // --------------------------------------------------
          // CONTROL BAR (SOM-DOC-11182): persistent, under every
          // seat. Standing from bar-read; every button a real
          // verb; gated acts carry their gate on the face.
          GroupBox {
            Layout.fillWidth: true
            title: "Control bar"

            ColumnLayout {
              anchors.fill: parent
              spacing: Style.space(6)

              Text {
                Layout.fillWidth: true
                text: root.barStandingLine()
                color: Color.foreground
                font.pixelSize: Style.font.caption
                wrapMode: Text.Wrap
              }

              Text {
                text: "Desk"
                color: Qt.darker(Color.foreground, 1.4)
                font.pixelSize: Style.font.caption
                font.bold: true
              }
              RowLayout {
                Layout.fillWidth: true
                spacing: Style.space(6)
                Button {
                  text: "Desk up"
                  enabled: !actProcess.running
                  onClicked: root.runAct("desk-up", ["desk-up"])
                }
                Button {
                  text: "Desk down"
                  enabled: !actProcess.running
                  onClicked: root.runAct("desk-down", ["desk-down"])
                }
              }

              Text {
                text: "Launch"
                color: Qt.darker(Color.foreground, 1.4)
                font.pixelSize: Style.font.caption
                font.bold: true
              }
              Flow {
                Layout.fillWidth: true
                spacing: Style.space(6)
                Repeater {
                  model: root.barRead && root.barRead.panels
                    && root.barRead.panels.length !== undefined
                    ? root.barRead.panels : []
                  delegate: Button {
                    required property var modelData
                    text: String(modelData.id || "?")
                    font.bold: !!modelData.open
                    enabled: !actProcess.running
                    onClicked: root.barTogglePanel(modelData)
                  }
                }
              }

              Text {
                text: "Walkie"
                color: Qt.darker(Color.foreground, 1.4)
                font.pixelSize: Style.font.caption
                font.bold: true
              }
              Flow {
                Layout.fillWidth: true
                spacing: Style.space(6)
                Repeater {
                  model: root.barRead && root.barRead.walkie
                    ? (root.barRead.walkie.peers || []) : []
                  delegate: Button {
                    required property var modelData
                    text: "Call " + String(modelData.seat_id || "?")
                    enabled: !actProcess.running
                    onClicked: root.walkieCallPeer(String(modelData.seat_id || ""))
                  }
                }
              }
              RowLayout {
                Layout.fillWidth: true
                spacing: Style.space(6)
                TextField {
                  id: barVideoTargetField
                  Layout.fillWidth: true
                  placeholderText: "phone or email for the video invitation"
                }
                Button {
                  text: root.armed("walkie-invite", barVideoTargetField.text.trim(), "")
                    ? "Tap again — send the FaceTime invitation to " + barVideoTargetField.text.trim()
                    : root.barVideoCanFire()
                      ? "Video start"
                      : "Video start — " + (root.barVideoPhrase() === "video: gate off" ? "gate off" : root.barVideoPhrase() === "video: no gateway" ? "no gateway" : "not ready")
                  enabled: !actProcess.running
                  onClicked: {
                    videoTargetField.text = barVideoTargetField.text
                    root.armOrFire("walkie-invite", barVideoTargetField.text.trim(), "")
                  }
                }
                Button {
                  text: "End video"
                  visible: !!(root.barRead && root.barRead.walkie
                    && root.barRead.walkie.video
                    && root.barRead.walkie.video.session)
                  enabled: !actProcess.running
                  onClicked: root.walkieLeave()
                }
              }

              Text {
                text: "Blip"
                color: Qt.darker(Color.foreground, 1.4)
                font.pixelSize: Style.font.caption
                font.bold: true
              }
              Button {
                text: root.barRead && root.barRead.blip
                  && !root.barRead.blip.installed
                  ? "Blip — not installed" : "Blip"
                enabled: !actProcess.running
                onClicked: root.barBlip()
              }
            }
          }

        }
      }
    }
  }
}
