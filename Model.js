.pragma library

// Everything Shepherdr decides, as pure functions: how machines are grouped,
// what a toggle, preset or laptop going offline should change, and what the
// panel lists. No QML here, so tests/ can run it in Node.
//
// "marks" are what Shepherdr remembers about a machine marked as a laptop:
//   away  it was paused because it went offline, and wakes when it's back
//   held  the user woke it while offline, so it's left alone until it's back

function has(map, key) { return !!map && Object.prototype.hasOwnProperty.call(map, key) }
function dict(value) { return value && typeof value === "object" && !Array.isArray(value) ? value : {} }
function copy(map) { var next = {}; for (var key in map) next[key] = map[key]; return next }
function text(value, size) { return String(value === undefined || value === null ? "" : value).trim().slice(0, size || 60) }

// ------------------------------------------------------------------ files

function defaultConfig() { return { version: 1, laptops: {}, presets: [] } }

// null when there's text but it isn't a config, so a typo is never saved over.
function parseConfig(source) {
  var config = defaultConfig()
  if (!String(source || "").trim()) return config
  var raw
  try { raw = JSON.parse(source) } catch (e) { return null }
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return null
  for (var key in raw) if (!has(config, key)) config[key] = raw[key]
  var laptops = dict(raw.laptops)
  for (var machine in laptops) if (laptops[machine] === true) config.laptops[machine] = true
  if (Array.isArray(raw.presets)) config.presets = raw.presets.filter(function(p) {
    return p && typeof p === "object" && text(p.name) && Array.isArray(p.machines)
  }).slice(0, 30).map(function(p) {
    return { name: text(p.name), machines: p.machines.filter(function(k) { return typeof k === "string" }).slice(0, 100) }
  })
  return config
}

// The marks, and which machines are folded in the panel.
function parseState(source) {
  var raw = {}, state = { marks: {}, folded: {} }
  try { raw = dict(JSON.parse(source)) } catch (e) {}
  var marks = dict(raw.marks), folded = dict(raw.folded)
  for (var key in marks) if (marks[key] === "away" || marks[key] === "held") state.marks[key] = marks[key]
  for (var host in folded) if (folded[host] === true) state.folded[host] = true
  return state
}

// --------------------------------------------------------------- machines

// herdr's ids change when a machine is removed and added again, so settings
// go by where it leads instead.
function keyOf(machine) { return machine.target + (machine.session && machine.session !== "default" ? "#" + machine.session : "") }

function split(target) {
  var rest = String(target || "").replace(/^ssh:\/\//, ""), at = rest.lastIndexOf("@")
  var host = at === -1 ? rest : rest.slice(at + 1)
  var bracket = host.match(/^\[([^\]]*)\]/)
  if (bracket) host = bracket[1]
  else if (host.split(":").length === 2) host = host.split(":")[0]
  return { user: at === -1 ? "" : rest.slice(0, at), host: host.toLowerCase() }
}

function isHere(host, hostname) {
  return host === "localhost" || host === "::1" || /^127\./.test(host) || host === String(hostname || "").toLowerCase()
}

// true, false, or null when Tailscale isn't around or doesn't know the machine.
function onlineOf(host, peers) {
  if (!Array.isArray(peers)) return null
  for (var i = 0; i < peers.length; i++) {
    var peer = peers[i]
    if (peer.name === host || peer.dns === host || peer.ips.indexOf(host) !== -1) return peer.online
  }
  return null
}

function buildMachines(listing, probes, marks, config, pending) {
  return listing.machines.map(function(m) {
    var where = split(m.target), key = keyOf(m), here = isHere(where.host, listing.hostname)
    var enabled = has(pending, key) ? pending[key] : m.enabled
    return { key: key, id: m.id, label: m.label, target: m.target, session: m.session, user: where.user || listing.me,
      host: here ? "" : where.host, enabled: enabled, pending: has(pending, key) && pending[key] !== m.enabled,
      online: here ? true : onlineOf(where.host, listing.tailscale), laptop: has(config.laptops, key),
      mark: marks[key] || "", probe: enabled ? probes[m.id] || null : null }
  })
}

// On, or would be if the laptop were around.
function wantsOn(machine) { return machine.enabled || machine.mark === "away" }
function busy(machine) {
  var agents = machine.probe && machine.probe.ok ? machine.probe.agents : {}
  return machine.enabled ? (agents.working || 0) + (agents.blocked || 0) : 0
}

// -------------------------------------------------------------- decisions

function plan() { return { on: [], off: [], marks: {} } }
function isEmpty(p) { return !p.on.length && !p.off.length && !Object.keys(p.marks).length }

// The user flipped these themselves, which beats whatever a laptop is up to.
function planToggle(machines, on) {
  var next = plan()
  machines.forEach(function(m) {
    if (m.enabled !== on) (on ? next.on : next.off).push(m)
    var mark = on && m.laptop && m.online === false ? "held" : ""
    if (mark !== m.mark) next.marks[m.key] = mark
  })
  return next
}

