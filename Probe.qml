// Ghost Catalog: SOM-DOC-11115 | somacomarchy.rex | SoMaCoSF
import QtQuick
import Quickshell.Io

// Shared Rex state probe for somacomarchy.rex.
//
// Runs bin/rex-probe (this plugin's own script) and parses its
// single JSON status object. The probe contract is fixed (see
// bin/rex-probe): server state (version/status/whoami), the
// session tree (sessions -> windows -> blocks), the cross-session
// program-status board (OSC 7501 records, blocked first), and
// counts. A field the probe could not read stays null here and
// the surfaces say so.
//
// Polling discipline (this plugin's own rule, from the fleet's
// SPOC heartbeat lesson): the timer runs ONLY while `active` is
// true, and the panel sets `active` only while it is open. There
// is no background heartbeat: the service never enables it, and
// the bar widget reads once on load and once per right-click.
Item {
  id: root
  visible: false

  property int intervalSec: 5
  property bool active: false

  // Parsed probe output; null until the first probe lands.
  property var status: null
  // "unknown" | "missing" | "down" | "up"
  property string state: "unknown"
  property string error: ""

  readonly property string pluginDir: {
    var url = String(Qt.resolvedUrl("."))
    return url.replace(/^file:\/\//, "")
  }
  readonly property string probePath: pluginDir + "bin/rex-probe"

  Process {
    id: probeProcess
    running: false
    command: [root.probePath]

    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.apply(text)
    }
  }

  Timer {
    interval: Math.max(5, root.intervalSec) * 1000
    running: root.active
    repeat: true
    onTriggered: root.refresh()
  }

  function refresh() {
    if (!probeProcess.running) probeProcess.running = true
  }

  function apply(output) {
    var parsed = null
    try {
      parsed = JSON.parse(String(output || ""))
    } catch (e) {
      parsed = null
    }
    if (!parsed || typeof parsed !== "object") {
      root.error = "probe returned no readable status"
      root.state = "unknown"
      return
    }
    root.status = parsed
    var server = parsed.server || {}
    root.error = server.error || ""
    root.state = server.state || "unknown"
    // The panel listens for this to piggyback terminal reads.
    root.landed()
  }

  signal landed()

  // Convenience views over the raw status.
  readonly property var server: status && status.server
    ? status.server : null
  readonly property var version: server && server.version
    ? server.version : null
  readonly property var serverStatus: server && server.status
    ? server.status : null
  readonly property var whoami: server && server.whoami
    ? server.whoami : null
  readonly property var sessions: status && status.sessions
    ? status.sessions : []
  readonly property var creators: status && status.creators
    ? status.creators : []
  readonly property var transport: status && status.transport
    ? status.transport : null
  // The Settings seat's read model (v0.3.0): shape_config over
  // server.status + server.whoami — tailscale, pairing, config
  // generation/hash, host identity, listeners. Null until the
  // first probe lands (and when the status read failed).
  readonly property var config: status && status.config
    ? status.config : null
  readonly property var board: status && status.board
    ? status.board : []
  // The resume section (v0.4.0): one entry per terminal block
  // with its OSC 7577 program-resume records, already shaped
  // and redacted by the probe — the surfaces render this and
  // never see a raw record.
  readonly property var resume: status && status.resume
    ? status.resume : []
  // The watch (v0.4.1): the Tailscale restart guard's standing
  // (last deliberate act, last restart check) and the most
  // recent restart standup statement. Both persist in the
  // probe's guard state, so they read true even on a cycle
  // where the server is down — the statement outlives the
  // restart it describes.
  readonly property var tsGuard: status && status.ts_guard
    ? status.ts_guard : null
  readonly property var standup: status && status.standup
    ? status.standup : null
  readonly property var counts: status && status.counts
    ? status.counts : null

  readonly property int sessionCount: counts
    ? Number(counts.sessions || 0) : 0
  readonly property int blockedCount: counts
    ? Number(counts.blocked || 0) : 0
  readonly property int workingCount: counts
    ? Number(counts.working || 0) : 0

  // A program blocked waiting for the person: the one state that
  // needs the person's eyes (gold on the bar, maroon chips in the
  // panel — the estate's color discipline).
  readonly property bool alert: state === "up" && blockedCount > 0

  readonly property string kpiLine: {
    if (!status) return ""
    if (state === "missing") return "rex not installed on this machine"
    if (state === "down") return "rex server not answering"
    if (state !== "up") return ""
    var bits = []
    bits.push("rex " + (version ? String(version.rex_version || "?") : "?"))
    bits.push(sessionCount + (sessionCount === 1 ? " session" : " sessions"))
    if (counts) bits.push(Number(counts.windows || 0) + " windows")
    if (counts) bits.push(Number(counts.blocks || 0) + " blocks")
    if (blockedCount > 0) bits.push(blockedCount + " blocked")
    if (workingCount > 0) bits.push(workingCount + " working")
    return bits.join("  ·  ")
  }
}
