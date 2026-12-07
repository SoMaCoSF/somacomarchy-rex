// Ghost Catalog: SOM-DOC-11115 | somacomarchy.rex | SoMaCoSF
import QtQuick
import Quickshell
import qs.Commons
import qs.Ui

// Bar widget for somacomarchy.rex (BarWidget base from qs.Ui).
//
// One line of Rex state in the bar: how many sessions the server
// holds, and — in gold, the color reserved for live / active /
// needs-you — when a program somewhere in a terminal is BLOCKED
// waiting for the person. The bar never claims a state it has not
// read: before the first probe lands it shows "rex …", and a
// server that is down or a rex that is missing shows "rex ✕"
// rather than a stale session count.
//
// Click discipline: left click toggles the panel (the standard
// second door), right click re-reads. There is NO timer here —
// the bar reads once when it loads and once per right-click; the
// panel, while open, is what polls. A background heartbeat in a
// bar widget is exactly the failure the fleet already paid for
// once (the SPOC incident), so this widget does not have one.
BarWidget {
  id: root
  moduleName: "somacomarchy.rex"

  property int refreshIntervalSec: 30

  Component.onCompleted: {
    if (root.setting) {
      var v = root.setting("refreshIntervalSec", 30)
      if (v !== undefined && v !== null && Number(v) > 0) {
        root.refreshIntervalSec = Number(v)
      }
    }
    probe.refresh()
  }

  Probe {
    id: probe
    active: false
    intervalSec: root.refreshIntervalSec
  }

  readonly property string label: {
    if (probe.state === "missing" || probe.state === "down") return "rex ✕"
    if (probe.state !== "up" || !probe.status) return "rex …"
    var bits = ["rex", "·", String(probe.sessionCount),
                probe.sessionCount === 1 ? "session" : "sessions"]
    if (probe.blockedCount > 0)
      bits.push("·", String(probe.blockedCount), "blocked")
    return bits.join(" ")
  }

  Row {
    spacing: 6

    Rectangle {
      // Gold dot only in the alert state: a program blocked
      // waiting for the person. Otherwise the dot is the dim
      // foreground — present as a marker, claiming nothing.
      width: 8
      height: 8
      radius: 4
      anchors.verticalCenter: parent.verticalCenter
      color: probe.alert ? Color.accent
        : Qt.darker(Color.foreground, 1.7)
    }

    Text {
      text: root.label
      color: Color.foreground
      font.pixelSize: Style.font.body
      anchors.verticalCenter: parent.verticalCenter
    }
  }

  MouseArea {
    anchors.fill: parent
    acceptedButtons: Qt.LeftButton | Qt.RightButton
    onClicked: function (mouse) {
      if (mouse.button === Qt.RightButton) probe.refresh()
      else Quickshell.execDetached(["omarchy-shell", "shell", "toggle",
                                    "somacomarchy.rex", "{}"])
    }
  }
}
