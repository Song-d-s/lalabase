# frozen_string_literal: true

# Where the live speech recognition of one organisation goes, as
# Lalabase::Llm::Factory.for_feature(:dictation, organisation) answers it: the
# service's protocol, the model, the key, and the credential that is billed (nil
# on the organisation's own key).
#
# Entry point: connection
module Lalabase
  module Speech
    Route = Data.define(:protocol, :model, :api_key, :credential, :provider_name, :recipient) do
      # One conversation with the service, and the socket it runs on.
      # @return [Array(Protocol, RealtimeConnection)]
      def connection
        wire = protocol.new(model: model)
        [wire, RealtimeConnection.new(url: wire.address, headers: wire.headers(api_key))]
      end

      # A route stands in an error report or a log line sooner or later, and a
      # Data prints every member: the key never.
      def inspect
        "#<#{self.class.name} #{protocol.name.demodulize} model=#{model} credential=#{credential&.id.inspect}>"
      end
      alias_method :to_s, :inspect
    end
  end
end
