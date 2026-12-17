# frozen_string_literal: true

require 'rails_helper'

# What: the operator's list of the security events, what stands above it, the
#   panel that shows one activity, and the export of the list.
RSpec.describe 'Admin security events', :ci_guard, type: :request do
  let(:admin_beuser) { create(:beuser) }
  let(:user) { create(:user, email: 'nora@example.com') }
  let(:organisation) { create(:organisation, name: 'Aal GmbH') }
  let(:page) { Nokogiri::HTML(response.body) }

  before do
    post admin_log_in_path, params: { email: admin_beuser.email, password: admin_beuser.password }
    expect(response).to redirect_to(admin_dashboard_path)
  end

  def event(*, **)
    create(:user_activity, *, user: user, organisation: organisation, **)
  end

  # In one statement: the rows of a setup are no repeated reads of the page.
  def failed_logins(person, count, **attributes)
    UserActivity.insert_all!(Array.new(count) do |index|
      { user_id: person.id, action: 'login_failed', category: 'auth', status: 'failed', created_at: (index + 1).minutes.ago, **attributes }
    end)
  end

  describe 'the list' do
    it 'names who, what, why, from where and when, the newest first' do
      event(:login_failed, ip_address: '10.0.0.1', failure_reason: 'Invalid password', created_at: 3.days.ago)
      newest = event(:account_locked, created_at: 1.hour.ago)
      event(:login, created_at: 1.minute.ago)

      get security_admin_user_activities_path

      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include('translation missing')
      expect(page.at_css('#dir-title').text).to eq(I18n.t('admin.user_activities.security.title'))
      rows = page.css('tbody tr')
      expect(rows.map { |row| row.at_css('td[data-column="event"]').text }).to eq(['Konto gesperrt', 'Fehlgeschlagene Anmeldung'])
      expect(rows.first.at_css('a[data-turbo-frame="admin_directory_panel"]')['href']).to eq(admin_user_activity_path(newest))
      expect(rows.last.css('td[data-column]').to_h { |cell| [cell['data-column'], cell.text.strip] })
        .to eq('name' => 'nora@example.com', 'event' => 'Fehlgeschlagene Anmeldung', 'reason' => 'Falsches Passwort', 'ip' => '10.0.0.1',
               'organisation' => 'Aal GmbH', 'moment' => I18n.l(3.days.ago.to_date))
      expect(rows.last['data-search']).to include('nora@example.com', '10.0.0.1')
    end

    it 'holds the newest hundred' do
      failed_logins(user, Admin::UserActivitiesController::NEWEST + 1)
      oldest = UserActivity.order(:created_at).first

      get security_admin_user_activities_path

      listed = page.css('tbody tr[data-id]').pluck('data-id')
      expect(listed.size).to eq(Admin::UserActivitiesController::NEWEST)
      expect(listed).not_to include(oldest.id)
    end

    it 'marks what somebody has to look at, and not a wrong password' do
      event(:login_failed)
      event(:account_locked)
      event(:suspicious_activity)

      get security_admin_user_activities_path

      tones = page.css('td[data-column="event"]').to_h { |cell| [cell.text, cell['class']] }
      expect(tones).to eq('Fehlgeschlagene Anmeldung' => nil, 'Konto gesperrt' => 'dir-attention',
                          I18n.t('admin.user_activities.events.suspicious_activity') => 'dir-attention')
    end

    it 'offers the events the list holds as its filter' do
      event(:login_failed)
      event(:suspicious_activity)

      get security_admin_user_activities_path

      expect(page.css('select option').map { |option| option['value'] }).to eq(['', 'login_failed', 'suspicious_activity'])
      expect(page.css('tbody tr').map { |row| row['data-filter-event'] }).to contain_exactly('login_failed', 'suspicious_activity')
    end

    it 'keeps a reason it has no words for as it was written' do
      event(:account_locked, metadata: { 'reason' => 'Too many failed attempts' })

      get security_admin_user_activities_path

      expect(page.at_css('td[data-column="reason"]').text).to eq('Too many failed attempts')
    end

    # The association of an activity does not find a deleted account, and the
    # page read its address: one event of a deleted account was a 500.
    it 'lists the event of an account that was deleted since' do
      event(:login_failed)
      user.update_columns(deleted_at: Time.current, first_name: 'Deleted', last_name: 'User')

      get security_admin_user_activities_path

      expect(response).to have_http_status(:ok)
      expect(page.at_css('tbody tr td[data-column="name"]').text.strip).to eq('Deleted User')
    end

    it 'says so when nothing was recorded, and offers no export' do
      get security_admin_user_activities_path

      expect(page.at_css('#dir-empty').text.strip).to eq(I18n.t('admin.user_activities.security.empty'))
      expect(page.css('form[action*="export"]')).to be_empty
    end

    it 'is closed without an operator' do
      get admin_log_out_path
      get security_admin_user_activities_path

      expect(response).to redirect_to(admin_log_in_path)
    end
  end

  describe 'what stands above the list' do
    it 'names an account from the third failed sign-in of a day on' do
      other = create(:user, email: 'ben@example.com')
      failed_logins(user, 3)
      failed_logins(other, 2)

      get security_admin_user_activities_path

      notice = page.at_css('#suspicious-users')
      expect(notice.text).to include('nora@example.com (3)')
      expect(notice.css('a').map { |link| link['href'] }).to eq([admin_user_path(user)])
      expect(page.at_css('#suspicious-ips')).to be_nil
    end

    it 'names an address from the fifth failed sign-in of a day on, whoever tried' do
      other = create(:user, email: 'ben@example.com')
      failed_logins(user, 2, ip_address: '10.0.0.5')
      failed_logins(other, 3, ip_address: '10.0.0.5')
      failed_logins(user, 4, ip_address: '10.0.0.4')

      get security_admin_user_activities_path

      expect(page.at_css('#suspicious-ips').text).to include('10.0.0.5 (5)')
      expect(page.at_css('#suspicious-ips').text).not_to include('10.0.0.4')
    end

    it 'counts no sign-in older than a day' do
      UserActivity.insert_all!(Array.new(6) do
        { user_id: user.id, action: 'login_failed', category: 'auth', status: 'failed', ip_address: '10.0.0.5', created_at: 25.hours.ago }
      end)

      get security_admin_user_activities_path

      expect(page.css('#suspicious-users, #suspicious-ips')).to be_empty
      expect(page.css('tbody tr').size).to eq(6)
    end
  end

  describe 'one activity' do
    let(:frame) { { 'Turbo-Frame' => 'admin_directory_panel' } }

    it 'answers the list with the panel alone' do
      activity = event(:login_failed, ip_address: '10.0.0.1', user_agent: 'Firefox', session_id: 'abc', failure_reason: 'Invalid password')
      event(:login, session_id: 'abc')
      event(:profile_updated, session_id: 'other')

      get admin_user_activity_path(activity), headers: frame

      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include('translation missing')
      expect(page.css('#dir-panel').size).to eq(1)
      expect(page.css('nav')).to be_empty
      expect(page.at_css('#dir-name').text).to eq('Fehlgeschlagene Anmeldung')
      entries = page.at_css('.details').css('div').to_h { |entry| [entry.at_css('dt').text, entry.at_css('dd').text] }
      expect(entries).to include('Grund' => 'Falsches Passwort', 'Benutzer' => 'nora@example.com', 'Organisation' => 'Aal GmbH', 'IP-Adresse' => '10.0.0.1',
                                 'Browser' => 'Firefox', 'Sitzung' => 'abc')
      expect(page.css('#activity-session li').map { |entry| entry.at_css('div').children.first.text }).to eq(['Anmeldung'])
      expect(page.at_css('#dir-back')['href']).to eq(security_admin_user_activities_path)
    end

    it 'calls a locked account what the list calls it, with the reason once' do
      activity = event(:account_locked, status: 'failed', metadata: { 'reason' => 'Too many failed attempts' })

      get admin_user_activity_path(activity), headers: frame

      expect(page.at_css('#dir-name').text).to eq('Konto gesperrt')
      expect(page.at_css('#dir-panel').text.scan('Too many failed attempts').size).to eq(1)
    end

    it 'says why another activity failed' do
      activity = event(:profile_updated, status: 'failed', failure_reason: 'Expired link')

      get admin_user_activity_path(activity), headers: frame

      expect(page.at_css('#activity-failure').text.strip).to eq('Fehlgeschlagen: Expired link')
    end

    it 'is a page of its own without the list, with the way back to where it belongs' do
      activity = event(:profile_updated, attribute_changes: { 'first_name' => %w[Nora Nori] }, metadata: { 'source' => 'web' })

      get admin_user_activity_path(activity)

      expect(response).to have_http_status(:ok)
      expect(page.at_css('[data-standalone="true"] #dir-name').text).to eq('Profil aktualisiert')
      expect(page.at_css('#dir-back')['href']).to eq(admin_user_activities_path)
      expect(page.at_css('#activity-failure')).to be_nil
      extras = page.css('.details').last.css('div').to_h { |entry| [entry.at_css('dt').text, entry.at_css('dd').text] }
      expect(extras).to eq('Source' => 'web', 'First name' => 'Nora → Nori')
    end

    it 'opens for an account that was deleted since' do
      activity = event(:login_failed)
      user.update_columns(deleted_at: Time.current)

      get admin_user_activity_path(activity)

      expect(response).to have_http_status(:ok)
      expect(page.at_css(%(.details a[href="#{admin_user_path(user)}"]))).to be_present
    end
  end

  # The link of the page opened the list as CSV, which that address never answered.
  describe 'the export' do
    it 'sends the security events and nothing else' do
      event(:login_failed, ip_address: '10.0.0.1')
      event(:login)

      get security_admin_user_activities_path
      form = page.at_css('form[action*="export"]')
      expect(form['method']).to eq('post')
      post form['action'], params: form.css('input[type="hidden"]').to_h { |field| [field['name'], field['value']] }

      expect(response.media_type).to eq('text/csv')
      expect(response.headers['Content-Disposition']).to include("user_activities_#{Date.current}.csv")
      expect(CSV.parse(response.body, headers: true).map { |row| row.to_h.slice('Benutzer', 'Aktion', 'IP-Adresse') })
        .to eq([{ 'Benutzer' => 'nora@example.com', 'Aktion' => 'login_failed', 'IP-Adresse' => '10.0.0.1' }])
    end

    it 'leaves the address of a deleted account empty' do
      event(:login_failed)
      user.update_columns(deleted_at: Time.current)

      post export_admin_user_activities_path(format: :csv), params: { events: 'security' }

      expect(response).to have_http_status(:ok)
      rows = CSV.parse(response.body, headers: true)
      expect(rows.headers).to include('Benutzer')
      expect(rows.map { |row| row['Benutzer'] }).to eq([nil])
    end
  end
end
