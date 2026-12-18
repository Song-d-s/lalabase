# frozen_string_literal: true

# Live speech recognition of OpenAI (the Realtime API with a transcription
# session). The whole dictation is ONE turn: the service is told not to cut it at
# pauses, so its pieces stay in the order they were spoken, and the turn ends
# when the person ends it.
#
# Entry point: read
module Lalabase
  module Speech
    class OpenAiProtocol < Protocol
      HOST = 'api.openai.com'
      ADDRESS = "wss://#{HOST}/v1/realtime?intent=transcription".freeze
      SAMPLE_RATE = 24_000
      DEFAULT_MODEL = 'gpt-live-transcribe'

      TRANSCRIPTION = 'conversation.item.input_audio_transcription'

      # The openai provider has an address of its own; one typed beside it that
      # names another host belongs to somebody else's service.
      def self.serves?(provider:, host:)
        provider == ::AiCredential::PROVIDER_OPENAI && (host.nil? || host == HOST)
      end

      def initialize(model:)
        super
        @heard = Set.new
        @finishing = false
      end

      def address
        ADDRESS
      end

      def audio(pcm)
        { type: 'input_audio_buffer.append', audio: Base64.strict_encode64(pcm) }.to_json
      end

      def finish
        @finishing = true
        [{ type: 'input_audio_buffer.commit' }.to_json]
      end

      private

      def interpret(answer)
        case answer['type']
        when 'session.created' then Reading.new(kind: :nothing, replies: [settings])
        when 'session.updated' then READY
        when "#{TRANSCRIPTION}.delta" then piece(answer)
        when "#{TRANSCRIPTION}.completed" then completed(answer)
        when "#{TRANSCRIPTION}.failed", 'error' then refused(answer['error'])
        else NOTHING
        end
      end

      def piece(answer)
        @heard << answer['item_id']
        words(answer['delta'])
      end

      # The whole text of the turn. Its pieces stand in the field already; only a
      # turn that came without any piece is written from here.
      def completed(answer)
        return DONE if @heard.include?(answer['item_id'])

        text = words(answer['transcript'])
        text.kind == :text ? Reading.new(kind: :done, text: text.text) : DONE
      end

      # After the end nothing is lost any more by an error: the usual one is a turn
      # too short to be recognised.
      def refused(error)
        @finishing ? DONE : failed(error)
      end

      def settings
        { type: 'session.update',
          session: { type: 'transcription',
                     audio: { input: { format: { type: 'audio/pcm', rate: SAMPLE_RATE },
                                       transcription: { model: model },
                                       turn_detection: nil } } } }.to_json
      end
    end
  end
end
