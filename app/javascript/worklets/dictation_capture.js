// Runs in the audio thread of the browser (AudioWorklet), not in the page: hands
// what the microphone hears to the page, in batches, and plays nothing. The page
// does the rest (lib/dictation/microphone.js loads this file by its address, so it
// is no module of the importmap).
const BATCH = 1024

class DictationCapture extends AudioWorkletProcessor {
  constructor() {
    super()
    this.batch = new Float32Array(BATCH)
    this.filled = 0
  }

  // One block of 128 samples at a time. The first channel is enough for a voice.
  process(inputs) {
    const heard = inputs[0]?.[0]
    if (!heard) return true

    for (let i = 0; i < heard.length; i += 1) {
      this.batch[this.filled] = heard[i]
      this.filled += 1
      if (this.filled === BATCH) {
        this.port.postMessage(this.batch, [this.batch.buffer])
        this.batch = new Float32Array(BATCH)
        this.filled = 0
      }
    }
    return true
  }
}

registerProcessor("dictation-capture", DictationCapture)
