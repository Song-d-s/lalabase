import { Controller } from "@hotwired/stimulus"
import { snapshotEntries, VOLATILE_FIELDS } from "form_snapshot"

// Country-driven field behaviour on the billing form
// (doc/billing_stammdaten_plan.md §9).
//
// Every list arrives as a value from Accounts::BillingRules and the countries
// gem — none of them is restated here. A copy in JavaScript would be a second
// place to maintain a rule that is a tax statement (E11), and the two would
// drift the first time a country changes sides.
//
// The server validates in the :billing context. Here we show the applicable
// fields and protect their unsaved values when someone leaves the page.
export default class extends Controller {
  static targets = [
    "country", "regionBlock", "regionField",
    "vatBlock", "vatField", "vatRequiredMarker", "vatRequiredHint"
  ]

  static values = {
    regionCountries: Array,
    vatOfferedCountries: Array,
    vatRequiredCountries: Array,
    subdivisions: Object,
    blankOption: String,
    discard: String,
    logout: String,
    unsaved: Boolean
  }

  connect() {
    // Sync only — the server already rendered the subdivision list for the
    // stored country, so rebuilding it here would throw the saved value away
    // on every page load.
    this.sync()
    this.stored = this.snapshot()
    this.editURL = window.location.href
    this.editState = history.state
  }

  snapshot() {
    return snapshotEntries(new FormData(this.element), { ignore: VOLATILE_FIELDS })
  }

  get changed() {
    // A server-side validation failure re-renders the submitted values, not
    // the saved ones. That form is already dirty when it connects.
    return this.unsavedValue || this.snapshot() !== this.stored
  }

  submitting() {
    this.submitted = this.snapshot()
    // Keep an incoming validation response from overwriting newer edits.
    // Inert fields remain part of the FormData snapshot.
    this.element.inert = true
  }

  submittedResponse({ detail: { fetchResponse } }) {
    // A validation response replaces the form. Turbo can finish the request
    // before rendering it. On a network failure the existing form stays.
    if (fetchResponse?.statusCode !== 422) this.element.inert = false
  }

  // The redirect from a successful save proposes a Turbo visit. Do not
  // silence the guard while the request is in flight or after a failure.
  response({ detail: { fetchResponse } }) {
    if (fetchResponse.succeeded && fetchResponse.redirected && fetchResponse.location.href === this.element.action) {
      this.stored = this.submitted
      this.unsavedValue = false
    }
  }

  guardVisit(event) {
    if (this.changed && !window.confirm(this.discardValue)) event.preventDefault()
  }

  // Turbo sends the logout DELETE before it proposes the redirect.
  guardLogout(event) {
    const link = event.target.closest("a[data-turbo-method]")
    if (link?.pathname !== this.logoutValue || !this.changed) return
    if (window.confirm(this.discardValue)) {
      this.stored = this.snapshot()
      this.unsavedValue = false
      return
    }
    event.preventDefault()
    event.stopImmediatePropagation()
  }

  // Back/Forward bypass turbo:before-visit. Undo a declined move without
  // dropping Forward. Neither leg should replace the current form.
  guardHistory(event) {
    if (this.restoring && window.location.href === this.editURL) {
      this.restoring = false
      this.keepForm(event)
      return
    }
    if (!this.changed || window.confirm(this.discardValue)) return

    this.keepForm(event)
    const delta = this.editState?.turbo?.restorationIndex - event.state?.turbo?.restorationIndex
    if (delta) {
      this.restoring = true
      history.go(delta)
    } else {
      history.pushState(this.editState, "", this.editURL)
    }
  }

  keepForm(event) {
    event.stopImmediatePropagation()
    // As in the members workspace, Turbo may already have started the
    // restore visit on this very popstate. Stop its pending render too.
    const visit = window.Turbo.navigator.currentVisit
    if (visit?.action !== "restore") return
    visit.cancel()
    visit.adapter.hideVisitProgressBar()
    document.documentElement.removeAttribute("aria-busy")
    document.documentElement.removeAttribute("data-turbo-visit-direction")
  }

  guardUnload(event) {
    if (!this.changed) return
    event.preventDefault()
    event.returnValue = true
  }

  countryChanged() {
    this.rebuildRegionOptions()
    this.sync()
    if (!this.regionCountriesValue.includes(this.country)) this.clearError(this.regionFieldTarget)
    if (!this.vatRequiredCountriesValue.includes(this.country) && !this.vatFieldTarget.value) {
      this.clearError(this.vatFieldTarget)
    }
  }

  clearError(field) {
    if (field.getAttribute("aria-invalid") !== "true") return
    field.setAttribute("aria-invalid", "false")
    document.getElementById(field.getAttribute("aria-describedby"))?.querySelector("[data-billing-error]")?.remove()
    if (!this.element.querySelector("[aria-invalid=true]")) this.element.querySelector("[role=alert]")?.remove()
  }

  sync() {
    const country = this.country

    this.toggleBlock(this.regionBlockTarget, this.regionFieldTarget,
                     this.regionCountriesValue.includes(country))

    const vatOffered = this.vatOfferedCountriesValue.includes(country)
    this.toggleBlock(this.vatBlockTarget, this.vatFieldTarget, vatOffered)

    // The asterisk and the explanation travel together: the field is offered
    // for GB and CH too, where it is optional, so the marker alone would
    // silently claim otherwise.
    const vatRequired = vatOffered && this.vatRequiredCountriesValue.includes(country)
    this.vatRequiredMarkerTarget.classList.toggle("hidden", !vatRequired)
    this.vatRequiredHintTarget.classList.toggle("hidden", !vatRequired)
  }

  // Hidden means "does not apply to this country", so the field must not carry
  // a leftover value into the request either: a New York state on a German
  // address, or a French VAT ID under a US one, would be stored invisibly and
  // could never be corrected through this form.
  toggleBlock(block, field, shown) {
    block.classList.toggle("hidden", !shown)
    if (!shown) field.value = ""
  }

  rebuildRegionOptions() {
    const options = this.subdivisionsValue[this.country] || []

    this.regionFieldTarget.replaceChildren(
      new Option(this.blankOptionValue, ""),
      ...options.map(([label, code]) => new Option(label, code))
    )
  }

  get country() {
    return this.countryTarget.value
  }
}
