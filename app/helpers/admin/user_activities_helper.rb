# frozen_string_literal: true

module Admin
  # The lists of what the users did (of all, of one, the security events) and the
  # panel that shows one activity.
  module UserActivitiesHelper
    COLUMNS = %i[name event reason ip organisation moment].freeze
    DEFAULT_COLUMNS = (COLUMNS - %i[organisation]).freeze
    # What and when before where: a list with its panel open shows the first columns.
    LOG_COLUMNS = %i[name activity category outcome moment ip organisation].freeze
    LOG_DEFAULT_COLUMNS = (LOG_COLUMNS - %i[category]).freeze
    # The rows of one user are named by what they did.
    USER_LOG_COLUMNS = (LOG_COLUMNS - %i[activity]).freeze
    USER_LOG_DEFAULT_COLUMNS = (LOG_DEFAULT_COLUMNS - %i[activity]).freeze
    # A wrong password happens to everybody; these two are for somebody to look at.
    ALARMING = %w[account_locked suspicious_activity].freeze

    def security_event_columns
      directory_columns(COLUMNS, default: DEFAULT_COLUMNS) { |key| t("admin.user_activities.columns.#{key}") }
    end

    # Only what the list holds: a choice without a row would find nothing.
    def security_event_filters(events)
      actions = UserActivity::SECURITY_EVENT_ACTIONS & events.map(&:action)
      [directory_filter(:event, label: t('admin.user_activities.columns.event'), all: t('admin.user_activities.security.all_events'),
                                options: actions.map { |action| [user_activity_event(action), action] })]
    end

    def security_event_cells(event)
      reason = user_activity_reason(event)
      {
        event: directory_cell(user_activity_event(event.action), tone: (:attention if ALARMING.include?(event.action))),
        reason: directory_cell(reason || '–', tone: (:muted unless reason), compact: reason.to_s),
        ip: directory_cell(event.ip_address.presence || '–', compact: event.ip_address.to_s),
        organisation: directory_cell(event.organisation&.name || '–', compact: event.organisation&.name.to_s),
        moment: directory_cell(admin_moment(event.created_at), sort: event.created_at.to_i)
      }
    end

    def user_activity_log_columns
      directory_columns(LOG_COLUMNS, default: LOG_DEFAULT_COLUMNS) { |key| t("admin.user_activities.columns.#{key}") }
    end

    def user_activity_own_columns
      directory_columns(USER_LOG_COLUMNS, default: USER_LOG_DEFAULT_COLUMNS) do |key|
        t("admin.user_activities.columns.#{key == :name ? :activity : key}")
      end
    end

    # narrowed_by: what the controller read from the address.
    def user_activity_filters(narrowed_by)
      choices = {
        action_type: [:activity, UserActivity::ACTIONS.values.map { |action| [user_activity_event(action), action] }.sort_by { |name, _| name.downcase }],
        category: [:category, UserActivity::CATEGORIES.values.map { |category| [user_activity_category(category), category] }],
        status: [:outcome, UserActivity::STATUSES.values.map { |status| [user_activity_status(status), status] }]
      }
      choices.map do |key, (label, options)|
        directory_filter(key, label: t("admin.user_activities.columns.#{label}"), all: t('admin.user_activities.index.all'),
                              options: options, selected: narrowed_by[key])
      end + %i[date_from date_to].map do |key|
        directory_filter(key, label: t("admin.user_activities.index.#{key}"), selected: narrowed_by[key])
      end
    end

    def user_activity_cells(activity)
      {
        activity: directory_cell(user_activity_title(activity)),
        category: directory_cell(user_activity_category(activity.category)),
        outcome: directory_cell(user_activity_status(activity.status), tone: (activity.status == 'failed' ? :attention : :muted),
                                                                       compact: (activity.status == 'success' ? '' : nil)),
        ip: directory_cell(activity.ip_address.presence || '–', compact: activity.ip_address.to_s),
        organisation: directory_cell(activity.organisation&.name || '–', compact: activity.organisation&.name.to_s),
        moment: directory_cell(tag.span(admin_moment(activity.created_at), title: admin_timestamp(activity.created_at)))
      }
    end

    def user_activity_event(action)
      t("admin.user_activities.events.#{action}")
    end

    def user_activity_category(category)
      t("admin.user_activities.categories.#{category}")
    end

    def user_activity_status(status)
      t("admin.user_activities.statuses.#{status}")
    end

    # A security event is called the same in every list and in the panel.
    def user_activity_title(activity)
      activity.security_event? ? user_activity_event(activity.action) : activity.description(include_ip: false)
    end

    # The address somebody signs in with; a deleted account has none left.
    def user_activity_person(user)
      user.deleted? ? deleted_user_name(user) : user.email
    end

    # The sign-in writes its reasons in English, whoever reads them.
    def user_activity_reason(activity)
      reason = activity.failure_reason.presence || activity.metadata&.dig('reason').presence
      reason && t("admin.user_activities.reasons.#{reason.parameterize(separator: '_')}", default: reason)
    end

    def user_activity_entries(activity, user)
      {
        t('admin.user_activities.columns.reason') => (user_activity_reason(activity) if activity.security_event?),
        t('admin.user_activities.columns.name') => link_to(user_activity_person(user), admin_user_path(user), data: { turbo_frame: '_top' }),
        t('admin.user_activities.columns.organisation') => user_activity_organisation(activity.organisation),
        t('admin.user_activities.columns.moment') => admin_timestamp(activity.created_at),
        t('admin.user_activities.columns.ip') => activity.ip_address,
        t('admin.user_activities.panel.browser') => activity.user_agent,
        t('admin.user_activities.panel.session') => activity.session_id
      }
    end

    # What the log keeps besides: { key => value }, and of a change both values.
    def user_activity_extras(activity)
      extras = (activity.metadata || {}).except('reason').transform_keys(&:humanize).transform_values(&:to_s)
      changes = (activity.attribute_changes || {}).transform_keys(&:humanize)
      extras.merge(changes.transform_values { |change| Array(change).map { |value| value.to_s.presence || '–' }.join(' → ') })
    end

    private

    def user_activity_organisation(organisation)
      organisation && link_to(organisation.name, admin_organisation_path(organisation), data: { turbo_frame: '_top' })
    end
  end
end
