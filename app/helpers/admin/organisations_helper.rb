# frozen_string_literal: true

module Admin
  module OrganisationsHelper
    DEFAULT_COLUMNS = %i[name members source features].freeze
    # The column keys of the three switches, in the order the model lists them.
    FEATURE_ATTRIBUTES = %i[imports code assistant].zip(::Organisation::ADMIN_FEATURE_FLAGS).to_h.freeze
    COLUMNS = (DEFAULT_COLUMNS + %i[created provider model] + FEATURE_ATTRIBUTES.keys).freeze
    SOURCES = %i[byok package system none].freeze

    def organisation_columns
      directory_columns(COLUMNS, default: DEFAULT_COLUMNS) { |key| organisation_column_label(key) }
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

    def organisation_filters
      [
        directory_filter(:source, label: organisation_column_label(:source), all: t('admin.organisations.directory.all_sources'),
                                  options: SOURCES.map { |source| [organisation_access(source), source] } <<
                                           [t('admin.organisations.directory.broken'), :broken]),
        directory_filter(:feature, label: t('admin.organisations.directory.active'), all: t('admin.organisations.directory.all_features'),
                                   options: FEATURE_ATTRIBUTES.keys.map { |key| [organisation_column_label(key), key] } <<
                                            [t('admin.organisations.directory.no_features'), :none])
      ]
    end

    # What a row answers to the two filters with.
    def organisation_filter_values(organisation, routing)
      { source: [routing.source, (:broken if routing.broken)].compact,
        feature: organisation_features(organisation).presence || [:none] }
    end

    def organisation_cells(organisation, routing, members)
      {
        members: directory_cell(members, compact: t('organisations.index.members_count', count: members)),
        source: directory_cell(organisation_access(routing.source)),
        features: organisation_features_cell(organisation),
        created: directory_cell(l(organisation.created_at.to_date), sort: organisation.created_at.to_i),
        provider: directory_cell(routing.label.presence || '–'),
        model: directory_cell(organisation_chat_model(routing) || '–')
      }.merge(organisation_switch_cells(organisation))
    end

    def organisation_features_cell(organisation)
      features = organisation_features(organisation)
      if features.empty?
        return directory_cell(t('admin.organisations.directory.no_features'), tone: :muted,
                                                                              compact: t('admin.organisations.directory.empty_compact'))
      end

      directory_cell(features.map { |key| organisation_column_label(key) }.join(', '),
                     compact: (t('admin.organisations.directory.feature_count', count: features.size) if features.many?))
    end

    # One column per switch, for the operator who picks them.
    def organisation_switch_cells(organisation)
      features = organisation_features(organisation)
      FEATURE_ATTRIBUTES.keys.index_with do |key|
        state = t(features.include?(key) ? 'admin.organisations.directory.enabled' : 'admin.organisations.directory.disabled')
        directory_cell(state, compact: "#{organisation_column_label(key)} #{state}")
      end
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
