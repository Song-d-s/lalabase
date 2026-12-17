# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Billing detail navigation', type: :system do
  let(:organisation) { create(:organisation) }
  let(:user) { create(:user, language_preference: 'de') }
  let(:project) { create(:project, organisation: organisation, name: 'Kundenverwaltung') }
  let(:may) { billing('Portal Mai') }
  let(:rows) { '#time_session_groups_list_frame .group a[data-controller~="list-row"]' }
  let(:detail) { '#billing_display_frame .billing-detail' }

  before do
    driven_by :selenium_chrome_headless_full
    Prosopite.pause
    ActsAsTenant.current_tenant = organisation
    create(:membership, user: user, organisation: organisation, role: create(:admin_role, organisation: organisation), active: true)
    create(:time_session, organisation: organisation, creator: user, project: project, time_session_group: may,
                          duration: 75, description: 'Abnahme vorbereiten')
    sign_in user
  end

  after do
    ActsAsTenant.current_tenant = nil
    Prosopite.resume
  end

  def billing(name)
    create(:time_session_group, organisation: organisation, creator: user, name: name)
  end

  def choose(group)
    wait_for_stimulus(rows, 'list-row')
    find(rows, text: group.name).click
    expect(page).to have_css(detail, text: group.name)
    expect(page).to have_css("#{rows}.selected-row", text: group.name)
    expect(page).to have_current_path(/time_session_group_id=#{group.id}/)
  end

  # Measure the actual scroll containers after the split has finished opening.
  # Checking the document alone misses overflow inside either column.
  def expect_columns_to_fit
    result = page.evaluate_async_script(<<~JS)
      const done = arguments[0]
      const grid = document.querySelector('.layout--lane')
      const list = grid.querySelector('.column.list')
      const detail = grid.querySelector('.column.content')
      Promise.allSettled(grid.getAnimations().map(animation => animation.finished)).then(() => {
        done({
          beside: list.getBoundingClientRect().right <= detail.getBoundingClientRect().left,
          list: list.scrollWidth <= list.clientWidth,
          detail: detail.scrollWidth <= detail.clientWidth,
          visible: detail.getBoundingClientRect().right <= window.innerWidth
        })
      })
    JS
    expect(result).to eq('beside' => true, 'list' => true, 'detail' => true, 'visible' => true)
  end

  it 'keeps the filtered list mounted while switching billings and tabs on a small desktop' do
    page.current_window.resize_to(1280, 800)
    april = billing('Portal April')
    billing('Buchhaltung')
    visit organisation_time_session_groups_path(organisation)
    wait_for_stimulus('.time-filters form', 'auto-submit')
    fill_in 'search', with: 'Portal'
    expect(page).to have_css(rows, count: 2)
    expect(page).to have_current_path(/search=Portal/)
    list = find('#time_session_groups_list_frame')

    choose(april)
    expect_columns_to_fit
    choose(may)
    expect(page).to have_no_css("#{rows}.selected-row", text: april.name)
    expect(page).to have_css(detail, text: 'Abnahme vorbereiten')
    expect_columns_to_fit

    { 'nach Bezug' => 'aggregated', 'Kundenexport' => 'customer_export' }.each do |label, view|
      within(detail) { click_link label }
      expect(page).to have_css("#{detail} a[aria-current='page']", text: label)
      expect(page).to have_current_path(/billing_view=#{view}/)
      expect_columns_to_fit
    end
    page.go_back
    expect(page).to have_css("#{detail} a[aria-current='page']", text: 'nach Bezug')
    page.go_forward
    expect(page).to have_css("#{detail} a[aria-current='page']", text: 'Kundenexport')
    expect(find('#time_session_groups_list_frame')).to eq(list)

    page.refresh
    expect(page).to have_css("#{detail} a[aria-current='page']", text: 'Kundenexport')
    expect(page).to have_css("#{rows}.selected-row", text: may.name)
    wait_for_stimulus('[data-controller~="layout-toggle"]', 'layout-toggle')
    find('#billing_display_frame [data-lane-close]').click
    expect(page).to have_css('.layout--lane.hide-content')
    expect(page).to have_no_current_path(/time_session_group_id=|billing_view=/)
    expect(page).to have_field('search', with: 'Portal')
    expect(page).to have_css(rows, count: 2)
  end

  it 'can open and close by keyboard and narrow the list without replacing the open billing' do
    billing('Buchhaltung')
    visit organisation_time_session_groups_path(organisation)
    wait_for_stimulus(rows, 'list-row')
    find(rows, text: may.name).send_keys(:enter)
    expect(page).to have_css('#billing-title:focus', text: may.name)
    # Focus for screen readers only: the heading is no control and gets no frame.
    # Tailwind's outline-none leaves a transparent outline for forced colours.
    expect(page.evaluate_script(
             "(() => { const s = getComputedStyle(document.getElementById('billing-title')); return s.outlineStyle === 'none' || s.outlineColor === 'rgba(0, 0, 0, 0)' })()"
           )).to be(true)
    find('#billing-title').send_keys(:escape)
    expect(page).to have_css("#{rows}:focus", text: may.name)
    choose(may)
    current = find(detail)
    fill_in 'search', with: 'Buchhaltung'
    expect(page).to have_css(rows, count: 1, text: 'Buchhaltung')
    expect(page).to have_no_css(rows, text: may.name)
    expect(page).to have_current_path(/time_session_group_id=#{may.id}/)
    expect(find(detail)).to eq(current)
    within(detail) do
      find('.more-menu summary').click
      click_link 'Als Seite öffnen'
    end
    expect(page).to have_no_css('.billing-page')
    click_link 'nach Bezug'
    click_link 'Alle Abrechnungen'
    expect(page).to have_field('search', with: 'Buchhaltung')
  end

  # Below 56rem the open billing covers the list, and the hidden row loses its
  # focus to the page before the billing arrives.
  it 'keeps keyboard focus when the narrow split covers the list' do
    page.current_window.resize_to(1100, 800)
    visit organisation_time_session_groups_path(organisation)
    wait_for_stimulus(rows, 'list-row')
    find(rows, text: may.name).send_keys(:enter)
    expect(page).to have_css('#billing-title:focus', text: may.name)
    expect(page).to have_no_css('.billing-list')
    find('#billing-title').send_keys(:escape)
    expect(page).to have_css("#{rows}:focus", text: may.name)
  end

  it 'starts each billing at the top without moving the scrolled list' do
    page.current_window.resize_to(1400, 740)
    april = billing('Portal April')
    [may, april].each do |group|
      create_list(:time_session, 9, organisation: organisation, creator: user, project: project, time_session_group: group)
    end
    6.times { |i| billing("Projekt #{i}") }
    visit organisation_time_session_groups_path(organisation)
    choose(april)
    expect_columns_to_fit
    page.execute_script(<<~JS)
      document.querySelector('.column.list').scrollTop = 260
      document.querySelector('.column.content').scrollTop = 200
    JS
    left = page.evaluate_script("document.querySelector('.column.list').scrollTop")
    expect(left).to be_positive
    expect(page.evaluate_script("document.querySelector('.column.content').scrollTop")).to be_positive
    choose(may)
    expect(page.evaluate_script("document.querySelector('.column.list').scrollTop")).to eq(left)
    expect(page.evaluate_script("document.querySelector('.column.content').scrollTop")).to eq(0)
  end

  it 'expands in place, guards drafts and saves the description on the selected billing' do
    april = billing('Portal April')
    visit organisation_time_session_groups_path(organisation, search: 'Portal', time_session_group_id: may.id, billing_view: 'customer_export')
    wait_for_stimulus(detail, 'billing-detail')
    editor = find("#{detail} textarea")
    editor.set('Abnahme des Kundenportals')
    click_button 'Abrechnung vergrößern'
    expect(page).to have_no_css('.billing-list')
    expect(page).to have_no_css('.lane-split')
    expect(page).to have_css("#{detail} a[aria-current='page']", text: 'Kundenexport')
    click_button 'Geteilte Ansicht wiederherstellen'
    expect_columns_to_fit
    dismiss_confirm { find(rows, text: april.name).click }
    dismiss_confirm { editor.send_keys(:escape) }
    expect(editor.value).to eq('Abnahme des Kundenportals')
    within(detail) { click_button 'Speichern' }
    expect(page).to have_css("#{detail} [data-customer-description-edit-target=text]", text: 'Abnahme des Kundenportals')
    expect(may.time_sessions.sole.customer_description).to eq('Abnahme des Kundenportals')
    expect(page).to have_css("#{detail} [data-description-count]", text: '1 von 1')
    within(detail) do
      click_button 'Kundenbeschreibung bearbeiten'
      expect(find('textarea').value).to eq('Abnahme des Kundenportals')
      click_button 'Abbrechen'
    end
    choose(april)
    click_button 'Abrechnung vergrößern'
    find('#billing_display_frame button[data-lane-close]').click
    expect(page).to have_css(rows, count: 2)
    expect(page).to have_field('search', with: 'Portal')
  end

  it 'can decline Back without losing the draft, its billing or the current search' do
    visit organisation_time_session_groups_path(organisation)
    choose(may)
    within(detail) { click_link 'Kundenexport' }
    expect(page).to have_css('#billing_display_frame:not([busy]) a:focus', text: 'Kundenexport')
    find("#{detail} textarea").click.set('Noch offen')
    fill_in 'search', with: 'Portal'
    expect(page).to have_current_path(/search=Portal/)
    address = page.current_url

    dismiss_confirm { page.execute_script('history.back()') }
    expect(page).to have_current_path(address, url: true)
    expect(find("#{detail} textarea").value).to eq('Noch offen')
    accept_confirm { page.execute_script('history.back()') }
    expect(page).to have_css("#{detail} a[aria-current='page']", text: 'chronologisch')
  end

  it 'checks for drafts before another billing action can change the page' do
    visit organisation_time_session_groups_path(organisation, time_session_group_id: may.id, billing_view: 'customer_export')
    wait_for_stimulus(detail, 'billing-detail')
    editor = find("#{detail} textarea")
    editor.set('Noch offen')
    dismiss_confirm { click_link 'Neue Abrechnung erstellen' }
    dismiss_confirm { within(detail) { click_link 'Zur Rechnung geben' } }
    expect(page).to have_no_css('#billing_status_form')
    expect(editor.value).to eq('Noch offen')
    accept_confirm { within(detail) { click_link 'Zur Rechnung geben' } }
    expect(page).to have_css('#billing_status_form')
    find('body').send_keys(:escape)
    expect(page).to have_no_css('#billing_status_form')
    expect(editor.value).to be_empty
  end

  it 'uses the whole narrow workspace and returns to the same filtered list' do
    page.current_window.resize_to(1024, 800)
    visit organisation_time_session_groups_path(organisation, search: 'Portal')
    wait_for_stimulus(rows, 'list-row')
    find(rows, text: may.name).click
    expect(page).to have_css(detail, text: may.name)
    expect(page).to have_no_css('.billing-list')
    expect(page).to have_no_button('Abrechnung vergrößern')
    expect(page).to have_no_css('.lane-split')
    click_link 'Alle Abrechnungen'
    expect(page).to have_field('search', with: 'Portal')
    expect(page).to have_css(rows, text: may.name)
  end

  it 'closes the modal first and refreshes the selected row and open detail after a rename' do
    visit organisation_time_session_groups_path(organisation, time_session_group_id: may.id)
    wait_for_stimulus('[data-controller~="billing-modal"]', 'billing-modal')
    expect(page).to have_css('#billing_modal_frame', count: 1, visible: :all)
    within(detail) { click_link 'Zur Rechnung geben' }
    expect(page).to have_css('#billing_status_form')
    find('body').send_keys(:escape)
    expect(page).to have_no_css('#billing_status_form')
    expect(page).to have_css(detail, text: may.name)

    within(detail) do
      find('details:has(a[href*="/edit"]) summary').click
      click_link 'Abrechnung bearbeiten'
    end
    within('#billing_edit_form') do
      fill_in 'time_session_group_name', with: 'Portal Mai korrigiert'
      find('button[type="submit"]').click
    end
    expect(page).to have_css("#{rows}.selected-row", text: 'Portal Mai korrigiert')
    expect(page).to have_css(detail, text: 'Portal Mai korrigiert')
    wait_for_stimulus('[data-controller~="layout-toggle"]', 'layout-toggle')
    find('body').send_keys(:escape)
    expect(page).to have_css('.layout--lane.hide-content')
    expect(page).to have_no_css("#{rows}.selected-row")
  end

  it 'opens one view at a time and returns to the filtered list on a 320px phone' do
    page.driver.browser.execute_cdp('Emulation.setDeviceMetricsOverride', width: 320, height: 640, deviceScaleFactor: 1, mobile: true)
    visit organisation_time_session_groups_path(organisation, viewport: 'mobile', search: 'Portal')
    within('.mobile-list-view') { click_link may.name }
    expect(page).to have_css('.mobile-detail-view .billing-detail', text: 'Abnahme vorbereiten')
    expect(page).to have_no_css('.mobile-list-view')
    expect(page.evaluate_script(<<~JS)).to be(true)
      [...document.querySelectorAll('html, .mobile-detail-view, .billing-detail')]
        .every(element => element.scrollWidth <= element.clientWidth)
    JS
    within('.mobile-detail-view') { click_link 'Alle Abrechnungen' }
    expect(page).to have_css('.mobile-list-view', text: may.name)
    expect(page).to have_field('search', with: 'Portal')
  ensure
    page.driver.browser.execute_cdp('Emulation.clearDeviceMetricsOverride')
  end

  it 'keeps the list surface on a direct link to a billing' do
    visit organisation_time_session_groups_path(organisation)
    surface = page.evaluate_script("getComputedStyle(document.querySelector('main')).backgroundColor")
    expect(surface).not_to eq(page.evaluate_script("getComputedStyle(document.querySelector('#sidebar')).backgroundColor"))

    visit organisation_time_session_group_path(organisation, may)
    expect(page).to have_css('.list-page', text: may.name)
    expect(page.evaluate_script("getComputedStyle(document.querySelector('main')).backgroundColor")).to eq(surface)
  end
end
