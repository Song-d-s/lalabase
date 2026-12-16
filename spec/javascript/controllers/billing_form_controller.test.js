import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { runInNewContext } from 'node:vm'
import { snapshotEntries, VOLATILE_FIELDS } from '../../../app/javascript/lib/form_snapshot.js'

const source = readFileSync(new URL('../../../app/javascript/controllers/billing_form_controller.js', import.meta.url), 'utf8')
  .replace(/^import .*\n/gm, '')
  .replace('export default class', 'class BillingFormController')

const action = 'https://example.org/billing/1'

function form() {
  const Controller = runInNewContext(`${source}\nBillingFormController`, {
    Controller: class {}, FormData: class { constructor(element) { return element.values } },
    snapshotEntries, VOLATILE_FIELDS, history: { state: {} }, window: { location: { href: action + '/edit' } }
  })
  const instance = new Controller()
  instance.element = { action, values: new Map([['account[billing_city]', 'Berlin']]) }
  instance.sync = () => {}
  instance.connect()
  return instance
}

function response(href) {
  return { detail: { fetchResponse: { succeeded: true, redirected: true, location: { href } } } }
}

test('prevents edits during a pending validation response, and unlocks after network failure', () => {
  const controller = form()
  controller.submitting()
  assert.equal(controller.element.inert, true)
  controller.submittedResponse({ detail: { fetchResponse: { statusCode: 422 } } })
  assert.equal(controller.element.inert, true)
  controller.submittedResponse({ detail: {} })
  assert.equal(controller.element.inert, false)
})

test('protects edits made while saving, even after the earlier version is saved', () => {
  const controller = form()
  const values = controller.element.values
  values.set('account[billing_city]', 'Bremen')
  controller.submitting()
  assert.equal(controller.changed, true)
  values.set('account[billing_city]', 'Hamburg')
  controller.response(response(action))
  assert.equal(controller.changed, true)
  values.set('account[billing_city]', 'Bremen')
  assert.equal(controller.changed, false)
})

test('an unrelated redirect such as an expired session leaves the unload guard in place', () => {
  const controller = form()
  controller.element.values.set('account[billing_city]', 'Kiel')
  controller.submitting()
  controller.response(response('https://example.org/sign_in'))
  const event = { preventDefault() { this.defaultPrevented = true } }
  controller.guardUnload(event)
  assert.equal(event.defaultPrevented, true)
})
