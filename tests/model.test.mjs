import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import vm from "node:vm"

const M = {}
const read = name => readFileSync(new URL("../" + name, import.meta.url), "utf8")
vm.runInNewContext(read("Model.js").replace(".pragma library", ""), M)
const plain = value => JSON.parse(JSON.stringify(value))

const saved = (label, target, enabled = true, session = "default") => ({ id: "id-" + label, label, target, session, enabled })
const peer = (name, online = true, os = "linux") => ({ name, dns: name + ".x.ts.net", ips: [], os, online })
const LIST = (over = {}) => ({ me: "me", hostname: "desk-pc", error: "", users: ["me", "pat", "sam"],
  machines: [saved("desk/pat", "pat@localhost"), saved("build/me", "me@build-pc"), saved("build/sam", "sam@build-pc"),
    saved("tower/me", "me@tower-pc"), saved("laptop/me", "me@laptop-pc")],
  tailscale: [peer("build-pc"), peer("tower-pc"), peer("laptop-pc", false), peer("nas"), peer("phone", true, "android")], ...over })
const LAPTOP = "me@laptop-pc"
const config = { ...M.defaultConfig(), laptops: { [LAPTOP]: true } }
const build = ({ list = LIST(), marks = {}, probes = {}, cfg = config } = {}) => M.buildMachines(list, probes, marks, cfg, {})
const laptopOff = () => { const l = LIST(); l.machines[4].enabled = false; return l }
const laptopBack = l => { l.tailscale[2].online = true; return l }
const show = p => plain({ on: p.on.map(m => m.label), off: p.off.map(m => m.label), marks: p.marks })

test("users of one machine sit under it, with this machine first", () => {
  const items = M.buildItems(build(), LIST(), null, {}, "")
  assert.deepEqual(plain(items.map(i => i.key).slice(0, 8)), ["g:", "local", "m:pat@localhost", "g:build-pc",
    "m:me@build-pc", "m:sam@build-pc", "m:me@tower-pc", "m:" + LAPTOP])
  assert.deepEqual(plain([items[0].title, items[2].name, items[3].title, items[6].name]), ["desk", "pat", "build", "tower/me"])
})

test("a folded machine is one line that still tells you what matters", () => {
  const probes = { "id-desk/pat": { ok: true, version: "0.9.1", agents: { blocked: 1 } }, "id-build/me": { ok: true, version: "0.9.5", agents: { working: 2 } } }
  const list = LIST(); list.machines[2].enabled = false
  const items = M.buildItems(build({ list, probes }), list, null, { "": true, "build-pc": true }, "0.9.5")
  assert.deepEqual(plain(items.map(i => i.key)), ["g:", "g:build-pc", "m:me@tower-pc", "m:" + LAPTOP])
  assert.deepEqual(plain(items[0].summary), { on: 2, total: 2, blocked: 1, working: 0, behind: true })
  assert.deepEqual(plain(items[1].summary), { on: 1, total: 2, blocked: 0, working: 2, behind: false })
})

test("Everything is whatever machines there are, and only in the presets", () => {
  assert.ok(!M.buildItems(build(), LIST(), null, {}, "").some(i => i.type === "preset"))
  const list = LIST(); list.machines.push(saved("new", "me@new"))
  assert.deepEqual([M.buildPresets(build(), config)[0].count, M.buildPresets(build({ list }), config)[0].count], [5, 6])
})

test("a search is a flat list of full names, headers left out", () => {
  const find = q => plain(M.searchItems(M.buildItems(build(), LIST(), null, {}, ""), q).map(i => i.name))
  assert.deepEqual(find("build"), ["build/me", "build/sam"])
  assert.deepEqual(find("DESK"), ["desk/me", "desk/pat"])
  assert.deepEqual(find("sam bui"), ["build/sam"])
  assert.deepEqual(find("tower-pc"), ["tower/me"], "by host too")
  assert.deepEqual(find("zzz"), [])
})

test("targets are read however ssh allows them", () => {
  assert.deepEqual(plain(M.split("ssh://me@Box:22")), { user: "me", host: "box" })
  assert.deepEqual(plain(M.split("me@[fd7a::1]:22")), { user: "me", host: "fd7a::1" })
  assert.deepEqual(plain(M.split("box")), { user: "", host: "box" })
})

test("only this pauses the rest and wakes it if need be", () => {
  const list = LIST(); list.machines[3].enabled = false
  const got = show(M.planExactly(build({ list }), ["me@tower-pc"]))
  assert.deepEqual(got.on, ["tower/me"])
  assert.equal(got.off.length, 4)
})

test("a laptop is paused on the second look that finds it offline, not the first", () => {
  let strikes = M.countStrikes(build(), {})
  assert.ok(M.isEmpty(M.planLaptops(build(), strikes)))
  strikes = M.countStrikes(build(), strikes)
  assert.deepEqual(show(M.planLaptops(build(), strikes)), { on: [], off: ["laptop/me"], marks: { [LAPTOP]: "away" } })
})

test("it wakes when it's back, if that's why it was paused", () => {
  const list = laptopBack(laptopOff())
  assert.deepEqual(show(M.planLaptops(build({ list, marks: { [LAPTOP]: "away" } }), {})).on, ["laptop/me"])
  assert.ok(M.isEmpty(M.planLaptops(build({ list }), {})), "a manual pause stays")
})

