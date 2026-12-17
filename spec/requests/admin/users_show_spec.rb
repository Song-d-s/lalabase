# frozen_string_literal: true

require 'rails_helper'

# Request spec for the admin user detail view (Admin::UsersController#show).
#
# Regression guard for the "detail view shows nothing" bug: the admin index and
# the deleted-users list link to soft-deleted (anonymized) users, but #show
# loaded activities via plain `::User.find`, which the SoftDeletable default
# scope (`WHERE deleted_at IS NULL`) turned into a RecordNotFound -> blank 404.
# Admin::User (used for the primary lookup) has no such scope, so the two lookups
# disagreed. The fix aligns them via `::User.find_with_deleted`.
RSpec.describe 'Admin::Users#show', type: :request do
  let(:admin_beuser) { create(:beuser) }

  def log_in_admin
    post admin_log_in_path, params: { email: admin_beuser.email, password: admin_beuser.password }
    expect(response).to redirect_to(admin_dashboard_path)
  end

  before { log_in_admin }

  it 'renders the detail page for an active user' do
    user = create(:user)

    get admin_user_path(user)

    expect(response).to have_http_status(:ok)
    expect(response.body).to include(user.email)
  end

  # An account's address is checked by Devise alone and can carry what opens the headers
  # of a mailto URI ("?bcc="). The link was built by hand; it goes through the one owner
  # of that rule now (PersonDetail.mailto).
  it 'links the address of the user with what ends a mailto address encoded' do
    user = create(:user)
    user.update_columns(email: 'nora?bcc=x@example.com')

    get admin_user_path(user)

    expect(response).to have_http_status(:ok)
    links = Nokogiri::HTML(response.body).css('a[href^="mailto:"]').to_h { |link| [link.text.strip, link['href']] }
    expect(links).to eq('nora?bcc=x@example.com' => 'mailto:nora%3Fbcc%3Dx@example.com')
  end

  # The ticket switches of the person, as their own settings show them
  # (User::NotificationSettings#ticket_switches): the four of the list, a switch
  # nobody set is on. The page kept a list and a rule of its own until 2026-12-12.
  it 'shows every ticket switch of the person with its state' do
    user = create(:user, preferences: { 'ticket_notifications' => { 'on_comment' => false, 'on_status_change' => true } })
    scope = 'views.admin.users.notification_settings'
    on = I18n.t("#{scope}.on")
    off = I18n.t("#{scope}.off")

    get admin_user_path(user)

    expect(response).to have_http_status(:ok)
    rows = Nokogiri::HTML(response.body).css('#user-ticket-switches dl > div').map { |row| row.css('dt, dd').map { |cell| cell.text.strip } }
    expect(rows).to eq([[I18n.t("#{scope}.on_status_change"), on], [I18n.t("#{scope}.on_priority_change"), on],
                        [I18n.t("#{scope}.on_comment"), off], [I18n.t("#{scope}.auto_follow_created"), on]])
  end

  # Two rows can stand for one event and channel of an organisation (the unique
  # index takes a NULL for distinct). The settings of the person and every
  # delivery go by the one written last (NotificationPreference.written_last);
  # this page took the first the database handed out and could say "on" for a
  # mail the person had switched off.
  describe 'two rows of one event and channel' do
    def event_cells(user, organisation, rows)
      stored = rows.map do |one|
        { user_id: user.id, organisation_id: organisation.id, event_type: 'mention', channel: 'email',
          scope_type: nil, scope_id: nil, frequency: one[:enabled] ? 'immediate' : 'never',
          created_at: 1.day.ago }.merge(one)
      end
      NotificationPreference.insert_all(stored)

      get admin_user_path(user)

      expect(response).to have_http_status(:ok)
      table = Nokogiri::HTML(response.body).at_css(%(table[aria-label="#{I18n.t("#{scope}.events_in", organisation: organisation.name)}"]))
      table.css('tbody tr').map { |row| row.css('td').drop(1).map { |cell| cell.text.strip } }
    end

    let(:scope) { 'views.admin.users.notification_settings' }

    it 'shows the one written last, stored last' do
      cells = event_cells(create(:user), create(:organisation),
                          [{ enabled: true, updated_at: 1.hour.ago }, { enabled: false, updated_at: 1.minute.ago }])

      expect(cells.map(&:last)).to eq([I18n.t("#{scope}.off")])
    end

    it 'shows the one written last, stored first' do
      cells = event_cells(create(:user), create(:organisation),
                          [{ enabled: true, updated_at: 1.minute.ago }, { enabled: false, updated_at: 1.hour.ago }])

      expect(cells.map(&:last)).to eq([I18n.t("#{scope}.on")])
    end
  end

  # The core regression: before the fix this returned 404 (blank page) because
  # ::User.find applied the soft-delete default scope while Admin::User did not.
  it 'renders the detail page for a soft-deleted user instead of 404ing' do
    user = create(:user)
    user.update_columns(deleted_at: Time.current, deletion_recommended: true)

    get admin_user_path(user)

    expect(response).to have_http_status(:ok)
    expect(response.body).to include(user.reload.email)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css('#sheet-meta').text).to include(I18n.t('views.admin.users.show.deleted_on', date: I18n.l(user.deleted_at.to_date)))
    expect(page.at_css('#sheet-back')['href']).to eq(deleted_admin_users_path)
  end

  # Until 2026-12-17 the page offered to switch a deleted account off and to delete it once more.
  it 'offers neither the switch nor the deletion of an account that is deleted already' do
    user = create(:user)

    get admin_user_path(user)
    expect(Nokogiri::HTML(response.body).css("form[action='#{toggle_active_admin_user_path(user)}'], #user-delete form").size).to eq(2)

    user.update_columns(deleted_at: Time.current)
    get admin_user_path(user)
    expect(Nokogiri::HTML(response.body).css("form[action='#{toggle_active_admin_user_path(user)}'], #user-delete, .sheet-actions")).to be_empty
  end

  it 'asks for the address of the account before it deletes it' do
    user = create(:user)

    get admin_user_path(user)

    form = Nokogiri::HTML(response.body).at_css('#user-delete form')
    expect(form['action']).to eq(admin_user_path(user))
    expect(form.at_css('input[name="_method"]')['value']).to eq('delete')
    expect(form.at_css('input[name="email_confirmation"]').to_h).to include('required' => 'required')
    expect(form.at_css('input[name="email_confirmation"]')['value']).to be_nil
    expect(form.at_css('.hint').text).to include(user.email)
    expect(form.at_css('textarea[name="reason"]')).to be_present
    expect(form.at_css('button[type="submit"]')['data-turbo-confirm']).to include(user.email)
  end

  it 'names every state the account is in' do
    user = create(:user, active: false, confirmed_at: nil, scheduled_deletion_at: 3.days.from_now)

    get admin_user_path(user)

    states = Nokogiri::HTML(response.body).at_css('#sheet-meta').text
    expect(states).to include(I18n.t('admin.users.directory.deletion_on', date: I18n.l(user.scheduled_deletion_at.to_date)),
                              I18n.t('admin.users.directory.states.inactive'), I18n.t('admin.users.directory.states.unconfirmed'))
  end

  it 'lists every organisation with the role, the state and the button that removes the person' do
    user = create(:user)
    organisations = [create(:organisation, name: 'Aal GmbH'), create(:organisation, name: 'Zebra GmbH')]
    memberships = Prosopite.pause do # the two rows of the setup, not the page
      organisations.map.with_index do |organisation, index|
        ActsAsTenant.with_tenant(organisation) { create(:membership, user: user, organisation: organisation, active: index.zero?) }
      end
    end

    get admin_user_path(user)

    rows = Nokogiri::HTML(response.body).css('#user-organisations li')
    expect(rows.map { |row| row.at_css('a')['href'] }).to eq(organisations.map { |organisation| admin_organisation_path(organisation) })
    expect(rows.map { |row| row.at_css('small').text.split(' · ').last }).to eq(%w[Aktiv Inaktiv])
    expect(rows.map { |row| row.at_css('form')['action'] }).to eq(memberships.map { |membership| membership_admin_user_path(user, membership) })
    expect(rows.first.at_css('form')['data-turbo-confirm']).to include('Aal GmbH')
  end

  # The billing accounts section of this page belongs to the operator console
  # (slot :user_sections); its examples live in the engine's
  # spec/requests/admin/operator_extensions_spec.rb, and
  # without_operator_extensions_spec.rb pins the page without it.

  # The numbers stood inside the list of the activities until 2026-12-17, so an
  # account without one showed neither its last visit nor its sign-ins.
  it 'shows the sign-in of an account that has no activity yet' do
    user = create(:user, last_seen_at: 3.days.ago)

    get admin_user_path(user)

    page = Nokogiri::HTML(response.body)
    numbers = page.css('#user-sign-in dl > div').to_h { |row| [row.at_css('dt').text, row.at_css('dd').text] }
    expect(numbers).to eq(I18n.t('admin.users.panel.last_seen') => I18n.l(3.days.ago.to_date),
                          I18n.t('admin.users.panel.last_login') => I18n.t('admin.users.directory.never'),
                          I18n.t('views.admin.users.show.logins_30d') => '0', I18n.t('admin.users.panel.failed_logins') => '0')
    expect(page.at_css('#user-activities').text).to include(I18n.t('views.admin.users.show.no_activities'))
  end

  it 'lists the latest activities in words, a failed one marked' do
    user = create(:user)
    create(:user_activity, :login_failed, :with_request_info, user: user, created_at: 2.hours.ago)
    create(:user_activity, :login, :with_request_info, user: user, created_at: 1.hour.ago)

    get admin_user_path(user)

    section = Nokogiri::HTML(response.body).at_css('#user-activities')
    expect(section.css('tbody tr td:nth-child(2)').map { |cell| [cell.text, cell['class'].to_s] })
      .to eq([['Anmeldung', ''], ['Fehlgeschlagene Anmeldung', 'attention']])
    expect(section.at_css('tbody td:nth-child(3)').text).to include(user.user_activities.recent.first.ip_address)
    expect(section.at_css('.more')['href']).to eq(admin_user_user_activities_path(user))
    expect(section.at_css('.more').text).to include('2')
  end

  it 'renders the activity history for a soft-deleted user with prior login activity' do
    user = create(:user)
    org = create(:organisation)
    ActsAsTenant.with_tenant(org) do
      create(:user_activity, :login, :with_request_info, user: user, organisation: org, created_at: 1.hour.ago)
    end
    user.update_columns(deleted_at: Time.current)

    get admin_user_path(user)

    expect(response).to have_http_status(:ok)
  end

  # The project permissions section. Every example above creates a user WITHOUT
  # a ProjectPermission, so the view only ever rendered the empty-state branch
  # and the loop over the permissions (show.html.erb) was never executed by any
  # spec. That blind spot let a real 500 reach production: Admin::ProjectPermission
  # kept its own hand-written area list, `meetings` (#219) and `processes` (#374)
  # were added to ProjectPermission only, and the view's call to the dynamically
  # generated `meetings_access_text` raised NoMethodError for every user who had
  # at least one permission row.
  describe 'project permissions section' do
    def create_permission(user, levels = {})
      organisation = create(:organisation)
      project = ActsAsTenant.with_tenant(organisation) { create(:project, organisation: organisation) }
      Admin::ProjectPermission.create!({ user_id: user.id, project_id: project.id }.merge(levels))
      project
    end

    it 'renders the page for a user who has a project permission' do
      user = create(:user)
      project = create_permission(user)

      get admin_user_path(user)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include(project.name)
    end

    # Pins the section against the areas the tenant-side model defines, so an
    # area added there but not rendered here fails loudly instead of 500ing.
    it 'lists every access area of ProjectPermission with its level' do
      user = create(:user)
      create_permission(user, meetings_access: 'read_write', documentation_access: 'read_only')

      get admin_user_path(user)

      table = Nokogiri::HTML(response.body).at_css('#user-permissions table')
      cells = table.css('thead th').map(&:text).zip(table.css('tbody td').map { |cell| cell.text.split(', ') }).to_h
      level = ->(key) { cells.fetch(I18n.t("views.organisations.project_permissions.levels.#{key}")) }
      labels = ->(areas) { areas.map { |area| I18n.t("views.organisations.project_permissions.areas.#{area}") } }

      expect(level.call(:read_write)).to eq(labels.call(%i[meetings]))
      expect(level.call(:read_only)).to eq(labels.call(%i[documentation]))
      expect(level.call(:no_access)).to eq(labels.call(ProjectPermission.access_areas - %i[meetings documentation]))
    end
  end
end
