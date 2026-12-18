# frozen_string_literal: true

# A dictation that does not start, and why (Dictations::Session.open raises it).
#
# Entry point: reason
module Dictations
  class Refused < StandardError
    # unavailable        the organisation has no live speech recognition, or the
    #                    person is no member of it: one answer for both
    # quota_exceeded     the AI budget of the month is used up
    # recipient_changed  the page named another service than the one that would listen
    # busy               the person, or this server, has too many open already
    REASONS = %i[unavailable quota_exceeded recipient_changed busy].freeze

    attr_reader :reason

    def initialize(reason:)
      raise ArgumentError, "Unknown reason #{reason.inspect}" unless REASONS.include?(reason)

      @reason = reason
      super("the dictation was refused (#{reason})")
    end
  end
end
