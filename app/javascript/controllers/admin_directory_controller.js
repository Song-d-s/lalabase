import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"

// The panel half of an admin directory (app/views/admin/directory). A single
// lazy frame owns the draft. The list stays mounted when the operator moves
// between rows or saves the tabs of a panel together. A panel may also have
// nothing to save (admin/directory/panel_frame without a form).
export default class extends Controller {
  static targets = ["panel", "row"]

  connect() {
    this.listURL = location.href
    this.listState = window.history.state
  }

  get frame() {
    return this.element.querySelector("#admin_directory_panel")
  }

  get fields() {
    return Array.from(this.element.querySelectorAll("#dir-edit [data-original]"))
  }

  get dirty() {
    return this.fields.some(field => this.changed(field))
  }

  changed(field) {
    const value = field.type === "checkbox" ? Number(field.checked).toString() : field.value
    return field.validity.badInput || field.dataset.original !== value
  }

  panelTargetConnected(panel) {
    const previouslyOpen = this.element.classList.contains("is-open")
    this.element.classList.add("is-open")
    panel.classList.toggle("enter", !previouslyOpen)
    if (!previouslyOpen && matchMedia("(max-width: 699px)").matches) window.scrollTo(0, 0)
    // The row comes along only when the request wrote something.
    if (this.hasRowTarget) this.dispatch("saved", { detail: { row: document.importNode(this.rowTarget.content, true).firstElementChild } })
    this.row = this.element.querySelector(`tr[data-id="${panel.dataset.id}"]`)
    this.row?.querySelector("a").setAttribute("aria-expanded", "true")
    if (this.hasRowTarget) {
      if (this.lastTab) this.showTab(this.lastTab)
    } else {
      this.refresh()
    }
    this.lastTab = null
    panel.focus({ preventScroll: true })
  }

  panelTargetDisconnected() {
    this.row?.querySelector("a").setAttribute("aria-expanded", "false")
  }

