# frozen_string_literal: true

require 'rails_helper'

# The other pages on the shared admin list and panel (app/views/admin/directory) and the
# settings on the shared sheet (app/views/admin/sheet), each with what only it has. What
# the list and the panel themselves promise is held by admin_organisations_spec.rb.
RSpec.describe 'Admin pages on the shared list', type: :system do
  let(:operator) { create(:beuser) }

  before do
    driven_by :selenium_chrome_headless_full
    visit admin_log_in_path
    fill_in 'email', with: operator.email
    fill_in 'password', with: operator.password
    click_on I18n.t('views.admin.sessions.new.submit')
    expect(page).to have_current_path(admin_dashboard_path)
  end

  def visit_list(path)
    visit path
    wait_for_stimulus('.admin-directory', 'admin-directory')
    wait_for_stimulus('.dir-list', 'admin-directory-list')
  end

  def row(text)
    find('.admin-directory tbody tr[data-id]', text: text)
  end

  # Words of these cells that stand on two lines, broken in the middle.
  def broken_words(selector)
    page.evaluate_script(<<~JS, selector)
      [...document.querySelectorAll(arguments[0])].flatMap((cell) => {
        const texts = document.createTreeWalker(cell, NodeFilter.SHOW_TEXT)
        const broken = []
        while (texts.nextNode()) {
          for (const word of texts.currentNode.data.matchAll(/[^\s-]+/g)) {
            const range = document.createRange()
            range.setStart(texts.currentNode, word.index)
            range.setEnd(texts.currentNode, word.index + word[0].length)
            if (range.getClientRects().length > 1) broken.push(word[0])
          }
        }
        return broken
      })
    JS
  end

  it 'saves the one text of a persona that was edited and keeps the rest' do
    persona = create(:prompt_persona, organisation: nil, key: 'planning',
                                      labels: { 'de' => 'Planung', 'en' => 'Planning' },
                                      prompt_fragments: { 'de' => "Plane.\r\nKurz.", 'en' => 'Plan.' })
    visit_list admin_prompt_personas_path
    row('Planung').find('a').click
    expect(page).to have_css('#dir-panel', text: 'planning')
    # A text with the line breaks of a form is no draft of its own.
    expect(page).to have_no_css('#dir-save', visible: :visible)

    persona.update!(labels: { 'de' => 'Planung', 'en' => 'Changed meanwhile' })
    fill_in 'prompt_persona[labels][de]', with: 'Vorhaben'
    find('#dir-save .primary').click

    expect(page).to have_css('#dir-saveStatus', text: 'Gespeichert')
    expect(row('planning')).to have_text('Vorhaben')
    expect(persona.reload.labels).to eq('de' => 'Vorhaben', 'en' => 'Changed meanwhile')
    expect(persona.prompt_fragments['de']).to eq("Plane.\r\nKurz.")
  end

  it 'deletes a backend account from its panel only after the question' do
    other = create(:beuser, firstname: 'Ada', lastname: 'Reh')
    visit_list admin_beusers_path
    row('Ada Reh').find('a').click
    expect(page).to have_css('#dir-panel', text: 'Ada Reh')

    dismiss_confirm { click_button I18n.t('admin.beusers.panel.delete') }
    expect(page).to have_css('#dir-panel', text: 'Ada Reh')

    accept_confirm { click_button I18n.t('admin.beusers.panel.delete') }
    expect(page).to have_text(I18n.t('flash.admin.beusers.deleted'))
    expect(page).to have_no_css('tr[data-id]', text: 'Ada Reh')
    expect(Beuser.exists?(other.id)).to be(false)
  end

  describe 'the mail log' do
    let(:organisation) { create(:organisation) }

    before do
      ActsAsTenant.with_tenant(organisation) do
        create(:email_log, :failed, organisation: organisation, recipient_email: 'ada@example.com', subject: 'Lost')
        create(:email_log, :delivered, organisation: organisation, recipient_email: 'ada@example.com', subject: 'Arrived')
        create(:email_log, :delivered, organisation: organisation, recipient_email: 'ben@example.com', subject: 'Elsewhere')
      end
    end

    it 'searches and filters on the server, and opens a mail beside what it found' do
      visit_list admin_email_logs_path
      expect(page).to have_css('tr[data-id]', count: 3)

      fill_in 'dir-query', with: 'ada@'
      find('#dir-query').send_keys(:enter)
      expect(page).to have_css('tr[data-id]', count: 2)
      find('#dir-filter-button').click
      select I18n.t('admin.email_logs.statuses.failed'), from: 'dir-filter-status'
      within('#dir-filters') { click_button I18n.t('admin.directory.apply') }
      expect(page).to have_css('tr[data-id]', count: 1, text: 'Lost')

      row('Lost').find('a').click
      expect(page).to have_css('#dir-panel #email-resend')
      expect(page).to have_css('tr[data-id]', count: 1)

      find('#dir-close').click
      expect(page).to have_no_css('#dir-panel')
      find('.dir-filters-active a').click
      expect(page).to have_css('tr[data-id]', count: 2)
      expect(page).to have_field('dir-query', with: 'ada@')
    end
  end

  it 'makes another credential the default from its panel' do
    create(:admin_ai_credential, name: 'first', provider: 'openai', active: true)
    second = create(:admin_ai_credential, name: 'second', provider: 'openai', active: false)
    visit_list admin_ai_credentials_path
    row('second').find('a').click

    click_button I18n.t('admin.ai_credentials.panel.set_default')

    expect(row('second')).to have_text(I18n.t('admin.ai_credentials.states.default'))
    expect(row('first')).to have_no_text(I18n.t('admin.ai_credentials.states.default'))
    expect(second.reload).to be_active
  end

  it 'shows the package of a row and leads to its page' do
    package = create(:ai_package, :with_tiers, name: 'Europäisch')
    visit_list admin_ai_packages_path
    row('Europäisch').find('a').click
    find('#package-details').click

    expect(page).to have_current_path(admin_ai_package_path(package))
  end

  # Until 2026-12-17 the answer to the first save took the id of the section with it, and
  # the second one changed nothing on the page.
  it 'draws a section of the settings again at every save, and leaves the others alone' do
    visit admin_system_settings_path
    typed = find_field('legal_identity[operator_name]')
    typed.set('Typed and not saved')

    within('#registration-settings') do
      find('#registration-toggle + .track').click
      click_button I18n.t('buttons.save')
    end
    expect(page).to have_text(I18n.t('flash.admin.system_settings.registration_updated'))
    expect(page).to have_css('#registration-toggle[data-original="0"]', visible: :all)
    expect(SystemSetting.allow_registration?).to be(false)

    within('#registration-settings') do
      find('#registration-toggle + .track').click
      click_button I18n.t('buttons.save')
    end
    expect(page).to have_css('#registration-toggle[data-original="1"]', visible: :all)
    expect(SystemSetting.allow_registration?).to be(true)
    expect(typed.value).to eq('Typed and not saved')
  end

  it 'finds a security event by its kind and shows it beside the list' do
    nora = create(:user, email: 'nora@example.com')
    create(:user_activity, :login_failed, user: nora, failure_reason: 'Invalid password')
    create(:user_activity, :account_locked, user: nora)
    visit_list security_admin_user_activities_path
    expect(page).to have_css('tr[data-id]', count: 2)

    find('#dir-filter-button').click
    select 'Konto gesperrt', from: 'dir-filter-event'
    expect(page).to have_css('tr[data-id]', count: 1)
    row('Konto gesperrt').find('a').click

    expect(page).to have_css('#dir-panel #dir-name', text: 'Konto gesperrt')
    expect(page).to have_current_path(security_admin_user_activities_path)
    within('#dir-panel') { click_link 'nora@example.com' }
    expect(page).to have_css('.admin-sheet h1', text: nora.display_name)
    expect(page).to have_current_path(admin_user_path(nora))
  end

  it 'fits a phone' do
    create(:admin_ai_credential, name: 'a-name-without-any-place-to-break-it-on-a-narrow-screen', provider: 'openai')
    page.driver.browser.execute_cdp('Emulation.setDeviceMetricsOverride', width: 375, height: 812, deviceScaleFactor: 1, mobile: true)

    [admin_beusers_path, admin_email_logs_path, admin_deletion_register_path, deleted_admin_users_path, admin_system_settings_path,
     admin_ai_credentials_path, admin_ai_packages_path, admin_prompt_personas_path, new_admin_beuser_path,
     edit_password_admin_beuser_path(operator), new_admin_prompt_persona_path].each do |path|
      visit path
      expect(page).to have_css('.admin-ui h1')
      expect(page.evaluate_script('document.documentElement.scrollWidth')).to eq(375), path
    end
  ensure
    page.driver.browser.execute_cdp('Emulation.clearDeviceMetricsOverride')
  end

  it 'fits a phone with the page of one record, and keeps the words of its tables whole' do
    unbroken = 'a-name-without-any-place-to-break-it-on-a-narrow-screen'
    organisation = create(:organisation, name: unbroken, ai_enabled: true)
    credential = create(:admin_ai_credential, :google, name: unbroken)
    package = create(:ai_package, :with_tiers, name: unbroken)
    nora = create(:user, first_name: unbroken, email: "#{unbroken}@example.com")
    project = ActsAsTenant.with_tenant(organisation) { create(:project, organisation: organisation, name: 'Relaunch') }
    Admin::ProjectPermission.create!(user_id: nora.id, project_id: project.id, tickets_access: 'read_write', meetings_access: 'read_only')
    event = create(:user_activity, :login_failed, :with_request_info, user: nora, organisation: organisation, failure_reason: 'Invalid password')
    page.driver.browser.execute_cdp('Emulation.setDeviceMetricsOverride', width: 375, height: 812, deviceScaleFactor: 1, mobile: true)

    [admin_organisation_path(organisation), admin_ai_credential_path(credential), admin_ai_package_path(package),
     security_admin_user_activities_path, admin_user_activity_path(event), admin_user_path(nora)].each do |path|
      visit path
      expect(page).to have_css('.admin-ui :is(h1, #dir-name)')
      expect(page.evaluate_script('document.documentElement.scrollWidth')).to eq(375), path
    end
    expect(broken_words('#user-permissions td')).to eq([])
  ensure
    page.driver.browser.execute_cdp('Emulation.clearDeviceMetricsOverride')
  end
end
