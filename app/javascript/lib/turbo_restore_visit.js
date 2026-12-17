// A page that keeps itself on Back (a draft it asked about, a list that renders
// its own history) handles popstate before Turbo renders. Turbo may already
// have started its restore visit on that very popstate: cancel() stops the
// render, but only a completed Drive visit would clear the busy state and the
// progress bar, so those are cleared here as well.
//
// The one place that reaches into Turbo's navigator for this
// (membership_workspace_controller, billing_form_controller).
export function cancelRestoreVisit(turbo = window.Turbo) {
  const visit = turbo?.navigator?.currentVisit
  if (visit?.action !== "restore") return false

  visit.cancel()
  visit.adapter.hideVisitProgressBar()
  document.documentElement.removeAttribute("aria-busy")
  document.documentElement.removeAttribute("data-turbo-visit-direction")
  return true
}
