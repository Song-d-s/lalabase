# frozen_string_literal: true

require 'rails_helper'

# GET /admin/users, the panel beside the list (GET :id/panel) and what it saves
# (PATCH :id, DELETE :id/membership/:membership_id from the frame).
RSpec.describe 'Admin::Users directory', :ci_guard, type: :request do
  let(:operator) { create(:beuser) }
  let(:person) { create(:user, first_name: 'Clara', last_name: 'Voss', email: 'clara@example.com') }
  let(:frame) { { 'Turbo-Frame' => Admin::DirectoryHelper::DIRECTORY_FRAME } }

  before do
    post admin_log_in_path, params: { email: operator.email, password: operator.password }
    expect(response).to redirect_to(admin_dashboard_path)
  end

  def join(user, name, role: 'Projektleitung', active: true)
    organisation = create(:organisation, name: name)
    ActsAsTenant.with_tenant(organisation) do
      role = role == :admin ? organisation.find_or_create_account_admin_role : create(:role, organisation: organisation, title: role)
      create(:membership, user: user, organisation: organisation, role: role, active: active)
    end
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def row(user)
    page.at_css("tr[data-id='#{user.id}']")
  end

  def cell(user, column)
    row(user).at_css("td[data-column='#{column}']")
  end

  def save(user, value)
    patch admin_user_path(user), params: { user: { active: value } }, headers: frame
  end

  describe 'the list' do
    it 'shows name, address, organisations, state and the last visit' do
      join(person, 'Werkstatt Nord')
      join(person, 'Atelier Birke', role: 'Buchhaltung', active: false)
      person.update!(last_seen_at: 3.hours.ago)

      get admin_users_path

      expect(response).to have_http_status(:ok)
      expect(row(person).at_css('.dir-link').text.squish).to eq('CV Clara Voss clara@example.com')
      expect(row(person)['data-search']).to eq('Clara Voss clara@example.com')
      expect(cell(person, :organisations).text).to eq('Atelier Birke +1')
      expect(cell(person, :organisations).at_css('span')['title']).to eq('Werkstatt Nord')
      expect(cell(person, :status).text).to eq('Aktiv')
      expect(cell(person, :seen).text).to eq('vor etwa 3 Stunden')
      expect(cell(person, :roles).text).to eq('Buchhaltung, Projektleitung')
      expect(page.at_css('#dir-count').text).to eq(Admin::User.listed.count.to_s)
      expect(page.css('[hidden][data-column]').pluck('data-column').uniq).to match_array(%w[roles created language])
    end

    it 'names the date of an older visit, and says when there was none' do
      person.update!(last_seen_at: Time.zone.local(2026, 3, 4, 12))
      newcomer = create(:user, last_seen_at: nil)

      get admin_users_path

      expect(cell(person, :seen).text).to eq('04.03.2026')
      expect(cell(newcomer, :seen).text).to eq('Noch nie')
      expect(cell(newcomer, :seen)['data-sort']).to eq('0')
      expect(cell(newcomer, :organisations).text).to eq('Keine')
      expect(row(newcomer)['data-filter-organisation']).to eq('none')
    end

    it 'says what is out of the ordinary about an account, and finds it by each of it' do
      locked = create(:user, locked_at: 5.minutes.ago)
      unlocked = create(:user, locked_at: 2.days.ago)
      unconfirmed = create(:user)
      unconfirmed.update_columns(confirmed_at: nil)
      leaving = create(:user, active: false, scheduled_deletion_at: 10.days.from_now)

      get admin_users_path

      expect(cell(locked, :status).text).to eq('Gesperrt')
      expect(cell(unlocked, :status).text).to eq('Aktiv')
      expect(cell(unconfirmed, :status).text).to eq('E-Mail unbestätigt')
      expect(cell(leaving, :status).text).to eq("Löschung am #{I18n.l(leaving.scheduled_deletion_at.to_date)}")
      expect(row(leaving)['data-filter-status']).to eq('deletion inactive')
      expect(row(unlocked)['data-filter-status']).to eq('active')
    end

    it 'offers every state in the filter and tones each one' do
      people = {
        active: create(:user),
        inactive: create(:user, active: false),
        locked: create(:user, locked_at: 1.minute.ago),
        unconfirmed: create(:user).tap { |user| user.update_columns(confirmed_at: nil) },
        deletion: create(:user, scheduled_deletion_at: 3.days.from_now)
      }

      get admin_users_path

      expect(page.css('#dir-filter-status option').pluck('value').compact_blank).to eq(%w[active unconfirmed locked inactive deletion])
      expect(people.transform_values { |user| row(user)['data-filter-status'] }).to eq(people.keys.index_with(&:to_s))
      expect(people.transform_values { |user| cell(user, :status)['class'] }).to eq(
        active: nil, inactive: 'dir-muted', locked: 'dir-attention', unconfirmed: 'dir-attention', deletion: 'dir-attention'
      )
    end

    it 'names the first state that applies, and the filter finds the account by each of them' do
      everything = create(:user, active: false, locked_at: 1.minute.ago)
      everything.update_columns(confirmed_at: nil)
      locked = create(:user, locked_at: 1.minute.ago)
      locked.update_columns(confirmed_at: nil)

      get admin_users_path

      expect(cell(everything, :status).text).to eq('Inaktiv')
      expect(row(everything)['data-filter-status']).to eq('inactive locked unconfirmed')
      expect(cell(locked, :status).text).to eq('Gesperrt')
    end

    it 'says how long ago within a day, and the date from a day on' do
      recent = create(:user, last_seen_at: 23.hours.ago)
      older = create(:user, last_seen_at: 25.hours.ago)

      get admin_users_path

      expect(cell(recent, :seen).text).to eq('vor etwa 23 Stunden')
      expect(cell(older, :seen).text).to eq(I18n.l(older.last_seen_at.to_date))
    end

    it 'counts active and inactive accounts, and who came or was created in the last 30 days' do
      create(:user, active: false, last_seen_at: 31.days.ago, created_at: 31.days.ago)
      create(:user, last_seen_at: 29.days.ago, created_at: 29.days.ago)
      create(:user, last_seen_at: nil, created_at: 40.days.ago)

      get admin_users_path

      entries = page.css('.dir-statistics dl div').to_h { |entry| [entry.at_css('dt').text.strip, entry.at_css('dd').text.strip] }
      expect(entries).to include('Aktive Konten' => '2', 'Inaktive Konten' => '1', 'Gelöschte Konten' => '0',
                                 'Waren da' => '1', 'Neu angelegt' => '1')
    end

    it 'lists the organisations of all users once each, by name, and those without one' do
      organisation = join(person, 'Werkstatt Nord').organisation
      join(create(:user), 'atelier Birke')
      ActsAsTenant.with_tenant(organisation) { create(:membership, user: create(:user), organisation: organisation) }

      get admin_users_path

      options = page.css('#dir-filter-organisation option').map { |option| [option.text, option['value']] }.drop(1)
      expect(options.map(&:first)).to eq(['Ohne Organisation', 'atelier Birke', 'Werkstatt Nord'])
      expect(options.first.last).to eq('none')
      expect(row(person)['data-filter-organisation']).to eq(person.memberships.first.organisation_id)
    end

    it 'leaves the system account and deleted accounts out, and counts the deleted ones' do
      User.system
      deleted = create(:user, first_name: 'Gone', deleted_at: 1.day.ago)

      get admin_users_path

      expect(row(deleted)).to be_nil
      expect(response.body).not_to include(User::SystemAccount::EMAIL)
      count = page.css('.dir-statistics dl.distribution div').find { |entry| entry.text.include?('Gelöschte Konten') }
      expect(count.at_css('dd').text.strip).to eq('1')

      get admin_dashboard_path
      expect(page.at_css("a[href='#{admin_users_path}'] p.text-2xl").text).to eq(Admin::User.listed.count.to_s)
    end

    it 'asks the database the same number of questions for any number of users' do
      join(person, 'Werkstatt Nord')
      get admin_users_path
      few = count_queries { get admin_users_path }
      3.times { |index| join(create(:user), "Atelier #{index}") }

      expect(count_queries { get admin_users_path }).to eq(few)
    end

    it 'answers in English for an operator who reads English' do
      get admin_users_path, headers: { 'Accept-Language' => 'en' }, params: { locale: 'en' }

      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include('translation missing', 'translation_missing')
    end
  end

  def count_queries(&)
    count = 0
    counter = ->(*, payload) { count += 1 unless payload[:cached] || payload[:name] == 'SCHEMA' }
    ActiveSupport::Notifications.subscribed(counter, 'sql.active_record', &)
    count
  end

  describe 'the panel' do
    it 'holds the switch, the sign-in facts and the organisations of one person' do
      membership = join(person, 'Werkstatt Nord')
      join(person, 'Atelier Birke', active: false)

      get panel_admin_user_path(person), headers: frame

      expect(response).to have_http_status(:ok)
      expect(page.at_css('#dir-name').text).to eq('Clara Voss')
      expect(page.at_css('#user-active')['checked']).to be_present
      expect(page.css('.entries li a').map(&:text)).to eq(['Atelier Birke', 'Werkstatt Nord'])
      expect(page.css('.entries li small').map { |entry| entry.text.squish }).to eq(['Projektleitung · Inaktiv', 'Projektleitung · Aktiv'])
      expect(page.at_css("#user-remove-#{membership.id}")['data-turbo-confirm']).to include('Clara Voss', 'Werkstatt Nord')
      expect(page.at_css('#user-details')['href']).to eq(admin_user_path(person))
      # A form within a form would be dropped by the parser and its button would send the outer one.
      expect(page.css('form form, #dir-edit button[form=dir-edit]')).to be_empty
      expect(page.at_css("button[form='user-remove-#{membership.id}']")['aria-label']).to eq('Aus Werkstatt Nord entfernen')
      # Nothing was written, so the list keeps its row.
      expect(page.at_css('template')).to be_nil
    end

    it 'names the last sign-in, the failed ones of the last 24 hours and a missing confirmation' do
      create(:user_activity, :login, user: person, created_at: 2.hours.ago)
      create(:user_activity, :login_failed, user: person, created_at: 23.hours.ago)
      create(:user_activity, :login_failed, user: person, created_at: 25.hours.ago)
      person.update_columns(confirmed_at: nil, last_seen_at: nil)

      get panel_admin_user_path(person), headers: frame

      details = page.css('#dir-section-overview dl.details div').to_h { |entry| [entry.at_css('dt').text, entry.at_css('dd').text] }
      expect(details).to include('Zuletzt gesehen' => 'Noch nie', 'Letzte Anmeldung' => 'vor etwa 2 Stunden',
                                 'Fehlversuche (24 h)' => '1', 'E-Mail bestätigt' => 'Nein')
    end

    it 'stands on a page of its own without the frame' do
      get panel_admin_user_path(person)

      expect(page.at_css('.admin-directory')['data-standalone']).to eq('true')
      expect(page.at_css('#dir-name').text).to eq('Clara Voss')
    end

    it 'says that an account is locked or about to be deleted' do
      person.update!(locked_at: 1.minute.ago, scheduled_deletion_at: 10.days.from_now)

      get panel_admin_user_path(person), headers: frame

      expect(page.at_css('#user-locked')).to be_present
      expect(page.at_css('#user-deletion').text).to include(I18n.l(10.days.from_now.to_date))
    end

    it 'is not there for a deleted account, the system account and an unknown id' do
      system = User.system
      deleted = create(:user, active: false, deleted_at: 1.day.ago)

      Prosopite.pause do
        [deleted.id, system.id, SecureRandom.uuid].each do |id|
          get panel_admin_user_path(id), headers: frame
          expect(response).to have_http_status(:not_found)
          patch admin_user_path(id), params: { user: { active: '1' } }, headers: frame
          expect(response).to have_http_status(:not_found)
        end
      end
      expect(User.unscoped.where(id: [system.id, deleted.id]).pluck(:active)).to eq([false, false])
    end
  end

  describe 'saving' do
    it 'switches an account off and brings its row along' do
      save(person, '0')

      expect(response).to have_http_status(:ok)
      expect(person.reload).not_to be_active
      expect(page.at_css('template tr')['data-id']).to eq(person.id)
      expect(page.at_css('template tr td[data-column=status]').text).to eq('Inaktiv')
      expect(page.at_css('#dir-saveStatus').text).to eq(I18n.t('admin.directory.saved'))
      expect(page.at_css('#user-active')['data-original']).to eq('0')
    end

    it 'stays as it is when the same save arrives twice' do
      Prosopite.pause { 2.times { save(person, '0') } }
      expect(person.reload).not_to be_active

      Prosopite.pause { 2.times { save(person, '1') } }
      expect(person.reload).to be_active
    end

    it 'refuses anything that is neither on nor off' do
      person.update!(active: false)

      Prosopite.pause do
        ['', 'maybe', 'true', '2'].each do |value|
          save(person, value)
          expect(response).to have_http_status(:unprocessable_content)
          expect(page.at_css('#dir-errors')).to be_present
          expect(page.at_css('template')).to be_nil
          expect(person.reload).not_to be_active
        end
      end
      patch admin_user_path(person), params: { user: { active: { '0' => '1' } } }, headers: frame
      expect(response).to have_http_status(:bad_request)
      expect(person.reload).not_to be_active
    end

    it 'writes nothing but the switch' do
      patch admin_user_path(person), params: { user: { active: '0', email: 'other@example.com', first_name: 'Other' } }, headers: frame

      expect(person.reload).to have_attributes(active: false, email: 'clara@example.com', first_name: 'Clara')
    end

    it 'switches off an account that is invalid for another reason' do
      person.update_columns(first_name: '')

      save(person, '0')

      expect(response).to have_http_status(:ok)
      expect(person.reload).not_to be_active
    end

    it 'leads back to the list without the frame' do
      patch admin_user_path(person), params: { user: { active: '0' } }

      expect(response).to redirect_to(admin_users_path)
      expect(flash[:notice]).to include(person.display_name)
    end

    it 'answers a refused save without the frame with the panel on its page' do
      patch admin_user_path(person), params: { user: { active: 'maybe' } }

      expect(response).to have_http_status(:unprocessable_content)
      expect(page.at_css('.admin-directory')['data-standalone']).to eq('true')
      expect(page.at_css('#dir-errors')).to be_present
      expect(person.reload).to be_active
    end
  end

  describe 'taking somebody out of an organisation from the panel' do
    def remove(membership)
      delete membership_admin_user_path(membership.user_id, membership.id), headers: frame
    end

    it 'draws the panel and the row without the organisation' do
      membership = join(person, 'Werkstatt Nord')
      join(person, 'Atelier Birke')

      remove(membership)

      expect(response).to have_http_status(:ok)
      expect(Membership.exists?(membership.id)).to be(false)
      expect(page.css('.entries li a').map(&:text)).to eq(['Atelier Birke'])
      expect(page.at_css('#dir-section-organisations')['hidden']).to be_nil
      expect(page.at_css('#dir-saveStatus').text).to eq('Aus Werkstatt Nord entfernt')
      expect(page.at_css('template tr td[data-column=organisations]').text).to eq('Atelier Birke')
    end

    it 'says that the account was flagged for review when no organisation is left' do
      person.update_columns(last_name: nil)
      membership = join(person, 'Werkstatt Nord')

      remove(membership)

      expect(response).to have_http_status(:ok)
      expect(Membership.exists?(membership.id)).to be(false)
      expect(person.reload.deletion_recommended).to be(true)
      expect(page.at_css('#dir-saveStatus').text).to eq('Aus Werkstatt Nord entfernt, zur Löschung markiert')
      expect(page.css('.entries li')).to be_empty
    end

    it 'does not say flagged for an account flagged before that keeps an organisation' do
      person.update_columns(deletion_recommended: true)
      membership = join(person, 'Werkstatt Nord')
      join(person, 'Atelier Birke')

      remove(membership)

      expect(response).to have_http_status(:ok)
      expect(page.at_css('#dir-saveStatus').text).to eq('Aus Werkstatt Nord entfernt')
    end

    it 'keeps the last account admin and says why in the panel' do
      membership = join(person, 'Werkstatt Nord', role: :admin)

      remove(membership)

      expect(response).to have_http_status(:unprocessable_content)
      expect(Membership.exists?(membership.id)).to be(true)
      expect(page.at_css('#dir-errors').text).to include(I18n.t('flash.memberships.last_active_admin', organisation: 'Werkstatt Nord'))
      expect(page.at_css('template')).to be_nil
      expect(page.css('.entries li a').map(&:text)).to eq(['Werkstatt Nord'])
    end
  end

  it 'asks for the sign-in of the backend' do
    get admin_log_out_path

    get admin_users_path
    expect(response).to redirect_to(admin_log_in_path)
    get panel_admin_user_path(person)
    expect(response).to redirect_to(admin_log_in_path)
    patch admin_user_path(person), params: { user: { active: '0' } }
    expect(response).to redirect_to(admin_log_in_path)
    expect(person.reload).to be_active
  end
end
