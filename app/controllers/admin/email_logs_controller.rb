# frozen_string_literal: true

require 'csv'

module Admin
  # ==================================================================================
  # EmailLogsController - Comprehensive Email Monitoring Dashboard
  # ==================================================================================
  #
  # PURPOSE:
  # Administrative dashboard for monitoring and managing all email activity
  # across all organisations. Provides insight into delivery performance,
  # error analysis and allows manual interventions when problems occur.
  #
  # MAIN FEATURES:
  # 1. Dashboard view with statistics and alerts
  # 2. Detailed email logs with filtering and search
  # 3. Email preview with full HTML content
  # 4. Resend functionality for failed emails
  # 5. CSV export for reporting and analysis
  # 6. JSON API for chart integration
  #
  # ARCHITECTURE CONSIDERATIONS:
  #
  # MULTI-TENANCY:
  # - Uses EmailLog.unscoped for cross-tenant access
  # - No ActsAsTenant in the admin area (global view)
  # - Avoids tenant-scoped associations (User, Notification)
  # - Uses denormalized fields (recipient_email instead of a User relation)
  #
  # PERFORMANCE OPTIMIZATIONS:
  # - Paged by Pagination::Page, 25 rows a page (`?limit=` up to 100)
  # - Minimal eager loading (only :notification, :organisation)
  # - Aggregated statistics with database-level queries
  # - Table-prefixed columns for unambiguous join queries
  #
  # FILTER STRATEGY:
  # - Status filter for targeted problem analysis
  # - Date range for time-based evaluations
  # - Organisation filter for tenant-specific views
  # - Full-text search in recipient_email for user support
  #
  # DASHBOARD METRICS:
  # - Delivery Rate: (delivered + opened + clicked) / total * 100
  # - Open Rate: (opened + clicked) / sent * 100
  # - Bounce Rate: bounced / sent * 100
  # - Top Organisations: sorted by email volume
  #
  # ERROR HANDLING:
  # - Graceful degradation when data is missing
  # - Division-by-zero protection in rate calculations
  # - Transactional resend with rollback on errors
  #
  # SECURITY CONSIDERATIONS:
  # - Admin-only access (ApplicationController check)
  # - CSRF protection for resend actions
  # - No direct exposure of user data
  # - CSV export without sensitive metadata
  #
  # UI/UX DECISIONS:
  # - The shared admin list (app/views/admin/directory), searched, filtered and
  #   paged by the server
  # - One mail is a panel beside the list
  # - What did not arrive in the last days is named above the list
  # - One-click resend with confirmation dialog
  #
  # INTEGRATION POINTS:
  # - Letter Opener for development preview
  # - Email provider webhooks (Postmark, SendGrid ready)
  # - Background jobs (Solid Queue) for resend
  #
  # USAGE EXAMPLES:
  #
  #   # Dashboard with filters
  #   GET /admin/email_logs?status=bounced&date_from=2025-01-01
  #
  #   # One mail, beside the list or on a page of its own
  #   GET /admin/email_logs/:id
  #
  #   # Resend a failed email
  #   POST /admin/email_logs/:id/resend
  #
  #   # CSV export
  #   GET /admin/email_logs/export?organisation_id=xxx
  #
  #   # Chart data API
  #   GET /admin/email_logs/stats?days=30
  #
  class EmailLogsController < ApplicationController
    LOGS_PER_PAGE = 25
    # `?limit=` sets another page size, up to this, as it did under the pagination
    # gem (its limit extra). No control on the page sets it; addresses that carry
    # it keep working.
    MAX_LOGS_PER_PAGE = 100

    # Whitelists for filtering and validation
    ALLOWED_SORT_COLUMNS = %w[created_at sent_at delivered_at status].freeze
    ALLOWED_SORT_DIRECTIONS = %w[asc desc].freeze
    MAX_SEARCH_LENGTH = 100
    MAX_DATE_RANGE_DAYS = 365
    # Today and the days before it that the numbers above the list count.
    STATISTICS_DAYS = 7

    # The columns of the CSV export, in their order; their names are admin.email_logs.csv.
    CSV_COLUMNS = %i[id organisation recipient subject status sent_at delivered_at opened_at bounced_at
                     open_count click_count bounce_type failure_reason kind].freeze

    # Disable tenant scoping for all actions in this controller
    # Admin area needs to see all email logs across all organizations
    around_action :without_tenant

    before_action :set_email_log, only: %i[show resend]
    before_action :read_narrowing, only: %i[index export]

    def without_tenant(&block)
      ActsAsTenant.without_tenant(&block)
    end

    def index
      # Build scope without tenant restrictions (around_action handles tenant removal)
      email_logs_scope = build_filtered_scope

      @pagy, @email_logs = Pagination::Page.of(email_logs_scope, page: params[:page], limit: logs_per_page)

      # Resolve organisation names for the table in a single query (see
      # #organisation_names_for -- includes(:organisation) N+1s under this stack).
      @organisation_names = organisation_names_for(@email_logs)

      @stats = calculate_dashboard_stats

      respond_to do |format|
        format.html
        format.json { render json: @email_logs }
      end
    end

    private

    def logs_per_page
      Pagination::Page.size(params[:limit], default: LOGS_PER_PAGE, max: MAX_LOGS_PER_PAGE)
    end

    def build_filtered_scope
      # NOTE: do NOT includes(:organisation) here. Under the admin without-tenant
      # stack, acts_as_tenant degrades the :organisation eager-load to per-row
      # lazy loads (N+1). Organisation names are resolved via @organisation_names.
      scope = EmailLog.unscoped

      # Apply filters with whitelist validation
      scope = apply_status_filter(scope)
      scope = apply_organisation_filter(scope)
      scope = apply_date_filters(scope)
      scope = apply_search_filter(scope)
      apply_sorting(scope)
    end

    # Resolve organisation names for a set of logs in ONE query. belongs_to
    # :organisation degrades to per-row lazy loads under the admin without-tenant
    # stack (acts_as_tenant defeats includes(:organisation)), so both the index
    # table and the CSV export look names up explicitly.
    def organisation_names_for(logs)
      Admin::Organisation.names_by_id(logs.map(&:organisation_id))
    end

    # What the address narrows the list to, as it was understood: a value nobody
    # can filter by is none. A range longer than MAX_DATE_RANGE_DAYS starts that
    # many days back.
    def read_narrowing
      @narrowed_by = {
        status: params[:status].presence_in(EmailLog.statuses.keys),
        date_from: date_param(:date_from),
        date_to: date_param(:date_to),
        search: (params[:search].strip[0...MAX_SEARCH_LENGTH].presence if params[:search].is_a?(String))
      }
      from, to = @narrowed_by.values_at(:date_from, :date_to)
      return unless from && to && (to - from).to_i > MAX_DATE_RANGE_DAYS

      flash.now[:warning] = t('flash.admin.email_logs.date_range_limited', days: MAX_DATE_RANGE_DAYS)
      @narrowed_by[:date_from] = MAX_DATE_RANGE_DAYS.days.ago.to_date
    end

    # A text Date.parse cannot read is no date. Over 128 characters it raises a
    # plain ArgumentError, of which Date::Error is only a part.
    def date_param(key)
      Date.parse(params[key]) if params[key].is_a?(String)
    rescue ArgumentError
      nil
    end

    def apply_status_filter(scope)
      status = @narrowed_by[:status]
      status ? scope.where(status: status) : scope
    end

    def apply_organisation_filter(scope)
      if params[:organisation_id].present? && valid_uuid?(params[:organisation_id])
        scope.where(organisation_id: params[:organisation_id])
      else
        scope
      end
    end

    # No further back than MAX_DATE_RANGE_DAYS and not into the future.
    def apply_date_filters(scope)
      from, to = @narrowed_by.values_at(:date_from, :date_to)
      scope = scope.where('email_logs.created_at >= ?', [from.beginning_of_day, MAX_DATE_RANGE_DAYS.days.ago].max) if from
      scope = scope.where('email_logs.created_at <= ?', [to.end_of_day, Time.current].min) if to
      scope
    end

    def apply_search_filter(scope)
      search = @narrowed_by[:search]
      return scope unless search

      scope.where('recipient_email ILIKE ?', "%#{ActiveRecord::Base.sanitize_sql_like(search)}%")
    end

    def apply_sorting(scope)
      sort_column = params[:sort].presence_in(ALLOWED_SORT_COLUMNS) || 'created_at'
      sort_direction = params[:direction].presence_in(ALLOWED_SORT_DIRECTIONS) || 'desc'

      # Prefix with table name to avoid ambiguity
      scope.order("email_logs.#{sort_column} #{sort_direction}")
    end

    def valid_uuid?(string)
      uuid_regex = /\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/i
      string.match?(uuid_regex)
    end

    public

    def show
      @organisation_name = organisation_names_for([@email_log])[@email_log.organisation_id]

      respond_to do |format|
        format.html { render layout: !turbo_frame_request? }
        format.json do
          # Sanitize JSON output to prevent data leaks
          render json: @email_log.as_json(
            only: %i[id status subject recipient_email sent_at delivered_at],
            methods: [:body_preview]
          )
        end
      end
    end

    def resend
      if @email_log.can_resend?
        new_log = @email_log.resend!

        respond_to do |format|
          format.html do
            flash[:success] = t('flash.admin.email_logs.resend_queued')
            redirect_to admin_email_logs_path
          end
          format.json { render json: { success: true, new_log_id: new_log.id } }
        end
      else
        respond_to do |format|
          format.html do
            flash[:error] = t('flash.admin.email_logs.resend_failed')
            redirect_to admin_email_logs_path
          end
          format.json { render json: { success: false, error: t('flash.admin.email_logs.resend_failed') }, status: :unprocessable_content }
        end
      end
    end

    def stats
      # API endpoint for chart data
      scope = EmailLog.unscoped

      # Apply filters
      scope = scope.where(organisation_id: params[:organisation_id]) if params[:organisation_id].present?

      scope = if params[:days].present?
                scope.where('created_at >= ?', params[:days].to_i.days.ago)
              else
                scope.where('created_at >= ?', 30.days.ago)
              end

      stats = {
        by_status: scope.group(:status).count,
        by_day: scope.group('DATE(created_at)').count,
        by_hour: scope.where('created_at >= ?', 24.hours.ago)
                      .group("DATE_TRUNC('hour', created_at)")
                      .count,
        delivery_rate: calculate_delivery_rate(scope),
        open_rate: calculate_open_rate(scope),
        bounce_rate: calculate_bounce_rate(scope)
      }

      render json: stats
    end

    def export
      # Set headers for streaming
      headers['Content-Type'] = 'text/csv'
      headers['Content-Disposition'] = "attachment; filename=\"email_logs_#{Date.current}.csv\""
      headers['Cache-Control'] = 'no-cache'
      headers['X-Accel-Buffering'] = 'no' # Disable nginx buffering for streaming
      headers.delete('Content-Length') # Allow streaming

      # Export email logs as CSV using same filters as index
      scope = build_filtered_scope

      # Limit export size to prevent memory issues
      max_export_rows = 100_000
      row_count = 0

      # The body below streams after the callbacks of this request have ended, and with them
      # its language: every text of the file is read here.
      columns = CSV_COLUMNS.map { |column| t("admin.email_logs.csv.#{column}") }
      unknown_organisation = t('admin.email_logs.csv.unknown_organisation')
      no_recipient = t('views.common.na')
      no_subject = t('views.common.no_subject')
      row_limit = t('admin.email_logs.csv.row_limit', limit: helpers.number_with_delimiter(max_export_rows))

      # Stream CSV data
      self.response_body = Enumerator.new do |yielder|
        # Write headers
        yielder << CSV.generate_line(columns)

        # The Enumerator body streams AFTER the around_action :without_tenant has
        # unwound, so re-establish the tenant-less context here. Otherwise the
        # deferred find_in_batches raises ActsAsTenant NoTenantSet (require_tenant
        # is process-wide). Admin CSV export is cross-org by design.
        ActsAsTenant.without_tenant do
          # Stream data in batches to control memory usage
          scope.find_in_batches(batch_size: 1000) do |batch|
            # Resolve org names once per batch (see #organisation_names_for) instead
            # of lazy-loading log.organisation per row -- that was a per-row N+1.
            org_names = organisation_names_for(batch)

            batch.each do |log|
              row_count += 1

              # Stop if we hit the limit
              if row_count > max_export_rows
                yielder << CSV.generate_line([row_limit])
                break
              end

              # Generate CSV row with safe data extraction
              row = [
                log.id,
                org_names[log.organisation_id] || unknown_organisation,
                log.recipient_email || no_recipient,
                (log.subject || log.metadata&.dig('subject') || no_subject).truncate(100),
                log.status,
                log.sent_at&.strftime('%Y-%m-%d %H:%M:%S'),
                log.delivered_at&.strftime('%Y-%m-%d %H:%M:%S'),
                log.opened_at&.strftime('%Y-%m-%d %H:%M:%S'),
                log.bounced_at&.strftime('%Y-%m-%d %H:%M:%S'),
                log.open_count || 0,
                log.click_count || 0,
                log.bounce_type,
                log.failure_reason&.truncate(200),
                log.source_key
              ]
              yielder << CSV.generate_line(Lalabase::CsvSafe.row(row))
            end

            break if row_count > max_export_rows
          end
        end
      end
    rescue Timeout::Error => e
      Rails.logger.error "CSV export timeout: #{e.message}"
      render json: { error: t('flash.admin.email_logs.export_timeout') }, status: :unprocessable_entity
    rescue StandardError => e
      Rails.logger.error "CSV export error: #{e.message}"
      render json: { error: t('flash.admin.email_logs.export_failed') }, status: :internal_server_error
    end

    private

    def set_email_log
      @email_log = EmailLog.unscoped.find(params[:id])
    end

    # The numbers above the list: how many mails per status, most first, and per
    # day, oldest first. No delivery, open or bounce rate: plain SMTP reports
    # nothing back, so a status never advances past `sent` and the rates were
    # always 0.0 %. The rate helpers live on for the `stats` JSON endpoint.
    def calculate_dashboard_stats
      since = (STATISTICS_DAYS - 1).days.ago.to_date
      scope = EmailLog.unscoped.where(created_at: since.beginning_of_day..)
      per_day = scope.group('DATE(email_logs.created_at)').count

      {
        since: since,
        by_status: scope.group(:status).count.sort_by { |_, count| -count }.to_h,
        by_day: (since..Date.current).index_with { |day| per_day.fetch(day, 0) }
      }
    end

    # Safe percentage calculation with nil and zero protection
    def safe_percentage(numerator, denominator)
      return 0.0 if denominator.nil? || denominator.zero? || numerator.nil?
      return 0.0 if numerator < 0 || denominator < 0

      result = (numerator.to_f / denominator) * 100
      result.finite? ? result.round(2) : 0.0
    end

    def calculate_delivery_rate(scope)
      total = scope.count
      delivered = scope.where(status: %i[delivered opened clicked]).count
      safe_percentage(delivered, total)
    end

    def calculate_open_rate(scope)
      sent = scope.where(status: %i[sent delivered opened clicked]).count
      opened = scope.where(status: %i[opened clicked]).count
      safe_percentage(opened, sent)
    end

    def calculate_bounce_rate(scope)
      sent = scope.where(status: %i[sent delivered bounced]).count
      bounced = scope.where(status: :bounced).count
      safe_percentage(bounced, sent)
    end
  end
end
