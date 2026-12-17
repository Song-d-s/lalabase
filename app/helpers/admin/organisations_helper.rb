# frozen_string_literal: true

module Admin
  module OrganisationsHelper
    DEFAULT_COLUMNS = %i[name members source features].freeze
    FEATURE_ATTRIBUTES = { imports: :data_import_enabled, code: :code_indexing_enabled, assistant: :assistant_enabled }.freeze
    COLUMNS = (DEFAULT_COLUMNS + %i[created provider model] + FEATURE_ATTRIBUTES.keys).freeze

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

    def organisation_features(organisation)
      {
        imports: organisation.data_import_enabled?,
        code: organisation.code_indexing?,
        assistant: organisation.assistant_enabled?
      }.select { |_, enabled| enabled }.keys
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
        model: organisation_chat_model(routing)
      }.merge(FEATURE_ATTRIBUTES.keys.index_with do |key|
        t(features.include?(key) ? 'admin.organisations.directory.enabled' : 'admin.organisations.directory.disabled')
      end)
    end

    def organisation_source_counts(stats)
      counts = { byok: stats[:with_own_credentials], package: stats[:with_package], system: stats[:using_system_credentials] }
      missing = stats[:total_orgs] - counts.values.sum
      counts[:none] = missing if missing.positive?
      counts
    end

    private

    def organisation_chat_model(routing)
      return '–' if routing.source == :none

      routing.model.presence || t('admin.organisations.ai_routing.model_default')
    end
  end
end
