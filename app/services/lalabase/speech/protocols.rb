# frozen_string_literal: true

# The services for live speech recognition this code can speak to, and the one
# question everybody asks about them: which of them does this access reach?
#
# Entry point: for
module Lalabase
  module Speech
    # There is no common protocol. An endpoint that answers like OpenAI's chat
    # (the openai_compatible rail) says nothing about live audio, so an access is
    # matched to a service by its HOST, and an unknown host has none: no guessing,
    # and no audio to an address nobody described. Asked by the validation of a
    # speech credential, by the routing and by the gate.
    #
    # The address the audio goes to is the constant of the protocol class, never
    # the address that was typed: that one only names the service. So an access can
    # not point the connection of the server anywhere else.
    module Protocols
      ALL = [MistralProtocol, OpenAiProtocol].freeze

      module_function

      # @param provider [String, nil] the routing key (AiCredential::PROVIDER_*)
      # @param api_base [String, nil] the endpoint of the access, as typed
      # @return [Class, nil] nil: no live speech recognition behind this access
      def for(provider:, api_base: nil)
        host = host_of(api_base)
        ALL.detect { |protocol| protocol.serves?(provider: provider, host: host) }
      end

      def host_of(api_base)
        URI.parse(api_base.to_s.strip).host&.downcase
      rescue URI::InvalidURIError
        nil
      end
      private_class_method :host_of
    end
  end
end
