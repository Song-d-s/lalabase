# frozen_string_literal: true

module Admin
  # The list of the AI credentials and the panel that shows one.
  module AiCredentialsHelper
    DEFAULT_COLUMNS = %i[name provider model packages usage status].freeze
    COLUMNS = %i[name provider model purpose region packages billing usage status].freeze
    STATES = %i[enabled disabled].freeze

    def ai_credential_columns
      directory_columns(COLUMNS, default: DEFAULT_COLUMNS) { |key| ai_credential_column_label(key) }
    end

    def ai_credential_column_label(key)
      t("admin.ai_credentials.directory.columns.#{key}")
    end

    def ai_credential_filters(credentials)
      [
        directory_filter(:provider, label: ai_credential_column_label(:provider), all: t('admin.ai_credentials.directory.all_providers'),
                                    options: credentials.map { |credential| [credential.provider_display_name, credential.provider] }.uniq),
        directory_filter(:purpose, label: ai_credential_column_label(:purpose), all: t('admin.ai_credentials.directory.all_purposes'),
                                   options: AiCredentialPricing::PURPOSES.map { |purpose| [ai_credential_purpose(purpose), purpose] }),
        directory_filter(:status, label: ai_credential_column_label(:status), all: t('admin.ai_credentials.directory.all_states'),
                                  options: STATES.map { |state| [t("admin.ai_credentials.states.#{state}"), state] })
      ]
    end

    def ai_credential_filter_values(credential)
      { provider: credential.provider, purpose: credential.purpose, status: credential.enabled? ? :enabled : :disabled }
    end

    # The name routes; the display name and the key tell apart what one provider
    # value lost, once several EU presets run as openai_compatible.
    def ai_credential_identity(credential)
      [(credential.display_name if credential.display_name != credential.name), credential.key_fingerprint].compact_blank.join(' · ')
    end

    def ai_credential_search(credential)
      [credential.name, credential.display_name, credential.provider_display_name, credential.default_model, credential.region,
       credential.description, credential.organization_id, credential.key_fingerprint].compact_blank.join(' ')
    end

    # The words of the form (admin/ai_credentials/_seam_fields).
    def ai_credential_purpose(purpose)
      t("views.admin.ai_credentials.seam.purpose_#{purpose}", default: purpose.to_s.capitalize)
    end

    # The default of a provider that is switched off is what somebody has to see.
    def ai_credential_status(credential)
      [(:default if credential.active?), (credential.enabled? ? (:enabled unless credential.active?) : :disabled)]
        .compact.map { |state| t("admin.ai_credentials.states.#{state}") }.join(', ')
    end

    # references: AiPackage.references_by_credential for this credential.
    # usage: { tokens:, cost_cents: } of the last 30 days.
    def ai_credential_cells(credential, references, usage)
      {
        provider: directory_cell(credential.provider_display_name),
        model: directory_cell(credential.default_model.presence || '–'),
        purpose: directory_cell(ai_credential_purpose(credential.purpose)),
        region: directory_cell(credential.region.presence || '–'),
        packages: directory_cell(ai_credential_package_names(references).presence || '–'),
        billing: directory_cell([ai_credential_billing(credential), *ai_credential_prices(credential)].join(' · ')),
        usage: directory_cell(ai_credential_usage(usage) || ai_credential_cost(usage) || '–', sort: usage[:tokens]),
        status: directory_cell(ai_credential_status(credential), tone: (:attention unless credential.enabled?))
      }
    end

    def ai_credential_package_names(references)
      references.map { |reference| reference[:package].name }.uniq.join(', ')
    end

    def ai_credential_package_role(reference)
      reference[:label].presence || t('views.admin.ai_credentials.shared.package_role_embedding')
    end

    def ai_credential_billing(credential)
      t(credential.included_in_quota? ? 'admin.ai_credentials.billing.metered' : 'admin.ai_credentials.billing.unmetered')
    end

    # What a million tokens cost, or an hour of audio; a credential outside the quota has no price.
    def ai_credential_prices(credential)
      return [] unless credential.included_in_quota?

      [
        [AiCredentialPricing::CHAT_PURPOSES, :chat, { in: credential.input_cost_per_1m_cents, out: credential.output_cost_per_1m_cents }],
        [AiCredentialPricing::EMBEDDING_PURPOSES, :embedding, { emb: credential.embedding_cost_per_1m_cents }],
        [AiCredentialPricing::SPEECH_PURPOSES, :audio, { audio: credential.audio_cost_per_hour_cents }]
      ].filter_map { |purposes, key, prices| t("admin.ai_credentials.billing.#{key}", **prices) if purposes.include?(credential.purpose) }
    end

    def ai_credential_usage(usage)
      t('admin.ai_credentials.directory.tokens', count: usage[:tokens], number: number_with_delimiter(usage[:tokens])) if usage[:tokens].positive?
    end

    # Speech recognition is booked with a cost and without tokens.
    def ai_credential_cost(usage)
      format_price_cents(usage[:cost_cents]) if usage[:cost_cents].to_f.positive?
    end

    # What the panel names, beside the packages.
    def ai_credential_entries(credential)
      {
        ai_credential_column_label(:status) => ai_credential_status(credential),
        ai_credential_column_label(:model) => credential.default_model,
        ai_credential_column_label(:region) => credential.region,
        ai_credential_column_label(:purpose) => ai_credential_purpose(credential.purpose),
        t('admin.ai_credentials.panel.key') => credential.key_fingerprint,
        t('admin.ai_credentials.panel.organization_id') => credential.organization_id
      }
    end

    # Why AiCredentialDestroyProtection would refuse to delete this one, nil where it would not.
    def ai_credential_kept_for(credential, references)
      return t('admin.ai_credentials.panel.in_use') if references.any?

      t('admin.ai_credentials.panel.default_kept') if credential.active?
    end

    def ai_credential_costs(credential, usage)
      cost = ai_credential_cost(usage)
      {
        ai_credential_column_label(:billing) => ai_credential_billing(credential),
        t('admin.ai_credentials.panel.prices') => safe_join(ai_credential_prices(credential), tag.br),
        ai_credential_column_label(:usage) => ai_credential_usage(usage) || (t('admin.ai_credentials.panel.unused') unless cost),
        t('admin.ai_credentials.panel.costs') => cost
      }
    end

    # Per provider: the tokens of the last 30 days, and the credential it falls back on.
    def ai_credential_tokens(credentials, tokens_by_provider)
      credentials.group_by(&:provider).map do |provider, rows|
        [rows.first.provider_display_name, tokens_by_provider.fetch(provider, 0)]
      end
    end

    def ai_credential_defaults(credentials)
      credentials.group_by(&:provider).to_h do |_, rows|
        [rows.first.provider_display_name, rows.find(&:active?)&.name || tag.span(t('admin.ai_credentials.directory.no_default'), class: 'warn')]
      end
    end
  end
end
