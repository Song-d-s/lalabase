// What: cancelRestoreVisit, the one place that stops Turbo's restore visit when a page
//   keeps itself on Back (billing_form, membership_workspace).
// Type: node:test unit spec (no DOM; Turbo's navigator and <html> are plain objects).
// Why: Turbo starts the restore visit on the same popstate the page answers. Cancelled
//   without the cleanup, the progress bar and aria-busy stay on a page that never moves;
//   cancelled when it is NOT a restore, a link click or a form's visit is swallowed.
import { test, beforeEach } from "node:test"
import assert from "node:assert/strict"
import { cancelRestoreVisit } from "../../../app/javascript/lib/turbo_restore_visit.js"

let removed

beforeEach(() => {
  removed = []
  globalThis.document = { documentElement: { removeAttribute: (name) => removed.push(name) } }
})

function visitOf(action) {
  const calls = []
  const visit = {
    action,
    cancel: () => calls.push("cancel"),
    adapter: { hideVisitProgressBar: () => calls.push("hideVisitProgressBar") }
  }
  return { turbo: { navigator: { currentVisit: visit } }, calls }
}

test("cancels a restore visit and clears what only a finished visit would clear", () => {
  const { turbo, calls } = visitOf("restore")

  assert.equal(cancelRestoreVisit(turbo), true)
  assert.deepEqual(calls, ["cancel", "hideVisitProgressBar"])
  assert.deepEqual(removed.sort(), ["aria-busy", "data-turbo-visit-direction"])
})

for (const action of ["advance", "replace"]) {
  test(`leaves an ${action} visit alone`, () => {
    const { turbo, calls } = visitOf(action)

    assert.equal(cancelRestoreVisit(turbo), false)
    assert.deepEqual(calls, [])
    assert.deepEqual(removed, [])
  })
}

test("does nothing while no visit runs", () => {
  assert.equal(cancelRestoreVisit({ navigator: { currentVisit: undefined } }), false)
  assert.deepEqual(removed, [])
})

test("does nothing on a page without Turbo", () => {
  globalThis.window = {}
  try {
    assert.equal(cancelRestoreVisit(), false)
    assert.equal(cancelRestoreVisit(null), false)
  } finally {
    delete globalThis.window
  }
  assert.deepEqual(removed, [])
})

test("reads window.Turbo when it is not handed in", () => {
  const { turbo, calls } = visitOf("restore")
  globalThis.window = { Turbo: turbo }
  try {
    assert.equal(cancelRestoreVisit(), true)
  } finally {
    delete globalThis.window
  }
  assert.deepEqual(calls, ["cancel", "hideVisitProgressBar"])
})
