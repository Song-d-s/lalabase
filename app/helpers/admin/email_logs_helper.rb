# frozen_string_literal: true

module Admin
  # The mail log, the panel that shows one mail, and the numbers above the list.
  module EmailLogsHelper
    COLUMNS = %i[name subject organisation kind status moment].freeze
    WAITING = %w[queued deferred].freeze
    # What metadata holds besides the mail itself, which the panel shows elsewhere.
    SHOWN_METADATA = %w[subject from to error sent_at body].freeze
    # The moments of a delivery, in their order.
    STEPS = %i[created_at sent_at delivered_at opened_at clicked_at bounced_at failed_at].freeze

    # The policy of the frame that shows the text of a mail: styles and pictures,
    # nothing else. The frame is sandboxed besides.
    PREVIEW_POLICY = %(<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; ) +
                     %(img-src data: https: http:; font-src data:; base-uri 'none'; form-action 'none'">)

    def email_log_columns
      directory_columns(COLUMNS, default: COLUMNS) { |key| t("admin.email_logs.directory.columns.#{key}") }
    end

    # narrowed_by: what the controller read from the address.
    def email_log_filters(narrowed_by)
      [
        directory_filter(:status, label: t('admin.email_logs.directory.columns.status'), all: t('admin.email_logs.directory.all'),
                                  options: EmailLog.statuses.keys.map { |status| [email_log_status(status), status] },
                                  selected: narrowed_by[:status]),
        directory_filter(:date_from, label: t('admin.email_logs.directory.date_from'), selected: narrowed_by[:date_from]),
        directory_filter(:date_to, label: t('admin.email_logs.directory.date_to'), selected: narrowed_by[:date_to])
      ]
    end

    def email_log_status(status)
      t("admin.email_logs.statuses.#{status}")
    end

    def email_log_kind(log)
      t("admin.email_logs.sources.#{log.source_key}", default: log.source)
    end

    def email_log_subject(log)
      log.subject.presence || log.metadata['subject'].presence || t('views.common.no_subject')
    end

    def email_log_recipient(log)
      log.recipient_email.presence || t('admin.email_logs.directory.unknown_recipient')
    end

    def email_log_cells(log, organisation)
      time = log.sent_at || log.created_at
      {
        subject: directory_cell(truncate(email_log_subject(log), length: 60)),
        organisation: directory_cell(organisation || '–'),
        kind: directory_cell(email_log_kind(log)),
        status: directory_cell(email_log_status(log.status), tone: email_log_tone(log)),
        moment: directory_cell(admin_moment(time))
      }
    end

    # What did not arrive since a day: a link per status to the mails it counts.
    def email_log_failures(by_status, since:)
      by_status.slice(*EmailLog::FAILED_STATUSES).map do |status, count|
        link_to("#{email_log_status(status)} (#{count})", admin_email_logs_path(status: status, date_from: since))
      end
    end

    def email_log_entries(log, organisation)
      {
        t('admin.email_logs.directory.columns.status') => email_log_status(log.status),
        t('admin.email_logs.show.from') => log.metadata['from'],
        t('admin.email_logs.directory.columns.kind') => email_log_kind(log),
        t('admin.email_logs.directory.columns.organisation') => organisation,
        t('admin.email_logs.show.message_id') => log.provider_message_id
      }
    end

    def email_log_steps(log)
      STEPS.to_h { |step| [t("admin.email_logs.show.steps.#{step}"), log[step] && admin_timestamp(log[step])] }
           .merge(t('admin.email_logs.show.open_count') => (log.open_count if log.open_count.to_i > 1))
    end

    def email_log_failure(log)
      [log.bounce_type, log.failure_reason, log.metadata['error']].compact_blank.uniq.join(' · ').presence
    end

    def email_log_extras(log)
      log.metadata.except(*SHOWN_METADATA).to_h { |key, value| [key.humanize, value.to_s.truncate(100).presence] }
    end

    private

    def email_log_tone(log)
      return :attention if log.failed?

      :muted if WAITING.include?(log.status)
    end
  end
end
