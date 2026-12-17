import { Controller } from "@hotwired/stimulus"

// The total below the budget and the buffer of an organisation: what is saved,
// and once one of the two was edited, what it will be after saving.
export default class extends Controller {
  static targets = ["field", "total"]

  connect() {
    this.draw()
  }

  draw() {
    const { pendingLabel, currentLabel, invalidLabel } = this.totalTarget.dataset
    const fields = this.fieldTargets
    if (fields.some(field => !field.validity.valid)) {
      this.totalTarget.textContent = invalidLabel
      return
    }
    const limit = fields.reduce((sum, field) => sum + Number(field.value || field.dataset.default), 0)
    const template = fields.some(field => field.value !== field.dataset.original) ? pendingLabel : currentLabel
    const language = this.element.closest("[lang]").lang
    this.totalTarget.textContent = template.replace("%{limit}", limit.toLocaleString(language))
  }
}
