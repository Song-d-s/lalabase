// The microphone of the browser, open from a click until #close: batches of samples
// as they are heard. Nothing is recorded or kept here.
//
// #open belongs into the handler of the click: some browsers start the sound only
// there. It either opens or throws a MicrophoneError, whose code is one of the endings
// the page has a sentence for (components.dictation.endings).

export class MicrophoneError extends Error {
  constructor(code, cause) {
    super(`the microphone did not open (${code})`, { cause })
    this.code = code
  }
}

const CODES = {
  NotAllowedError: "microphone_denied",
  SecurityError: "microphone_denied",
  NotFoundError: "microphone_missing",
  OverconstrainedError: "microphone_missing"
}

export class Microphone {
  // @param worklet [String] address of worklets/dictation_capture.js
  // @param onSamples [Function] (Float32Array) the next batch
  // @param onLost [Function] the microphone went away (unplugged, the right withdrawn)
  constructor({ worklet, onSamples, onLost }) {
    this.worklet = worklet
    this.onSamples = onSamples
    this.onLost = onLost
  }

  get sampleRate() {
    return this.context.sampleRate
  }

  async open() {
    if (!window.isSecureContext) throw new MicrophoneError("insecure")
    if (!navigator.mediaDevices?.getUserMedia || !window.AudioWorkletNode) throw new MicrophoneError("unsupported")

    try {
      this.context = new AudioContext()
      this.context.resume()
      this.stream = await navigator.mediaDevices.getUserMedia({
        audio: { channelCount: 1, echoCancellation: true, noiseSuppression: true, autoGainControl: true }
      })
      await this.listen()
    } catch (error) {
      this.close()
      throw new MicrophoneError(CODES[error.name] || "microphone_failed", error)
    }
  }

  async listen() {
    // Closed while the browser was still asking the person.
    if (this.closed) return this.release()

    await this.context.audioWorklet.addModule(this.worklet)
    if (this.closed) return this.release()

    const capture = new AudioWorkletNode(this.context, "dictation-capture")
    capture.port.onmessage = ({ data }) => { if (!this.closed) this.onSamples(data) }
    this.context.createMediaStreamSource(this.stream).connect(capture)
    // It plays silence. A node that leads nowhere is not run by every browser.
    capture.connect(this.context.destination)
    this.stream.getAudioTracks().forEach((track) => {
      track.addEventListener("ended", () => { if (!this.closed) this.onLost() })
    })
  }

  close() {
    this.closed = true
    this.release()
  }

  // The sign of the browser that the microphone is on goes with the last track.
  release() {
    this.stream?.getTracks().forEach((track) => track.stop())
    if (this.context && this.context.state !== "closed") this.context.close().catch(() => {})
  }
}
