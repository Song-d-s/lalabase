# frozen_string_literal: true

module Admin
  # What a provider promises in its contract, on the page of its credentials: the
  # words of an assessment (AiCredentialContract), of its choices and of its period.
  module AiCredentialContractsHelper
    CONTRACT_SCOPE = 'views.admin.ai_credentials.contract'

    def ai_contract_text(key, **)
      t("#{CONTRACT_SCOPE}.#{key}", **)
    end

    # group: training_usages, retention_policies or subprocessors_disclosures.
    def ai_contract_choices(group, values)
      values.map { |value| [ai_contract_text("#{group}.#{value}"), value] }
    end

    def ai_contract_entries(contract)
      {
        ai_contract_text(:label_training) => ai_contract_text("training_usages.#{contract.training_usage}"),
        ai_contract_text(:label_retention) => ai_contract_retention(contract),
        ai_contract_text(:label_subprocessors) => ai_contract_text("subprocessors_disclosures.#{contract.subprocessors_disclosure}"),
        ai_contract_text(:label_subprocessors_list) => contract.subprocessors,
        ai_contract_text(:label_starts_on) => l(contract.starts_on),
        ai_contract_text(:history_recorded_by) => contract.recorded_by_email,
        ai_contract_text(:label_documents) => contract.documents.map(&:title).to_sentence,
        ai_contract_text(:label_note) => contract.note
      }
    end

    def ai_contract_retention(contract)
      policy = ai_contract_text("retention_policies.#{contract.retention_policy}")
      return policy if contract.retention_days.blank?

      "#{policy} (#{ai_contract_text(:retention_days_value, days: contract.retention_days)})"
    end

    def ai_contract_period(contract)
      "#{l(contract.starts_on)} – #{contract.ends_on ? l(contract.ends_on) : ai_contract_text(:open_end)}"
    end
  end
end
