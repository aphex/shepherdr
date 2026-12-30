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

  // Letters only ever type, so shortcuts need Alt.
  // What the text field is for: "" (search, while that's open), "add", "rename", "preset" or "renamePreset".
  property string editing: ""
  property var editTarget: null
  property string typed: ""
  property bool searching: false
  property string query: ""
  readonly property string search: query.trim()
  property string cursorKey: ""
  // The row and the thing that needs a second press before it happens.
  property string armedKey: ""
  property string armedFor: ""
  property int armedBusy: 0
  readonly property Item ui: panel.loadedContent
  // Which tab is up. It opens on the machines every time.
  property bool presets: false

  readonly property var items: {
    if (!service || !opened || !service.listed || service.listing.error) return []
    if (editing === "add") return Model.suggestions(service.listing, service.machines, typed)
    if (presets) return Model.buildPresets(service.machines, config).filter(function(item) {
      return !search || Model.matches(search, [item.name || strings.t("preset.everything")])
    })
    return Model.searchItems(Model.buildItems(service.machines, service.listing, service.probes.local || null, search ? {} : service.folded, service.newest), search)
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
  readonly property var current: shownItems.find(function(item) { return item.key === root.cursorKey }) ?? null

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  property bool counted: false
  function count(open) {
    if (!service || counted === open) return
    counted = open
    if (open) service.panelOpened()
    else service.panelClosed()
  }
  // The best match is picked as you type, so Enter acts on it.
  function setQuery(text) {
    disarm()
    query = text
    var found = search ? items.find(function(item) { return item.type !== "local" }) : null
    cursorKey = found ? found.key : ""
    if (ui) ui.flick.contentY = 0
  }

  // From the icon, Alt+F, or just starting to type.
  function openSearch(text) {
    if (!ui || !service || !service.listed) return
    if (editing) endEdit()
    searching = true
    ui.field.text = text
    setQuery(text)
    takeFocus()
  }

  function closeSearch() {
    searching = false
    setQuery("")
    if (ui && !editing) ui.field.text = ""
    takeFocus()
  }

  function takeFocus() { if (ui) (searching || editing ? ui.field : ui).forceActiveFocus() }

  function showTab(toPresets) {
    if (editing) endEdit()
    closeSearch()
    if (presets === toPresets) return
    cursorKey = ""
    disarm()
    presets = toPresets
    if (ui) ui.flick.contentY = 0
  }

  onOpenedChanged: {
    count(opened)
    presets = false
    query = ""
    searching = false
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
    index += dy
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

  // Right unfolds a machine, left folds it or goes up to it from a user.
  function sideways(dx) {
    var item = current
    if (!item) return
    if (item.type === "header") { if (item.folded === (dx > 0)) fold(item) }
    else if (dx < 0 && item.nested) {
      setCursor(item.parent)
      if (ui) ui.reveal(shownItems.findIndex(function(i) { return i.key === item.parent }))
    }
  }
  function fold(item) { service.setFolded(item.host, !item.folded) }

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
    if (ui) ui.field.text = query
    takeFocus()
  }

  function commitEdit(text) {
    var value = text.trim()
    if (editing === "add") { addMachine(current ? current.name : value); return }
    if (value) {
      if (editing === "rename" && value !== editTarget.label) service.rename(editTarget, value)
      else if (editing === "preset") {
        service.setConfig(Model.savePreset(config, value, service.machines))
        showTab(true)
        return
      }
      else if (editing === "renamePreset") service.setConfig(Model.renamePreset(config, editTarget.name, value))
    }
    endEdit()
  }

  // Everything but typing. True when it was one of these.
  function handleKey(event) {
    var key = Util.readingKey(event), mods = event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)
    if (mods === Qt.AltModifier) {
      if (editing && event.key !== Qt.Key_A) return true
      if (event.key >= Qt.Key_0 && event.key <= Qt.Key_9) shortcut(String(event.key - Qt.Key_0))
      else if (event.key >= Qt.Key_A && event.key <= Qt.Key_Z) shortcut(String.fromCharCode(event.key).toLowerCase())
      return true
    }
    if (mods === Qt.ControlModifier && (event.key === Qt.Key_J || event.key === Qt.Key_K)) key = event.key === Qt.Key_J ? Qt.Key_Down : Qt.Key_Up
    else if (mods) return false
    if (key === Qt.Key_Escape) {
      if (armedKey) disarm()
      else if (editing) endEdit()
      else if (searching) closeSearch()
      else close()
    }
    else if (key === Qt.Key_Tab || key === Qt.Key_Backtab) switchPanel(key === Qt.Key_Backtab || (event.modifiers & Qt.ShiftModifier) ? -1 : 1)
    else if (key === Qt.Key_Return || key === Qt.Key_Enter) { if (editing) commitEdit(ui.field.text); else activate(current) }
    else if (key === Qt.Key_Down || key === Qt.Key_Up) { if (!editing || editing === "add") move(key === Qt.Key_Down ? 1 : -1) }
    else if (editing || query) return false
    // With nothing typed there's no text for these to act on.
    else if (key === Qt.Key_Left || key === Qt.Key_Right) sideways(key === Qt.Key_Right ? 1 : -1)
    else if (key === Qt.Key_Delete) { if (current) remove(current) }
    else return false
    return true
  }

  function shortcut(text) {
    if (!service || !service.listed) return
    if (text === "f") { if (searching) closeSearch(); else openSearch("") }
    else if (text === "a") { if (editing === "add") endEdit(); else beginEdit("add") }
    else if (text === "t") showTab(!presets)
    else if (text === "s") { if (service.machines.length) beginEdit("preset") }
    else if (text === "r") { service.refresh(); service.probe() }
    else if (presets && /^[0-9]$/.test(text)) {
      pickPreset(Number(text))
    }
    else if (!current) return
    else if (text === "o") only(current)
    else if (text === "p") laptop(current)
    else if (text === "u") update(current)
    else if (text === "n") rename(current)
    else if (text === "x") remove(current)
  }
  function pickPreset(number) {
    var preset = shownItems.find(function(item) { return item.type === "preset" && item.number === number })
    if (preset) { setCursorTo(preset); activate(preset) }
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

    content: Item {
      id: content
      property alias flick: scroller
      property alias field: field
      anchors.fill: parent
      focus: true
      Keys.onPressed: function(event) {
        if (root.handleKey(event)) event.accepted = true
        else if (!(event.modifiers & (Qt.ControlModifier | Qt.MetaModifier)) && /^[^\s\x00-\x1f\x7f]$/.test(event.text)) {
          root.openSearch(event.text)
          event.accepted = true
        }
      }
      implicitHeight: heading.height + scroller.contentHeight + footer.height + Style.space(20)

      function reveal(index) {
        var item = repeater.itemAt(index)
        if (!item) return
        if (item.y < scroller.contentY) scroller.contentY = index === 0 ? 0 : item.y
        else if (item.y + item.height > scroller.contentY + scroller.height) scroller.contentY = item.y + item.height - scroller.height
      }

      Column {
        id: heading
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
              iconText: "󰍉"
              tooltipText: strings.t("action.search")
              foreground: root.searching ? Commons.Color.accent : root.foreground
              fontFamily: root.fontFamily
              onClicked: root.shortcut("f")
            }
            PanelActionButton {
              iconText: "󰠘"
              tooltipText: strings.t("action.save")
              foreground: root.foreground
              fontFamily: root.fontFamily
              onClicked: root.shortcut("s")
            }
            PanelActionButton {
              iconText: "󰐕"
              tooltipText: strings.t("action.add")
              foreground: root.foreground
              fontFamily: root.fontFamily
              onClicked: root.shortcut("a")
            }
          }
        }

        Row {
          spacing: Style.space(6)

          Tab { text: strings.t("tab.machines"); selected: !root.presets; onClicked: root.showTab(false) }
          Tab { text: strings.t("tab.presets"); selected: root.presets; onClicked: root.showTab(true) }
        }

        TextField {
          id: field
          visible: root.searching || root.editing !== ""
          width: parent.width
          maximumLength: root.editing === "add" ? 200 : 60
          activeFocusOnTab: false
          foreground: root.foreground
          font.family: root.fontFamily
          placeholderText: !root.editing ? strings.t(root.presets ? "search.presets" : "search.machines")
            : root.editing === "add" ? strings.t("edit.add")
            : (root.editing === "preset" ? strings.t("edit.preset")
              : (root.editTarget ? strings.t("edit.rename").arg(root.editTarget.label || root.editTarget.name || "") : ""))
          onTextEdited: {
            if (!root.editing) { root.setQuery(text); return }
            root.typed = text
            root.cursorKey = ""
          }
          Keys.priority: Keys.BeforeItem
          Keys.onPressed: function(event) { if (root.handleKey(event)) event.accepted = true }
        }
      }

      Flickable {
        id: scroller
        anchors.top: heading.bottom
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
          width: scroller.width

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
              if (root.search) return root.shownItems.length ? "" : strings.t("noMatches")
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
          if (!item) return strings.t(root.presets ? "hint.presets" : "hint.local")
          if (item.type === "local") return strings.t("hint.local")
          if (item.type === "preset") return strings.t(item.name ? "hint.savedPreset" : "hint.preset")
          return strings.t("hint." + item.type)
        }
      }
    }
  }

  component Tab: Button {
    foreground: root.foreground
    fontFamily: root.fontFamily
    fontSize: Style.font.bodySmall
    verticalPadding: Style.space(4)
  }

  component Label: Text {
    textFormat: Text.PlainText
    color: root.foreground
    font.family: root.fontFamily
    font.pixelSize: Style.font.body
    elide: Text.ElideRight
  }
}
