import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// One line of the panel: a machine's header, one of its users, a preset, or
// a suggestion while adding.
CursorSurface {
  id: root

  required property var item
  required property var panel

  readonly property string kind: item.type
  readonly property var machine: kind === "machine" ? item.machine : null
  readonly property var probe: kind === "local" ? item.probe : (machine ? machine.probe : null)
  readonly property var strings: panel.strings
  readonly property bool armed: panel.armedKey === item.key
  readonly property bool selectable: kind !== "section"
  readonly property bool on: kind === "header" ? item.on : (machine ? machine.enabled : kind === "local")
  readonly property bool unreachable: machine !== null && on && (machine.online === false || (probe !== null && !probe.ok))

  function number(value) { return Commons.I18n.formatNumber(value) }

  function agentText(probe) {
    var agents = probe.agents || {}, parts = []
    if (agents.blocked) parts.push(strings.tn("agents.blocked", agents.blocked).arg(number(agents.blocked)))
    if (agents.working) parts.push(strings.tn("agents.working", agents.working).arg(number(agents.working)))
    var quiet = (agents.idle || 0) + (agents.done || 0) + (agents.unknown || 0)
    if (!parts.length) parts.push(quiet ? strings.tn("agents.quiet", quiet).arg(number(quiet)) : strings.t("agents.none"))
    return parts.join("  ·  ")
  }

  hasCursor: selectable && panel.cursorKey === item.key
  foreground: panel.foreground
  implicitHeight: Math.max(Style.space(22), name.implicitHeight) + (kind === "header" || kind === "section" ? Style.space(12) : Style.space(8))

  MouseArea {
    anchors.fill: parent
    enabled: root.selectable
    hoverEnabled: true
    cursorShape: root.kind === "local" ? Qt.ArrowCursor : Qt.PointingHandCursor
    onPositionChanged: root.panel.setCursor(root.item.key)
    onClicked: { root.panel.setCursor(root.item.key); root.panel.activate(root.item) }
  }

  Item {
    anchors.fill: parent
    anchors.leftMargin: Style.space(8) + (root.item.nested ? Style.space(16) : 0)
    anchors.rightMargin: Style.space(8)

    // Filled when connected, hollow when paused.
    Rectangle {
      id: dot
      visible: root.kind === "machine" || root.kind === "local" || root.kind === "suggest"
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      width: Style.space(8)
      height: width
      radius: width / 2
      readonly property color tint: {
        if (root.kind === "suggest") return root.item.online ? Commons.Color.accent : root.panel.faint
        if (!root.on) return root.panel.faint
        return root.unreachable ? Commons.Color.warning : Commons.Color.accent
      }
      color: root.on || (root.kind === "suggest" && root.item.online) ? tint : "transparent"
      border.width: 1
      border.color: tint
    }

    Label {
      id: name
      anchors.left: dot.visible ? dot.right : parent.left
      anchors.leftMargin: dot.visible ? Style.space(8) : 0
      anchors.verticalCenter: parent.verticalCenter
      width: Math.min(implicitWidth, trailing.x - x - Style.space(8))
      text: root.kind === "header" ? root.item.title
        : (root.kind === "section" ? root.strings.t("section.presets")
          : (root.kind === "preset" && !root.item.name ? root.strings.t("preset.everything") : root.item.name))
      color: root.kind === "section" || (root.machine && !root.on) ? root.panel.dim : root.foreground
      font.bold: root.kind === "header" || root.kind === "section"
    }

    Label {
      anchors.left: name.right
      anchors.leftMargin: Style.space(8)
      anchors.right: trailing.left
      anchors.rightMargin: Style.space(8)
      anchors.baseline: name.baseline
      visible: width > Style.space(20)
      font.pixelSize: Style.font.bodySmall
      color: {
        if (root.armed) return Commons.Color.urgent
        if (root.unreachable) return Commons.Color.warning
        return root.probe && root.probe.agents && root.probe.agents.blocked ? Commons.Color.accent : root.panel.faint
      }
      text: {
        if (root.armed) return root.panel.armedBusy
          ? root.strings.tn("confirm.busy", root.panel.armedBusy).arg(root.number(root.panel.armedBusy))
          : root.strings.t("confirm." + root.panel.armedFor)
        if (root.kind === "preset") return root.strings.tn("preset.count", root.item.count).arg(root.number(root.item.count))
        if (root.kind === "suggest") return root.item.online === null ? "" : root.strings.t(root.item.online ? "suggest.online" : "suggest.offline")
        if (root.kind === "local") return root.strings.t("local") + (root.probe && root.probe.ok ? "  ·  " + root.agentText(root.probe) : "")
        if (!root.machine) return ""
        if (root.machine.pending) return root.strings.t(root.on ? "status.waking" : "status.pausing")
        if (!root.on) return root.strings.t(root.machine.mark === "away" ? "status.away" : "status.paused")
        if (root.machine.online === false) return root.strings.t("status.offline")
        if (!root.probe) return root.strings.t("status.checking")
        return root.probe.ok ? root.agentText(root.probe) : root.strings.t("status.unreachable")
      }
    }

    Row {
      id: trailing
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(6)

      Row {
        visible: root.hasCursor && !root.armed && (root.kind === "machine" || root.kind === "header" || (root.kind === "preset" && root.item.name !== ""))
        anchors.verticalCenter: parent.verticalCenter

        Action {
          shown: root.kind !== "preset"
          iconText: "󰓾"; tooltipText: root.strings.t("action.only")
          onClicked: root.panel.only(root.item)
        }
        Action {
          shown: root.machine !== null && (root.machine.laptop || root.machine.online !== null) && root.machine.host !== ""
          iconText: root.machine && root.machine.laptop ? "󰛧" : "󰌢"
          tooltipText: root.strings.t(root.machine && root.machine.laptop ? "action.notLaptop" : "action.laptop")
          onClicked: root.panel.laptop(root.item)
        }
        Action {
          shown: root.kind !== "header"
          iconText: "󰏫"; tooltipText: root.strings.t("action.rename")
          onClicked: root.panel.rename(root.item)
        }
        Action {
          shown: root.kind !== "header"
          iconText: "󰩺"; tooltipText: root.strings.t("action.remove")
          hoverColor: Commons.Color.urgent
          onClicked: root.panel.remove(root.item)
        }
      }

      Label {
        visible: root.machine !== null && root.machine.laptop && !root.hasCursor
        anchors.verticalCenter: parent.verticalCenter
        text: "󰌢"
        color: root.panel.faint
      }

      // Its herdr version, and an update when another machine has a newer one.
      Label {
        visible: !!root.probe && root.probe.ok
        anchors.verticalCenter: parent.verticalCenter
        text: root.probe ? root.probe.version : ""
        font.pixelSize: Style.font.caption
        color: root.item.behind ? Commons.Color.warning : root.panel.faint
      }
      PanelActionButton {
        visible: root.item.behind === true
        anchors.verticalCenter: parent.verticalCenter
        iconText: "󰁠"
        tooltipText: root.strings.t("action.update")
        foreground: Commons.Color.warning
        fontFamily: root.panel.fontFamily
        fontSize: Style.font.body
        onClicked: root.panel.update(root.item)
      }

      Label {
        visible: root.kind === "preset" && root.item.active
        anchors.verticalCenter: parent.verticalCenter
        text: root.strings.t("preset.active")
        font.pixelSize: Style.font.caption
        color: Commons.Color.accent
      }
      Label {
        visible: root.kind === "preset" && root.item.number > 0 && root.item.number < 10
        anchors.verticalCenter: parent.verticalCenter
        text: visible ? root.number(root.item.number) : ""
        font.pixelSize: Style.font.caption
        color: root.panel.faint
      }

      ToggleSwitch {
        visible: root.kind === "machine" || root.kind === "header"
        anchors.verticalCenter: parent.verticalCenter
        trackHeight: Style.space(16)
        checked: root.on
        interactive: false
        foreground: root.foreground
      }
    }
  }

  component Label: Text {
    textFormat: Text.PlainText
    color: root.foreground
    font.family: root.panel.fontFamily
    font.pixelSize: Style.font.body
    elide: Text.ElideRight
  }

  component Action: PanelActionButton {
    property bool shown: true
    visible: shown
    foreground: root.foreground
    fontFamily: root.panel.fontFamily
    fontSize: Style.font.body
  }
}
