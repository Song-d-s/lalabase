import { Controller } from "@hotwired/stimulus"
import { escapeOwned } from "escape_owner"

// Each frame replacement starts a new billing at its heading. The list is a
// separate scroll container and must stay where the reader left it.
export default class extends Controller {
  static targets = ["size"]
  static values = { discard: String }

  connect() {
    this.rememberAddress()
    this.syncSize()
    this.element.closest(".column.content")?.scrollTo(0, 0)
    if (this.row?.matches(":focus-visible") || this.focusHiddenWithList) {
      this.element.querySelector("#billing-title").focus({ preventScroll: true })
    }
  }

  // A narrow split hides the list as soon as a row opens, so the row loses
  // its focus to the page before the billing arrives. Take it over here.
  // Only for a billing the frame fetched, never on a full page load.
  get focusHiddenWithList() {
    if (document.activeElement && document.activeElement !== document.body) return false
    if (!this.element.closest("turbo-frame")?.hasAttribute("src")) return false
    return this.row?.checkVisibility({ visibilityProperty: true }) === false
  }

  rememberAddress() {
    this.renderedURL = window.location.href
  }

  // layout-toggle owns the width, including its restoration across visits.
  syncSize() {
    if (!this.hasSizeTarget) return
    const button = this.sizeTarget
    const full = !!button.closest(".hide-list")
    button.title = full ? button.dataset.restoreLabel : button.dataset.expandLabel
    button.setAttribute("aria-label", button.title)
    const icon = button.querySelector("i")
    icon.classList.toggle("bi-arrows-angle-contract", full)
    icon.classList.toggle("bi-arrows-angle-expand", !full)
  }

  get row() {
    return this.element.closest(".billing-page")?.querySelector(`a[data-list-row-id-value="${this.element.dataset.billingId}"]`)
  }

  restoreFocus() {
    const lost = !document.activeElement || document.activeElement === document.body
    if (!lost && !this.element.contains(document.activeElement)) return
    const target = this.row || document.querySelector(".billing-list input[type=search]")
    target?.focus({ preventScroll: true })
  }

  // Row and tab switches bypass Turbo visits. The billing dialogs refresh
  // the page after saving, so decide before a dialog can write anything.
  guardSwitch(event) {
    if (event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return
    const leaves = "[data-list-row-id-value], [data-lane-close], [data-billing-views] a, " +
      "[data-billing-modal-url-param], .billing-list a[data-turbo=false], .billing-page [data-turbo-method]"
    if (event.target.closest(leaves)) this.guardVisit(event)
  }

  guardVisit(event) {
    const drafts = this.drafts
    if (!drafts.length) return
    if (window.confirm(this.discardValue)) {
      for (const field of drafts) {
        field.value = field.defaultValue
        field.dispatchEvent(new Event("input"))
      }
      return
    }

    event.preventDefault()
    event.stopImmediatePropagation()
    // On Back the address has already changed. Leave the declined destination
    // one step behind this entry, just like the membership workspace.
    if (event.type === "index-page:before-restore") history.pushState({ lane: true }, "", this.renderedURL)
  }

  get drafts() {
    return Array.from(this.element.querySelectorAll("textarea")).filter(field => field.value.trim() !== field.defaultValue.trim())
  }

  ownsEscape() {
    return this.drafts.length > 0
  }

  escape(event) {
    if (!this.ownsEscape() || escapeOwned(this.application.controllers.filter(c => c !== this), document)) return
    event.preventDefault()
    // The same confirmation as clicking the close button, after overlays.
    const close = this.element.querySelector("button[data-lane-close]") || this.element.closest(".mobile-detail-view")?.querySelector("a")
    close?.click()
  }
}
