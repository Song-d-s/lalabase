# frozen_string_literal: true

module Admin
  # Words of the mail log's pages.
  module EmailLogsHelper
    # A mail's status as the operator reads it.
    def email_log_status_label(status)
      t("activerecord.enums.email_log.status.#{status}")
    end
  end
end
