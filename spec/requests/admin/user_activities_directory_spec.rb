# frozen_string_literal: true

require 'rails_helper'

# GET /admin/user_activities and GET /admin/users/:user_id/activities as the
# shared list that the server searches, filters and pages, and the export of
# what such a list shows.
RSpec.describe 'Admin activities directory', :ci_guard, type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:admin_beuser) { create(:beuser) }
  let(:organisation) { create(:organisation, name: 'Aal GmbH') }
  let(:ada) { create(:user, first_name: 'Ada', last_name: 'Lund', email: 'ada@example.com') }
  let(:ben) { create(:user, first_name: 'Ben', last_name: 'Orth', email: 'ben@example.com') }
  let(:page) { Nokogiri::HTML(response.body) }

  before do
    post admin_log_in_path, params: { email: admin_beuser.email, password: admin_beuser.password }
    expect(response).to redirect_to(admin_dashboard_path)
  end

  def activity(*, user: ada, **)
    Prosopite.pause { create(:user_activity, *, user: user, organisation: organisation, **) }
  end

  def listed
    page.css('tbody tr[data-id]').pluck('data-id')
  end

  def cells(row)
    row.css('td[data-column]').to_h { |cell| [cell['data-column'], cell.text.strip] }
  end

  def statistics
    page.css('.dir-statistics dl > div').to_h { |row| [row.at_css('dt').text, row.at_css('dd').text.strip] }
  end

  def exported
    CSV.parse(response.body, headers: true).pluck('ID')
  end

  describe 'the list of all users' do
    it 'names who, what, how it ended, from where and when, the newest first' do
      activity(:login_failed, ip_address: '10.0.0.1', created_at: 3.days.ago)
      newest = activity(:profile_updated, user: ben, ip_address: nil, created_at: 1.hour.ago)

      get admin_user_activities_path

      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include('translation missing')
      rows = page.css('tbody tr')
      expect(rows.first.at_css('a[data-turbo-frame="admin_directory_panel"]')['href']).to eq(admin_user_activity_path(newest))
      expect(cells(rows.first)).to include('name' => 'ben@example.com', 'activity' => 'Profil aktualisiert', 'outcome' => 'Erfolgreich', 'ip' => '–')
      expect(cells(rows.last))
        .to eq('name' => 'ada@example.com', 'activity' => 'Fehlgeschlagene Anmeldung', 'category' => 'Anmeldung', 'outcome' => 'Fehlgeschlagen',
               'ip' => '10.0.0.1', 'organisation' => 'Aal GmbH', 'moment' => I18n.l(3.days.ago.to_date))
      expect(rows.last.at_css('td[data-column="outcome"]')['class']).to eq('dir-attention')
    end

    it 'lists what an account did that was deleted since' do
      activity(:login)
      ada.update_columns(deleted_at: Time.current, first_name: 'Deleted', last_name: 'User')

      get admin_user_activities_path

      expect(cells(page.at_css('tbody tr'))['name']).to eq('Deleted User')
    end

    {
      'the end of an activity' => { status: 'failed' }, 'what was done' => { action_type: 'login_failed' },
      'the part of an address' => { search: '10.0.0.' }, 'a login address' => { search: 'ADA@' }, 'a name' => { search: 'ada lund' },
      'a day' => { date_from: '2026-03-10', date_to: '2026-03-10' }
    }.each do |name, params|
      it "finds by #{name}" do
        travel_to Time.zone.local(2026, 3, 20, 12)
        wanted = activity(:login_failed, ip_address: '10.0.0.1', created_at: Time.zone.local(2026, 3, 10, 23, 30))
        activity(action: 'logout', user: ben, ip_address: '192.168.0.9', created_at: Time.zone.local(2026, 3, 11, 0, 30))

        get admin_user_activities_path, params: params

        expect(listed).to eq([wanted.id])
        expect(page.at_css('#dir-count').text).to eq('1')
      end
    end

    it 'starts on the first moment of its first day' do
      travel_to Time.zone.local(2026, 3, 20, 12)
      activity(:login, created_at: Time.zone.local(2026, 3, 9, 23, 30))
      wanted = activity(:login, created_at: Time.zone.local(2026, 3, 10, 0, 30))

      get admin_user_activities_path, params: { date_from: '2026-03-10' }

      expect(listed).to eq([wanted.id])
    end

    # The search is a part of a text, not a pattern: a per cent sign is one.
    it 'finds a wildcard as a character, not as everything' do
      activity(:login, ip_address: '10.0.0.1')

      get admin_user_activities_path, params: { search: '%' }

      expect(listed).to be_empty
    end

    it 'sends a list narrowed to one user to the list of that user, with the rest of its narrowing' do
      get admin_user_activities_path, params: { user_id: ada.id, status: 'failed' }

      expect(response).to redirect_to(admin_user_user_activities_path(ada, status: 'failed'))
    end

    it 'finds by the category' do
      activity(:login)
      wanted = activity(:role_assigned)

      get admin_user_activities_path, params: { category: 'permissions' }

      expect(listed).to eq([wanted.id])
      expect(page.css('.dir-filters-active a').map { |link| link.text.strip }).to eq(['Kategorie · Berechtigungen'])
    end

    { 'an unknown status' => { status: 'nonsense' }, 'a list of categories' => { category: ['auth'] }, 'an unknown activity' => { action_type: 'x' },
      'a word for a date' => { date_from: 'someday' }, 'a hash for a date' => { date_to: { a: 'b' } }, 'a list to search for' => { search: ['x'] } }
      .each do |name, params|
      it "takes #{name} for no filter" do
        kept = activity(:login)

        get admin_user_activities_path, params: params

        expect(response).to have_http_status(:ok)
        expect(listed).to eq([kept.id])
        expect(page.css('.dir-filters-active a')).to be_empty
      end
    end

    it 'offers every activity, category and end in words' do
      get admin_user_activities_path

      { action_type: UserActivity::ACTIONS, category: UserActivity::CATEGORIES, status: UserActivity::STATUSES }.each do |key, values|
        options = page.css("#dir-filter-#{key} option").reject { |option| option['value'].empty? }
        expect(options.pluck('value')).to match_array(values.values)
        expect(options.map(&:text)).not_to include(*values.values)
      end
      expect(response.body).not_to include('translation missing')
    end

    it 'pages by the server and keeps the search' do
      created = Array.new(26) { |index| { user_id: ada.id, action: 'login', category: 'auth', status: 'success', created_at: index.minutes.ago } }
      UserActivity.insert_all!(created)

      get admin_user_activities_path, params: { search: 'ada' }
      expect(listed.size).to eq(25)
      expect(page.at_css('#dir-count').text).to eq('26')
      first = listed

      get(page.css('.dir-pages nav a').pluck('href').find { |href| href.include?('page=2') })
      second = Nokogiri::HTML(response.body).css('tbody tr[data-id]').pluck('data-id')
      expect(second.size).to eq(1)
      expect(first).not_to include(*second)
    end

    it 'names the five who did most, the most first' do
      people = Array.new(6) { |index| create(:user, email: "p#{index}@example.com") }
      UserActivity.insert_all!(people.each_with_index.flat_map do |person, index|
        Array.new(index + 1) { { user_id: person.id, action: 'login', category: 'auth', status: 'success', created_at: 1.hour.ago } }
      end)

      get admin_user_activities_path

      named = page.css('.distribution a').pluck('href')
      expect(named).to eq(people.drop(1).reverse.map { |person| admin_user_user_activities_path(person) })
    end

    it 'counts the day and names who did most in the last days' do
      travel_to Time.zone.local(2026, 3, 20, 12)
      activity(:login)
      activity(:login_failed)
      activity(action: 'registered', user: ben)
      activity(:login, user: ben, created_at: 8.days.ago)
      gone = activity(:login, user: create(:user), created_at: 1.day.ago).user
      gone.update_columns(deleted_at: Time.current)

      get admin_user_activities_path

      expect(statistics).to eq('Aktive Benutzer heute' => '2', 'Aktivitäten heute' => '3', 'Fehlgeschlagene Anmeldungen heute' => '1',
                               'Registrierungen heute' => '1', 'ada@example.com' => '2', 'ben@example.com' => '1')
      expect(page.css('.distribution a').pluck('href')).to eq([admin_user_user_activities_path(ada), admin_user_user_activities_path(ben)])
    end

    it 'says so when nothing was recorded, and offers no export' do
      get admin_user_activities_path

      expect(page.at_css('#dir-empty').text.strip).to eq(I18n.t('admin.user_activities.index.empty'))
      expect(page.at_css('#activities-export')).to be_nil
    end
  end

  describe 'the list of one user' do
    it 'holds nobody else, names its rows by what was done and leads to the account' do
      own = activity(:role_assigned, metadata: { 'role_name' => 'Redaktion' })
      activity(:login, user: ben)

      get admin_user_user_activities_path(ada)

      expect(listed).to eq([own.id])
      expect(page.at_css('td[data-column="name"]').text.strip).to eq("Rolle 'Redaktion' zugewiesen")
      expect(page.at_css('th[data-column="name"]').text.strip).to eq('Aktivität')
      expect(page.css('.dir-intro a').pluck('href')).to eq([admin_user_path(ada), admin_user_activities_path])
    end

    it 'counts the sign-ins and the activities by category' do
      activity(:login)
      activity(:login_failed)
      activity(:role_assigned)

      get admin_user_user_activities_path(ada)

      expect(statistics).to eq('Anmeldungen' => '1', 'Fehlgeschlagene Anmeldungen' => '1', 'Anmeldung' => '2', 'Berechtigungen' => '1')
    end

    # The search looks for a user, and there is one. An address that carries a
    # search narrows nothing here: the page shows no field to take it back with.
    it 'has no search, also when the address carries one' do
      own = activity(:login)

      get admin_user_user_activities_path(ada), params: { search: 'ben' }

      expect(page.at_css('#dir-query')).to be_nil
      expect(listed).to eq([own.id])
    end

    it 'answers 404 for a user who does not exist' do
      get admin_user_user_activities_path(SecureRandom.uuid)

      expect(response).to have_http_status(:not_found)
    end
  end

  # Until 2026-12-17 both lists linked to an address that answers no CSV.
  describe 'the export' do
    def submit_export
      form = page.at_css('#activities-export')
      fields = form.css('input[name]').to_h { |input| [input['name'], input['value']] }
      public_send(form['method'], form['action'], params: fields)
      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq('text/csv')
    end

    it 'holds what the list was narrowed to' do
      wanted = activity(:login_failed, ip_address: '10.0.0.1')
      activity(:login, ip_address: '10.0.0.1')
      activity(:login_failed, ip_address: '192.168.0.9')

      get admin_user_activities_path, params: { status: 'failed', search: '10.0.0.1', date_from: Date.current.iso8601 }
      submit_export

      expect(exported).to eq([wanted.id])
    end

    it 'holds the one user of a list of one' do
      wanted = activity(:login)
      activity(:login, user: ben)

      get admin_user_user_activities_path(ada)
      submit_export

      expect(exported).to eq([wanted.id])
    end

    it 'ends with the last moment of its last day' do
      travel_to Time.zone.local(2026, 3, 20, 12)
      wanted = activity(:login, created_at: Time.zone.local(2026, 3, 10, 23, 30))
      activity(:login, created_at: Time.zone.local(2026, 3, 11, 0, 30))

      post export_admin_user_activities_path(format: :csv), params: { date_to: '2026-03-10' }

      expect(exported).to eq([wanted.id])
    end
  end
end
