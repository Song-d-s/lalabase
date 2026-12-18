# frozen_string_literal: true

module Neo
  module Dictation
    # Whose speech recognition listens: the part of the microphone button that belongs
    # to the ORGANISATION. Invisible; neo_dictation_controller.js reads it.
    #
    # * which organisation it is;
    # * whether it has live speech recognition (the registry row DictationChannel asks
    #   as well) and, if not, the notice the button opens instead: what the button is,
    #   why it does not work here, and the way to the AI area for who may open it;
    # * if it has: the service by name, in the sentences the person reads before and
    #   while they speak, and the key of that service. The page sends the key back when
    #   a dictation starts, so nobody is heard by a service the page had not named.
    #
    # Rendered inside the form the button stands in; where the form has a choice of the
    # organisation, in the part that follows it (see Neo::Translate::SourceComponent).
    class SourceComponent < ViewComponent::Base
      FEATURE = :dictation

      def initialize(organisation:, user:)
        super()
        @organisation = organisation
        @user = user
      end

      attr_reader :organisation

      def availability
        @availability ||= organisation.ai_available_for?(FEATURE)
      end

      delegate :available?, to: :availability

      def source_data
        data = { neo_dictation_target: 'source', organisation: organisation.id, available: recipient.present?.to_s }
        return data unless recipient

        data.merge(recipient: recipient.key,
                   consent_text: t('components.dictation.consent.text', provider: recipient.label),
                   recording_text: t('components.dictation.recording', provider: recipient.label))
      end

      def recipient
        return unless available?

        @recipient ||= ::Lalabase::Llm::Factory.speech_recipient(organisation)
      end

      # The policy reads the organisation from the tenant, and above the organisations
      # there is none.
      def ai_area_reachable?
        ActsAsTenant.with_tenant(organisation) { AiOverviewPolicy.new(@user, organisation).show? }
      end
    end
  end
end
