import { Controller } from "@hotwired/stimulus"
import { escapeOwned } from "escape_owner"

// Turbo Drive keeps this module in the current tab. Carry only the position and
// the link to focus across a visit. The server owns the selection and the data.
let position

export default class extends Controller {
  static targets = ["row", "detail", "close", "action"]

  connect() {
    this.path = location.pathname
    const saved = position
    position = null
    this.frame = requestAnimationFrame(() => this.restore(saved))
  }

  disconnect() {
    cancelAnimationFrame(this.frame)
  }

  get selectedRow() {
    return this.rowTargets.find(link => link.hasAttribute("aria-current"))
  }

  remember({ detail: { url } }) {
    const row = this.rowTargets.find(link => link.href === url)
    const action = this.actionTargets.find(link => link.href === url)
    const closing = this.closeTargets.some(link => link.href === url)
    if (!row && !action && !closing) return

    const anchor = row || this.selectedRow
    position = {
      destination: action ? this.path : new URL(url).pathname,
      action: action?.href,
      panel: action && this.detailTarget.scrollTop,
      page: window.scrollY,
      row: anchor?.id,
      offset: anchor?.getClientRects().length ? anchor.getBoundingClientRect().top : null
    }
  }

  restore(saved) {
    if (saved?.destination === location.pathname) {
      const row = document.getElementById(saved.row)
      if (row?.getClientRects().length && saved.offset !== null) {
        window.scrollBy(0, row.getBoundingClientRect().top - saved.offset)
      } else if (saved.action) {
        window.scrollTo(0, saved.page)
      }
      if (!this.hasDetailTarget) {
        row?.focus({ preventScroll: true })
        row?.scrollIntoView({ block: "nearest" })
        return
      }
      const action = this.actionTargets.find(link => link.href === saved.action)
      if (action) {
        this.detailTarget.scrollTop = saved.panel
        action.focus({ preventScroll: true })
        action.scrollIntoView({ block: "nearest" })
        return
      }
      this.detailTarget.querySelector("h2").focus({ preventScroll: true })
    } else {
      this.selectedRow?.scrollIntoView({ block: "nearest" })
    }
  }

  toggle(event) {
    if (event.metaKey || event.ctrlKey || event.altKey || event.shiftKey) return
    if (event.target.closest("a") !== this.selectedRow) return
    event.preventDefault()
    this.closeLink?.click()
  }

  get closeLink() {
    return this.closeTargets.find(link => link.getClientRects().length)
  }

  ownsEscape() {
    return this.hasCloseTarget && (this.element.contains(document.activeElement) || document.activeElement === document.body)
  }

  close(event) {
    if (event.defaultPrevented || !this.ownsEscape()) return
    if (escapeOwned(this.application.controllers.filter(controller => controller !== this), document)) return
    event.preventDefault()
    this.closeLink?.click()
  }
}
