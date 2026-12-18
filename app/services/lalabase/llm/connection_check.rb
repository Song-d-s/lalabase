# frozen_string_literal: true

# Both the settings check and "Save and check" use this diagnostic. It lists
# models (Vertex verifies the account) before asking the selected model for
# a fixed synthetic answer. No tenant content is sent or usage booked.
#
# An own access may be tested during setup. On a package, answers also require
# opt-in and quota. A reachable list alone leaves chat untested in either case.
# Only the verdict and time are stored. Failure details stay out of storage
# and are shown only on native endpoints for the organisation's own key.
module Lalabase
  module Llm
    class ConnectionCheck
      OUTCOMES = %i[ok connection_only missing_model no_models missing_credential error].freeze

      # What a failure may say beyond "failed", by the class the provider raised. Only
      # these three, and only for the own access at an endpoint nobody typed (see the
      # header): a class alone says nothing about a network, and each sends the admin
      # somewhere else (the key, the plan's limits, the model or the account). :refused
      # alone carries the provider's own words (`detail`), because that is where the
      # reason is. An AuthTransportError is no verdict on the key and stays unnamed.
      REASONS = {
        ::Lalabase::Llm::Provider::AuthError => :key_rejected,
        ::Lalabase::Llm::Provider::RateLimitError => :rate_limited,
        ::Lalabase::Llm::Provider::RequestRefusedError => :refused
      }.freeze

      # The provider's words shown under :refused, cut so a page cannot be filled with
      # them. The flash escapes them; they are never stored.
      DETAIL_LIMIT = 300

      # Only a nameable refusal can have detail. A setup or quota issue uses a local reason.
      Result = Struct.new(:outcome, :provider_name, :message, :reason, :detail, keyword_init: true) do
        def ok?
          outcome == :ok
        end
      end

      def self.call(**kwargs)
        new(**kwargs).call
      end

      def initialize(organisation:, own_only: false)
        @organisation = organisation
        @own_only = own_only
      end

      def call
        result = probe
        # The access may have changed while waiting for the answer. Do not
        # restore a status cleared by removal or a different selection.
        @organisation.with_lock do
          @provider&.verify_chat_access!
          record(result)
        end
        result
      rescue Factory::MissingCredentialError => e
        Result.new(outcome: :missing_credential, provider_name: e.provider_name, reason: e.reason, message: e.message)
      end

      private

      def probe
        @provider = Factory.chat_probe(@organisation)
        provider_name = @provider.provider_name
        own_access = @provider.billing_credential.nil?
        # Another admin may have selected a package since the own key was saved.
        raise Factory::MissingCredentialError.new(reason: :access_changed) if @own_only && !own_access

        return Result.new(outcome: :no_models, provider_name:) unless @provider.connectivity_check
        return Result.new(outcome: :missing_model, provider_name:) if @provider.configured_chat_model.blank?

        reason = package_refusal(@provider) unless own_access
        return Result.new(outcome: :connection_only, reason:, provider_name:) if reason

        @provider.answer_check
        Result.new(outcome: :ok, provider_name:)
      rescue Factory::MissingCredentialError
        raise
      rescue StandardError => e
        # A diagnostic must still answer if a client cannot parse the response.
        Rails.logger.error("[ConnectionCheck] organisation #{@organisation.id}: #{Provider.error_kind(e)}")
        failure(e, provider_name:, provider: @provider, own_access:)
      end

      # No provider (it could not be built), an operator's access or an endpoint the
      # customer typed: the failure stays unnamed, whatever was raised.
      def failure(error, provider_name:, provider:, own_access:)
        reason = (REASONS.find { |klass, _| error.is_a?(klass) }&.last if nameable?(error, provider, own_access))
        detail = (error.message.to_s.squish.truncate(DETAIL_LIMIT) if reason == :refused)
        Result.new(outcome: :error, provider_name: provider_name, message: error.message, reason: reason,
                   detail: detail.presence)
      end

      def package_refusal(provider)
        return :ai_disabled unless provider.organisation.ai_enabled?

        Gate.ensure_within_quota!(provider.organisation, credential: provider.billing_credential)
        nil
      rescue QuotaExceededError
        :quota_exceeded
      end

      def nameable?(error, provider, own_access)
        provider && own_access && !provider.customer_endpoint? &&
          !error.is_a?(::Lalabase::Llm::Provider::AuthTransportError)
      end

      # update_columns, for the same reason Organisations::AiSettingsController#activate
      # gives: this write touches only its own two columns and must not be blocked by an
      # unrelated validation failure elsewhere on the organisation. A diagnostic that
      # cannot record its result because some other column is out of shape would be
      # worse than useless — it would report green while the hub stayed silent.
      #
      # No audit row, deliberately. The protocol (E5/L13) records DECISIONS a person
      # made about the processing; a connection probe changes nothing and would bury
      # those decisions under noise generated by a button anyone may press repeatedly.
      def record(result)
        tested = %i[connection_only missing_model].exclude?(result.outcome)
        verdict = result.ok? ? Organisation::AI_CONNECTION_OK : Organisation::AI_CONNECTION_FAILED
        @organisation.update_columns(
          ai_connection_status: (verdict if tested),
          ai_connection_checked_at: (Time.current if tested),
          updated_at: Time.current
        )
      end
    end
  end
end
