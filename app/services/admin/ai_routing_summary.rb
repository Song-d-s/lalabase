# frozen_string_literal: true

# Show the selected access, including broken choices. Only a working
# route can supply the recipient shown to the operator.
# Entry point: for
module Admin
  class AiRoutingSummary
    Summary = Struct.new(:source, :label, :model, :package, :tier, :broken, keyword_init: true)

    def self.for(organisation)
      new(organisation:).call
    end

    def initialize(organisation:)
      @organisation = organisation
    end

    def call
      factory = ::Lalabase::Llm::Factory
      package = @organisation.ai_package
      label = factory.chat_recipient_label(@organisation)
      if package&.curated?
        tier = factory.curated_chat_tier(@organisation)
        Summary.new(source: :package, label: label, model: tier&.effective_chat_model,
                    package: package, tier: tier, broken: label.nil?)
      elsif (@organisation.ai_package_id.nil? || package&.kind == 'custom') &&
            @organisation.read_attribute_before_type_cast(:ai_access_token).present?
        Summary.new(source: :byok, label: label, model: @organisation.preferred_chat_model.presence, broken: label.nil?)
      else
        Summary.new(source: :none, broken: true)
      end
    end
  end
end