// Exactly these on and the rest paused. A laptop that's away is put down as
// wanted, so it turns up when it's back.
function planExactly(machines, keys) {
  var next = plan()
  machines.forEach(function(m) {
    var wanted = keys.indexOf(m.key) !== -1
    var away = wanted && m.laptop && m.online === false
    var on = wanted && !away
    if (m.enabled !== on) (on ? next.on : next.off).push(m)
    var mark = away ? "away" : ""
    if (mark !== m.mark) next.marks[m.key] = mark
  })
  return next
}

// What laptops coming and going calls for. strikes counts the looks in a row
// that found each one offline; two are needed, so a blip doesn't pause it.
function planLaptops(machines, strikes) {
  var next = plan()
  machines.forEach(function(m) {
    if (!m.laptop) { if (m.mark) next.marks[m.key] = ""; return }
    if (m.online === null) return
    if (m.online) {
      if (m.mark) next.marks[m.key] = ""
      if (m.mark === "away" && !m.enabled) next.on.push(m)
    } else if (m.enabled && m.mark === "away") next.marks[m.key] = "held"  // woken in herdr itself
    else if (m.enabled && m.mark !== "held" && (strikes[m.key] || 0) >= 2) {
      next.off.push(m)
      next.marks[m.key] = "away"
    }
  })
  return next
}

function countStrikes(machines, strikes) {
  var next = {}
  machines.forEach(function(m) { if (m.laptop && m.online === false) next[m.key] = (strikes[m.key] || 0) + 1 })
  return next
}

function applyMarks(marks, changes) {
  var next = copy(marks)
  for (var key in changes) { if (changes[key]) next[key] = changes[key]; else delete next[key] }
  return next
}

// ---------------------------------------------------------------- versions

function compareVersions(a, b) {
  function parts(v) { return (String(v).match(/^\d+(\.\d+)*/) || ["0"])[0].split(".").map(Number) }
  var x = parts(a), y = parts(b)
  for (var i = 0; i < Math.max(x.length, y.length); i++) if ((x[i] || 0) !== (y[i] || 0)) return (x[i] || 0) < (y[i] || 0) ? -1 : 1
  return 0
}

function newestVersion(probes) {
  var newest = ""
  for (var id in probes) if (probes[id].version && (!newest || compareVersions(probes[id].version, newest) > 0)) newest = probes[id].version
  return newest
}

function isBehind(probe, newest) { return !!probe && !!probe.version && compareVersions(probe.version, newest) < 0 }

// ----------------------------------------------------------------- config

function toggleLaptop(config, key) {
  var next = copy(config)
  next.laptops = copy(config.laptops)
  if (has(next.laptops, key)) delete next.laptops[key]
  else next.laptops[key] = true
  return next
}

function savePreset(config, name, machines) {
  var next = copy(config), preset = { name: text(name), machines: machines.filter(wantsOn).map(function(m) { return m.key }) }
  if (!preset.name) return config
  var at = config.presets.findIndex(function(p) { return p.name === preset.name })
  next.presets = config.presets.slice()
  if (at === -1) next.presets.push(preset)
  else next.presets[at] = preset
  return next
}

function renamePreset(config, from, to) {
  var name = text(to), next = copy(config)
  if (!name || config.presets.some(function(p) { return p.name === name })) return config
  next.presets = config.presets.map(function(p) { return p.name === from ? { name: name, machines: p.machines } : p })
  return next
}

function removePreset(config, name) {
  var next = copy(config)
  next.presets = config.presets.filter(function(p) { return p.name !== name })
  return next
}

// --------------------------------------------------------------- the panel

function prefixOf(members) {
  var prefix = null
  for (var i = 0; i < members.length; i++) {
    var slash = members[i].label.indexOf("/"), own = slash > 0 ? members[i].label.slice(0, slash) : ""
    if (!own || (prefix !== null && own !== prefix)) return ""
    prefix = own
  }
  return prefix || ""
}

function groupMachines(machines, hostname) {
  var groups = [{ host: "", members: [] }], byHost = { "": groups[0] }
  machines.forEach(function(m) {
    if (!has(byHost, m.host)) groups.push(byHost[m.host] = { host: m.host, members: [] })
    byHost[m.host].members.push(m)
  })
  groups.forEach(function(g) { g.title = prefixOf(g.members) || g.host || hostname })
  return groups
}

function sameSet(a, b) { return a.length === b.length && a.every(function(k) { return b.indexOf(k) !== -1 }) }

// What a folded header says for the users inside it, so an agent waiting on
// you or an update isn't hidden along with them.
function summarize(members, here, localProbe, newest) {
  var probes = members.filter(function(m) { return m.enabled }).map(function(m) { return m.probe }).concat(here ? [localProbe] : [])
  function sum(status) { return probes.reduce(function(n, p) { return n + (p && p.ok && p.agents[status] || 0) }, 0) }
  return { on: members.filter(function(m) { return m.enabled }).length + (here ? 1 : 0), total: members.length + (here ? 1 : 0),
    blocked: sum("blocked"), working: sum("working"), behind: probes.some(function(p) { return isBehind(p, newest) }) }
}

