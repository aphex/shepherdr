import QtQuick
import Quickshell
import Quickshell.Io
import "Model.js" as Model

// One per shell, whatever the number of monitors. With the panel closed it
// does nothing at all, unless a machine is marked as a laptop: then it asks
// this machine's own Tailscale who's online, every 30 seconds.
Item {
  id: root

  property var shell: null
  property var manifest: null

  readonly property string home: Quickshell.env("HOME")
  readonly property string configDir: (Quickshell.env("XDG_CONFIG_HOME") || home + "/.config") + "/shepherdr"
  readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || home + "/.local/state") + "/shepherdr"
  readonly property string helper: decodeURIComponent(String(Qt.resolvedUrl("bin/shepherdr")).replace(/^file:\/\//, ""))

  property var config: Model.defaultConfig()
  // The file is there but doesn't parse. Nothing is saved over it until it does.
  property bool configBroken: false
  property var marks: ({})
  // host -> true for machines folded in the panel; "" is this one.
  property var folded: ({})
  property var listing: ({ machines: [], error: "", me: "", hostname: "", users: [], tailscale: null })
  property string listText: ""
  property bool listed: false
  property var probes: ({})
  // machine key -> what it's being switched to, until herdr's list says so.
  property var pending: ({})
  property var strikes: ({})
  property string notice: ""
  property int openPanels: 0
  property bool ready: false

  readonly property var machines: Model.buildMachines(listing, probes, marks, config, pending)
  readonly property string newest: Model.newestVersion(probes)
  readonly property int connected: machines.filter(function(m) { return m.enabled && m.online !== false }).length
  readonly property bool hasLaptops: Object.keys(config.laptops).length > 0

  function say(code) { notice = code; noticeTimer.restart() }

  function panelOpened() { openPanels++; refresh(); probe() }
  function panelClosed() { openPanels = Math.max(0, openPanels - 1) }

  // --------------------------------------------------------------- looking

  // A list read while a change was being made may be from before it.
  property int changes: 0
  property int listedAt: 0
  function refresh() {
    if (!ready || listProcess.running) return
    listedAt = changes
    listProcess.running = true
  }

  function applyList(text) {
    if (changeProcess.running || queue.length) return
    if (listedAt !== changes) { again.restart(); return }
    var result
    try { result = JSON.parse(text) } catch (e) { return }
    if (!result || !Array.isArray(result.machines)) return
    if (text !== listText) {
      listText = text
      listing = result
    }
    if (Object.keys(pending).length) pending = {}
    var first = !listed
    listed = true
    if (first && openPanels > 0) probe()
    if (result.error || configBroken) return
    strikes = Model.countStrikes(machines, strikes)
    apply(Model.planLaptops(machines, strikes))
  }

  // Asks each machine that's on, and not known to be offline, for its version and agents.
  function probe() {
    if (!listed || openPanels === 0 || probeProcess.running) return
    probeProcess.command = [helper, "probe", "local"].concat(machines.filter(function(m) {
      return m.enabled && !m.pending && m.online !== false
    }).map(function(m) { return m.id }))
    probeProcess.running = true
  }

  function setProbe(line) {
    var result
    try { result = JSON.parse(line) } catch (e) { return }
    var next = Model.copy(probes)
    next[result.id] = result
    probes = next
  }

  // -------------------------------------------------------------- changing

  property var queue: []
  property var running: null

  function apply(plan) {
    if (Model.isEmpty(plan)) return
    if (!plan.on.length && !plan.off.length) { setMarks(Model.applyMarks(marks, plan.marks)); return }
    var next = Model.copy(pending)
    plan.on.forEach(function(m) { next[m.key] = true })
    plan.off.forEach(function(m) { next[m.key] = false })
    pending = next
    function ids(list) { return list.map(function(m) { return m.id }) }
    enqueue(["set", "--on"].concat(ids(plan.on), ["--off"], ids(plan.off)), plan.marks)
  }

  function rename(machine, label) { enqueue(["rename", machine.id, label], {}) }
  function remove(machine) {
    var forget = {}
    forget[machine.key] = ""
    enqueue(["remove", machine.id], forget)
  }

  function enqueue(args, newMarks) {
    queue = queue.concat([{ args: args, marks: newMarks }])
    next()
  }

  function next() {
    if (changeProcess.running || !queue.length) return
    running = queue[0]
    queue = queue.slice(1)
    changeProcess.command = [helper].concat(running.args)
    changeProcess.running = true
  }

  function setMarks(value) {
    marks = value
    saveState()
  }

  function setFolded(host, on) {
    var next = Model.copy(folded)
    if (on) next[host] = true
    else delete next[host]
    folded = next
    saveState()
  }

  function saveState() { stateFile.setText(JSON.stringify({ marks: marks, folded: folded }) + "\n") }

  function setConfig(value) {
    if (configBroken) { say("configBroken"); return }
    config = value
    configFile.setText(JSON.stringify(value, null, 2) + "\n")
  }

  // Adding and updating can ask for a password or a yes, so they get a terminal.
  function terminal(args) {
    Quickshell.execDetached(["xdg-terminal-exec", "--app-id=org.omarchy.terminal", "--title=Shepherdr", "-e", helper].concat(args))
  }
  function add(target) { terminal(["add", target, Model.labelFor(target, machines, listing.hostname)]) }
  function update(target, session) { terminal(["update", target, session, newest]) }

  Process {
    running: true
    command: ["mkdir", "-p", root.configDir, root.stateDir]
    onExited: { root.ready = true; root.refresh() }
  }

  FileView {
    id: configFile
    path: root.configDir + "/config.json"
    blockLoading: true
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      var parsed = Model.parseConfig(text())
      root.configBroken = parsed === null
      if (parsed) root.config = parsed
    }
  }

  FileView {
    id: stateFile
    path: root.stateDir + "/state.json"
    blockLoading: true
    printErrors: false
    onLoaded: {
      var state = Model.parseState(text())
      root.marks = state.marks
      root.folded = state.folded
    }
  }

  Process {
    id: listProcess
    command: [root.helper, "list"]
    stdout: StdioCollector { onStreamFinished: root.applyList(text) }
  }

  Process {
    id: probeProcess
    stdout: SplitParser { onRead: function(line) { root.setProbe(line) } }
  }

  Process {
    id: changeProcess
    onExited: function(code) {
      root.changes++
      if (code !== 0) root.say("failed")
      else if (Object.keys(root.running.marks).length) root.setMarks(Model.applyMarks(root.marks, root.running.marks))
      root.running = null
      root.next()
      again.restart()
      wake.restart()
    }
  }

  Timer { id: again; interval: 50; onTriggered: root.refresh() }
  // A machine that was just woken gets a moment before it's asked anything.
  Timer { id: wake; interval: 1000; onTriggered: root.probe() }
  Timer { id: noticeTimer; interval: 4000; onTriggered: root.notice = "" }

  Timer {
    interval: root.openPanels > 0 ? 2000 : 30000
    running: root.ready && (root.openPanels > 0 || root.hasLaptops)
    repeat: true
    onTriggered: root.refresh()
  }
  Timer { interval: 15000; running: root.openPanels > 0; repeat: true; onTriggered: root.probe() }
}
