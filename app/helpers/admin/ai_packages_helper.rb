# frozen_string_literal: true

module Admin
  # The list of the AI packages and the panel that shows one.
  module AiPackagesHelper
    COLUMNS = %i[name jurisdiction tiers status position].freeze
    # What the page of a package says as well (admin/ai_packages/_published_badge).
    STATES = { published: :published_yes, unpublished: :published_no }.freeze

    def ai_package_columns
      directory_columns(COLUMNS, default: COLUMNS) { |key| ai_package_column_label(key) }
    end

    def ai_package_column_label(key)
      t("admin.ai_packages.directory.columns.#{key}")
    end

    def ai_package_filters
      [
        directory_filter(:jurisdiction, label: ai_package_column_label(:jurisdiction), all: t('admin.ai_packages.directory.all_jurisdictions'),
                                        options: AiPackage::JURISDICTIONS.map { |key| [ai_package_jurisdiction(key), key] }),
        directory_filter(:status, label: ai_package_column_label(:status), all: t('admin.ai_packages.directory.all_states'),
                                  options: STATES.keys.map { |state| [ai_package_state_name(state), state] })
      ]
    end

    def ai_package_filter_values(ai_package)
      { jurisdiction: ai_package.jurisdiction, status: ai_package_state(ai_package) }
    end

    # "Published", never "active": the credentials use that word for something else.
    def ai_package_state(ai_package)
      ai_package.active? ? :published : :unpublished
    end

    def ai_package_state_name(state)
      t("views.admin.ai_packages.shared.#{STATES.fetch(state)}")
    end

    # Always the full wording: the claim ends up in the data processing agreement.
    def ai_package_jurisdiction(jurisdiction)
      t("views.admin.ai_packages.jurisdictions.#{jurisdiction.presence || 'blank'}", default: jurisdiction)
    end

    def ai_package_cells(ai_package)
      {
        jurisdiction: directory_cell(ai_package_jurisdiction(ai_package.jurisdiction), tone: (:muted if ai_package.jurisdiction.blank?)),
        tiers: directory_cell(ai_package.tiers.size, compact: t('admin.ai_packages.directory.tier_count', count: ai_package.tiers.size)),
        status: directory_cell(ai_package_state_name(ai_package_state(ai_package)), tone: (:muted unless ai_package.active?)),
        position: directory_cell(ai_package.position, compact: "#{ai_package_column_label(:position)} #{ai_package.position}")
      }
    end

    def ai_package_entries(ai_package)
      {
        ai_package_column_label(:status) => ai_package_state_name(ai_package_state(ai_package)),
        ai_package_column_label(:jurisdiction) => ai_package_jurisdiction(ai_package.jurisdiction),
        t('admin.ai_packages.panel.region') => ai_package.processing_region
      }
    end

    # The texts a customer reads beside the name.
    def ai_package_texts(ai_package)
      { t('admin.ai_packages.panel.description') => ai_package.description,
        t('admin.ai_packages.panel.provider_note') => ai_package.provider_note }.compact_blank
    end

    def ai_package_embedding_entries(ai_package)
      {
        t('admin.ai_packages.panel.credential') => ai_package_credential_link(ai_package.embedding_credential),
        t('admin.ai_packages.panel.model') => ai_package.embedding_model,
        t('admin.ai_packages.panel.dimensions') => ai_package.embedding_dims
      }
    end

    def ai_package_credential_link(credential)
      return if credential.nil?

      link_to credential.display_label, admin_ai_credential_path(credential), class: 'underline', data: { turbo_frame: '_top' }
    end
  end
end
