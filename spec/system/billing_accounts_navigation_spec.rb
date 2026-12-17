# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Billing account navigation', :app_seats, type: :system do
  let(:owner) { create(:user, language_preference: 'de') }
  let(:account) { create(:account, owner: owner, name: 'Atelier Nord') }
  let(:organisation) { create(:organisation, account: account, name: 'Werkstatt') }
  let(:list) { '[data-billing-list]' }
  let(:detail) { '[data-billing-detail]' }
  let(:crumb) { '[data-section-crumb]' }

  before do
    driven_by :selenium_chrome_headless_full
    page.current_window.resize_to(1366, 850)
    Prosopite.pause
    organisation
    sign_in owner
  end

  after { Prosopite.resume }

  it 'opens a sole account directly, without a way back to a list that would redirect here' do
    visit billing_accounts_path
    expect(page).to have_current_path(billing_account_path(account))
    expect(page).to have_css(detail, text: account.name)
    expect(page).to have_no_css(list, visible: :all)
    within(detail) { expect(page).to have_no_link(href: billing_accounts_path, visible: :all) }
  end

  context 'with several accounts' do
    let(:other) { create(:account, owner: owner, name: 'Studio West') }

    before { create(:organisation, account: other) }

    def expect_selected(selection)
      expect(page).to have_current_path(billing_account_path(selection))
      expect(page).to have_css(detail, text: selection.name)
      expect(page).to have_css("#{list} a[aria-current='page']", count: 1)
      expect(page).to have_css("#{list} a[aria-current='page']", text: selection.name)
      wait_for_stimulus('[data-billing-accounts]', 'billing-accounts')
    end

    def open_form
      visit billing_account_path(account)
      expect_selected(account)
      within(detail) { click_link href: edit_billing_account_path(account) }
      expect(page).to have_current_path(edit_billing_account_path(account))
      expect(page).to have_css(crumb, text: account.name)
      wait_for_stimulus('form[data-controller~="billing-form"]', 'billing-form')
    end

    it 'keeps the active row and URL in sync and returns focus on Escape or close' do
      visit billing_accounts_path
      wait_for_stimulus('[data-billing-accounts]', 'billing-accounts')
      within(list) { find_link(account.name).send_keys(:enter) }
      expect_selected(account)
      # The heading takes focus for screen readers only: it is no control, so
      # the browser must not frame it after the visit.
      expect(page).to have_css('#billing-account-name:focus', text: account.name)
      # Tailwind's outline-none leaves a transparent outline for forced colours.
      expect(page.evaluate_script(
               "(() => { const s = getComputedStyle(document.getElementById('billing-account-name')); return s.outlineStyle === 'none' || s.outlineColor === 'rgba(0, 0, 0, 0)' })()"
             )).to be(true)
      left, _, width = MotionHelpers.box(find(list))
      expect(left + width).to be <= MotionHelpers.box(find(detail)).first
      within(list) { click_link other.name }
      expect_selected(other)
      expect(page).to have_no_css(detail, text: account.name)
      page.send_keys(:escape)
      expect(page).to have_current_path(billing_accounts_path)
      expect(page).to have_no_css(detail)
      expect(page).to have_css("#{list} a:focus", text: other.name)

      within(list) { click_link account.name }
      expect_selected(account)
      within(detail) { click_link href: billing_accounts_path }
      expect(page).to have_css("#{list} a:focus", text: account.name)
      expect(page).to have_no_css(detail)
    end

    it 'opens from a data cell, returns focus on browser Back and toggles the selected row' do
      visit billing_accounts_path
      wait_for_stimulus('[data-billing-accounts]', 'billing-accounts')
      cell = find("#{list} tbody tr", text: account.name).find('td:nth-child(2)')
      page.driver.browser.action.move_to(cell.native).click.perform
      expect_selected(account)
      within(list) { click_link other.name }
      expect_selected(other)
      page.go_back
      expect(page).to have_current_path(billing_accounts_path)
      expect(page).to have_css("#{list} a:focus", text: other.name)
      within(list) { click_link other.name }
      expect_selected(other)
      within(list) { click_link other.name }
      expect(page).to have_no_css(detail)
      expect(page).to have_css("#{list} a:focus", text: other.name)
    end

    it 'shows one view at a time and returns from a subpage to the selected account on a phone' do
      page.driver.browser.execute_cdp('Emulation.setDeviceMetricsOverride', width: 320, height: 640, deviceScaleFactor: 1, mobile: true)
      visit billing_accounts_path
      within(list) { click_link account.name }
      expect(page).to have_css(detail, text: account.name)
      expect(page).to have_no_css(list)
      expect(page.evaluate_script('document.documentElement.scrollWidth')).to eq(320)
      within(detail) { click_link href: edit_billing_account_path(account) }
      within(crumb) { click_link account.name }
      expect(page).to have_current_path(billing_account_path(account))
      expect(page).to have_no_css(list)
      within(detail) { click_link href: billing_accounts_path }
      expect(page).to have_current_path(billing_accounts_path)
      expect(page).to have_css("#{list} a:focus", text: account.name)
      expect(page).to have_no_css(detail)
    ensure
      page.driver.browser.execute_cdp('Emulation.clearDeviceMetricsOverride')
    end

    it 'can decline browser Back and then discard a draft without writing it' do
      open_form
      fill_in 'account_billing_city', with: 'Kiel'
      dismiss_confirm { page.execute_script('history.back()') }
      expect(page).to have_current_path(edit_billing_account_path(account))
      expect(page).to have_no_css('html[aria-busy="true"]')
      expect(page).to have_field('account_billing_city', with: 'Kiel')
      accept_confirm { page.execute_script('history.back()') }
      expect_selected(account)
      expect(account.reload.billing_city).to be_nil
    end

    it 'can decline signing out before losing the session and the draft' do
      open_form
      fill_in 'account_billing_city', with: 'Kiel'
      dismiss_confirm { within('#sidebar') { click_link href: destroy_user_session_path } }
      expect(page).to have_field('account_billing_city', with: 'Kiel')
      accept_confirm { click_link 'Abbrechen' }
      expect_selected(account)
      expect(account.reload.billing_city).to be_nil
    end

    it 'updates the tax and region fields after a country-specific validation error' do
      account.update!(billing_name: 'Beispiel GmbH', billing_street: 'Musterweg 1', billing_city: 'Wien',
                      billing_postal_code: '1010', billing_country: 'AT', billing_email: 'post@example.org')
      open_form
      click_button 'Rechnungsdaten speichern'
      expect(page).to have_css('#account_vat_id[aria-invalid="true"]')
      wait_for_stimulus('form[data-controller~="billing-form"]', 'billing-form')
      select 'Deutschland', from: 'account_billing_country'
      expect(page).to have_css('#account_vat_id[aria-invalid="false"]')
      expect(page).to have_no_css('form [role="alert"]')
      find('#account_billing_country option[value="US"]').select_option
      expect(page).to have_no_field('account_vat_id')
      expect(page).to have_select('account_billing_region', with_options: ['California'])
      select 'California', from: 'account_billing_region'
      select 'Deutschland', from: 'account_billing_country'
      expect(page).to have_no_field('account_billing_region')
      click_button 'Rechnungsdaten speichern'
      expect_selected(account)
      expect(account.reload.billing_region).to be_blank
    end

    it 'guards a rejected form, then shows the corrected data on the same account' do
      account.update!(billing_name: 'Beispiel GmbH', billing_street: 'Musterweg 1', billing_city: 'Berlin',
                      billing_postal_code: '10115', billing_country: 'DE', billing_email: 'post@example.org')
      open_form
      fill_in 'account_billing_city', with: ''
      fill_in 'account_billing_email', with: 'buchhaltung@example.org'
      click_button 'Rechnungsdaten speichern'
      expect(page).to have_css('#account_billing_city[aria-invalid="true"]')
      wait_for_stimulus('form[data-controller~="billing-form"]', 'billing-form')
      dismiss_confirm { within(crumb) { click_link account.name } }
      expect(page).to have_field('account_billing_email', with: 'buchhaltung@example.org')
      fill_in 'account_billing_city', with: 'Hamburg'
      click_button 'Rechnungsdaten speichern'
      expect_selected(account)
      expect(page).to have_css(detail, text: 'buchhaltung@example.org')
      expect(account.reload.billing_city).to eq('Hamburg')
    end

    it 'reflects immediate seat changes in the detail after browser Back' do
      person = paid_member(organisation)
      book_seats(account, seats: 1)
      visit billing_account_path(account)
      expect_selected(account)
      expect(page).to have_css(detail, text: '0 von 1 vergeben')
      within(detail) { click_link href: billing_account_app_seats_path(account) }
      expect(page).to have_css(crumb, text: account.name)
      seat = "#app_seat_person_#{person.id} [role='checkbox']"
      find(seat).click
      expect(page).to have_css("#{seat}[aria-checked='true']")
      expect(page).to have_css('#app_seats_roster', text: '1 von 1 vergeben')
      page.go_back
      expect_selected(account)
      expect(page).to have_css(detail, text: '1 von 1 vergeben')
    end

    it 'returns to the account when the final seat without a contract is released' do
      give_seat(account, paid_member(organisation), by: owner)
      visit billing_account_path(account)
      expect_selected(account)
      within(detail) { click_link href: billing_account_app_seats_path(account) }
      find('#app_seats_roster [role="checkbox"]').click
      expect_selected(account)
      expect(page).to have_no_link(href: billing_account_app_seats_path(account))
      expect(account.app_seats.reload).to be_empty
    end

    it 'restores the selected row at its previous screen position when returning from App seats' do
      page.current_window.resize_to(1366, 650)
      # Rows both before and after the selection allow scrolling to a position
      # distinct from the top, the bottom and a centred row.
      %w[Agentur Verlag].each do |prefix|
        6.times do |index|
          create(:organisation, account: create(:account, owner: owner, name: "#{prefix} #{index}"))
        end
      end
      book_seats(account, seats: 2)
      visit billing_account_path(account)
      expect_selected(account)
      row = "#{list} a[aria-current='page']"
      find(row).execute_script('window.scrollBy(0, this.getBoundingClientRect().top - window.innerHeight / 3)')
      expect(page.evaluate_script('window.scrollY')).to be_positive
      top = MotionHelpers.box(find(row))[1]
      expect(top).to be_within(1).of(page.evaluate_script('window.innerHeight / 3'))

      within(detail) { click_link href: billing_account_app_seats_path(account) }
      within(crumb) { click_link account.name }
      expect_selected(account)
      expect(page).to have_css(row, text: account.name) { |link| (MotionHelpers.box(link)[1] - top).abs <= 1 }
    end
  end
end
