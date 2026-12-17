# frozen_string_literal: true

require 'rails_helper'

# The users in the admin area: the shared list and panel (app/views/admin/directory)
# with what only a user has, the switch of the account and the way out of an
# organisation. What the frame itself promises (drafts, failed requests, the sign-in
# page as an answer) is held by spec/system/admin_organisations_spec.rb.
RSpec.describe 'Admin user management', type: :system do
  let(:operator) { create(:beuser) }
  let(:birch) { create(:organisation, name: 'Atelier Birke') }
  let(:north) { create(:organisation, name: 'Werkstatt Nord') }
  let!(:clara) { create(:user, first_name: 'Clara', last_name: 'Voss', email: 'clara@example.com', last_seen_at: 3.hours.ago) }
  let!(:jonas) { create(:user, first_name: 'Jonas', last_name: 'Reh', email: 'jonas@example.com', last_seen_at: nil) }

  before do
    join(clara, birch)
    join(clara, north)
    driven_by :selenium_chrome_headless_full
    visit admin_log_in_path
    fill_in 'email', with: operator.email
    fill_in 'password', with: operator.password
    click_on I18n.t('views.admin.sessions.new.submit')
    expect(page).to have_current_path(admin_dashboard_path)
  end

  def join(user, organisation, role: nil)
    ActsAsTenant.with_tenant(organisation) do
      create(:membership, user: user, organisation: organisation, role: role || create(:role, organisation: organisation, title: 'Planung'))
    end
  end

  def visit_list
    visit admin_users_path
    wait_for_stimulus('.admin-directory', 'admin-directory')
    wait_for_stimulus('.dir-list', 'admin-directory-list')
  end

  def row(user)
    find('.admin-directory tbody tr[data-id]', text: user.email)
  end

  def open_organisations_of(user)
    visit_list
    row(user).find('a').click
    find('#dir-tab-organisations').click
  end

  it 'switches an account off and on again beside the list' do
    visit_list
    row(clara).find('a').click
    expect(page).to have_css('#dir-panel', text: 'clara@example.com')
    expect(page).to have_checked_field('user-active', visible: :all)

    find('#user-active + .track').click
    expect(clara.reload).to be_active
    find('#dir-save .primary').click
    expect(row(clara)).to have_text('Inaktiv')
    expect(page).to have_css('#dir-saveStatus', text: 'Gespeichert')
    expect(clara.reload).not_to be_active

    find('#user-active + .track').click
    find('#dir-save .primary').click
    expect(row(clara)).to have_no_text('Inaktiv')
    expect(clara.reload).to be_active
    expect(page).to have_current_path(admin_users_path)
  end

  it 'finds users by address, state and organisation' do
    jonas.update!(active: false)
    visit_list
    fill_in 'dir-query', with: 'CLARA@'
    expect(page).to have_css('tr[data-id]', count: 1, text: 'Clara Voss')
    fill_in 'dir-query', with: ''

    find('#dir-filter-button').click
    select 'Inaktiv', from: 'dir-filter-status'
    expect(page).to have_css('tr[data-id]', count: 1, text: 'Jonas Reh')
    select 'Alle Benutzer', from: 'dir-filter-status'
    # The second organisation of a person, which the row only counts ("+1").
    select 'Werkstatt Nord', from: 'dir-filter-organisation'
    expect(page).to have_css('tr[data-id]', count: 1, text: 'Clara Voss')
    select 'Ohne Organisation', from: 'dir-filter-organisation'
    expect(page).to have_css('tr[data-id]', count: 1, text: 'Jonas Reh')
  end

  it 'orders by the last visit, and by its moment instead of its words' do
    early = create(:user, first_name: 'Early', last_seen_at: 400.days.ago)
    visit_list
    order = -> { page.all('tbody tr[data-id]').pluck('data-id') & [clara, jonas, early].map(&:id) }

    find('th[data-column=seen] button').click
    expect(page).to have_css('th[data-column=seen][aria-sort=ascending]')
    expect(order.call).to eq([jonas.id, early.id, clara.id])
    find('th[data-column=seen] button').click
    expect(page).to have_css('th[data-column=seen][aria-sort=descending]')
    expect(order.call).to eq([clara.id, early.id, jonas.id])
  end

  it 'takes somebody out of an organisation only after the question' do
    open_organisations_of(clara)

    dismiss_confirm(/Clara Voss aus Werkstatt Nord entfernen/) { click_button 'Aus Werkstatt Nord entfernen' }
    expect(page).to have_css('.entries li', count: 2)
    expect(row(clara)).to have_text('+1')

    accept_confirm { click_button 'Aus Werkstatt Nord entfernen' }
    expect(page).to have_css('.entries li', count: 1, text: 'Atelier Birke')
    expect(page).to have_css('#dir-saveStatus', text: 'Aus Werkstatt Nord entfernt')
    expect(row(clara)).to have_no_text('+1')
    expect(page).to have_current_path(admin_users_path)
    expect(ActsAsTenant.without_tenant { Membership.where(user_id: clara.id).pluck(:organisation_id) }).to eq([birch.id])
  end

  it 'keeps the last account admin of an organisation and says why in the panel' do
    join(jonas, north, role: ActsAsTenant.with_tenant(north) { north.find_or_create_account_admin_role })
    open_organisations_of(jonas)

    accept_confirm { click_button 'Aus Werkstatt Nord entfernen' }

    expect(page).to have_css('#dir-errors', text: I18n.t('flash.memberships.last_active_admin', organisation: 'Werkstatt Nord'))
    expect(page).to have_css('.entries li', count: 1, text: 'Werkstatt Nord')
    expect(page).to have_css('#dir-tab-organisations[aria-selected=true]')
  end

  it 'settles a draft before somebody is taken out' do
    open_organisations_of(clara)
    find('#dir-tab-overview').click
    find('#user-active + .track').click
    find('#dir-tab-organisations').click

    click_button 'Aus Werkstatt Nord entfernen'
    expect(page).to have_css('dialog#dir-guard[open]', text: 'Clara Voss')
    find('#dir-stay').click
    expect(page).to have_css('.entries li', count: 2)

    click_button 'Aus Werkstatt Nord entfernen'
    accept_confirm { find('#dir-discard').click }
    expect(page).to have_css('.entries li', count: 1)
    expect(clara.reload).to be_active
  end

  it 'deletes an account from its page only with its address and after the question' do
    visit admin_user_path(clara)
    click_link 'Konto löschen'

    # The browser refuses the empty field, so nothing is asked and nothing is sent.
    click_button 'Endgültig löschen'
    expect(page).to have_css('#user-delete input:invalid')

    fill_in 'E-Mail-Adresse des Kontos', with: 'clara@example.com'
    dismiss_confirm(/clara@example.com/) { click_button 'Endgültig löschen' }
    expect(page).to have_field('E-Mail-Adresse des Kontos', with: 'clara@example.com')
    expect(User.exists?(clara.id)).to be(true)

    accept_confirm { click_button 'Endgültig löschen' }
    expect(page).to have_current_path(admin_users_path)
    expect(page).to have_css('tr[data-id]', text: 'Jonas Reh')
    expect(page).to have_no_css('tr[data-id]', text: 'Clara Voss')
    expect(User.exists?(clara.id)).to be(false)
  end

  it 'shows one line per user on a phone and leads back to it' do
    page.driver.browser.execute_cdp('Emulation.setDeviceMetricsOverride', width: 375, height: 812, deviceScaleFactor: 1, mobile: true)
    visit_list
    expect(row(clara).find('.dir-compact')).to have_text('Atelier Birke +1')
    expect(page).to have_css('#user-new', visible: :visible)
    expect(page.evaluate_script('document.documentElement.scrollWidth')).to eq(375)

    row(clara).find('a').click
    expect(page).to have_css('#dir-panel', text: 'Clara Voss')
    expect(page).to have_no_css('tr[data-id]')
    expect(page.evaluate_script('document.documentElement.scrollWidth')).to eq(375)
    find('#dir-back').click
    expect(row(clara)).to have_css('a:focus')
  ensure
    page.driver.browser.execute_cdp('Emulation.clearDeviceMetricsOverride')
  end
end
