import { Controller } from "@hotwired/stimulus"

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

  #wanted = null
  #saving = null

  #show(open) {
    this.openValue = open
    this.triggerTarget.setAttribute("aria-expanded", String(open))
    this.#wanted = open
    this.#saving ??= this.#remember()
  }

  // One save at a time, always of the state the reader left last. Two quick clicks sent
  // side by side could commit in either order, and the page then came back in the state
  // of the first. Not remembered is no reason to keep the lane from moving: it comes back
  // as it was the next time.
  async #remember() {
    let saved
    while (saved !== this.#wanted) {
      saved = this.#wanted
      try {
        const response = await fetch(this.urlValue, {
          method: "PATCH",
          keepalive: true,
          headers: { "Content-Type": "application/json", Accept: "application/json", "X-CSRF-Token": document.querySelector("meta[name='csrf-token']")?.content },
          body: JSON.stringify({ preferences: { [this.preferenceValue]: saved ? "open" : "closed" } })
        })
        if (!response.ok) console.error("The state of the explainer was not saved:", response.status)
      } catch (error) {
        console.error("The state of the explainer was not saved:", error)
      }
    }
    this.#saving = null
  }
}
