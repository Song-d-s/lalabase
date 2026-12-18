// What: the resampler and the numbered pieces of a dictation (lib/dictation/audio.js).
// Type: node:test, pure functions.
// Why:  nobody hears a mistake here. A drift, a click at every batch edge or a byte
//   order turned round reaches the speech recognition as noise, and all a person sees
//   is a transcript that is a little worse than it should be.
import { test } from "node:test"
import assert from "node:assert/strict"
import { base64, Pieces, Resampler } from "../../../../app/javascript/lib/dictation/audio.js"

function tone(hertz, rate, seconds, gain = 0.5) {
  return Float32Array.from({ length: Math.round(rate * seconds) }, (_, i) => gain * Math.sin((2 * Math.PI * hertz * i) / rate))
}

function inBatches(resampler, samples, size) {
  const out = []
  for (let i = 0; i < samples.length; i += size) out.push(...resampler.push(samples.slice(i, i + size)))
  return out
}

function loudness(samples) {
  return Math.sqrt(samples.reduce((sum, value) => sum + value * value, 0) / samples.length) / 32767
}

const decode = (pcm) => {
  const buffer = Buffer.from(pcm, "base64")
  return Array.from({ length: buffer.length / 2 }, (_, i) => buffer.readInt16LE(i * 2))
}

test("keeps the length of what was said at every rate a microphone has", () => {
  for (const [from, to] of [[48000, 16000], [44100, 16000], [48000, 24000], [44100, 24000], [16000, 16000], [16000, 24000], [8000, 16000]]) {
    const out = inBatches(new Resampler(from, to), tone(300, from, 2), 1024)
    assert.ok(Math.abs(out.length - 2 * to) <= 4, `${from} to ${to}: ${out.length} samples`)
  }
})

test("answers the same whatever the size of the batches", () => {
  const voice = tone(440, 44100, 0.5)
  const whole = inBatches(new Resampler(44100, 16000), voice, voice.length)

  for (const size of [1, 128, 1024, 5000]) assert.deepEqual(inBatches(new Resampler(44100, 16000), voice, size), whole)
})

test("keeps a voice and takes out what the lower rate cannot hold", () => {
  const heard = (hertz) => loudness(inBatches(new Resampler(48000, 16000), tone(hertz, 48000, 0.5), 1024)) / loudness(Array.from(tone(hertz, 48000, 0.5), (v) => v * 32767))

  assert.ok(heard(300) > 0.97, `300 Hz: ${heard(300)}`)
  assert.ok(heard(2000) > 0.8, `2 kHz: ${heard(2000)}`)
  assert.ok(heard(15000) < 0.1, `15 kHz would come back as 1 kHz: ${heard(15000)}`)
})

test("cuts what is too loud instead of turning it round", () => {
  const out = inBatches(new Resampler(16000, 16000), Float32Array.from({ length: 100 }, (_, i) => (i % 2 ? 3 : -3)), 100)

  assert.ok(out.every((value) => Math.abs(value) === 32767))
})

test("cuts pieces of a tenth of a second, numbered from 0, and loses nothing", () => {
  const pieces = new Pieces(16000)
  const said = Array.from({ length: 5000 }, (_, i) => i - 2500)
  const out = []
  for (let i = 0; i < said.length; i += 341) out.push(...pieces.push(Int16Array.from(said.slice(i, i + 341))))
  out.push(...pieces.rest())

  assert.deepEqual(out.map(({ number }) => number), [0, 1, 2])
  assert.equal(pieces.count, 3)
  assert.deepEqual(out.flatMap(({ pcm }) => decode(pcm)), said)
  assert.ok(decode(out[0].pcm).length >= 1600 && decode(out[0].pcm).length < 1600 + 341)
  assert.deepEqual(pieces.rest(), [])
})

test("sends what waited in pieces of at most half a second", () => {
  const out = new Pieces(16000).push(new Int16Array(16000 * 3))

  assert.equal(out.length, 6)
  assert.ok(out.every(({ pcm }) => decode(pcm).length === 8000))
})

test("puts the low byte first", () => {
  assert.equal(base64(Int16Array.from([1, -2])), Buffer.from([1, 0, 0xfe, 0xff]).toString("base64"))
})
