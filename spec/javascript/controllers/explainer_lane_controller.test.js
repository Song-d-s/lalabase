// What: the lane that explains the API tokens (explainer_lane_controller.js) remembers
//   the state the reader left last, one save at a time.
// Type: node:test, the real controller in a vm with a fake fetch whose answers the
//   test lets arrive. The page: spec/system/personal_access_token_list_spec.rb.
// Why: every click sent a PATCH of its own. Two quick clicks ran side by side on two
//   server threads, the one that committed last won, and the page came back in the
//   state of the first click.
import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { runInNewContext } from "node:vm"

const source = readFileSync(new URL("../../../app/javascript/controllers/explainer_lane_controller.js", import.meta.url), "utf8")
  .replace(/^import .*\n/gm, "")
  .replace("export default class", "class ExplainerLaneController")

function fixture({ open = true } = {}) {
  const requests = []
  const errors = []
  const fetch = (url, options) => new Promise((resolve, reject) => {
    requests.push({ url, options, state: JSON.parse(options.body).preferences.token_explainer, resolve, reject })
  })
  const document = { querySelector: (selector) => (selector === "meta[name='csrf-token']" ? { content: "token" } : null) }
  const console = { error: (...args) => errors.push(args) }
  const Controller = runInNewContext(`${source}\nExplainerLaneController`, { Controller: class {}, document, fetch, console })
  const attributes = {}
  const controller = new Controller()
  controller.openValue = open
  controller.urlValue = "/user_preferences"
  controller.preferenceValue = "token_explainer"
  controller.triggerTarget = {
    setAttribute: (name, value) => { attributes[name] = value },
    focus: () => { attributes.focused = true }
  }
  return { controller, requests, errors, attributes }
}

const settle = () => new Promise((resolve) => setImmediate(resolve))

test("a click saves the state it leaves, as JSON with the page's token", async () => {
  const { controller, requests, attributes } = fixture()

  controller.toggle()

  assert.equal(controller.openValue, false)
  assert.equal(attributes["aria-expanded"], "false")
  assert.equal(requests.length, 1)
  assert.equal(requests[0].url, "/user_preferences")
  assert.equal(requests[0].options.method, "PATCH")
  assert.equal(requests[0].options.headers["X-CSRF-Token"], "token")
  assert.equal(requests[0].state, "closed")
})

test("a second click waits for the first save and then saves the state it left", async () => {
  const { controller, requests } = fixture()

  controller.toggle()
  controller.toggle()
  assert.equal(controller.openValue, true)
  assert.equal(requests.length, 1, "nothing is sent beside a save on its way")

  requests[0].resolve({ ok: true })
  await settle()

  assert.deepEqual(requests.map((request) => request.state), ["closed", "open"])
  requests[1].resolve({ ok: true })
  await settle()
  assert.equal(requests.length, 2)
})

test("clicks during a save send only the last state after it", async () => {
  const { controller, requests } = fixture()

  controller.toggle()
  controller.toggle()
  controller.toggle()
  requests[0].resolve({ ok: true })
  await settle()
  requests[1]?.resolve({ ok: true })
  await settle()

  assert.equal(controller.openValue, false)
  assert.deepEqual(requests.map((request) => request.state), ["closed"], "the state saved first is the state left last")
})

test("clicks during a save that end elsewhere send that end, and nothing in between", async () => {
  const { controller, requests } = fixture()

  controller.toggle()
  controller.toggle()
  controller.toggle()
  controller.toggle()
  requests[0].resolve({ ok: true })
  await settle()
  requests[1]?.resolve({ ok: true })
  await settle()

  assert.equal(controller.openValue, true)
  assert.deepEqual(requests.map((request) => request.state), ["closed", "open"])
})

test("the cross closes, gives the focus to the \"?\" and saves", async () => {
  const { controller, requests, attributes } = fixture()

  controller.close()

  assert.equal(controller.openValue, false)
  assert.equal(attributes.focused, true)
  assert.deepEqual(requests.map((request) => request.state), ["closed"])
})

test("a refused or lost save is reported and the next click saves again", async () => {
  const { controller, requests, errors } = fixture()

  controller.toggle()
  requests[0].resolve({ ok: false, status: 422 })
  await settle()
  assert.equal(errors.length, 1)

  controller.toggle()
  requests[1].reject(new Error("offline"))
  await settle()
  assert.equal(errors.length, 2)

  controller.toggle()
  assert.deepEqual(requests.map((request) => request.state), ["closed", "open", "closed"])
})
