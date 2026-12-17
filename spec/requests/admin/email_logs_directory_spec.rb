# frozen_string_literal: true

require 'rails_helper'

# GET /admin/email_logs as the shared list that the server searches, filters and
# pages, and one mail as the panel beside it (GET :id).
RSpec.describe 'Admin::EmailLogs directory', :ci_guard, type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:operator) { create(:beuser) }
  let(:organisation) { create(:organisation, name: 'Werkstatt Nord') }
  let(:frame) { { 'Turbo-Frame' => Admin::DirectoryHelper::DIRECTORY_FRAME } }

  before do
    post admin_log_in_path, params: { email: operator.email, password: operator.password }
    expect(response).to redirect_to(admin_dashboard_path)
  end

  def mail(*traits, **attributes)
    Prosopite.pause do
      ActsAsTenant.with_tenant(organisation) { create(:email_log, *traits, organisation: organisation, **attributes) }
    end
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def listed
    page.css('tbody tr[data-id]').pluck('data-id')
  end

  describe 'the list' do
    it 'shows what the address narrows it to, with a way out of each filter' do
      wanted = mail(:failed, recipient_email: 'ada@example.com')
      mail(:delivered, recipient_email: 'ada@example.com')
      mail(:failed, recipient_email: 'ben@example.com')

      get admin_email_logs_path, params: { status: 'failed', search: 'ADA', date_from: Date.current.iso8601 }

      expect(listed).to eq([wanted.id])
      expect(page.at_css('#dir-count').text).to eq('1')
      expect(page.at_css('#dir-query')['value']).to eq('ADA')
      expect(page.at_css('#dir-filter-status option[selected]')['value']).to eq('failed')
      links = page.css('.dir-filters-active a').pluck('href').map { |href| Rack::Utils.parse_query(URI(href).query) }
      expect(links).to eq([{ 'date_from' => Date.current.iso8601, 'search' => 'ADA' }, { 'search' => 'ADA', 'status' => 'failed' }])
      expect(Rack::Utils.parse_query(URI(page.at_css('#email-export')['href']).query))
        .to eq('date_from' => Date.current.iso8601, 'search' => 'ADA', 'status' => 'failed')
    end

    # Date.parse refuses a text over 128 characters with a plain ArgumentError, not a Date::Error.
    long_date = "#{Date.current.iso8601}#{' ' * 130}"

    { 'an unknown status' => { status: 'nonsense' }, 'a list of statuses' => { status: ['failed'] },
      'a word for a date' => { date_from: 'someday' }, 'a hash for a date' => { date_to: { a: 'b' } },
      'a date padded past 128 characters' => { date_from: long_date },
      'a list to search for' => { search: ['x'] }, 'blanks to search for' => { search: '   ' } }.each do |name, params|
      it "takes #{name} for no filter" do
        log = mail(:delivered)

        get admin_email_logs_path, params: params

        expect(response).to have_http_status(:ok)
        expect(listed).to eq([log.id])
        expect(page.css('.dir-filters-active a')).to be_empty
      end
    end

    it 'exports without a date it cannot read' do
      log = mail(:delivered)

      get export_admin_email_logs_path, params: { date_to: long_date }

      expect(response).to have_http_status(:ok)
      expect(response.body).to include(log.id)
    end

    EmailLog.statuses.each_key do |status|
      it "filters by the status #{status}" do
        logs = EmailLog.statuses.keys.index_with { |each| mail(status: each) }

        get admin_email_logs_path, params: { status: status }

        expect(listed).to eq([logs.fetch(status).id])
      end
    end

    it 'searches for the first hundred characters of what was typed' do
      wanted = mail(:delivered, recipient_email: "#{'a' * 100}@example.com")

      get admin_email_logs_path, params: { search: "#{'a' * 100}b" }

      expect(listed).to eq([wanted.id])
      expect(page.at_css('#dir-query')['value']).to eq('a' * 100)
    end

    describe 'a range of dates' do
      let(:limit) { Admin::EmailLogsController::MAX_DATE_RANGE_DAYS }
      let(:warning) { I18n.t('flash.admin.email_logs.date_range_limited', days: limit) }

      def exported_from
        Rack::Utils.parse_query(URI(page.at_css('#email-export')['href']).query)['date_from']
      end

      it "keeps a range of #{Admin::EmailLogsController::MAX_DATE_RANGE_DAYS} days" do
        from = Date.current - limit

        get admin_email_logs_path, params: { date_from: from.iso8601, date_to: Date.current.iso8601 }

        expect(response.body).not_to include(warning)
        expect(exported_from).to eq(from.iso8601)
      end

      it 'shortens a longer one to that many days back, and says so' do
        get admin_email_logs_path, params: { date_from: (Date.current - limit - 1).iso8601, date_to: Date.current.iso8601 }

        expect(response.body).to include(warning)
        expect(exported_from).to eq(limit.days.ago.to_date.iso8601)
      end
    end

    it 'reads a percent sign in a search as itself' do
      mail(:delivered, recipient_email: 'ada@example.com')

      get admin_email_logs_path, params: { search: '%' }

      expect(listed).to be_empty
      expect(page.at_css('#dir-empty').text).to include(I18n.t('admin.email_logs.directory.no_hits'))
    end

    it 'keeps the filter on the next page' do
      stub_const('Admin::EmailLogsController::LOGS_PER_PAGE', 1)
      2.times { mail(:failed) }
      mail(:delivered)

      get admin_email_logs_path, params: { status: 'failed' }

      expect(page.at_css('#dir-count').text).to eq('2')
      following = page.css('.dir-pages a').pluck('href').find { |href| href.include?('page=2') }
      expect(Rack::Utils.parse_query(URI(following).query)).to include('status' => 'failed', 'page' => '2')
    end

    it 'names what did not arrive in the last days, each with the list it counts' do
      mail(:failed)
      mail(:failed, created_at: 3.days.ago)
      mail(:failed, created_at: 8.days.ago)
      mail(:delivered)

      get admin_email_logs_path
      link = page.at_css('#email-failures a')
      expect(link.text).to eq("#{I18n.t('admin.email_logs.statuses.failed')} (2)")

      get link['href']
      expect(listed.size).to eq(2)
    end

    it 'counts the failures from the start of the first day of the window' do
      freeze_time do
        since = (Admin::EmailLogsController::STATISTICS_DAYS - 1).days.ago.beginning_of_day
        mail(:failed, created_at: since)
        mail(:failed, created_at: since - 1.second)

        get admin_email_logs_path

        expect(page.at_css('#email-failures a').text).to eq("#{I18n.t('admin.email_logs.statuses.failed')} (1)")
      end
    end

    it 'names as failures what did not arrive, and nothing that is still on its way' do
      EmailLog.statuses.each_key { |status| mail(status: status) }

      get admin_email_logs_path

      named = page.css('#email-failures a').map { |link| Rack::Utils.parse_query(URI(link['href']).query)['status'] }
      expect(named).to match_array(%w[bounced complaint failed])
    end

    it 'says nothing of failures where there are none' do
      mail(:delivered)

      get admin_email_logs_path

      expect(page.at_css('#email-failures')).to be_nil
    end

    %w[de en].each do |locale|
      it "has every text in #{locale}, for every status" do
        EmailLog.statuses.each_key { |status| mail(status: status) }

        I18n.with_locale(locale) { get admin_email_logs_path }

        expect(listed.size).to eq(EmailLog.statuses.size)
        expect(response.body).not_to match(/translation[ _]missing/i)
      end
    end
  end

  describe 'the panel' do
    it 'answers the frame without the shell and a tab of its own with it' do
      log = mail(:delivered)

      get admin_email_log_path(log), headers: frame
      expect(page.at_css('#dir-panel')['data-id']).to eq(log.id)
      expect(page.at_css('.admin-directory')).to be_nil

      get admin_email_log_path(log)
      expect(page.at_css('.admin-directory')['data-standalone']).to eq('true')
      expect(response.body).not_to match(/translation[ _]missing/i)
    end

    # The text of a mail is foreign markup: it may style itself and load pictures,
    # it may not run a script, send a form or reach the page around it.
    it 'shows the text of a mail in a frame that may do nothing' do
      log = mail(:delivered, body_html: '<p>Hello</p><script>alert(1)</script>')

      get admin_email_log_path(log), headers: frame

      content = page.at_css('iframe.mail-content')
      expect(content['sandbox']).to eq('')
      expect(content['srcdoc']).to start_with('<meta http-equiv="Content-Security-Policy" content="default-src \'none\';')
      expect(page.css('script')).to be_empty
    end

    it 'offers to send again only what did not arrive' do
      get admin_email_log_path(mail(:failed, failure_reason: 'mailbox full')), headers: frame
      expect(page.at_css('#email-resend')).to be_present
      expect(page.at_css('.warn').text).to include('mailbox full')

      get admin_email_log_path(mail(:delivered)), headers: frame
      expect(page.at_css('#email-resend')).to be_nil
    end
  end
end
