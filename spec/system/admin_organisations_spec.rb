# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Admin organisation management', type: :system do
  let(:operator) { create(:beuser) }
  let!(:north) { create(:organisation, name: 'Nordwerk', code_indexing_enabled: true, ai_quota_buffer_override: 15) }
  let!(:south) { create(:organisation, name: 'Südwerk', assistant_enabled: true) }

  before do
    driven_by :selenium_chrome_headless_full
    visit admin_log_in_path
    fill_in 'email', with: operator.email
    fill_in 'password', with: operator.password
    click_on I18n.t('views.admin.sessions.new.submit')
    expect(page).to have_current_path(admin_dashboard_path)
  end

  def visit_list
    visit admin_organisations_path
    wait_for_stimulus('.admin-organisations', 'admin-organisations')
    wait_for_stimulus('.org-directory', 'admin-organisation-list')
  end

  def row(organisation)
    find('.admin-organisations tbody tr[data-id]', text: organisation.name)
  end

  def fail_next_request_to(path)
    page.execute_script(<<~JS, path)
      const path = arguments[0]
      const request = window.fetch
      window.fetch = (...args) => {
        if (!args[0].toString().includes(path)) return request(...args)
        window.fetch = request
        return Promise.resolve(new Response('Unavailable', { status: 503, headers: { 'Content-Type': 'text/html' } }))
      }
    JS
  end

  it 'opens from a data cell and saves switches and quota together without leaving the list' do
    visit_list
    expect(page).to have_no_css('#org-panel')
    expect(row(north)).to have_no_css('form, input, button')

    # Click at the feature text, including when a stretched link covers the cell.
    cell = row(north).find('td', text: 'Code-Index')
    page.driver.browser.action.move_to(cell.native).click.perform
    expect(page).to have_css('#admin_organisation_panel #org-panel', text: north.name)
    expect(page).to have_checked_field('org-code', visible: :all)
    expect(page).to have_unchecked_field('org-assistant', visible: :all)
    expect(page).to have_unchecked_field('org-imports', visible: :all)
    find('#org-code + .track').click
    find('#org-imports + .track').click
    find('#org-assistant + .track').click
    find('#org-quotaTab').click
    expect(page).to have_field('org-buffer', with: '15')
    fill_in 'org-budget', with: '0'
    fill_in 'org-buffer', with: ''

    expect(row(north)).to have_text('Code-Index')
    expect(row(north)).to have_no_text('Datenimport')
    expect(north.reload).to have_attributes(code_indexing_enabled: true, data_import_enabled: false, assistant_enabled: false)

    find('#org-save .primary').click
    expect(row(north)).to have_text('Datenimport')
    expect(row(north)).to have_text('Assistent')
    expect(row(north)).to have_no_text('Code-Index')
    expect(north.reload).to have_attributes(
      data_import_enabled: true, code_indexing_enabled: false, assistant_enabled: true,
      ai_quota_credits_override: 0, ai_quota_buffer_override: nil
    )
    expect(page).to have_current_path(admin_organisations_path)
    find('#org-close').send_keys(:escape)
    expect(page).to have_no_css('#org-panel')
    expect(row(north)).to have_css('a:focus')
  end

  it 'protects a draft when switching organisations and discards it only on confirmation' do
    visit_list
    row(north).find('a').click
    find('#org-imports + .track').click
    row(south).find('a').click
    expect(page).to have_css('dialog#org-guard[open]', text: north.name)
    find('#org-stay').click
    expect(page).to have_css('#org-panel', text: north.name)
    expect(page).to have_checked_field('org-imports', visible: :all)

    row(south).find('a').click
    find('#org-discard').click
    expect(page).to have_css('#org-panel', text: south.name)
    expect(page).to have_unchecked_field('org-imports', visible: :all)
    expect(north.reload.data_import_enabled).to be(false)
  end

  it 'saves only edited fields and keeps a concurrent change made after opening the editor' do
    visit_list
    row(north).find('a').click
    expect(page).to have_unchecked_field('org-imports', visible: :all)
    north.update!(data_import_enabled: true)
    find('#org-quotaTab').click
    fill_in 'org-budget', with: '20'
    find('#org-save .primary').click

    expect(page).to have_css('#org-saveStatus', text: 'Gespeichert')
    expect(row(north)).to have_text('Datenimport')
    expect(north.reload).to have_attributes(data_import_enabled: true, ai_quota_credits_override: 20)
  end

  it 'shows a load error only when opening the panel fails and clears it on retry' do
    visit_list
    expect(page).to have_no_css('#org-load-error')
    fail_next_request_to(panel_admin_organisation_path(north))
    row(north).find('a').click
    expect(page).to have_css('#org-load-error', text: I18n.t('admin.organisations.directory.load_failure'))

    row(north).find('a').click
    expect(page).to have_css('#org-panel', text: north.name)
    expect(page).to have_no_css('#org-load-error')
  end

  it 'keeps a failed draft editable and allows a retry' do
    visit_list
    row(north).find('a').click
    find('#org-assistant + .track').click
    fail_next_request_to(update_settings_admin_organisation_path(north))
    find('#org-save .primary').click
    expect(page).to have_css('#org-saveStatus', text: I18n.t('admin.organisations.directory.failure'))
    expect(page).to have_checked_field('org-assistant', visible: :all)
    expect(north.reload.assistant_enabled?).to be(false)

    find('#org-save .primary').click
    expect(row(north)).to have_text('Assistent')
    expect(north.reload.assistant_enabled?).to be(true)
  end

  it 'keeps the draft editable when a save is answered by the sign-in page and the operator stays' do
    visit_list
    row(north).find('a').click
    find('#org-assistant + .track').click
    create(:beuser) # The last active administrator cannot be deactivated.
    operator.update!(active: false)

    find('#org-save .primary').click
    expect(page).to have_css('dialog#org-guard[open]')
    find('#org-stay').click

    expect(page).to have_css('#org-saveStatus', text: I18n.t('admin.organisations.directory.failure'))
    expect(page.evaluate_script("document.querySelector('#org-panel').inert")).to be(false)
    find('#org-assistant + .track').click
    expect(page).to have_unchecked_field('org-assistant', visible: :all)
    expect(north.reload.assistant_enabled?).to be(false)
  end

  it 'combines search and feature filters and remembers optional columns across visits' do
    create(:organisation, name: 'Atelier', assistant_enabled: true)
    visit_list
    fill_in 'org-query', with: 'WERK'
    expect(page).to have_css('tr[data-id]', count: 2)
    find('#org-filter-button').click
    select 'Assistent', from: 'org-feature'
    within('#org-filters') { click_button 'Fertig' }
    expect(page).to have_css('tr[data-id]', count: 1)
    expect(page).to have_css('tr[data-id]', text: south.name)

    expect(page).to have_no_css('th', text: /Erstellt am/i)
    find('#org-columns-button').click
    within('#org-columns') do
      check 'Erstellt am'
      click_button 'Fertig'
    end
    expect(row(south)).to have_text(I18n.l(south.created_at.to_date))
    visit_list
    expect(page).to have_css('th', text: /Erstellt am/i)
    find('#org-columns-button').click
    within('#org-columns') { click_button 'Standardansicht' }
    expect(page).to have_no_css('th', text: /Erstellt am/i)
  end

  it 'returns to the same filtered list on a phone' do
    page.driver.browser.execute_cdp('Emulation.setDeviceMetricsOverride', width: 375, height: 812, deviceScaleFactor: 1, mobile: true)
    visit_list
    fill_in 'org-query', with: 'Nord'
    row(north).find('a').click
    expect(page).to have_css('#org-panel', text: north.name)
    expect(page).to have_no_css('tr[data-id]')
    expect(page.evaluate_script('document.documentElement.scrollWidth')).to eq(375)
    find('#org-back').click
    expect(page).to have_field('org-query', with: 'Nord')
    expect(page).to have_css('tr[data-id]', count: 1)
    expect(row(north)).to have_css('a:focus')
  ensure
    page.driver.browser.execute_cdp('Emulation.clearDeviceMetricsOverride')
  end
end
