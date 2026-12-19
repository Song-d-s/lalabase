# frozen_string_literal: true

# Display of the organisation's AI settings.
module AiConfigurationHelper
  # One line per recipient, even when it handles several tasks.
  def ai_activation_recipients(organisation)
    Lalabase::Llm::Factory.activation_recipients(organisation).group_by(&:last).transform_values do |pairs|
      pairs.map { |task, _| t("views.organisations.ai_overview.activation.tasks.#{task}") }.join(', ')
    end
  end

  # A prompt prevents the browser from submitting the first listed model
  # implicitly. A saved choice stays selected even if the list is unavailable.
  def ai_model_options(catalogue)
    outside = catalogue.chosen_outside_list
    options = []
    options << [t('views.organisations.ai_overview.configuration.model_prompt'), ''] if catalogue.chosen.blank?
    options << [t('views.organisations.ai_overview.configuration.model_not_listed_option', model: outside), outside] if outside
    options + catalogue.models.map { |model| [ai_model_name(model), model.id] }
  end

  # A model as a person reads it, with the name a request sends where the two differ.
  def ai_model_name(model)
    model.label == model.id ? model.id : "#{model.label} (#{model.id})"
  end

  def ai_current_model_line(catalogue)
    return t('shared.ai.unavailable.missing_model') if catalogue.chosen.blank?

    listed = catalogue.models.find { |model| model.id == catalogue.chosen }
    t('views.organisations.ai_overview.configuration.current_model', model: listed ? ai_model_name(listed) : catalogue.chosen)
  end

  def ai_chat_problem_hint(reason)
    # A legacy provider identifier is free text. Never reflect it in the page.
    reason = :missing_provider if reason == :unsupported_provider
    reason = :no_chat_access if reason == :no_credential
    t("shared.ai.unavailable.#{reason}")
  end

  def ai_package_selection_hint(package)
    tier = package.default_selection_tier
    t('views.organisations.ai_settings.packages.card.selection_tier',
      tier: tier.label, recipient: Lalabase::Llm::Factory.tier_recipient_label(tier), model: tier.effective_chat_model)
  end

  def ai_deselection_hint(organisation)
    recipient = Lalabase::Llm::Factory.own_chat_recipient_label(organisation)
    return t('views.organisations.ai_settings.packages.custom.after_without_chat') if recipient.blank?

    t('views.organisations.ai_settings.packages.custom.after_with_chat', recipient: recipient)
  end
end
