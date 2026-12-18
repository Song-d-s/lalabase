// What: the course of one dictation (lib/dictation/dictation.js) between a microphone
//   and a line to the server, both stand-ins here.
// Type: node:test with mocked timers; the browser and the cable are covered by
//   spec/system/dictation_spec.rb.
// Why:  everything here happens between two clicks and in an order nobody controls:
//   the person speaks before the service is ready, stops before it is ready, pulls the
//   headset, or the server hangs up. Each of them must close the microphone, and lose
//   no word that was already said.
import { test, mock } from "node:test"
import assert from "node:assert/strict"
import { Dictation, LAST_WORDS_MS, READY_MS, TAIL_MS } from "../../../../app/javascript/lib/dictation/dictation.js"

mock.timers.enable({ apis: ["setTimeout"] })
const settle = () => new Promise((resolve) => setImmediate(resolve))

function setUp({ refuse, opens = Promise.resolve() } = {}) {
  const seen = { states: [], words: [], ends: [], sent: [], finished: [], opened: 0, microphoneClosed: 0, lineClosed: 0 }
  const parts = {}
  const dictation = new Dictation({
    microphone: (callbacks) => {
      parts.microphone = {
        sampleRate: 16000, ...callbacks,
        open: async () => { await opens; if (refuse) throw Object.assign(new Error("no"), { code: refuse }) },
        close: () => { seen.microphoneClosed += 1 }
      }
      return parts.microphone
    },
    line: (onEvent) => {
      parts.tell = onEvent
      return {
        open: async () => { seen.opened += 1 },
        audio: (piece) => seen.sent.push(piece),
        finish: (count) => seen.finished.push(count),
        close: () => { seen.lineClosed += 1 }
      }
    },
    onState: (state) => seen.states.push(state),
    onWords: (words) => seen.words.push(words),
    onEnd: (reason) => seen.ends.push(reason)
  })
  const speak = (seconds) => parts.microphone.onSamples(new Float32Array(16000 * seconds).fill(0.1))
  const ready = () => parts.tell({ event: "ready", sample_rate: 16000 })
  return { dictation, seen, speak, ready, tell: (event) => parts.tell(event), lose: () => parts.microphone.onLost() }
}

const seconds = (sent) => sent.reduce((sum, { pcm }) => sum + Buffer.from(pcm, "base64").length / 32000, 0)

test("speaks, hears the words, and ends with the last ones", async () => {
  const { dictation, seen, speak, ready, tell } = setUp()
  await dictation.start()
  ready()
  speak(0.5)
  assert.deepEqual(seen.states, ["connecting", "listening"])
  tell({ event: "text", text: "Guten" })

  const stopped = dictation.stop()
  speak(0.1)
  mock.timers.tick(TAIL_MS)
  assert.equal(seen.microphoneClosed, 1)
  assert.deepEqual(seen.finished, [seen.sent.length])
  assert.ok(Math.abs(seconds(seen.sent) - 0.6) < 0.001)

  tell({ event: "text", text: " Morgen" })
  tell({ event: "ended", reason: "done" })
  assert.equal(await stopped, "done")
  assert.deepEqual(seen.words, ["Guten", " Morgen"])
  assert.deepEqual(seen.ends, ["done"])
  assert.equal(seen.lineClosed, 1)
})

test("asks the server nothing while the browser asks the person, and nothing after a no", async () => {
  let allow
  const waiting = setUp({ opens: new Promise((resolve) => { allow = resolve }) })
  const started = waiting.dictation.start()
  await settle()
  assert.equal(waiting.seen.opened, 0)
  allow()
  await started
  assert.equal(waiting.seen.opened, 1)

  const refused = setUp({ refuse: "microphone_denied" })
  await refused.dictation.start()
  assert.deepEqual([refused.seen.opened, refused.seen.ends], [0, ["microphone_denied"]])
})

test("keeps what is said before the service is ready, and sends it first", async () => {
  const { dictation, seen, speak, ready } = setUp()
  await dictation.start()
  speak(1.2)
  assert.equal(seen.sent.length, 0)
  ready()

  assert.deepEqual(seen.sent.map(({ number }) => number), [0, 1, 2])
  assert.ok(seconds(seen.sent) > 1.15)
})

