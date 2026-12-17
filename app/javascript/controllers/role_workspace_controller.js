import { Controller } from "@hotwired/stimulus"
import { escapeOwned } from "escape_owner"

// The frame survives navigation. Only its contents, including the selected
// role, change. A view switch keeps the draft for the same role.
export default class extends Controller {
  static targets = ["layout", "panel", "matrix"]
  static values = { discard: String }

  get editor() {
    return this.element.querySelector("#role-editor")
  }

  get fields() {
    if (!this.editor) return []
    return Array.from(this.editor.elements).filter(field =>
      field.name && !field.disabled && ["checkbox", "text", "textarea"].includes(field.type)
    )
  }

  changed(field) {
    if (field.type !== "checkbox") return field.value !== field.defaultValue
    return field.checked !== (field.dataset.stored === "true")
  }

  // Send only edits so saving a description cannot restore a revoked grant
  // or undo a concurrent rename. FormData.delete removes the hidden zero too.
  // After validation errors the text fields' defaults are the attempted values.
  omitUnchanged({ formData }) {
    const panel = this.panelTarget.dataset
    const skipUnchangedText = panel.role !== "new" && panel.error !== "true"
    for (const field of this.fields) {
      if ((field.type === "checkbox" || skipUnchangedText) && !this.changed(field)) formData.delete(field.name)
    }
  }

  get dirty() {
    return this.hasPanelTarget && !this.submitting &&
      (this.panelTarget.dataset.error === "true" || this.fields.some(field => this.changed(field)))
  }

  canLeave() {
    return !this.dirty || window.confirm(this.discardValue)
  }

  guardVisit(event) {
    if (!this.canLeave()) event.preventDefault()
  }

  guardUnload(event) {
    if (!this.dirty) return
    event.preventDefault()
    event.returnValue = true
  }

  saving() {
    this.submitting = true
  }

  finished() {
    this.submitting = false
  }

  openRow(event) {
    if (event.target.closest("a") || window.getSelection()?.toString()) return
    event.currentTarget.querySelector("a").click()
  }

  ownsEscape() {
    return this.hasPanelTarget
  }

  close(event) {
    if (!this.ownsEscape() || event.defaultPrevented) return
    if (escapeOwned(this.application.controllers.filter(controller => controller !== this), document)) return
    if (event.target.type === "search" && event.target.value) return
    this.panelTarget.querySelector("[data-role-close]").click()
  }