test("pausing an away laptop by hand, or with a preset, keeps it paused", () => {
  const machines = build({ list: laptopOff(), marks: { [LAPTOP]: "away" } })
  assert.equal(M.planToggle([machines[4]], false).marks[LAPTOP], "")
  assert.equal(M.planExactly(machines, []).marks[LAPTOP], "")
})

test("waking an offline laptop by hand sticks until it has been back", () => {
  const machines = build({ list: laptopOff(), marks: { [LAPTOP]: "away" } })
  assert.deepEqual(show(M.planToggle([machines[4]], true)), { on: ["laptop/me"], off: [], marks: { [LAPTOP]: "held" } })
  assert.ok(M.isEmpty(M.planLaptops(build({ marks: { [LAPTOP]: "held" } }), { [LAPTOP]: 9 })))
  assert.equal(M.planLaptops(build({ marks: { [LAPTOP]: "away" } }), { [LAPTOP]: 9 }).marks[LAPTOP], "held", "woken in herdr itself")
})

test("a preset wanting an away laptop leaves it to turn up", () => {
  assert.deepEqual(show(M.planExactly(build(), [LAPTOP])).marks, { [LAPTOP]: "away" })
})

test("nothing happens by itself without Tailscale, or to machines that aren't laptops", () => {
  assert.ok(M.isEmpty(M.planLaptops(build({ list: LIST({ tailscale: null }) }), { [LAPTOP]: 9 })))
  assert.ok(M.isEmpty(M.planLaptops(build({ cfg: M.defaultConfig() }), { [LAPTOP]: 9 })))
})

test("versions compare as numbers", () => {
  assert.equal(M.compareVersions("0.9.10", "0.9.9"), 1)
  assert.equal(M.compareVersions("1.0", "1.0.0"), 0)
  const probes = { a: { version: "0.9.1" }, b: { version: "0.10.0" }, c: { version: "" } }
  assert.equal(M.newestVersion(probes), "0.10.0")
  assert.deepEqual([M.isBehind(probes.a, "0.10.0"), M.isBehind(probes.b, "0.10.0"), M.isBehind(probes.c, "0.10.0")], [true, false, false])
})

test("presets save what's on, replace by name, and show which one matches", () => {
  const list = laptopOff()
  let cfg = M.savePreset(config, " work ", build({ list, marks: { [LAPTOP]: "away" } }))
  assert.equal(cfg.presets[0].machines.length, 5, "an away laptop still counts")
  cfg = M.savePreset(cfg, "work", build({ list }))
  assert.deepEqual(plain(cfg.presets.map(p => [p.name, p.machines.length])), [["work", 4]])
  const row = M.buildPresets(build({ list }), cfg).find(i => i.name === "work")
  assert.deepEqual([row.active, row.number], [true, 1])
  assert.equal(M.renamePreset(cfg, "work", "day").presets[0].name, "day")
  assert.equal(M.removePreset(cfg, "work").presets.length, 0)
})

test("a broken config is reported, an odd one is tidied", () => {
  assert.equal(M.parseConfig("{oops"), null)
  const got = plain(M.parseConfig('{"laptops":{"a":true,"b":1},"presets":[{"name":"x","machines":["k",3]},7],"extra":1}'))
  assert.deepEqual(got, { version: 1, laptops: { a: true }, presets: [{ name: "x", machines: ["k"] }], extra: 1 })
  assert.deepEqual(plain(M.parseState('{"marks":{"a":"away","b":"<b>"},"folded":{"":true,"x":1}}')), { marks: { a: "away" }, folded: { "": true } })
  assert.deepEqual(plain(M.parseState("nope")), { marks: {}, folded: {} })
})

test("suggestions leave out what's saved and phones, and follow a typed user", () => {
  const names = typed => plain(M.suggestions(LIST(), build(), typed).map(s => s.name))
  assert.deepEqual(names(""), ["sam@localhost", "me@nas"])
  assert.deepEqual(names("sam@"), ["sam@localhost", "sam@tower-pc", "sam@laptop-pc", "sam@nas"])
  assert.deepEqual(names("sam@tow"), ["sam@tower-pc"])
})

test("new machines are named to match their neighbours", () => {
  const label = target => M.labelFor(target, build(), "desk-pc")
  assert.deepEqual([label("sam@localhost"), label("bob@build-pc"), label("me@nas.x.ts.net"), label("nas")],
    ["desk/sam", "build/bob", "nas/me", "nas"])
  for (const bad of ["-oProxyCommand=x", "a b", "me@", "", "a;b"]) assert.equal(M.validTarget(bad), false, bad)
})

test("markup in a label reaches only plain text", () => {
  for (const file of ["BarWidget.qml", "MachineRow.qml"]) {
    const source = read(file)
    assert.equal((source.match(/: Text \{/g) || []).length, 1)
    assert.match(source, /component Label: Text \{\s*textFormat: Text\.PlainText/)
    assert.doesNotMatch(source, /tooltipText:[^\n]*\.(label|name|target)\b/)
  }
})

test("every string used exists", () => {
  const strings = JSON.parse(read("i18n/en.json"))
  const source = ["BarWidget.qml", "MachineRow.qml"].map(read).join("\n")
  for (const [, key] of source.matchAll(/strings\.tn?\("([a-zA-Z.]+[a-zA-Z])"\)?/g)) assert.ok(strings[key], key)
})

test("herdr's own files are never touched", () => {
  for (const file of ["Service.qml", "BarWidget.qml", "MachineRow.qml", "Model.js", "bin/shepherdr"])
    assert.doesNotMatch(read(file), /endpoints\.json|state\/herdr/)
})
