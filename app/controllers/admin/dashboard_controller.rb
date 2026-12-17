# frozen_string_literal: true

module Admin
  # The start page of the admin area: what came in last, and what runs here.
  class DashboardController < Admin::ApplicationController
    NEWEST_ACCOUNTS = 3
    LATEST_EMAILS = 5

    def index
      @organisations = Admin::Organisation.order(created_at: :desc, id: :desc).limit(NEWEST_ACCOUNTS).to_a
      @member_counts = Admin::Membership.where(organisation_id: @organisations.map(&:id)).group(:organisation_id).count
      @users = Admin::User.listed.with_memberships.order(created_at: :desc, id: :desc).limit(NEWEST_ACCOUNTS).to_a
      @emails = EmailLog.unscoped.last_sent.limit(LATEST_EMAILS).to_a
      @email_organisations = Admin::Organisation.names_by_id(@emails.map(&:organisation_id))
      @commit = Lalabase::Deployment.commit
      @deployed_at = Lalabase::Deployment.deployed_at
    end
  end
end
