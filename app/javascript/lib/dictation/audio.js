// From what a microphone delivers to what a live speech recognition takes: the rate
// the service listens at, 16 bit samples, numbered pieces in base64. Pure, so it can
// be pinned without a microphone (spec/javascript/lib/dictation/audio.test.js).

// Changes the sample rate of a stream that arrives in batches. Each new sample is the
// weighted mean of the old ones around its moment (a triangle as wide as two new
// samples), which also takes out most of what the lower rate cannot hold; picking
// every third sample instead would fold it back into the voice as noise.
// The moments are counted from the start, so no batch edge and no uneven ratio
// (44.1 kHz) adds up to a drift.
export class Resampler {
  constructor(from, to) {
    this.ratio = from / to
    this.reach = Math.max(1, this.ratio)
    this.kept = new Float32Array(0)
    this.keptFrom = 0
    this.made = 0
  }

  // @param samples [Float32Array] the next batch, -1 to 1
  // @return [Int16Array] what it completes
  push(samples) {
    const all = new Float32Array(this.kept.length + samples.length)
    all.set(this.kept)
    all.set(samples, this.kept.length)
    const end = this.keptFrom + all.length

    const out = []
    while (this.made * this.ratio + this.reach < end) {
      out.push(this.sampleAt(this.made * this.ratio, all))
      this.made += 1
    }

    const keepFrom = Math.max(this.keptFrom, Math.floor(this.made * this.ratio - this.reach))
    this.kept = all.slice(keepFrom - this.keptFrom)
    this.keptFrom = keepFrom
    return Int16Array.from(out)
  }

  sampleAt(moment, all) {
    let sum = 0
    let weights = 0
    const first = Math.max(this.keptFrom, Math.ceil(moment - this.reach))
    for (let i = first; i < moment + this.reach; i += 1) {
      const weight = 1 - Math.abs(i - moment) / this.reach
      sum += all[i - this.keptFrom] * weight
      weights += weight
    }
    const value = weights > 0 ? sum / weights : 0
    return Math.round(Math.max(-1, Math.min(1, value)) * 32767)
  }
}

// The audio as the server takes it (DictationChannel#audio): pieces of a tenth of a
// second, numbered from 0. What waited before the service was ready goes out in
// longer pieces: the server takes up to a second in one, and only so many that are
// ahead of their turn.
export class Pieces {
  constructor(sampleRate) {
    this.short = Math.round(sampleRate / 10)
    this.long = this.short * 5
    this.waiting = new Int16Array(0)
    this.count = 0
  }

  // @return [Array<{number, pcm}>] the pieces that are full now
  push(samples) {
    const all = new Int16Array(this.waiting.length + samples.length)
    all.set(this.waiting)
    all.set(samples, this.waiting.length)
    this.waiting = all

    const full = []
    while (this.waiting.length >= this.short) full.push(this.cut(Math.min(this.waiting.length, this.long)))
    return full
  }

  // The last, shorter piece, at the end.
  rest() {
    return this.waiting.length > 0 ? [this.cut(this.waiting.length)] : []
  }

  cut(length) {
    const piece = { number: this.count, pcm: base64(this.waiting.slice(0, length)) }
    this.waiting = this.waiting.slice(length)
    this.count += 1
    return piece
  }
}

// 16 bit samples, the low byte first, whatever the machine does itself.
export function base64(samples) {
  const bytes = new Uint8Array(samples.length * 2)
  const view = new DataView(bytes.buffer)
  samples.forEach((sample, index) => view.setInt16(index * 2, sample, true))

  let text = ""
  for (let i = 0; i < bytes.length; i += 4096) text += String.fromCharCode(...bytes.subarray(i, i + 4096))
  return btoa(text)
}
