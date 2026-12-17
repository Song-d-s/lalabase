# frozen_string_literal: true

module Admin
  module OrganisationsHelper
    DEFAULT_COLUMNS = %i[name members source features].freeze
    # The column keys of the three switches, in the order the model lists them.
    FEATURE_ATTRIBUTES = %i[imports code assistant].zip(::Organisation::ADMIN_FEATURE_FLAGS).to_h.freeze
    COLUMNS = (DEFAULT_COLUMNS + %i[created provider model] + FEATURE_ATTRIBUTES.keys).freeze
    SOURCES = %i[byok package system none].freeze

    def organisation_columns
      COLUMNS
    end

    def organisation_default_column?(key)
      DEFAULT_COLUMNS.include?(key)
    end

    def organisation_column_label(key)
      t("admin.organisations.directory.columns.#{key}")
    end

    def organisation_feature_attributes
      FEATURE_ATTRIBUTES
    end

    # The switches as stored, so a panel that failed to save names the saved state.
    def organisation_features(organisation)
      FEATURE_ATTRIBUTES.filter_map { |key, attribute| key if organisation.attribute_in_database(attribute) }
    end

    def organisation_access(source)
      t("admin.organisations.panel.sources.#{source}")
    end

    def organisation_cell_values(organisation, routing, features, members)
      {
        members: members,
        source: organisation_access(routing.source),
        features: features.map { |key| organisation_column_label(key) }.join(', ').presence ||
          t('admin.organisations.directory.no_features'),
        created: l(organisation.created_at.to_date),
        provider: routing.label.presence || '–',
        model: organisation_chat_model(routing) || '–'
      }.merge(FEATURE_ATTRIBUTES.keys.index_with do |key|
        t(features.include?(key) ? 'admin.organisations.directory.enabled' : 'admin.organisations.directory.disabled')
      end)
    end

    # Without a resolution there is no model: a provider default under "no access"
    # would read as a working fallback that does not exist.
    def organisation_chat_model(routing)
      return if routing.source == :none

      routing.model.presence || t('admin.organisations.ai_routing.model_default')
    end

    # One entry per source of every organisation; "none" only when one has no access.
    def organisation_source_counts(sources)
      SOURCES.index_with { |source| sources.fetch(source, 0) }.reject { |source, count| source == :none && count.zero? }
    end
  end
end
