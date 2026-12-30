import QtQuick
import QtQuick.Controls
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

Panel {
  id: root
  moduleName: "aphex.shepherdr"
  ipcTarget: "aphex.shepherdr"

  readonly property var strings: catalog
  readonly property var service: bar?.shell?.serviceFor("aphex.shepherdr") ?? null
  readonly property var config: service ? service.config : Model.defaultConfig()

  readonly property color foreground: Commons.Color.popups.text
  readonly property color dim: Util.alpha(foreground, 0.6)
  readonly property color faint: Util.alpha(foreground, 0.4)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  // What the text field is for: "", "add", "rename", "preset" or "renamePreset".
  property string editing: ""
  property var editTarget: null
  property string typed: ""
  property string cursorKey: ""
  // The row and the thing that needs a second press before it happens.
  property string armedKey: ""
  property string armedFor: ""
  property int armedBusy: 0
  readonly property Item ui: panel.loadedContent

  readonly property var items: {
    if (!service || !opened || !service.listed || service.listing.error) return []
    if (editing === "add") return Model.suggestions(service.listing, service.machines, typed)
    return Model.buildItems(service.machines, service.listing, service.probes.local || null, config, service.newest)
  }
  // Rows only redraw when something on them changed, so a refresh doesn't
  // blink the panel or drop a tooltip.
  property var shownItems: []
  property string shownSignature: ""
  onItemsChanged: {
    if (!opened) return
    var signature = JSON.stringify(items)
    if (signature === shownSignature) return
    shownSignature = signature
    shownItems = items
    if (cursorKey && !items.some(function(item) { return item.key === cursorKey })) cursorKey = ""
  }
  readonly property var current: {
    for (var i = 0; i < shownItems.length; i++) if (shownItems[i].key === cursorKey) return shownItems[i]
    return null
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  property bool counted: false
  function count(open) {
    if (!service || counted === open) return
    counted = open
    if (open) service.panelOpened()
    else service.panelClosed()
  }
  onOpenedChanged: {
    count(opened)
    cursorKey = ""
    disarm()
    endEdit()
    if (opened && ui) ui.flick.contentY = 0
  }
  onServiceChanged: { counted = false; count(opened) }
  Component.onDestruction: count(false)

  // ------------------------------------------------------------- the cursor

  function move(dy) {
    var index = shownItems.findIndex(function(item) { return item.key === root.cursorKey })
    if (index === -1 && dy < 0) index = shownItems.length
    do index += dy; while (shownItems[index] && shownItems[index].type === "section")
    if (!shownItems[index]) return
    setCursor(shownItems[index].key)
    if (ui) ui.reveal(index)
  }

  function setCursor(key) {
    if (cursorKey === key) return
    cursorKey = key
    disarm()
  }

  function disarm() { armedKey = ""; armedFor = ""; armedBusy = 0 }
  // True once it has been asked for twice.
  function confirmed(item, what, busy) {
    if (armedKey === item.key && armedFor === what) { disarm(); return true }
    armedKey = item.key
    armedFor = what
    armedBusy = busy || 0
    disarmTimer.restart()
    return false
  }

  // --------------------------------------------------------------- actions

  function membersOf(item) { return item.type === "header" ? item.members : (item.type === "machine" ? [item.machine] : []) }

  // Pausing hides an agent that's working or waiting, so that takes a second press.
  function carryOut(item, what, plan) {
    var busy = plan.off.reduce(function(sum, m) { return sum + Model.busy(m) }, 0)
    if (busy && !confirmed(item, what, busy)) return
    disarm()
    service.apply(plan)
  }

  function activate(item) {
    if (!item) return
    if (item.type === "suggest") addMachine(item.name)
    else if (item.type === "preset") carryOut(item, "switch", Model.planExactly(service.machines, item.keys))
    else if (item.type === "header") carryOut(item, "toggle", Model.planToggle(item.members, !item.on))
    else if (item.type === "machine") carryOut(item, "toggle", Model.planToggle([item.machine], !item.machine.enabled))
  }

  function only(item) {
    if (item.type === "preset") return
    carryOut(item, "only", Model.planExactly(service.machines, membersOf(item).map(function(m) { return m.key })))
  }

  function laptop(item) {
    if (item.type !== "machine") return
    if (!item.machine.laptop && item.machine.online === null) { service.say("noTailscale"); return }
    service.setConfig(Model.toggleLaptop(config, item.machine.key))
  }

  function update(item) {
    if (item.type !== "machine" && item.type !== "local") return
    var probe = item.type === "local" ? item.probe : item.machine.probe
    if (!probe || !probe.version) { service.say("noVersion"); return }
    if (!item.behind) { service.say("current"); return }
    if (item.type === "local") service.update("local", "default")
    else service.update(item.machine.target, item.machine.session)
    close()
  }

  function remove(item) {
    if (item.type === "machine" && confirmed(item, "remove")) service.remove(item.machine)
    else if (item.type === "preset" && item.name && confirmed(item, "removePreset")) service.setConfig(Model.removePreset(config, item.name))
  }

  function rename(item) {
    if (item.type === "machine") beginEdit("rename", item.machine, item.machine.label)
    else if (item.type === "preset" && item.name) beginEdit("renamePreset", item, item.name)
  }

  function addMachine(target) {
    var value = target.trim()
    if (!Model.validTarget(value)) { service.say("target"); return }
    service.add(value)
    close()
  }

  function beginEdit(mode, target, value) {
    if (!ui || !service || !service.listed) return
    disarm()
    editTarget = target || null
    typed = value || ""
    editing = mode
    ui.field.text = typed
    ui.field.forceActiveFocus()
    ui.field.selectAll()
  }

  function endEdit() {
    editing = ""
    editTarget = null
    typed = ""
    if (ui) ui.forceActiveFocus()
  }

  function commitEdit(text) {
    var value = text.trim()
    if (editing === "add") { addMachine(value); return }
    if (value) {
      if (editing === "rename" && value !== editTarget.label) service.rename(editTarget, value)
      else if (editing === "preset") service.setConfig(Model.savePreset(config, value, service.machines))
      else if (editing === "renamePreset") service.setConfig(Model.renamePreset(config, editTarget.name, value))
    }
    endEdit()
  }

  function key(text) {
    if (!service || !service.listed) return
    if (text === "a") beginEdit("add")
    else if (text === "s") { if (service.machines.length) beginEdit("preset") }
    else if (text === "r") { service.refresh(); service.probe() }
    else if (/^[0-9]$/.test(text)) {
      var preset = shownItems.find(function(item) { return item.type === "preset" && item.number === Number(text) })
      if (preset) { setCursorTo(preset); activate(preset) }
    }
    else if (!current) return
    else if (text === "o") only(current)
    else if (text === "p") laptop(current)
    else if (text === "u") update(current)
    else if (text === "n") rename(current)
  }
  // Keeps what's armed, so pressing a preset's number twice confirms it.
  function setCursorTo(item) { if (cursorKey !== item.key) setCursor(item.key) }

  Commons.Translations { id: catalog; directory: Qt.resolvedUrl("i18n") }
  Timer { id: disarmTimer; interval: 3000; onTriggered: root.disarm() }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰳆"
    tooltipText: root.service && root.service.listed
      ? strings.tn("bar.summary", root.service.connected).arg(Commons.I18n.formatNumber(root.service.connected))
      : strings.t("title")
    onPressed: root.toggle()
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(460))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(680))

    content: PanelKeyCatcher {
      id: catcher
      property alias flick: flick
      property alias field: field
      anchors.fill: parent
      blocked: field.activeFocus
      implicitHeight: top.height + flick.contentHeight + footer.height + Style.space(20)

      function reveal(index) {
        var item = repeater.itemAt(index)
        if (!item) return
        if (item.y < flick.contentY) flick.contentY = index === 0 ? 0 : item.y
        else if (item.y + item.height > flick.contentY + flick.height) flick.contentY = item.y + item.height - flick.height
      }

      onMoveRequested: function(dx, dy) { if (dy) root.move(dy) }
      onActivateRequested: root.activate(root.current)
      onDeleteRequested: if (root.current) root.remove(root.current)
      onCloseRequested: {
        if (root.armedKey) root.disarm()
        else if (root.editing) root.endEdit()
        else root.close()
      }
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(text, modifiers) { if (!(modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) root.key(text) }

      Column {
        id: top
        width: parent.width
        spacing: Style.space(10)

        Item {
          width: parent.width
          height: Math.max(title.implicitHeight, buttons.height)

          Label {
            id: title
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            text: strings.t("title")
            font.pixelSize: Style.font.title
            font.bold: true
          }
          Label {
            anchors.baseline: title.baseline
            anchors.left: title.right
            anchors.leftMargin: Style.space(10)
            anchors.right: buttons.left
            text: root.service && root.service.listed && !root.service.listing.error ? button.tooltipText : ""
            color: root.dim
            font.pixelSize: Style.font.bodySmall
          }
          Row {
            id: buttons
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            PanelActionButton {
              iconText: "󰠘"
              tooltipText: strings.t("action.save")
              foreground: root.foreground
              fontFamily: root.fontFamily
              onClicked: root.key("s")
            }
            PanelActionButton {
              iconText: "󰐕"
              tooltipText: strings.t("action.add")
              foreground: root.foreground
              fontFamily: root.fontFamily
              onClicked: root.editing === "add" ? root.endEdit() : root.key("a")
            }
          }
        }

        TextField {
          id: field
          visible: root.editing !== ""
          width: parent.width
          maximumLength: root.editing === "add" ? 200 : 60
          foreground: root.foreground
          font.family: root.fontFamily
          placeholderText: root.editing === "add" ? strings.t("edit.add")
            : (root.editing === "preset" ? strings.t("edit.preset")
              : (root.editTarget ? strings.t("edit.rename").arg(root.editTarget.label || root.editTarget.name || "") : ""))
          onTextEdited: root.typed = text
          Keys.priority: Keys.BeforeItem
          Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape) root.endEdit()
            else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) root.commitEdit(text)
            else if (root.editing === "add" && (event.key === Qt.Key_Down || event.key === Qt.Key_Up)) {
              catcher.forceActiveFocus()
              root.move(event.key === Qt.Key_Down ? 1 : -1)
            }
            else return
            event.accepted = true
          }
        }
      }

      Flickable {
        id: flick
        anchors.top: top.bottom
        anchors.topMargin: Style.space(10)
        anchors.bottom: footer.top
        anchors.bottomMargin: Style.space(10)
        width: parent.width
        contentWidth: width
        contentHeight: list.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Column {
          id: list
          width: flick.width

          Repeater {
            id: repeater
            model: root.shownItems
            delegate: MachineRow {
              required property var modelData
              width: list.width
              item: modelData
              panel: root
            }
          }

          Label {
            visible: text !== ""
            width: parent.width
            topPadding: Style.space(8)
            bottomPadding: Style.space(8)
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            color: root.dim
            text: {
              if (!root.service) return strings.t("noService")
              if (!root.service.listed) return strings.t("loading")
              if (root.service.listing.error) return strings.t(root.service.listing.error)
              if (root.editing === "add") return root.shownItems.length ? "" : strings.t("noSuggestions")
              return root.service.machines.length ? "" : strings.t("empty")
            }
          }
        }
      }

      Label {
        id: footer
        anchors.bottom: parent.bottom
        width: parent.width
        font.pixelSize: Style.font.caption
        horizontalAlignment: Text.AlignHCenter
        readonly property string notice: root.service ? root.service.notice : ""
        color: notice && notice !== "current" ? Commons.Color.urgent : root.faint
        text: {
          if (notice) return strings.t("notice." + notice)
          if (root.editing) return strings.t(root.editing === "add" ? "hint.add" : "hint.edit")
          if (root.armedBusy) return strings.t("hint.busy")
          var item = root.current
          if (!item || item.type === "local") return strings.t("hint.local")
          if (item.type === "preset") return strings.t(item.name ? "hint.savedPreset" : "hint.preset")
          return strings.t("hint." + item.type)
        }
      }
    }
  }

  component Label: Text {
    textFormat: Text.PlainText
    color: root.foreground
    font.family: root.fontFamily
    font.pixelSize: Style.font.body
    elide: Text.ElideRight
  }
}
