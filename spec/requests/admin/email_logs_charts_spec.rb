# frozen_string_literal: true

require 'rails_helper'

# Request spec (not controller spec) on purpose -- exercises the real admin path
# + the beuser session, matching spec/requests/admin/accounts_spec.rb.
#
# Guards the two distributions of the mail log (per status, per day). They used to
# be dead: the view rendered empty <canvas> elements that depended on Chart.js,
# which was never bundled into the asset pipeline -> permanently blank boxes, no
# JS error. They are server-rendered bars derived from @stats[:by_status] /
# @stats[:by_day]. These tests assert the rendered bars/values appear, so a
# regression back to empty canvases (or a broken aggregation) fails here instead
# of shipping blank.
#
# The full request path also runs under Prosopite (N+1 detection). The dashboard
# resolves organisation names via a preloaded hash (@organisation_names) because
# includes(:organisation) degrades to a per-row lazy load through the
# acts_as_tenant without-tenant admin stack -- these specs therefore also guard
# that the table stays N+1-free.
RSpec.describe 'Admin::EmailLogs dashboard charts', type: :request do
  let(:admin_beuser) { create(:beuser) } # factory: role 'admin', active
  let(:organisation) { create(:organisation) }

  def log_in_admin
    post admin_log_in_path, params: { email: admin_beuser.email, password: admin_beuser.password }
    expect(response).to redirect_to(admin_dashboard_path)
  end

  # The bars of one distribution: label => [count beside the bar, length, full length].
  def distributions
    Nokogiri::HTML(response.body).css('dl.distribution').map do |list|
      list.css('div').to_h do |entry|
        bar = entry.at_css('meter')
        [entry.at_css('dt').text.strip, [entry.at_css('dd').text.strip, bar['value'], bar['max']]]
      end
    end
  end

  describe 'GET /admin/email_logs' do
    context 'with email logs in the last 7 days' do
      before do
        # Factory creation makes per-record organisation validation queries
        # (belongs_to + acts_as_tenant on EmailLog/Notification) -- not a request
        # N+1, so pause Prosopite around setup (same pattern as ticket_spec.rb /
        # knowledge_search_query_spec.rb). The GET in each example is still scanned
        # and stays N+1-free thanks to @organisation_names.
        Prosopite.pause do
          ActsAsTenant.with_tenant(organisation) do
            create_list(:email_log, 3, :delivered, organisation: organisation)
            create(:email_log, :failed, organisation: organisation)
          end
        end
      end

      it 'server-renders the status distribution as bars, not a Chart.js canvas' do
        log_in_admin

        get admin_email_logs_path

        expect(response).to have_http_status(:ok)
        expect(response.body).not_to include('<canvas')
        # Most first, each against the largest.
        expect(distributions.first).to eq(
          I18n.t('admin.email_logs.statuses.delivered') => %w[3 3 3],
          I18n.t('admin.email_logs.statuses.failed') => %w[1 1 3]
        )
      end

      it 'server-renders the daily volume as bars with a label for today' do
        log_in_admin

        get admin_email_logs_path

        expect(response).to have_http_status(:ok)
        per_day = distributions.second
        # Every day of the window, the ones without a mail too.
        expect(per_day.size).to eq(Admin::EmailLogsController::STATISTICS_DAYS)
        expect(per_day.to_a.last).to eq([I18n.l(Date.current, format: :short), %w[4 4 4]])
        expect(per_day.values.first(6)).to all(eq(%w[0 0 4]))
      end
    end

    context 'with no email logs in the window' do
      it 'shows the empty-state copy instead of a blank chart box' do
        log_in_admin

        get admin_email_logs_path # no logs -> no org N+1, scan normally

        expect(response).to have_http_status(:ok)
        expect(response.body).to include(
          I18n.t('admin.email_logs.directory.no_statistics')
        )
      end
    end
  end
end
