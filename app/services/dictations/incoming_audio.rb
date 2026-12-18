# frozen_string_literal: true

# The audio of one dictation as it arrives from the page, put back into the order
# it was spoken in.
#
# Entry point: take
module Dictations
  # Action Cable hands the messages of one connection to several threads, so two
  # pieces sent one after the other can arrive the other way round; a recognition
  # that hears them so writes nonsense. Every piece carries its number, and what
  # comes early waits here for the one before it.
  #
  # Not thread-safe: its owner (Dictations::Session) holds a lock.
  class IncomingAudio
    class Invalid < StandardError; end

    # A piece is about a tenth of a second. Longer ones, and more waiting ones, are
    # no page of ours.
    MAX_PIECE_SECONDS = 1
    MAX_WAITING = 50

    def initialize(bytes_per_second:)
      @bytes_per_second = bytes_per_second
      @next = 0
      @waiting = {}
      @bytes = 0
    end

    # The pieces now complete, in their order: none while an earlier one is missing.
    # @param number [Integer] 0, 1, 2 ... in the order they were spoken
    # @param encoded [String] 16 bit samples, base64
    # @return [Array<String>]
    def take(number, encoded)
      raise Invalid, 'number' unless number.is_a?(Integer) && number >= @next && number < @next + MAX_WAITING

      @waiting[number] ||= decode(encoded)
      complete = []
      while (piece = @waiting.delete(@next))
        complete << piece
        @bytes += piece.bytesize
        @next += 1
      end
      complete
    end

    # Has every piece below this number come through?
    def complete_to?(number)
      @next >= number
    end

    # The length of what came through.
    def seconds
      @bytes.to_f / @bytes_per_second
    end

    private

    def decode(encoded)
      raise Invalid, 'piece' unless encoded.is_a?(String) && encoded.bytesize <= MAX_PIECE_SECONDS * @bytes_per_second * 2

      piece = Base64.strict_decode64(encoded)
      raise Invalid, 'length' if piece.empty? || piece.bytesize.odd? || piece.bytesize > MAX_PIECE_SECONDS * @bytes_per_second

      piece
    rescue ArgumentError
      raise Invalid, 'encoding'
    end
  end
end
