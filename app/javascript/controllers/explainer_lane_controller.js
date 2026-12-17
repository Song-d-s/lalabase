import { Controller } from "@hotwired/stimulus"
import { getCSRFToken } from "filter_bar/utils"

// The lane that explains a page (the API tokens): the "?" of the head opens and closes
// it, its own cross closes it. The server draws it as the reader left it; the look of both
// states is CSS on the open value (components/personal_access_tokens.css).
export default class extends Controller {
  static targets = ["trigger"]
  static values = { open: Boolean, url: String, preference: String }

  toggle() {
    this.#show(!this.openValue)
  }

  // The cross leaves with the lane, so the focus goes to what brings it back.
  close() {
    this.#show(false)
    this.triggerTarget.focus({ preventScroll: true })
  }

  #show(open) {
    this.openValue = open
    this.triggerTarget.setAttribute("aria-expanded", String(open))
    this.#remember(open)
  }

  // Not remembered is no reason to keep the lane from moving: it comes back as it was
  // the next time.
  async #remember(open) {
    try {
      await fetch(this.urlValue, {
        method: "PATCH",
        keepalive: true,
        headers: { "Content-Type": "application/json", Accept: "application/json", "X-CSRF-Token": getCSRFToken() },
        body: JSON.stringify({ preferences: { [this.preferenceValue]: open ? "open" : "closed" } })
      })
    } catch (error) {
      console.error("The state of the explainer was not saved:", error)
    }
  }
}