function buildItems(machines, listing, localProbe, folded, newest) {
  var items = []
  groupMachines(machines, listing.hostname).forEach(function(group) {
    var here = group.host === "", many = here ? group.members.length > 0 : group.members.length > 1
    if (many) items.push({ type: "header", key: "g:" + group.host, title: group.title, members: group.members, host: group.host,
      folded: has(folded, group.host), summary: summarize(group.members, here, localProbe, newest), on: group.members.some(function(m) { return m.enabled }) })
    if (many && has(folded, group.host)) return
    if (here) items.push({ type: "local", key: "local", name: many ? listing.me : group.title + "/" + listing.me, nested: many, parent: "g:",
      probe: localProbe, behind: isBehind(localProbe, newest) })
    group.members.forEach(function(m) {
      var name = many && m.label === group.title + "/" + m.user ? m.user : m.label
      items.push({ type: "machine", key: "m:" + m.key, name: name, nested: many, parent: "g:" + group.host, machine: m, behind: isBehind(m.probe, newest) })
    })
  })
  return items
}

// Every word has to be somewhere in it.
function matches(query, parts) {
  var hay = parts.join(" ").toLowerCase()
  return query.toLowerCase().split(/\s+/).every(function(word) { return hay.indexOf(word) !== -1 })
}

// What a search finds, as one flat list with full names: no headers, whose
// switch would reach users the search left out, and nothing hidden by a fold.
function searchItems(items, query) {
  if (!query) return items
  var title = ""
  return items.filter(function(item) {
    if (item.type === "header") { title = item.title; return false }
    var m = item.machine
    if (item.nested) item.name = m ? m.label : title + "/" + item.name
    item.nested = false
    return matches(query, [item.name, m ? m.target : ""])
  })
}

// Everything is whatever machines there are now, so it never needs saving again.
function buildPresets(machines, config) {
  if (!machines.length) return []
  var items = [], known = machines.map(function(m) { return m.key })
  var wanted = machines.filter(wantsOn).map(function(m) { return m.key })
  items.push({ type: "preset", key: "p:", name: "", number: 0, keys: known, count: known.length, active: sameSet(known, wanted) })
  config.presets.forEach(function(p, i) {
    var keys = p.machines.filter(function(k) { return known.indexOf(k) !== -1 })
    items.push({ type: "preset", key: "p:" + p.name, name: p.name, number: i + 1, keys: keys, count: keys.length, active: sameSet(keys, wanted) })
  })
  return items
}

// ------------------------------------------------------------------ adding

function validTarget(target) { return target.length <= 200 && /^(ssh:\/\/)?[A-Za-z0-9_][A-Za-z0-9_.@:\[\]%-]*$/.test(target) && !/@$/.test(target) }

// Named to sit with the machine's other users when it has any.
function labelFor(target, machines, hostname) {
  var where = split(target), host = isHere(where.host, hostname) ? "" : where.host
  var title = groupMachines(machines, hostname).filter(function(g) { return g.host === host && g.members.length })
  var name = title.length ? title[0].title : (host ? (/^[\d.:]+$/.test(host) ? host : host.split(".")[0]) : hostname)
  return where.user ? name + "/" + where.user : name
}

// Local users, tailnet machines and the ones already saved, less what's there.
// Typing "someone@" offers that user on each.
function suggestions(listing, machines, typed) {
  var query = text(typed, 200), at = query.lastIndexOf("@"), user = at > 0 ? query.slice(0, at) : ""
  var needle = (at === -1 ? query : query.slice(at + 1)).toLowerCase(), found = [], seen = {}
  machines.forEach(function(m) { seen[m.user + "@" + m.host] = true })
  function offer(who, host, target, online) {
    var id = who + "@" + host
    if (has(seen, id) || (host === "" && who === listing.me) || !validTarget(target)) return
    if (at === -1 ? target.toLowerCase().indexOf(needle) === -1 : target.split("@")[1].toLowerCase().indexOf(needle) === -1) return
    seen[id] = true
    found.push({ type: "suggest", key: "s:" + target, name: target, online: online })
  }
  listing.users.forEach(function(name) { if (!user || user === name) offer(name, "", name + "@localhost", true) })
  ;(listing.tailscale || []).forEach(function(peer) {
    if (["linux", "macOS", "windows"].indexOf(peer.os) !== -1) offer(user || listing.me, peer.name, (user || listing.me) + "@" + peer.name, peer.online)
  })
  machines.forEach(function(m) { if (m.host) offer(user || listing.me, m.host, (user || listing.me) + "@" + m.host, m.online) })
  return found.slice(0, 12)
}
