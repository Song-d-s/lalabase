import { Controller } from "@hotwired/stimulus"
import { cable } from "@hotwired/turbo-rails"
import { Dictation } from "dictation/dictation"
import { fieldFor } from "dictation/field"
import { Line } from "dictation/line"
import { Microphone } from "dictation/microphone"
import { gapNeeded, joined } from "dictation/text"
import { sourceFor } from "translate_draft"

// The microphone button of a field (the markup is Neo::Dictation::ControlComponent,
// PanelComponent and SourceComponent): somebody speaks, and the words appear at the
// caret while they do. Mounted on the FORM, beside the form's own controllers: it needs
// the field, the button and the form's submit.
//
// The course of a dictation is lib/dictation/dictation.js; this file is the page around
// it: whose speech recognition listens, what the person is told, and where the words go.
//
// * The SOURCE says whose service listens, as for the translate button: the service of
//   the organisation the form writes in, and of no other (sourceFor). Where the form has
//   a choice of the organisation, a dictation ends when that choice changes.
// * Before the first word goes to a service this browser has not named yet, the page
//   names it and waits for a yes. After that a click starts at once, and the line says
//   while somebody speaks where it goes.
// * Where the organisation has no live speech recognition the button is there all the
//   same, and a click says why.
// * The form is not sent while somebody speaks: "send" ends the dictation, waits for the
//   last words and sends then. A dictation that broke off is not sent by itself.
// * One dictation in a page: starting one ends another.
// * A microphone never outlives its form. Whatever takes the form away (a visit, an
//   answer of the server, a closed lane) closes it.
const ACCEPTED_KEY = "lalabase.dictation.recipient"
const STARTED = "neo-dictation:started"

export default class extends Controller {
  static targets = ["field", "button", "time", "line", "consent", "consentText", "start", "notice", "source", "choice", "rest"]

  initialize() {
    this.holdSubmit = this.holdSubmit.bind(this)
    this.otherStarted = this.otherStarted.bind(this)
    this.settle = this.settle.bind(this)
    this.leave = this.leave.bind(this)
    this.typed = this.typed.bind(this)
  }

  connect() {
    // In front of every listener of the form itself.
    this.element.addEventListener("submit", this.holdSubmit, true)
    this.element.addEventListener("neo-translate:before", this.settle)
    this.element.addEventListener("keydown", this.typed)
    window.addEventListener(STARTED, this.otherStarted)
    window.addEventListener("pagehide", this.leave)
    // A page that comes back from Turbo's cache was drawn while somebody spoke.
    this.showState("idle")
    this.showLine("")
    this.closeConsent()
    this.closeNotice()
  }

  disconnect() {
    this.element.removeEventListener("submit", this.holdSubmit, true)
    this.element.removeEventListener("neo-translate:before", this.settle)
    this.element.removeEventListener("keydown", this.typed)
    window.removeEventListener(STARTED, this.otherStarted)
    window.removeEventListener("pagehide", this.leave)
    this.leave()
  }

  fieldTargetConnected(element) {
    this.field = fieldFor(element)
  }

  fieldTargetDisconnected() {
    this.leave()
  }

  // The organisation's part of the form went, or another organisation was chosen.
  sourceTargetDisconnected() {
    this.moved()
  }

  choiceChanged() {
    this.moved()
  }

  moved() {
    this.dictation?.stop()
    this.closeConsent()
    this.closeNotice()
  }

  // --- the button --------------------------------------------------------------

  toggle(event) {
    if (this.dictation) return this.dictation.stop()

    this.showLine("")
    const { kind, source } = this.currentSource()
    // The part of the organisation chosen is on its way: nobody to name yet.
    if (kind === "waiting") return
    if (!source) return this.showEnding("missing_organisation")
    if (source.dataset.available !== "true") return this.toggleNotice(source)
    if (this.accepted() !== source.dataset.recipient) return this.toggleConsent(source)

    this.begin(source, event)
  }

  // The yes to the service that was named. Said to the one that is named now.
  accept(event) {
    const { source } = this.currentSource()
    this.closeConsent()
    if (!source) return

    this.remember(source.dataset.recipient)
    this.begin(source, event)
  }

  decline() {
    this.closeConsent()
    this.buttonTarget.focus()
  }

  begin(source, event) {
    // A translation is on its way into the field.
    if (this.fieldTarget.readOnly) return

    window.dispatchEvent(new CustomEvent(STARTED, { detail: this }))
    this.recordingText = source.dataset.recordingText
    this.wrote = false
    const dictation = new Dictation({
      microphone: (callbacks) => new Microphone({ worklet: this.buttonTarget.dataset.workletUrl, ...callbacks }),
      line: (onEvent) => new Line({
        cable, onEvent, params: { organisation_id: source.dataset.organisation, recipient: source.dataset.recipient }
      }),
      onState: (state) => this.showState(state),
      onWords: (words) => this.write(words),
      onEnd: (reason) => this.ended(reason)
    })
    this.dictation = dictation
    // With a mouse the caret goes into the field, so the person can write on and send
    // with the keyboard. Not on a phone, where the keyboard would cover the page, and
    // not for somebody who pressed the button with a key: they stop it with the same.
    if (event.detail > 0 && window.matchMedia("(hover: hover) and (pointer: fine)").matches) this.field.enter()
    dictation.start()
  }

