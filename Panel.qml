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
// session tree; create session, new window), Terminal (one block's
// screen, input, processes, program status), Status (the
// cross-session OSC 7501 board, blocked first). The active tab and
// the terminal selection persist through bin/rex-state, so the
// panel reopens as it was left (panel standard B3/B5).
//
// DESTRUCTIVE ACTIONS (panel standard H4 — capability color law):
// this panel carries two destructive verbs — destroy session and
// close block (bin/rex-act). Its header therefore runs MAROON
// (the "?" badge), and each destructive action defaults to human
// auth: a first tap arms it, a second tap within five seconds
// fires it, and nothing destructive runs any other way.
// server.stop is excluded entirely — it is not a verb in
// bin/rex-act and never will be in this panel.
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
  readonly property var tabIds: ["server", "sessions", "terminal", "status"]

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

  // Destructive confirm arm: {kind, sessionId, blockId, label}.
  // Set by a first tap, cleared by the timer or by firing.
  property var confirmArm: null

  // Update group state (SOM-DOC-11016).
  property var updateInfo: null
  property bool updateChecked: false
  property string updateVerdict: ""

  readonly property bool busy: actProcess.running || screenProcess.running
    || procsProcess.running || statusProcess.running
    || updateCheckProcess.running || pluginUpdateProcess.running

  // Every terminal block on the server, flattened for the picker.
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
    }
    return out
  }

  function open(payloadJson) {
    window.visible = true
    probe.active = true
    probe.refresh()
    root.loadUiState()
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
      return
    }
    if (op === "create-session")
      root.notice = "session created: " + String(r.session_id || "")
    else if (op === "new-window")
      root.notice = "window created: " + String(r.window_id || "")
    else if (op === "destroy-session")
      root.notice = "session destroyed"
    else if (op === "close-block")
      root.notice = "block closed"
    else if (op === "write")
      root.notice = ""
    probe.refresh()
    if (root.activeTab === "terminal") root.refreshTerminal()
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
            text: "Destructive actions aboard: destroy session and close block. Each asks first — a first tap arms it, a second tap fires it. Stopping the Rex server is not in this panel."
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
                ? "Rex is not installed on this machine. Install Rex (Superlogical) and this panel lights up — it drives the server through the rex CLI."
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
              text: "Terminal"
              font.bold: root.activeTab === "terminal"
              onClicked: root.selectTab("terminal")
            }
            Button {
              text: "Status"
              font.bold: root.activeTab === "status"
              onClicked: root.selectTab("status")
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
                text: "The Rex server on this machine: the background process that owns every session, window, and terminal. This panel is a client of it, through the rex CLI."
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
                      anchors.verticalCenter: parent.verticalCenter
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
          // TERMINAL seat: one block's screen, input, processes,
          // and reported status.
          ColumnLayout {
            Layout.fillWidth: true
            spacing: Style.space(8)
            visible: root.activeTab === "terminal"

            Text {
              Layout.fillWidth: true
              visible: probe.state === "up"
              text: "One terminal block, live: its screen as text, what is running in it, what it reports about itself (OSC 7501), and a line to type into it."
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
                anchors.verticalCenter: parent.verticalCenter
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

        }
      }
    }
  }
}
