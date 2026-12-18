import { Pieces, Resampler } from "dictation/audio"

// One dictation, from the click to the last word: the microphone on one side, the
// line to the server on the other. Knows no page (neo_dictation_controller draws it);
// microphone and line are handed in, so it runs without either
// (spec/javascript/lib/dictation/dictation.test.js).
//
// * The microphone first. While the browser asks the person, nothing is opened at the
//   server or at the service.
// * It listens once the first sound is there, not once the microphone is open: until
//   then some time passes in which nothing is heard, and a person starts to speak when
//   the page says so.
// * What is said before the service is ready is kept and sent as soon as it is.
// * Ending it is a request, too: #stop resolves when the last words are there.

// For an answer of the server: its own limit for the service is ten seconds.
export const READY_MS = 15000
// The end of the last word is still in the microphone when somebody clicks.
export const TAIL_MS = 250
// A bit more than the server waits for the last words.
export const LAST_WORDS_MS = 7000

export class Dictation {
  // @param microphone [Function] (callbacks) -> a Microphone
  // @param line [Function] (onEvent) -> a Line
  // @param onState [Function] "connecting", "listening", "finishing"
  // @param onWords [Function] (text) the next words
  // @param onEnd [Function] (reason) once, the last call
  constructor({ microphone, line, onState, onWords, onEnd }) {
    this.microphone = microphone({ onSamples: (samples) => this.hear(samples), onLost: () => this.lost() })
    this.line = line((event) => this.told(event))
    this.onState = onState
    this.onWords = onWords
    this.onEnd = onEnd
    this.early = []
    this.ended = new Promise((resolve) => { this.resolve = resolve })
  }

  async start() {
    this.onState("connecting")
    try {
      await this.microphone.open()
    } catch (error) {
      return this.end(error.code || "microphone_failed")
    }
    if (this.over) return

    this.wait(READY_MS, "failed")
    this.line.open().catch(() => this.end("offline"))
  }

  // @return [Promise<String>] the reason it ended for, once it has
  stop() {
    if (this.over || this.stopping) return this.ended

    // Not a sound was heard yet: nothing was said.
    if (!this.listening) {
      this.end(this.reason || "done")
      return this.ended
    }
    this.stopping = true
    this.onState("finishing")
    setTimeout(() => this.silence(), TAIL_MS)
    return this.ended
  }

  // Thrown away, with whatever was on its way.
  cancel() {
    this.end("cancelled")
  }

  // --- from the microphone ----------------------------------------------------

  hear(samples) {
    if (this.over) return
    if (!this.listening) {
      this.listening = true
      this.onState("listening")
    }
    if (!this.pieces) return this.early.push(samples)

    this.pieces.push(this.resampler.push(samples)).forEach((piece) => this.line.audio(piece))
  }

  // What was said until then still comes.
  lost() {
    this.reason = "no_audio"
    this.stop()
  }

  // Nothing more is heard. The line may not be ready yet: #ready says the rest then.
  silence() {
    if (this.over) return

    this.microphone.close()
    this.silent = true
    if (this.pieces) this.finish()
  }

  finish() {
    this.pieces.rest().forEach((piece) => this.line.audio(piece))
    this.line.finish(this.pieces.count)
    this.wait(LAST_WORDS_MS, "failed")
  }

  // --- from the line ----------------------------------------------------------

  told(event) {
    if (this.over) return

    if (event.event === "ready") this.ready(event.sample_rate)
    if (event.event === "text") this.onWords(event.text)
    if (event.event === "refused") this.end(event.reason)
    if (event.event === "ended") this.end(event.reason === "done" ? this.reason || "done" : event.reason)
  }

  ready(sampleRate) {
    if (this.pieces) return

    clearTimeout(this.timer)
    this.resampler = new Resampler(this.microphone.sampleRate, sampleRate)
    this.pieces = new Pieces(sampleRate)
    // Batch by batch, as they were heard: the resampler and the pieces take a stream.
    const early = this.early
    this.early = null
    early.forEach((samples) => this.hear(samples))
    if (this.silent) this.finish()
  }

  // --- the end ----------------------------------------------------------------

  wait(milliseconds, reason) {
    clearTimeout(this.timer)
    this.timer = setTimeout(() => this.end(reason), milliseconds)
  }

  end(reason) {
    if (this.over) return

    this.over = true
    clearTimeout(this.timer)
    this.microphone.close()
    this.line.close()
    this.onEnd(reason)
    this.resolve(reason)
  }
}
