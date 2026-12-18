# frozen_string_literal: true

# Live speech recognition of Mistral (Voxtral realtime). The words come as
# pieces that only ever append, each with its own spaces.
#
# Entry point: read
module Lalabase
  module Speech
    class MistralProtocol < Protocol
      HOST = 'api.mistral.ai'
      ADDRESS = "wss://#{HOST}/v1/audio/transcriptions/realtime".freeze
      SAMPLE_RATE = 16_000
      # Pinned, never a '-latest' alias (AiCredential::EU_CHAT_PRESETS says why).
      DEFAULT_MODEL = 'voxtral-mini-transcribe-realtime-3'
      # How long the service listens before it writes: the provider's recommended
      # middle between the first word and the right word.
      STREAMING_DELAY_MS = 480

      def self.serves?(provider:, host:)
        provider == ::AiCredential::PROVIDER_OPENAI_COMPATIBLE && host == HOST
      end

      def address
        "#{ADDRESS}?#{{ model: model }.to_query}"
      end

      def audio(pcm)
        { type: 'input_audio.append', audio: Base64.strict_encode64(pcm) }.to_json
      end

      # The flush writes out the words still held back for the delay.
      def finish
        [{ type: 'input_audio.flush' }.to_json, { type: 'input_audio.end' }.to_json]
      end

      private

      # No language is named, so the service recognises it: people here write to
      # clients in more than one, and a wrong language named is worse than none.
      def interpret(answer)
        case answer['type']
        when 'session.created' then Reading.new(kind: :ready, replies: [settings])
        when 'transcription.text.delta' then words(answer['text'])
        when 'transcription.done' then DONE
        when 'error' then failed(answer['error'])
        else NOTHING
        end
      end

      # The service takes settings until the first audio. The socket keeps the
      # order, so the audio may follow without waiting for the answer to them.
      def settings
        { type: 'session.update',
          session: { audio_format: { encoding: 'pcm_s16le', sample_rate: SAMPLE_RATE },
                     target_streaming_delay_ms: STREAMING_DELAY_MS } }.to_json
      end
    end
  end
end
