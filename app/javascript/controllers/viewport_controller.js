import { Controller } from "@hotwired/stimulus"
// Bare specifier, NEVER a relative "../lib/breakpoints" import: relative paths bypass
// importmap resolution and 404 on the undigested URL in production.
import { MOBILE_BREAKPOINT } from "breakpoints"

// Switches between mobile and desktop layout by reloading the page with the appropriate viewport param
export default class extends Controller {
  static values = {
    // Lists with a detail column can use a wider breakpoint than the mobile shell.
    breakpoint: { type: Number, default: MOBILE_BREAKPOINT },
    currentMode: { type: String, default: "desktop" },
    initialOnly: Boolean,
    debounce: { type: Number, default: 200 }
  }

  connect() {
    this.handleResize = this.handleResize.bind(this)
    this.pending = null
    this.pendingTarget = null
    if (!this.initialOnlyValue) window.addEventListener("resize", this.handleResize)
    // A page drawn for the other width is replaced at once. Only a resize is waited out
    // (debounce): until 2026-12-17 the page that had just opened waited as well, and took
    // clicks for 200 ms that its replacement threw away.
    this._maybeSwitch(0)
  }

  disconnect() {
    window.removeEventListener("resize", this.handleResize)
    if (this.pending) {
      clearTimeout(this.pending)
      this.pending = null
      this.pendingTarget = null
    }
  }

  handleResize() {
    this._maybeSwitch(this.debounceValue)
  }

  _maybeSwitch(delay) {
    const actual = this._detectState()
    if (actual === this.currentModeValue || actual === this.pendingTarget) {
      return
    }

    if (this.pending) {
      clearTimeout(this.pending)
    }

    this.pendingTarget = actual
    this.pending = setTimeout(() => {
      const url = new URL(window.location.href)
      url.searchParams.set('viewport', actual)
      if (window.Turbo) {
        window.Turbo.visit(url.toString(), { action: 'replace' })
      } else {
        window.location.href = url.toString()
      }
    }, delay)
  }

  _detectState() {
    return window.innerWidth < this.breakpointValue ? 'mobile' : 'desktop'
  }
}