  choose(event) {
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey || event.button) return
    const row = event.currentTarget
    event.preventDefault()
    if (this.frame.hasAttribute("busy")) return
    if (row === this.row && this.hasPanelTarget) return this.close()
    this.protect(() => {
      this.frame.src = row.querySelector("a").href
    })
  }

  close(event) {
    event?.preventDefault()
    if (this.frame.hasAttribute("busy")) return
    this.protect(() => {
      if (this.element.dataset.standalone === "true") {
        Turbo.visit(this.element.querySelector("#dir-back").href)
        return
      }
      this.frame.removeAttribute("src")
      this.frame.replaceChildren()
      this.element.classList.remove("is-open")
      const origin = this.row && !this.row.hidden ? this.row.querySelector("a") : this.element.querySelector("#dir-query")
      origin?.focus({ preventScroll: true })
      origin?.scrollIntoView({ block: "nearest", inline: "nearest" })
    })
  }

  protect(action) {
    if (!this.dirty) return action()
    const dialog = this.element.querySelector("#dir-guard")
    if (dialog.open) return
    dialog.querySelector("p").textContent = this.discardMessage()
    dialog.returnValue = "cancel"
    dialog.addEventListener("close", () => {
      if (dialog.returnValue === "discard") {
        this.revert()
        action()
      } else {
        this.panelTarget.focus({ preventScroll: true })
      }
    }, { once: true })
    dialog.showModal()
  }

  discardMessage() {
    const hint = this.element.querySelector("#dir-guard-hint")
    return hint.dataset.message.replace("%{name}", () => this.panelTarget.dataset.name)
  }

  // Back and Forward skip turbo:before-visit. Undo a cancelled history move
  // before Turbo restores the destination and replaces the draft.
  history(event) {
    if (this.restoring && location.href === this.listURL) {
      this.restoring = false
      return event.stopImmediatePropagation()
    }
    if (!this.dirty || window.confirm(this.discardMessage())) return
    event.stopImmediatePropagation()
    const delta = this.listState?.turbo?.restorationIndex - event.state?.turbo?.restorationIndex
    if (delta) {
      this.restoring = true
      window.history.go(delta)
    } else {
      window.history.pushState(this.listState, "", this.listURL)
    }
  }

  beforeVisit(event) {
    if (!this.dirty || event.defaultPrevented) return
    event.preventDefault()
    this.protect(() => Turbo.visit(event.detail.url))
  }

  beforeUnload(event) {
    if (this.dirty) event.preventDefault()
  }

  ownsEscape() {
    return this.hasPanelTarget && !this.element.querySelector("dialog[open]")
  }

  escape(event) {
    if (!this.ownsEscape() || event.defaultPrevented || event.target.matches("input[type=search], select")) return
    this.close(event)
  }

  keydown(event) {
    if (!this.hasPanelTarget || !event.target.matches('[role="tab"]')) return
    const step = { ArrowLeft: -1, ArrowRight: 1 }[event.key]
    if (!step && !["Home", "End"].includes(event.key)) return
    event.preventDefault()
    const tabs = this.tabs
    const index = step ? tabs.indexOf(event.target) + step : event.key === "Home" ? 0 : -1
    const tab = tabs.at(index % tabs.length)
    this.showTab(tab.getAttribute("aria-controls"))
    tab.focus()
  }

  get tabs() {
    return Array.from(this.panelTarget.querySelectorAll('[role="tab"]'))
  }

  tab(event) {
    this.showTab(event.currentTarget.getAttribute("aria-controls"))
  }

  showTab(id) {
    this.tabs.forEach(button => {
      const section = button.getAttribute("aria-controls")
      button.setAttribute("aria-selected", String(section === id))
      button.tabIndex = section === id ? 0 : -1
      this.panelTarget.querySelector("#" + section).hidden = section !== id
    })
    this.panelTarget.querySelector("#dir-scroll").scrollTop = 0
  }

  section(field) {
    return field.closest('[role="tabpanel"]').id
  }

  refresh() {
    if (!this.element.querySelector("#dir-edit")) return // a panel that only shows
    const changed = this.fields.filter(field => this.changed(field))
    const panel = this.panelTarget
    const count = changed.length
    const status = panel.querySelector("#dir-saveStatus")
    const label = count === 1 ? status.dataset.change : status.dataset.changes
    status.textContent = count ? label.replace("%{count}", count) : ""
    panel.querySelector("#dir-save").classList.toggle("dirty", count > 0)

    const pending = changed.map(field => this.section(field))
    this.tabs.forEach(tab => tab.classList.toggle("change", pending.includes(tab.getAttribute("aria-controls"))))
    this.dispatch("refreshed")
  }

  revert() {
    this.fields.forEach(field => {
      if (field.type === "checkbox") field.checked = field.dataset.original === "1"
      else field.value = field.dataset.original
    })
    this.panelTarget.querySelector("#dir-errors")?.remove()
    this.refresh()
    this.panelTarget.focus({ preventScroll: true })
  }

  submit(event) {
    if (!this.dirty || this.frame.hasAttribute("busy")) return event.preventDefault()
    const invalid = this.fields.find(field => this.changed(field) && !field.validity.valid)
    if (invalid) {
      event.preventDefault()
      this.showTab(this.section(invalid))
      invalid.reportValidity()
      return
    }
    this.lastTab = this.panelTarget.querySelector('[aria-selected="true"]').getAttribute("aria-controls")
  }

  // A form of its own beside the draft (taking a user out of an organisation):
  // its answer replaces the panel, so the draft is settled first.
  leave(event) {
    if (this.frame.hasAttribute("busy")) return event.preventDefault()
    if (!this.dirty) return
    const form = event.target
    event.preventDefault()
    this.protect(() => form.requestSubmit())
  }

  // Removing the name also removes the hidden "0" generated by Rails for an
  // unchecked switch. Untouched fields cannot overwrite another admin's edit.
  prune(event) {
    this.fields.forEach(field => {
      if (!this.changed(field)) event.formData.delete(field.name)
    })
  }

  pending() {
    this.element.querySelector("#dir-load-error").hidden = true
    // Nothing typed after the request started should be lost on replacement.
    if (this.hasPanelTarget) this.panelTarget.inert = true
  }

  failed() {
    if (this.hasPanelTarget) this.panelTarget.inert = false
    if (this.dirty) {
      const status = this.panelTarget.querySelector("#dir-saveStatus")
      status.textContent = status.dataset.failure
    } else {
      this.frame.removeAttribute("src")
      this.element.querySelector("#dir-load-error").hidden = false
    }
  }

  missing(event) {
    // A login/CSRF redirect belongs to the whole page, not the editor frame.
    // The draft guard may keep the operator here, so the panel must not stay inert.
    event.preventDefault()
    this.failed()
    if (event.detail.response.redirected) event.detail.visit(event.detail.response)
  }
}
