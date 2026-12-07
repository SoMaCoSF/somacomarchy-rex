// Ghost Catalog: SOM-DOC-11115 | somacomarchy.rex | SoMaCoSF
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.Commons

// somacomarchy.rex CONTAINER content (panel standard Part 5,
// SOM-DOC-11056): the plugin's content with no window, no header,
// no tab chrome — for a container host (a Sporocarp-style surface
// or a seat the shell provides) that supplies its own frame.
//
// It renders the probe's state gloss-first: what the Rex server
// is doing, in one screen. The full interactive seats (Sessions,
// Terminal, the destructive verbs) live in Panel.qml; this
// surface is read-only, and its text is selectable so a reading
// can be carried out of it (the CT7 pattern).
//
// The probe is active only while this content is visible, so a
// container that hides it pays nothing for it — and a load gate,
// where it is never visible, runs nothing at all.
Item {
  id: root

  property var settings: ({})

  // The container host, when it provides one (SOM-DOC-11056).
  property var containerContext: null

  implicitWidth: 460
  implicitHeight: 340

  Probe {
    id: probe
    active: root.visible
    intervalSec: 5
  }

  ColumnLayout {
    anchors.fill: parent
    spacing: Style.space(8)

    Text {
      Layout.fillWidth: true
      text: "Rex — the multiplexer for all work"
      color: Color.foreground
      font.pixelSize: Style.font.title
      font.bold: true
    }

    TextEdit {
      Layout.fillWidth: true
      text: probe.state === "missing"
        ? "Rex is not installed on this machine."
        : probe.state === "down"
          ? "The Rex server is not answering. This surface never starts or stops it."
          : probe.state !== "up"
            ? "Reading the Rex server…"
            : "rex " + (probe.version ? String(probe.version.rex_version || "?") : "?")
              + " · api revision "
              + (probe.version ? String(probe.version.api_revision || "?") : "?")
              + " · " + probe.sessionCount
              + (probe.sessionCount === 1 ? " session" : " sessions")
              + " · " + (probe.counts ? String(probe.counts.windows || 0) : "0")
              + " windows · " + (probe.counts ? String(probe.counts.blocks || 0) : "0")
              + " blocks"
              + (probe.blockedCount > 0
                  ? " · " + probe.blockedCount + " blocked waiting for you"
                  : "")
              + (probe.workingCount > 0
                  ? " · " + probe.workingCount + " working"
                  : "")
      readOnly: true
      selectByMouse: true
      color: Color.foreground
      font.pixelSize: Style.font.body
      wrapMode: TextEdit.Wrap
    }

    TextEdit {
      Layout.fillWidth: true
      Layout.fillHeight: true
      text: {
        if (probe.state !== "up") return ""
        var lines = []
        for (var i = 0; i < probe.board.length; i++) {
          var e = probe.board[i]
          lines.push(String(e.state || "none") + " — "
            + String(e.session_label || "?") + " / "
            + String(e.block_label || "?")
            + (e.state === "none" ? " — no status reported"
               : (e.msg ? " — " + String(e.msg)
                  : (e.title ? " — " + String(e.title) : ""))))
        }
        return lines.join("\n")
      }
      readOnly: true
      selectByMouse: true
      color: Qt.darker(Color.foreground, 1.3)
      font.pixelSize: Style.font.bodySmall
      wrapMode: TextEdit.Wrap
    }
  }
}
