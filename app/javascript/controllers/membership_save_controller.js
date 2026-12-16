import { Controller } from "@hotwired/stimulus"

// The list always shows the confirmed role. Only "Apply role" submits a draft.
export default class extends Controller {
  static targets = ["status", "role", "summary", "description", "adminWarning", "pending"]
  static values = { saving: String, unconfirmed: String }

  roleChanged() {
    this.statusTarget.hidden = true
    this.renderRole()
  }

  renderRole() {
    const role = this.roleTarget
    const option = role.selectedOptions[0]
    const pending = role.value !== role.dataset.previousValue

    this.descriptionTarget.textContent = option.dataset.description || ""
    this.summaryTarget.textContent = pending ? option.dataset.change : ""
    this.adminWarningTarget.hidden = !pending || option.dataset.admin !== "true"
    for (const section of this.pendingTargets) section.hidden = !pending
  }

  reset() {
    // The browser restores the selected option after dispatching reset.
    requestAnimationFrame(() => {
      if (!this.element.isConnected) return
      this.renderRole()
      this.roleTarget.focus({ preventScroll: true })
    })
  }

  saving() {
    this.element.disabled = true
    this.show(this.savingValue, "arrow-repeat inline-block motion-safe:animate-spin")
  }

  finished({ target, detail }) {
    // Successful saves and validation errors both render a fresh lane.
    if (detail.success || detail.fetchResponse?.statusCode === 422) return

    this.element.disabled = false
    this.show(this.unconfirmedValue, "exclamation-triangle", true)
    if (target === this.roleTarget.form) target.reset()
    else target.querySelector("button")?.focus({ preventScroll: true })
  }

  show(message, iconName, failed = false) {
    const icon = document.createElement("i")
    icon.className = "me-1 bi bi-" + iconName
    icon.setAttribute("aria-hidden", "true")
    const status = this.statusTarget
    status.hidden = false
    status.setAttribute("role", failed ? "alert" : "status")
    status.classList.toggle("members-danger", failed)
    status.classList.toggle("text-muted", !failed)
    status.replaceChildren(icon, document.createTextNode(message))
  }
}
