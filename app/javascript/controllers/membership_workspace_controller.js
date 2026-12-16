import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["layout", "panel", "close"]

  // The new rows are already interactive before turbo:frame-load fires.
  // Waiting for that event can overwrite the next click's URL and focus.
  layoutTargetConnected(layout) {
    const url = new URL(layout.dataset.membershipWorkspaceUrl, window.location.href)
    this.renderedURL = url
    this.savingForm = null
    if (!this.listPath) {
      // Old activity bookmarks also render the member list.
      this.listPath = url.pathname
      if (this.listPath !== window.location.pathname) history.replaceState(history.state, "", url)
      return
    }

    history.replaceState(history.state, "", url)
    this.restoreFocus()
  }

  panelTargetConnected(element) {
    this.fitPanel()
    if (this.openingPanel) element.classList.add("members-lane--enter")
    this.openingPanel = false
  }

  fitPanel() {
    const panel = this.panelTarget
    if (getComputedStyle(panel).position === "sticky") {
      panel.style.setProperty("--members-lane-top", panel.getBoundingClientRect().top + "px")
    }
  }

  // Like the knowledge lane, keep selection in the URL without promoting
  // frame loads to Drive visits (which restore stale frame contents on Back).
  navigate(event) {
    const link = event.target.closest("a[href]")
    if (!link || link.dataset.turboFrame === "_top" || event.defaultPrevented || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return
    const url = new URL(link.href)
    if (url.origin !== window.location.origin || url.pathname !== this.listPath || url.hash) return
    event.preventDefault()
    if (!this.canLeave()) return

    this.focusId = link.dataset.returnFocus
    if (link.matches('[data-member-link][aria-current="true"], .members-lane__tabs a')) this.focusId = link.id
    this.openingPanel = !this.hasPanelTarget && ["user_id", "membership_id", "invitation_id"].some(key => url.searchParams.has(key))
    this.openedByPointer = event.detail > 0 || this.rowClick
    this.visit(url)
  }

  search(event) {
    event.preventDefault()
    this.focusId = event.target.querySelector('input[type="search"]')?.id
    const url = new URL(event.target.action)
    url.search = new URLSearchParams(new FormData(event.target)).toString()
    this.visit(url)
  }

  // One history entry for the open detail. Back leaves the comparison and
  // returns to the list even after switching people, tabs or activity pages.
  visit(url) {
    // Closing an unchanged list takes us back to its existing entry. This
    // also makes Forward reopen the last member and tab we were looking at.
    if (this.hasPanelTarget && url.href === this.openedFrom) {
      history.back()
      return
    }
    if (this.openingPanel) this.openedFrom = window.location.href
    if (url.href !== window.location.href) {
      // Keep Turbo's restoration identifier so Back from another page
      // can load this address even when the workspace is no longer mounted.
      if (this.hasPanelTarget) history.replaceState(history.state, "", url)
      else window.Turbo.session.history.push(url)
    }
    this.loadFrame()
  }

  restore(event) {
    const leave = this.canLeave()
    if (leave && window.location.pathname !== this.listPath) return

    // Turbo may already have started restoring the page on popstate.
    // Let only the workspace render a change within this list.
    const visit = window.Turbo.navigator.currentVisit
    if (visit?.action === "restore") {
      // cancel() stops rendering, but only a completed Drive visit would
      // clear the page's busy state. The frame manages its own indicator.
      visit.cancel()
      visit.adapter.hideVisitProgressBar()
      document.documentElement.removeAttribute("aria-busy")
      document.documentElement.removeAttribute("data-turbo-visit-direction")
    }
    event.stopImmediatePropagation()
    if (!leave) {
      // popstate fires after the browser moved. Preserve the declined
      // destination on the stack so Back can be tried again.
      window.Turbo.session.history.push(this.renderedURL)
      return
    }
    this.focusId = this.hasCloseTarget ? this.closeTarget.dataset.returnFocus : null
    this.openedFrom = this.hasPanelTarget ? null : this.renderedURL.href
    this.loadFrame()
  }

  loadFrame() {
    if (this.element.src === window.location.href) this.element.reload()
    else this.element.src = window.location.href
  }

  restoreFocus() {
    const root = this.hasPanelTarget ? this.panelTarget : this.layoutTarget
    const control = this.focusId && document.getElementById(this.focusId)
    if (control && root.contains(control)) control.focus({ preventScroll: true })
    else if (this.openedByPointer && this.hasPanelTarget) this.panelTarget.focus({ preventScroll: true })
    else if (this.hasCloseTarget) this.visibleClose?.focus({ preventScroll: true })
    else if (this.focusId) this.layoutTarget.focus({ preventScroll: true })
    this.focusId = null
    this.openedByPointer = false
  }

  get visibleClose() {
    return this.closeTargets.find(link => link.getClientRects().length)
  }

  openWithSpace(event) {
    if (!event.target.matches("[data-member-link]")) return
    event.preventDefault()
    event.target.click()
  }

  switchTab(event) {
    if (event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return
    const links = Array.from(event.currentTarget.querySelectorAll("a"))
    const index = links.indexOf(event.target)
    if (index < 0) return
    const next = { ArrowRight: (index + 1) % links.length, ArrowLeft: index - 1, Home: 0, End: -1 }[event.key]
    if (next === undefined) return
    event.preventDefault()
    if (links.at(next) !== event.target) links.at(next).click()
  }

  openRow(event) {
    if (event.target.closest("a, button, select, form, details") || window.getSelection()?.toString()) return
    const link = event.currentTarget.querySelector("[data-member-link]")
    if (!link) return
    this.rowClick = true
    link.click()
    this.rowClick = false
  }

  get draft() {
    const form = this.element.querySelector("form[data-membership-draft]")
    if (!form || form === this.savingForm) return
    const fields = form.querySelectorAll("select[data-previous-value]")
    if (Array.from(fields).some(field => field.value !== field.dataset.previousValue)) return form
  }

  canLeave() {
    const form = this.draft
    if (!form) return true
    if (!window.confirm(form.dataset.discardConfirm)) return false
    form.reset()
    return true
  }

  guardVisit(event) {
    if (!this.canLeave()) event.preventDefault()
  }

  guardUnload(event) {
    if (!this.draft) return
    event.preventDefault()
    event.returnValue = true
  }

  guardSubmit(event) {
    if (event.target.hasAttribute("data-membership-draft") || this.canLeave()) return
    event.preventDefault()
    event.stopImmediatePropagation()
  }

  saving({ target }) {
    this.savingForm = target
    this.focusId = target.querySelector("select, button")?.id
    if (target.querySelector('input[name="_method"][value="delete"]')) {
      const selected = this.layoutTarget.querySelector(".members-row--selected")
      const neighbor = selected?.nextElementSibling || selected?.previousElementSibling
      this.focusId = neighbor?.querySelector("[data-member-link]")?.id || "members-list"
    }
  }

  finished({ target, detail }) {
    // A failed request can leave the same form in the DOM. Guard the next
    // choice even if the previous one never received a server response.
    if (this.savingForm === target && !detail.success) this.savingForm = null
  }

  // The activity filter and statistics take Escape before the surrounding detail.
  ownsEscape() {
    return this.element.contains(document.activeElement) && this.hasCloseTarget
  }

  closeMenu(event) {
    if (!event.currentTarget.open) return
    event.stopPropagation()
    event.currentTarget.open = false
    event.currentTarget.querySelector("summary").focus()
  }

  closePanel(event) {
    if (event.target.closest("select, details[open]")) return
    this.visibleClose?.click()
  }

  async copyLink(event) {
    const button = event.currentTarget
    const label = button.textContent
    button.disabled = true
    try {
      const result = fetch(button.dataset.url, { headers: { Accept: "application/json" }, cache: "no-store" })
        .then(response => {
          if (!response.ok) throw new Error("Invitation unavailable")
          return response.json()
        }).then(data => data.url)
      // Passing a promised Blob preserves Safari's user activation across the fetch.
      if (navigator.clipboard?.write && window.ClipboardItem) {
        await navigator.clipboard.write([new ClipboardItem({ "text/plain": result.then(url => new Blob([url], { type: "text/plain" })) })])
      } else if (navigator.clipboard?.writeText) {
        await navigator.clipboard.writeText(await result)
      } else {
        await result
        throw new Error("Clipboard unavailable")
      }
      button.textContent = button.dataset.copied
    } catch {
      button.textContent = button.dataset.error
    } finally {
      button.disabled = false
      setTimeout(() => { if (button.isConnected) button.textContent = label }, 2500)
    }
  }
}
