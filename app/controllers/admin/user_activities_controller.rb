# frozen_string_literal: true

require 'csv'

module Admin
  class UserActivitiesController < Admin::ApplicationController
    include ListParameters

    ACTIVITIES_PER_PAGE = 25
    # How many security events the list holds, and from how many failed sign-ins
    # within a day on an account or an address is named above it.
    NEWEST = 100
    SUSPICIOUS_USER = 3
    SUSPICIOUS_IP = 5
    # The accounts the statistics name, by what they did since.
    MOST_ACTIVE = 5
    MOST_ACTIVE_SINCE = 7.days

    before_action :read_narrowing, only: %i[index user_activities export]

    CSV_COLUMNS = %i[id user action category status ip_address organisation created_at failure_reason].freeze

    # GET /admin/user_activities
    # What every user did, searched, filtered and paged by the server.
    def index
      # One user has a list of their own.
      return redirect_to(admin_user_user_activities_path(params[:user_id], request.query_parameters.except(:user_id))) if params[:user_id].present?

      page_of(UserActivity.all)
      @users = Admin::User.where(id: @activities.map(&:user_id)).index_by(&:id)
      @today = UserActivity.today.then do |today|
        { users: today.distinct.count(:user_id), activities: today.count,
          failed_logins: today.failed.for_action('login_failed').count, registrations: today.for_action('registered').count }
      end
      @most_active = most_active_users
    end

    # GET /admin/users/:user_id/activities
    # What one user did. Admin::User finds a deleted account as well.
    def user_activities
      @user = Admin::User.find(params[:user_id])
      activities = UserActivity.where(user_id: @user.id)
      page_of(activities)
      @logins = activities.for_action('login').count
      @failed_logins = activities.for_action('login_failed').count
      @by_category = activities.group(:category).count.sort_by { |_, count| -count }
    end

    # GET /admin/user_activities/:id
    # One activity: the panel beside each of the lists, a page in a tab of its own.
    # Admin::User, because the association does not find a deleted account.
    def show
      @activity = UserActivity.includes(:organisation).find(params[:id])
      @user = Admin::User.find(@activity.user_id)
      @session_activities = @activity.session_id.present? ? UserActivity.where(session_id: @activity.session_id).excluding(@activity).recent.limit(5) : []

      render layout: !turbo_frame_request?
    end

    # GET /admin/user_activities/security
    def security
      @security_events = UserActivity.security_events.includes(:organisation).recent.limit(NEWEST).to_a
      @users = Admin::User.where(id: @security_events.map(&:user_id)).index_by(&:id)

      failed_logins = UserActivity.for_action('login_failed').where(created_at: 24.hours.ago..)
      @suspicious_users = suspicious_users(failed_logins)
      @suspicious_ips = failed_logins.where.not(ip_address: nil).group(:ip_address).having('COUNT(*) >= ?', SUSPICIOUS_IP)
                                     .count.sort_by { |_, count| -count }
    end

    # POST /admin/user_activities/export
    # What a list shows, all of its pages, as CSV.
    def export
      activities = narrowed(UserActivity.all).includes(:user, :organisation)
      activities = activities.security_events if params[:events] == 'security'
      activities = activities.for_user(params[:user_id]) if params[:user_id].present?

      respond_to do |format|
        format.csv do
          csv_data = CSV.generate(headers: true) do |csv|
            csv << CSV_COLUMNS.map { |column| t("views.admin.user_activities.csv.#{column}") }

            activities.find_each do |activity|
              row = [
                activity.id,
                activity.user&.email, # nil for a deleted account
                activity.action,
                activity.category,
                activity.status,
                activity.ip_address,
                activity.organisation&.name,
                activity.created_at.iso8601,
                activity.failure_reason_label
              ]
              csv << Lalabase::CsvSafe.row(row)
            end
          end

          send_data csv_data, filename: "user_activities_#{Date.current}.csv", type: 'text/csv'
        end
      end
    end

    private

    # [[user, failed sign-ins], ...], the most first. Not a deleted account: nobody can sign in to it.
    def suspicious_users(failed_logins)
      users_by_count(failed_logins.group(:user_id).having('COUNT(*) >= ?', SUSPICIOUS_USER).count)
    end

    # What the address narrows the list to, as it was understood: a value nobody can filter by is none.
    def read_narrowing
      @narrowed_by = {
        action_type: params[:action_type].presence_in(UserActivity::ACTIONS.values),
        category: params[:category].presence_in(UserActivity::CATEGORIES.values),
        status: params[:status].presence_in(UserActivity::STATUSES.values),
        date_from: date_param(:date_from),
        date_to: date_param(:date_to),
        search: (search_param unless action_name == 'user_activities') # there is one user
      }
    end

    def narrowed(activities)
      from, to = @narrowed_by.values_at(:date_from, :date_to)
      activities = activities.where({ action: @narrowed_by[:action_type], **@narrowed_by.slice(:category, :status) }.compact)
      activities = activities.where(created_at: from&.beginning_of_day..to&.end_of_day) if from || to
      @narrowed_by[:search] ? activities.and(found(@narrowed_by[:search])) : activities
    end

    # By who it was, also under the name of a deleted account, or from where.
    def found(text)
      pattern = "%#{ActiveRecord::Base.sanitize_sql_like(text)}%"
      people = Admin::User.where("email ILIKE :pattern OR CONCAT_WS(' ', first_name, last_name) ILIKE :pattern", pattern: pattern)
      UserActivity.where(user_id: people.select(:id)).or(UserActivity.where('user_activities.ip_address ILIKE ?', pattern))
    end

    # The id orders what was written at one moment, so no page repeats a row of the one before.
    def page_of(activities)
      @page, @activities = Pagination::Page.of(narrowed(activities).includes(:organisation).recent.order(:id),
                                               page: params[:page], limit: ACTIVITIES_PER_PAGE)
    end

    # [[user, activities], ...], the most first, without the deleted accounts.
    def most_active_users
      users_by_count(UserActivity.where(created_at: MOST_ACTIVE_SINCE.ago.., user_id: ::User.select(:id))
                                 .group(:user_id).order(Arel.sql('COUNT(*) DESC')).limit(MOST_ACTIVE).count)
    end

    # { user_id => count } as [[user, count], ...], the most first; ::User leaves the deleted accounts out.
    def users_by_count(counts)
      ::User.where(id: counts.keys).map { |user| [user, counts.fetch(user.id)] }.sort_by { |_, count| -count }
    end
  end
end
