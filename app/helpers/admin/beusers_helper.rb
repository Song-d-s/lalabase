# frozen_string_literal: true

module Admin
  # The list of the backend accounts and the panel that edits one.
  module BeusersHelper
    COLUMNS = %i[name role status created].freeze
    STATES = %i[active inactive].freeze

    def beuser_columns
      directory_columns(COLUMNS, default: COLUMNS) { |key| t("admin.beusers.directory.columns.#{key}") }
    end

    def beuser_filters
      [
        directory_filter(:role, label: t('admin.beusers.directory.columns.role'), all: t('admin.beusers.directory.all_roles'),
                                options: beuser_role_options),
        directory_filter(:status, label: t('admin.beusers.directory.columns.status'), all: t('admin.beusers.directory.all_states'),
                                  options: STATES.map { |state| [t("views.common.#{state}"), state] })
      ]
    end

    def beuser_role_options
      Beuser::ROLES.map { |role| [beuser_role_name(role), role] }
    end

    def beuser_role_name(role)
      t("roles.#{role}")
    end

    # The saved name: a panel that failed to save must not carry the typed one.
    def beuser_name(beuser)
      [beuser.firstname_in_database, beuser.lastname_in_database].compact_blank.join(' ').presence || beuser.email_in_database
    end

    def beuser_initials(beuser)
      beuser_name(beuser).split(/[\s@]+/).first(2).map { |part| part.first.upcase }.join
    end

    def beuser_state(beuser)
      beuser.active_in_database ? :active : :inactive
    end

    def beuser_cells(beuser)
      {
        role: directory_cell(beuser_role_name(beuser.role_in_database)),
        status: directory_cell(t("views.common.#{beuser_state(beuser)}"), tone: (:muted if beuser_state(beuser) == :inactive)),
        created: directory_cell(l(beuser.created_at.to_date), sort: beuser.created_at.to_i)
      }
    end

    def beuser_statistics(beusers)
      active = beusers.count(&:active?)
      [[t('admin.beusers.directory.active_accounts'), active], [t('admin.beusers.directory.inactive_accounts'), beusers.size - active]]
    end
  end
end
