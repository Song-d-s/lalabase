# frozen_string_literal: true

module Admin
  # The list of the users and the panel beside it (app/views/admin/directory is
  # the frame both stand in).
  module UsersHelper
    DEFAULT_COLUMNS = %i[name organisations status seen].freeze
    COLUMNS = (DEFAULT_COLUMNS + %i[roles created language]).freeze
    # The first one that applies is what the list says; the filter finds a user
    # by each of them.
    STATES = %i[deletion inactive locked unconfirmed active].freeze

    def admin_user_columns
      directory_columns(COLUMNS, default: DEFAULT_COLUMNS) { |key| t("admin.users.directory.columns.#{key}") }
    end

    def admin_user_filters(users)
      organisations = users.flat_map { |user| user.memberships.map(&:organisation) }.uniq.sort_by { |org| org.name.downcase }
      [
        directory_filter(:status, label: t('admin.users.directory.columns.status'), all: t('admin.users.directory.all_states'),
                                  options: STATES.reverse.map { |state| [t("admin.users.directory.states.#{state}"), state] }),
        directory_filter(:organisation, label: t('admin.users.directory.organisation'), all: t('admin.users.directory.all_organisations'),
                                        options: [[t('admin.users.directory.without_organisation'), :none]] +
                                                 organisations.map { |organisation| [organisation.name, organisation.id] })
      ]
    end

    def admin_user_filter_values(user)
      { status: admin_user_states(user), organisation: user.memberships.map(&:organisation_id).presence || [:none] }
    end

    def admin_user_states(user)
      states = []
      states << :deletion if user.deletion_scheduled?
      states << :inactive unless user.active?
      states << :locked if user.access_locked?
      states << :unconfirmed if user.confirmed_at.nil?
      states.presence || [:active]
    end

    def admin_user_cells(user)
      {
        organisations: admin_user_organisations_cell(user),
        status: admin_user_status_cell(user),
        seen: directory_cell(admin_user_moment(user.last_seen_at), sort: user.last_seen_at.to_i, tone: (:muted unless user.last_seen_at)),
        roles: directory_cell(admin_user_memberships(user).map { |membership| membership_role_name(membership.role) }.uniq.join(', ').presence || '–'),
        created: directory_cell(l(user.created_at.to_date), sort: user.created_at.to_i),
        language: directory_cell(invitation_language_name(user.language_preference))
      }
    end

    # Under the name on the page of one account: every state it is in.
    def admin_user_state_line(user)
      return t('views.admin.users.show.deleted_on', date: l(user.deleted_at.to_date)) if user.deleted?

      admin_user_states(user).map { |state| admin_user_state_name(user, state) }.join(', ')
    end

    # { level => the areas a person has at this level in one project }
    def admin_user_areas_by_level(permission)
      permission.access_summary.group_by { |_area, access| access[:level] }.transform_values do |areas|
        areas.map { |area, _access| t("views.organisations.project_permissions.areas.#{area}") }.join(', ')
      end
    end

    # In the order of the alphabet, as the panel lists them.
    def admin_user_memberships(user)
      user.memberships.sort_by { |membership| membership.organisation.name.downcase }
    end

    # In one line: the first organisation and how many more there are.
    def admin_user_organisation_line(user)
      first, *others = admin_user_memberships(user).map { |membership| membership.organisation.name }
      return t('admin.users.directory.without_organisation') unless first

      others.empty? ? first : "#{first} +#{others.size}"
    end

    def admin_user_moment(time)
      time ? admin_moment(time) : t('admin.users.directory.never')
    end

    def admin_user_statistics(users, deleted)
      active = users.count(&:active?)
      [[t('admin.users.directory.active_accounts'), active],
       [t('admin.users.directory.inactive_accounts'), users.size - active],
       [t('admin.users.directory.deleted_accounts'), deleted]]
    end

    private

    def admin_user_organisations_cell(user)
      names = admin_user_memberships(user).map { |membership| membership.organisation.name }
      compact = admin_user_organisation_line(user)
      return directory_cell(t('admin.users.directory.no_organisation'), tone: :muted, compact: compact) if names.empty?
      return directory_cell(names.first) if names.one?

      directory_cell(safe_join([names.first, ' ', tag.span("+#{names.size - 1}", class: 'dir-muted', title: names.drop(1).join(', '))]),
                     sort: names.first, compact: compact)
    end

    def admin_user_status_cell(user)
      state = admin_user_states(user).first
      directory_cell(admin_user_state_name(user, state), tone: { active: nil, inactive: :muted }.fetch(state, :attention))
    end

    def admin_user_state_name(user, state)
      return t("admin.users.directory.states.#{state}") unless state == :deletion

      t('admin.users.directory.deletion_on', date: l(user.scheduled_deletion_at.to_date))
    end
  end
end