  ended(reason) {
    this.dictation = null
    if (reason === "cancelled") return

    if (this.wrote) this.field.insert((place) => (gapNeeded(place) ? " " : ""))
    this.showState("idle")
    if (reason === "done") this.showLine("")
    else this.showEnding(reason)
  }

  write(words) {
    this.field.insert(({ before }) => {
      const text = joined(words, { before, first: !this.wrote })
      if (text !== "") this.wrote = true
      return text
    })
  }

  // --- what must wait for the last words -----------------------------------------

  holdSubmit(event) {
    if (!this.dictation) return

    event.stopImmediatePropagation()
    // Somebody else holds it already and sends it again by themselves (the upload of
    // a file): then only the words are waited for.
    const theirs = event.defaultPrevented
    event.preventDefault()
    if (this.held) return

    this.held = true
    const submitter = event.submitter
    this.dictation.stop().then((reason) => {
      this.held = false
      if (reason === "done" && !theirs && this.element.isConnected) this.element.requestSubmit(submitter)
    })
  }

  // The translate button is about to read the field.
  settle(event) {
    this.showLine("")
    if (this.dictation) event.detail.wait.push(this.dictation.stop())
  }

  otherStarted(event) {
    if (event.detail !== this) this.dictation?.stop()
  }

  leave() {
    this.dictation?.cancel()
  }

  // --- whose service -------------------------------------------------------------

  currentSource() {
    const chosen = this.hasChoiceTarget ? this.choiceTarget.value : undefined
    const state = sourceFor(chosen, this.sourceTargets.map((source) => source.dataset.organisation))
    return { kind: state.kind, source: state.kind === "ready" ? this.sourceTargets[state.index] : null }
  }

  // Storage can be shut (private mode, a policy): the page asks every time then.
  accepted() {
    try { return window.localStorage.getItem(ACCEPTED_KEY) } catch { return null }
  }

  remember(recipient) {
    try { window.localStorage.setItem(ACCEPTED_KEY, recipient) } catch { /* see above */ }
  }

  toggleConsent(source) {
    if (!this.consentTarget.classList.contains("hidden")) return this.closeConsent()

    this.closeNotice()
    this.consentTextTarget.textContent = source.dataset.consentText
    this.open(this.consentTarget)
    this.startTarget.focus()
  }

  closeConsent() {
    if (this.hasConsentTarget) this.close(this.consentTarget)
  }

  toggleNotice(source) {
    if (!this.noticeTarget.classList.contains("hidden")) return this.closeNotice()

    const template = source.querySelector("template")
    this.noticeTarget.replaceChildren(template ? template.content.cloneNode(true) : "")
    this.open(this.noticeTarget)
  }

  closeNotice() {
    if (!this.hasNoticeTarget) return

    this.close(this.noticeTarget)
    this.noticeTarget.replaceChildren()
  }

  open(part) {
    part.classList.remove("hidden")
    this.buttonTarget.setAttribute("aria-expanded", "true")
    // The reply field stands at the foot of the page, and this opens below it.
    part.scrollIntoView({ block: "nearest" })
  }

  close(part) {
    part.classList.add("hidden")
    if (this.hasButtonTarget) this.buttonTarget.removeAttribute("aria-expanded")
  }

  // --- what the person sees --------------------------------------------------------

  // "idle", "connecting", "listening", "finishing". The button holds every sign of it,
  // and its state picks one (Neo::Dictation::ControlComponent).
  showState(state) {
    clearInterval(this.clock)
    if (!this.hasButtonTarget) return

    const button = this.buttonTarget
    const name = state === "idle" ? button.dataset.idleLabel : button.dataset.stopLabel
    button.dataset.state = state
    button.setAttribute("aria-label", name)
    button.title = name
    button.setAttribute("aria-busy", String(state === "connecting" || state === "finishing"))
    if (state === "connecting") this.showLine(this.text("connecting"))
    if (state === "finishing") this.showLine(this.text("finishing"))
    if (state === "listening") {
      this.showLine(this.recordingText)
      this.startClock()
    }
  }

  startClock() {
    if (!this.hasTimeTarget) return

    const since = Date.now()
    const draw = () => {
      const seconds = Math.floor((Date.now() - since) / 1000)
      this.timeTarget.textContent = `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, "0")}`
    }
    draw()
    this.clock = setInterval(draw, 500)
  }

  // While the line says something, what else stands in its place steps back
  // (`rest`), so the button somebody just pressed does not move.
  showLine(text, { error = false } = {}) {
    if (!this.hasLineTarget) return

    this.lineTarget.textContent = text
    this.lineTarget.classList.toggle("hidden", text === "")
    this.lineTarget.classList.toggle("text-red-700", error)
    this.restTargets.forEach((rest) => rest.classList.toggle("hidden", text !== ""))
    this.complaint = error
  }

  showEnding(reason) {
    this.showLine(this.text(reason) || this.text("failed"), { error: true })
  }

  // A complaint stands until the person goes on.
  typed() {
    if (this.complaint) this.showLine("")
  }

  text(name) {
    return JSON.parse(this.lineTarget.dataset.texts)[name] || ""
  }
}