  navigate(event) {
    const link = event.target.closest("a[data-role-open], a[data-role-close], .role-views a")
    if (!link || event.defaultPrevented || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return
    if (this.submitting || link.href === this.url) {
      event.preventDefault()
      return
    }
    const switchView = !!link.closest(".role-views")
    if (link.hasAttribute("data-role-close") && link.href === this.openedFrom) {
      event.preventDefault()
      history.back()
      return
    }
    if (!switchView && !this.canLeave()) {
      event.preventDefault()
      return
    }
    this.switchView = switchView
    this.opening = link.hasAttribute("data-role-open") && !this.hasPanelTarget
    this.restoring = false
  }

  beforeRender({ detail }) {
    if (this.hasMatrixTarget) {
      this.comparison = {
        hidden: this.choices.filter(box => !box.checked).map(box => box.value),
        search: this.matrixTarget.querySelector("#matrix-search").value,
        differences: this.matrixTarget.querySelector("#differences").checked,
        top: this.matrixTarget.querySelector(".role-grid").scrollTop,
        left: this.matrixTarget.querySelector(".role-grid").scrollLeft
      }
    }
    if (!this.hasPanelTarget) return
    this.lastRole = this.panelTarget.dataset.role
    if (!this.switchView || detail.newFrame.querySelector(".role-panel")?.dataset.role !== this.lastRole) return

    // Only carry editable fields into the new view. An updated policy may
    // have removed a control or made it read-only since the first request.
    const next = detail.newFrame.querySelector("#role-editor")
    for (const field of this.fields) {
      if (!this.changed(field) && (field.type === "checkbox" || this.panelTarget.dataset.error !== "true")) continue
      const match = next.querySelector("#" + CSS.escape(field.id))
      if (!match || match.disabled || match.name !== field.name) continue
      if (field.type === "checkbox") match.checked = field.checked
      else match.value = field.value
    }
  }

  layoutTargetConnected(layout) {
    const url = new URL(layout.dataset.url, window.location.href).href
    if (this.opening) this.openedFrom = window.location.href
    if (!this.hasPanelTarget) this.openedFrom = null
    if (this.url && !this.restoring && url !== window.location.href) {
      if (this.opening) window.Turbo.session.history.push(new URL(url))
      else history.replaceState(history.state, "", url)
    }
    this.url = url
    this.switchView = this.restoring = this.opening = false
    this.submitting = false
    if (this.hasMatrixTarget) this.prepareMatrix()
    if (this.hasPanelTarget) {
      this.fit()
      this.update()
      const focus = this.panelTarget.querySelector("[role=alert]") ||
        (this.panelTarget.dataset.role === "new" && this.editor.querySelector("#role_title")) ||
        this.firstInlineRight || this.panelTarget
      focus.focus({ preventScroll: true })
    } else if (this.lastRole) {
      const target = this.element.querySelector(`[data-role-id="${this.lastRole}"] a`) || this.element.querySelector("[data-role-open]")
      target?.focus({ preventScroll: true })
      this.lastRole = null
    }
  }

  // Browser Back from the selected role must not revive Turbo's cached form.
  restore(event) {
    if (!this.hasPanelTarget) return
    const leaving = this.canLeave()
    const close = this.panelTarget.querySelector("[data-role-close]")
    if (leaving && window.location.pathname !== close.pathname) return
    event.stopImmediatePropagation()
    const visit = window.Turbo.navigator.currentVisit
    if (visit?.action === "restore") {
      visit.cancel()
      visit.adapter.hideVisitProgressBar()
      document.documentElement.removeAttribute("aria-busy")
      document.documentElement.removeAttribute("data-turbo-visit-direction")
    }
    if (!leaving) {
      window.Turbo.session.history.push(new URL(this.url))
      return
    }
    this.restoring = true
    if (this.element.src === window.location.href) this.element.reload()
    else this.element.src = window.location.href
  }

  section({ currentTarget }) {
    this.panelTarget.querySelectorAll("[aria-controls]").forEach(button => {
      button.setAttribute("aria-pressed", button === currentTarget)
      this.panelTarget.querySelector("#" + button.getAttribute("aria-controls")).hidden = button !== currentTarget
    })
    this.fit()
    if (this.layoutTarget.classList.contains("is-inline")) (this.firstInlineRight || this.panelTarget).focus()
  }

  get firstInlineRight() {
    return Array.from(this.element.querySelectorAll("td.editing input[type=checkbox]:enabled"))
      .find(field => field.getClientRects().length)
  }

  fit() {
    if (!this.hasPanelTarget) return
    const inline = this.hasMatrixTarget && this.panelTarget.dataset.role !== "new" && window.matchMedia("(min-width: 1024px)").matches
    const compact = inline && this.panelTarget.querySelector("#role-details").hidden
    this.layoutTarget.classList.toggle("is-inline", compact)
    if (inline !== !!this.element.querySelector("td.editing .role-check")) {
      // Move the entire label including the hidden zero. Both inputs use
      // form="role-editor", so there is only one value in either layout.
      this.element.querySelectorAll("[data-right]").forEach(label => {
        const key = label.dataset.right
        const destination = inline ? `[data-permission="${key}"] td.editing` : `[data-slot="${key}"]`
        this.element.querySelector(destination).append(label)
      })
      this.update()
    }
    if (!compact && this.panelTarget.getBoundingClientRect().width) {
      this.panelTarget.style.setProperty("--members-lane-top", this.panelTarget.getBoundingClientRect().top + "px")
    }
  }

  update() {
    const counts = new Map()
    this.element.querySelectorAll("[data-right]").forEach(label => {
      const field = label.querySelector("[type=checkbox]")
      const included = this.element.querySelector("#right_" + label.dataset.includedBy)?.checked || false
      const hint = label.querySelector("[data-included]")
      if (hint) hint.hidden = !included
      label.classList.toggle("is-changed", this.changed(field))
      const granted = field.checked || included
      const cell = label.closest("td")
      if (cell) cell.dataset.granted = field.checked || (included ? "included" : false)
      const group = this.panelTarget.querySelector(`[data-slot="${label.dataset.right}"]`).closest("details")
      counts.set(group, (counts.get(group) || 0) + Number(granted))
    })
    counts.forEach((value, group) => {
      group.querySelector("[data-count]").textContent = `${value} / ${group.querySelectorAll("[data-slot]").length}`
    })
    if (this.hasMatrixTarget) this.filter()
  }

  stopSubmit(event) {
    event.preventDefault()
  }

  search({ target }) {
    const term = target.value.trim().toLocaleLowerCase()
    let hits = 0
    this.panelTarget.querySelectorAll(".role-group").forEach(group => {
      const matches = group.querySelector("summary").textContent.toLocaleLowerCase().includes(term)
      const rows = group.querySelectorAll("[data-slot]")
      rows.forEach(row => {
        row.hidden = !matches && !row.querySelector(".role-check-name").textContent.toLocaleLowerCase().includes(term) &&
          !row.querySelector(".role-explanation").textContent.toLocaleLowerCase().includes(term)
        if (!row.hidden) hits++
      })
      group.hidden = !Array.from(rows).some(row => !row.hidden)
      group.open = !!term && !group.hidden
    })
    this.panelTarget.querySelector("[data-empty]").hidden = hits > 0
  }

  get choices() {
    return Array.from(this.matrixTarget.querySelectorAll(".role-choices input"))
  }

  prepareMatrix() {
    const state = this.comparison
    if (state) {
      this.matrixTarget.querySelector("#matrix-search").value = state.search
      this.matrixTarget.querySelector("#differences").checked = state.differences
    }
    this.choices.forEach((box, index) => {
      box.checked = box.disabled || (state ? !state.hidden.includes(box.value) : window.innerWidth >= 768 || index < 2)
    })
    this.columns()
    if (state) this.matrixTarget.querySelector(".role-grid").scrollTo(state.left, state.top)
  }

  columns() {
    const boxes = this.choices
    if (!boxes.some(box => box.checked) && boxes.length) boxes[0].checked = true
    const active = new Set(boxes.filter(box => box.checked).map(box => box.value))
    this.matrixTarget.querySelectorAll("[data-role-id], [data-column]").forEach(cell => {
      cell.hidden = !active.has(cell.dataset.roleId || cell.dataset.column)
    })
    this.matrixTarget.querySelectorAll("[scope=rowgroup]").forEach(header => header.colSpan = active.size + 1)
    this.filter()
  }

  filter() {
    const term = this.matrixTarget.querySelector("#matrix-search").value.trim().toLocaleLowerCase()
    const diff = this.matrixTarget.querySelector("#differences").checked
    let hits = 0
    this.matrixTarget.querySelectorAll("tbody").forEach(group => {
      const name = group.querySelector("[scope=rowgroup]").textContent
      const previous = hits
      group.querySelectorAll("[data-permission]").forEach(row => {
        const values = Array.from(row.querySelectorAll("td:not([hidden])"), cell => cell.dataset.granted)
        const same = values.every(value => value === values[0])
        const matches = (name + " " + row.querySelector("th").textContent).toLocaleLowerCase().includes(term)
        row.hidden = !matches || (diff && same && !row.querySelector(".is-changed"))
        if (!row.hidden) hits++
      })
      group.hidden = previous === hits
    })
    this.matrixTarget.querySelector("[data-empty]").hidden = hits > 0
  }
}
