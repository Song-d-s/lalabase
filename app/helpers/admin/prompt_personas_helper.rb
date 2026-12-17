# frozen_string_literal: true

module Admin
  # The list of the global personas and the panel that edits one.
  module PromptPersonasHelper
    DEFAULT_COLUMNS = %i[name position status type].freeze
    # The label per language is a column for whoever checks the translations.
    LANGUAGE_COLUMNS = Lalabase::Languages::SUPPORTED.index_by { |language| :"label_#{language}" }.freeze

    def admin_persona_columns
      directory_columns(DEFAULT_COLUMNS + LANGUAGE_COLUMNS.keys, default: DEFAULT_COLUMNS) do |key|
        language = LANGUAGE_COLUMNS[key]
        next t("views.admin.prompt_personas.index.columns.#{key}") unless language

        t('views.prompt_personas.locale_fields.label_label', language: language.upcase)
      end
    end

    def admin_persona_filters
      scope = 'views.admin.prompt_personas.index'
      [
        directory_filter(:status, label: t("#{scope}.columns.status"), all: t("#{scope}.all"),
                                  options: %i[active inactive].map { |state| [t("#{scope}.status_#{state}"), state] }),
        directory_filter(:type, label: t("#{scope}.columns.type"), all: t("#{scope}.all"),
                                options: %i[system custom].map { |type| [t("#{scope}.type_#{type}"), type] })
      ]
    end

    def admin_persona_filter_values(persona)
      { status: persona.active? ? :active : :inactive, type: persona.system? ? :system : :custom }
    end

    def admin_persona_name(persona)
      persona.label(I18n.locale) || persona.key
    end

    def admin_persona_cells(persona)
      values = admin_persona_filter_values(persona)
      scope = 'views.admin.prompt_personas.index'
      {
        position: directory_cell(persona.position, compact: "#{t("#{scope}.columns.position")} #{persona.position}"),
        status: directory_cell(t("#{scope}.status_#{values[:status]}"), tone: (:muted unless persona.active?)),
        type: directory_cell(t("#{scope}.type_#{values[:type]}"))
      }.merge(LANGUAGE_COLUMNS.transform_values do |language|
        label = persona.labels&.dig(language).presence
        directory_cell(label || '–', compact: "#{language.upcase} #{label || '–'}")
      end)
    end
  end
end
