// The line to the server for one dictation (DictationChannel): audio out, events in.
// One subscription on the cable connection of the page, opened when somebody speaks
// and gone afterwards.
//
// * A connection that breaks ends the dictation. The cable would come back by itself
//   and subscribe again, with the same words: that would be a second dictation at the
//   server with a hole in front of it, so the subscription is taken down at once.

export class Line {
  // @param cable  { subscribeTo(params, callbacks) }, of Turbo
  // @param params { organisation_id, recipient }
  // @param onEvent [Function] (event) one of the server's, or { event: "ended", reason: "offline" }
  constructor({ cable, params, onEvent }) {
    this.cable = cable
    this.params = params
    this.onEvent = onEvent
  }

  async open() {
    const subscription = await this.cable.subscribeTo(
      { channel: "DictationChannel", dictation: crypto.randomUUID(), ...this.params },
      {
        received: (event) => this.hear(event),
        // The server says why first; this is for an answer without a reason.
        rejected: () => this.hear({ event: "ended", reason: "failed" }),
        disconnected: () => this.hear({ event: "ended", reason: "offline" })
      }
    )
    this.subscription = subscription
    if (this.closed) this.close()
  }

  hear(event) {
    if (!this.closed) this.onEvent(event)
  }

  audio(piece) {
    this.subscription?.perform("audio", piece)
  }

  finish(count) {
    this.subscription?.perform("finish", { count })
  }

  // The end of the subscription is the end of the dictation at the server, whatever
  // state it is in.
  close() {
    this.closed = true
    this.subscription?.unsubscribe()
    this.subscription = null
  }
}