test("sends a word said and ended before the service is ready", async () => {
  const { dictation, seen, speak, ready, tell } = setUp()
  await dictation.start()
  speak(0.4)
  dictation.stop()
  mock.timers.tick(TAIL_MS)
  assert.deepEqual([seen.finished, seen.microphoneClosed], [[], 1])

  ready()
  assert.ok(seconds(seen.sent) > 0.39)
  assert.deepEqual(seen.finished, [seen.sent.length])
  tell({ event: "ended", reason: "done" })
  assert.deepEqual(seen.ends, ["done"])
})

test("ends at once when it is stopped before the microphone is open", async () => {
  const { dictation, seen } = setUp({ opens: new Promise(() => {}) })
  dictation.start()
  assert.equal(await dictation.stop(), "done")
  assert.equal(seen.opened, 0)
})

// An open microphone hears nothing for some time. A page that says "speak" in that time
// loses the first words, and a message sent in it went without any (2026-12-17).
test("listens once the first sound is there, not once the microphone is open", async () => {
  const { dictation, seen, speak, ready } = setUp()
  await dictation.start()
  ready()
  assert.deepEqual(seen.states, ["connecting"])
  speak(0.1)
  speak(0.1)
  assert.deepEqual(seen.states, ["connecting", "listening"])

  const unheard = setUp()
  await unheard.dictation.start()
  unheard.ready()
  assert.equal(await unheard.dictation.stop(), "done")
  assert.deepEqual([unheard.seen.states, unheard.seen.finished, unheard.seen.microphoneClosed], [["connecting"], [], 1])

  const unplugged = setUp()
  await unplugged.dictation.start()
  unplugged.lose()
  assert.deepEqual(unplugged.seen.ends, ["no_audio"])
})

test("closes the microphone however the server ends it, and hears nothing afterwards", async () => {
  for (const event of [{ event: "refused", reason: "busy" }, { event: "ended", reason: "silence" }, { event: "ended", reason: "offline" }]) {
    const { dictation, seen, speak, ready, tell } = setUp()
    await dictation.start()
    ready()
    tell(event)
    speak(1)
    tell({ event: "text", text: "late" })
    tell({ event: "ended", reason: "done" })

    assert.deepEqual([seen.ends, seen.words, seen.sent, seen.microphoneClosed], [[event.reason], [], [], 1])
  }
})

test("does not wait for ever: not for a service, not for the last words", async () => {
  const unanswered = setUp()
  await unanswered.dictation.start()
  mock.timers.tick(READY_MS)
  assert.deepEqual(unanswered.seen.ends, ["failed"])

  const lastWords = setUp()
  await lastWords.dictation.start()
  lastWords.ready()
  lastWords.speak(0.1)
  mock.timers.tick(READY_MS * 2)
  assert.deepEqual(lastWords.seen.ends, [], "a ready service has no such limit")
  lastWords.dictation.stop()
  mock.timers.tick(TAIL_MS)
  mock.timers.tick(LAST_WORDS_MS)
  assert.deepEqual(lastWords.seen.ends, ["failed"])
})

test("brings the words said before the microphone went away, and says that it did", async () => {
  const { dictation, seen, speak, ready, lose, tell } = setUp()
  await dictation.start()
  ready()
  speak(0.3)
  lose()
  mock.timers.tick(TAIL_MS)
  tell({ event: "text", text: "Guten" })
  tell({ event: "ended", reason: "done" })

  assert.deepEqual([seen.words, seen.ends, seen.finished.length], [["Guten"], ["no_audio"], 1])
})

test("throws everything away when it is cancelled", async () => {
  const { dictation, seen, ready, tell } = setUp()
  await dictation.start()
  ready()
  dictation.cancel()
  tell({ event: "text", text: "late" })

  assert.deepEqual([seen.words, seen.ends, seen.microphoneClosed, seen.lineClosed], [[], ["cancelled"], 1, 1])
})
