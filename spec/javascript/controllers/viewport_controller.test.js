// What: when viewport_controller reloads a page with another `viewport`.
// Type: node:test, the real controller in a vm with a fake window and timers.
// Why: the page of a conversation is drawn for a phone or a desk, and a page with a
//   reply field must not reload under a draft because the window was resized: it
//   switches once, as it is opened (`initialOnly`, PR 486). Every other page with
//   the controller follows each resize as before.
import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { runInNewContext } from "node:vm"

const source = readFileSync(new URL("../../../app/javascript/controllers/viewport_controller.js", import.meta.url), "utf8")
  .replace(/^import .*\n/gm, "")
  .replace("export default class", "class ViewportController")

function fixture({ width, mode, initialOnly = false }) {
  const listeners = [], visits = [], timers = [], delays = []
  const window = {
    innerWidth: width,
    location: { href: "https://lalabase.test/org/o/conversations/c?viewport=" + mode },
    addEventListener: (type, listener) => listeners.push({ type, listener }),
    removeEventListener: (type, listener) => {
      const index = listeners.findIndex((each) => each.type === type && each.listener === listener)
      if (index >= 0) listeners.splice(index, 1)
    },
    Turbo: { visit: (url, options) => visits.push({ url, options }) }
  }
  const Controller = runInNewContext(`${source}\nViewportController`, {
    Controller: class {}, MOBILE_BREAKPOINT: 768, URL, window,
    setTimeout: (callback, ms) => { timers.push(callback); delays.push(ms); return timers.length },
    clearTimeout: () => {}
  })
  const controller = new Controller()
  controller.breakpointValue = 768
  controller.currentModeValue = mode
  controller.initialOnlyValue = initialOnly
  controller.debounceValue = 200
  const flush = () => { while (timers.length) timers.shift()() }
  const resize = (to) => {
    window.innerWidth = to
    listeners.filter((each) => each.type === "resize").forEach((each) => each.listener())
    flush()
  }
  return { controller, window, listeners, visits, delays, flush, resize }
}

test("a page drawn for the wrong width switches once as it is opened, also with initialOnly", () => {
  for (const initialOnly of [false, true]) {
    const f = fixture({ width: 400, mode: "desktop", initialOnly })
    f.controller.connect()
    f.flush()
    assert.equal(f.visits.length, 1, `initialOnly: ${initialOnly}`)
    assert.equal(new URL(f.visits[0].url).searchParams.get("viewport"), "mobile")
    assert.equal(f.visits[0].options.action, "replace")
  }
})

test("a page that opens in the wrong width asks at once, a resize waits until it is over", () => {
  const f = fixture({ width: 400, mode: "desktop" })
  f.controller.connect()
  assert.deepEqual(f.delays, [0], "nothing to wait for: for that long the page takes clicks it is about to lose")

  const g = fixture({ width: 400, mode: "mobile" })
  g.controller.connect()
  g.resize(1200)
  assert.deepEqual(g.delays, [200])
})

test("with initialOnly a resize leaves the page and its draft alone", () => {
  const f = fixture({ width: 400, mode: "mobile", initialOnly: true })
  f.controller.connect()
  assert.deepEqual(f.listeners.map((each) => each.type), [])

  f.resize(1200)
  assert.equal(f.visits.length, 0)
})

test("without it a resize across the breakpoint reloads the page for the new width", () => {
  const f = fixture({ width: 400, mode: "mobile" })
  f.controller.connect()
  assert.deepEqual(f.listeners.map((each) => each.type), ["resize"])

  f.resize(1200)
  assert.equal(f.visits.length, 1)
  assert.equal(new URL(f.visits[0].url).searchParams.get("viewport"), "desktop")

  f.controller.disconnect()
  assert.deepEqual(f.listeners, [])
})
