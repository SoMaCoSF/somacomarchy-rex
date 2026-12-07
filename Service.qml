// Ghost Catalog: SOM-DOC-11115 | somacomarchy.rex | SoMaCoSF
import QtQuick

// somacomarchy.rex service entry point: the headless half of the
// plugin (kinds: service). It mirrors the probe's state for any
// other surface that asks, and that is all it does in v1.
//
// Ownership, stated plainly: the Rex server belongs to the box —
// the person installed it and the person's session runs it. This
// service NEVER starts the server, never stops it, and owns no
// lifecycle verbs. server.stop is not merely unwired here; it is
// not a verb anywhere in this plugin.
//
// Polling discipline: the probe here is NEVER active. There is no
// background heartbeat in this plugin (the fleet's SPOC incident
// is the standing lesson). The panel polls while it is open; the
// bar widget reads on load and on right-click; this service reads
// only when refresh() is called on it.
Item {
  id: root
  visible: false

  property var settings: ({})

  readonly property int refreshIntervalSec: {
    var v = settings && settings.refreshIntervalSec !== undefined
      ? Number(settings.refreshIntervalSec) : 30
    return isNaN(v) || v <= 0 ? 30 : v
  }

  // Mirrors of the probe, for surfaces that bind to the service.
  readonly property string state: probe.state
  readonly property var status: probe.status
  readonly property bool alert: probe.alert

  function refresh() {
    probe.refresh()
  }

  Probe {
    id: probe
    // Inert by construction: active stays false, so the probe's
    // timer never runs from the service.
    active: false
    intervalSec: root.refreshIntervalSec
  }
}
