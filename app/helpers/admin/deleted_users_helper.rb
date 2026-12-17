# frozen_string_literal: true

module Admin
  # The list of the erased accounts. A row has no panel: nothing is left to show.
  module DeletedUsersHelper
    COLUMNS = %i[name deleted deleter source reason].freeze

    def deleted_user_columns
      directory_columns(COLUMNS, default: COLUMNS) { |key| t("admin.deleted_users.columns.#{key}") }
    end

    def deleted_user_name(user)
      [user.first_name, user.last_name].compact_blank.join(' ').presence || user.email
    end

    # deletion: the UserDeletion of the account, nil for one from before they were kept.
    def deleted_user_cells(user, deletion)
      {
        deleted: directory_cell(admin_moment(user.deleted_at), sort: user.deleted_at.to_i),
        deleter: directory_cell(deletion&.deleter&.email || t('views.common.unknown'), tone: (:muted unless deletion&.deleter)),
        source: directory_cell(deletion ? t("admin.deleted_users.sources.#{deletion.source}") : '–'),
        reason: directory_cell(deletion&.reason.presence || t('admin.deleted_users.no_reason'), tone: (:muted if deletion&.reason.blank?))
      }
    end

    def deleted_user_statistics(stats)
      %i[deleted_today deleted_this_week deleted_this_month backend_deletions selfservice_deletions]
        .map { |key| [t("admin.deleted_users.statistics.#{key}"), stats[key]] }
    end
  end
end
