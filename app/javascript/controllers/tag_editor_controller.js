import { Controller } from "@hotwired/stimulus"
import { trapTabKey } from "dialog_a11y"

// The list owns the search and scroll position. Only the editor frame changes
// when switching tags or moving between rename and merge.
export default class extends Controller {
  static targets = ["frame", "panel"]

  panelTargetConnected(panel) {
    this.row = document.getElementById(panel.dataset.rowLink)
    this.row?.setAttribute("aria-current", "true")
    if (!panel.querySelector("[autofocus]")) panel.focus({ preventScroll: true })
  }

  panelTargetDisconnected() {
    this.row?.removeAttribute("aria-current")
  }

  // A second click on the selected row closes it, just as on the members list.
  follow(event) {
    if (!this.hasPanelTarget || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return
    const link = event.target.closest("a")
    if (!link || link.dataset.action) return
    if (link === this.row) return this.close(event)
    if (!this.canLeave()) event.preventDefault()
  }

  search(event) {
    if (!this.hasPanelTarget || !event.target.matches(".tags-search") || this.canLeave()) return
    event.preventDefault()
    event.target.querySelector("input[type=search]").value = this.frameTarget.dataset.query
  }

  canLeave() {
    const name = this.panelTarget.querySelector("#tag-name")
    if (!name || name.value === name.defaultValue) return true
    return window.confirm(this.panelTarget.dataset.discardConfirm)
  }

  // Only the phone editor covers the page and its navigation.
  keepFocus(event) {
    if (event.key === "Tab" && getComputedStyle(this.panelTarget).position === "fixed") trapTabKey(event, this.panelTarget)
  }

  ownsEscape() {
    return this.hasPanelTarget && this.panelTarget.contains(document.activeElement)
  }

  escape(event) {
    if (!this.ownsEscape() || event.defaultPrevented || event.target.matches("select")) return
    this.close(event)
  }

  close(event) {
    event.preventDefault()
    if (!this.canLeave()) return
    this.frameTarget.removeAttribute("src")
    this.frameTarget.replaceChildren()
    this.row?.focus({ preventScroll: true })
  }
}
