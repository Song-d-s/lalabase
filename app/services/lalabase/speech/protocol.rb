# frozen_string_literal: true

# What one live speech recognition looks like on the wire: which messages open
# it, carry the audio and end it, and what an answer means. Pure: it holds no
# socket and no thread (RealtimeConnection does), and every message goes in and
# out as text.
#
# Entry point: read
module Lalabase
  module Speech
    # The shared half of the two services. A subclass names the service
    # (constants), its messages and the reading of its answers.
    #
    # The order of one recognition:
    #   the socket opens -> #read answers the service's greeting with `replies`
    #   -> :ready, from here #audio may be sent -> :text, any number of times, each
    #   the next words, to be appended as they are -> #finish -> :done.
    class Protocol
      # What an answer of the service means.
      #   kind    :ready, :text, :done, :failed, or :nothing
      #   text    the next words, only for :text
      #   code    the service's own code of an error, only for :failed. Never its
      #           sentence: that can repeat what was said.
      #   replies messages to send back at once
      Reading = Data.define(:kind, :text, :code, :replies) do
        def initialize(kind:, text: nil, code: nil, replies: [])
          super
        end
      end

      NOTHING = Reading.new(kind: :nothing)
      READY = Reading.new(kind: :ready)
      DONE = Reading.new(kind: :done)

      # 16 bit samples, one channel: what both services take.
      BYTES_PER_SAMPLE = 2

      class << self
        # How many samples a second the service takes; the page sends exactly this.
        def sample_rate
          self::SAMPLE_RATE
        end

        def bytes_per_second
          sample_rate * BYTES_PER_SAMPLE
        end

        # The model on an organisation's own key, where nobody names one.
        def default_model
          self::DEFAULT_MODEL
        end
      end

      def initialize(model:)
        @model = model
      end

      attr_reader :model

      def headers(api_key)
        { 'Authorization' => "Bearer #{api_key}" }
      end

      # @param message [String] one message of the service
      # @return [Reading]
      def read(message)
        answer = JSON.parse(message)
        answer.is_a?(Hash) ? interpret(answer) : NOTHING
      rescue JSON::ParserError
        NOTHING
      end

      private

      # The next words, or nothing for an empty piece.
      def words(text)
        text.is_a?(String) && text != '' ? Reading.new(kind: :text, text: text) : NOTHING
      end

      def failed(error)
        code = error.is_a?(Hash) ? (error['code'] || error['type']) : nil
        Reading.new(kind: :failed, code: code.to_s.first(60).presence)
      end
    end
  end
end
