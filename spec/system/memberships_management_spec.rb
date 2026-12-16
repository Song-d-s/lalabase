# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Membership management browser interactions', type: :system do
  before do
    @previous_queue_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    driven_by :selenium_chrome_headless_full
    page.driver.browser.execute_cdp('Emulation.clearDeviceMetricsOverride')
    page.current_window.resize_to(1440, 1100)
    @organisation = create(:organisation, name: 'UX Demo Agentur')
    @admin = create(:user, first_name: 'Guido', last_name: 'Boyke', email: 'guido@example.com')
    ActsAsTenant.with_tenant(@organisation) do
      @role = create(:role, organisation: @organisation, title: 'Standard-Benutzer')
      @other_role = create(:role, organisation: @organisation, title: 'Projektleitung')
      create(:membership, organisation: @organisation, user: @admin, role: create(:admin_role, organisation: @organisation))
      @member = create(:user, first_name: 'Anna', last_name: 'Berg', email: 'anna@example.com')
      @membership = create(:membership, organisation: @organisation, user: @member, role: @role)
      %w[Klein Roth Weiss Schulz].each_with_index do |name, index|
        create(:membership, organisation: @organisation, role: @role, active: index != 2,
                            user: create(:user, first_name: %w[Ben Carla David Eva][index], last_name: name))
      end
      @invitation = create(:invitation, organisation: @organisation, inviter: @admin, email: 'einladung@example.com', sent_at: Time.current)
    end
    login_as(@admin, scope: :user)
  end

  after { ActiveJob::Base.queue_adapter = @previous_queue_adapter }

  it 'shows the member menu, help and invite action in that order on desktop and phone' do
    visit organisation_memberships_path(@organisation)
    [1440, 390].each do |width|
      page.driver.browser.execute_cdp('Emulation.setDeviceMetricsOverride', width: width, height: 844, deviceScaleFactor: 1, mobile: width == 390)
      within('.members-page .page-header') do
        menu = find('[data-members-head-menu] summary')
        help = find("button[aria-label='#{I18n.t('components.contextual_help.label')}']")
        invite = find_link('Mitglied einladen')
        expect(menu.rect.x).to be < help.rect.x
        expect(help.rect.x).to be < invite.rect.x
      end
    end
  end

  it 'fills the width of the tabs and opens the membership from the read-only role column' do
    page.current_window.resize_to(1760, 1000)
    visit organisation_memberships_path(@organisation)
    wait_for_stimulus('#members_workspace', 'membership-workspace')
    right_edge = ->(selector) { find(selector).evaluate_script('this.getBoundingClientRect().right') }
    tabs = right_edge.call('.members-page .page-tabs')
    expect(right_edge.call('.members-toolbar')).to eq(tabs)
    expect(right_edge.call('.members-table')).to eq(tabs)

    expect(page).to have_no_css('.members-row :is(select, button, details)', visible: :all)
    find("#membership_#{@membership.id} .members-col-role", text: @role.title).click
    expect(page).to have_css('.members-panel', text: 'Anna Berg')
    expect(page).to have_button('Aus Organisation entfernen …')
    expect_full_height_lane
  end

  it 'opens by keyboard, switches tabs and starts a fresh selection when searching for someone else' do
    visit organisation_memberships_path(@organisation, q: 'Anna', sort: 'role')
    wait_for_stimulus('#members_workspace', 'membership-workspace')
    find("#membership_#{@membership.id} [data-member-link]").send_keys(:space)
    wait_until_still('.members-panel')
    find('#membership-tab').send_keys(:arrow_right)
    expect(page).to have_css('.members-activity #activity-tab:focus')
    find('#activity-tab').send_keys(:home)
    expect(page).to have_css('.members-panel #membership-tab:focus')
    fill_in 'members-search', with: 'Ben'
    find('#members-search').send_keys(:enter)
    expect(page).to have_css('.members-row', text: 'Ben Klein')
    expect(page).to have_no_css('.members-lane')
    expect(page).to have_css('#members-search:focus')
    expect(page).to have_current_path(organisation_memberships_path(@organisation, q: 'Ben', sort: 'role'))
  end

  it 'restores the full table below the tabs when either lane is closed with the cross' do
    visit organisation_memberships_path(@organisation)
    wait_for_stimulus('#members_workspace', 'membership-workspace')
    table = MotionHelpers.box(find('.members-table'))
    tabs = MotionHelpers.box(find('.members-page .page-tabs'))

    # The lane slides in by a CSS animation, which ClickWhenStill does not wait for.
    close_and_expect_full_list = lambda do |label|
      wait_until_still('.members-lane')
      find("a[aria-label=\"#{label}\"]").click
      expect(page).not_to have_css('.members-lane')
      expect(MotionHelpers.box(find('.members-page .page-tabs'))).to eq(tabs)
      expect(MotionHelpers.box(find('.members-table'))).to eq(table)
    end

    find("#membership_#{@membership.id} [data-member-link]").click
    close_and_expect_full_list.call('Mitgliedschaft schließen')

    open_activities
    close_and_expect_full_list.call('Aktivitäten schließen')
  end

  it 'opens activities beside the same list, filters and pages there, then returns focus to the member' do
    data = { user: @member, organisation: @organisation }
    create_list(:user_activity, 11, :login, **data)
    create(:user_activity, :login_failed, :with_request_info, **data)
    create(:user_activity, :role_assigned, **data)
    list = organisation_memberships_path(@organisation, sort: 'role', direction: 'desc')
    visit list
    wait_for_stimulus('#members_workspace', 'membership-workspace')
    page.execute_script('window.memberList = document.getElementById("members_workspace")')
    open_activities
    expect(page).to have_css('.members-row--selected', text: 'Anna Berg')
    expect(page).to have_css('.members-activity ol li', count: 13)
    expect_full_height_lane
    capture_memberships('activities')
    within('.members-activity') do
      find('summary', text: 'Filter').click
      select 'Authentifizierung', from: 'Kategorie'
      click_button 'Anwenden'
    end
    expect(page).to have_css('.members-activity ol li', count: 12)
    select '10', from: 'Einträge pro Seite'
    expect(page).to have_css('.members-activity ol li', count: 10)
    find('a[aria-label="Nächste Seite"]').click
    expect(page).to have_css('.members-activity ol li', count: 2)
    within('.members-activity') { click_link 'Mitgliedschaft' }
    expect(page).to have_css('.members-panel', text: 'Anna Berg')
    within('.members-panel') { click_link 'Aktivitäten' }
    expect(page).to have_css('.members-activity ol li', count: 2)
    expect(page).to have_current_path(/category=auth/)
    expect(page).to have_current_path(/page=2/)
    expect(page.evaluate_script('window.memberList === document.getElementById("members_workspace")')).to be(true)
    find('a[aria-label="Vorherige Seite"]').click
    expect(page).to have_css('.members-activity ol li', count: 10)
    find('.members-activity a[aria-label="Aktivitäten schließen"]').send_keys(:escape)
    expect(page).not_to have_css('.members-activity')
    expect(page).to have_current_path(list)
    expect(page).to have_css("#membership_#{@membership.id} [data-member-link]:focus")
  end

  it 'keeps the active tab when comparing members, drops personal filters and returns to the list in one Back' do
    list = organisation_memberships_path(@organisation, sort: 'role', direction: 'desc')
    visit list
    wait_for_stimulus('#members_workspace', 'membership-workspace')
    open_activities
    within('.members-activity') do
      find('summary', text: 'Filter').click
      select 'Authentifizierung', from: 'Kategorie'
      click_button 'Anwenden'
    end
    expect(page).to have_current_path(/category=auth/)
    find('.members-row', text: 'Ben Klein').click
    expect(page).to have_css('.members-activity', text: 'Ben Klein')
    expect(page).to have_css('.members-row--selected', text: 'Ben Klein')
    expect(page).to have_no_current_path(/category=/)
    expect(page).to have_css('.members-activity', text: 'Noch keine Aktivitäten')

    page.go_back
    expect(page).to have_current_path(list)
    expect(page).to have_no_css('.members-lane')
    expect(page).to have_no_css('.members-row--selected')
    expect(page).to have_css('.members-row a:focus', text: 'Ben Klein')
    expect_workspace_idle
    page.go_forward
    expect(page).to have_css('.members-activity', text: 'Ben Klein')
    click_link 'Aktivitäten schließen'
    expect(page).to have_no_css('.members-lane')
    expect(page).to have_current_path(list)
  end

  it 'keeps the activity sheet and its controls on screen on a phone' do
    create_list(:user_activity, 12, :login, :with_request_info, user: @member, organisation: @organisation)
    page.driver.browser.execute_cdp('Emulation.setDeviceMetricsOverride', width: 390, height: 700, deviceScaleFactor: 1, mobile: true)
    visit organisation_user_activities_path(@organisation, user_id: @member.id, items: 10)
    wait_for_stimulus('#members_workspace', 'membership-workspace')
    expect(page).to have_current_path(organisation_memberships_path(@organisation, user_id: @member.id, items: 10))
    find('.members-activity summary', text: 'Filter').click
    expect(page).to have_button('Anwenden')
    capture_memberships('activities-mobile')
    expect(page.evaluate_script(<<~JS)).to be(true)
      (() => {
        const sheet = document.querySelector('.members-activity')
        const body = sheet.querySelector('.members-lane__body')
        const pagination = sheet.querySelector('footer nav')
        const next = pagination.querySelector('a').getBoundingClientRect()
        return document.documentElement.scrollWidth <= innerWidth && body.scrollWidth <= body.clientWidth &&
          body.scrollHeight > body.clientHeight && sheet.getBoundingClientRect().bottom === innerHeight &&
          document.elementFromPoint(next.x + 12, next.y + 12).closest('nav') === pagination
      })()
    JS
    click_link 'Zur Mitgliederliste'
    expect(page).not_to have_css('.members-activity')
  end

  it 'resets an empty filter and switches between the log and role controls without mixing members' do
    create(:user_activity, :role_assigned, user: @member, organisation: @organisation)
    visit organisation_memberships_path(@organisation, user_id: @member.id, status: 'pending')
    wait_for_stimulus('#members_workspace', 'membership-workspace')
    within('.members-activity') do
      expect(page).to have_text('Keine Aktivitäten für diese Filter')
      click_link 'Zurücksetzen'
    end
    expect(page).to have_css('.members-activity li', text: "Rolle 'Admin' zugewiesen")
    find('.members-row', text: 'Ben Klein').click
    expect(page).to have_css('.members-activity', text: 'Ben Klein')
    expect(page).to have_css('.members-activity', text: 'Noch keine Aktivitäten')
    page.current_window.resize_to(1760, 1000)
    expect_full_height_lane
    activity_box = MotionHelpers.box(find('.members-activity'))
    find('.members-row--selected', text: 'Ben Klein').click
    expect(page).to have_no_css('.members-lane')
    find("#membership_#{@membership.id} [data-member-link]").click
    expect(page).to have_css('.members-panel', text: 'Anna Berg')
    expect(page).not_to have_css('.members-activity')
    wait_until_still('.members-lane')
    expect(MotionHelpers.box(find('.members-panel'))).to eq(activity_box)
  end

  it 'keeps the previous role until explicitly applied and follows the selected person when the order changes' do
    ActsAsTenant.with_tenant(@organisation) do
      create(:membership, organisation: @organisation, role: @other_role, user: create(:user, first_name: 'Zoe', last_name: 'Zorn'))
    end
    visit organisation_memberships_path(@organisation, sort: 'role')
    wait_for_stimulus('#members_workspace', 'membership-workspace')
    expect(page).to have_css('.members-table', text: /Zoe Zorn.*Anna Berg/m)
    find("#membership_#{@membership.id} [data-member-link]").click
    wait_until_still('.members-panel')
    expect(page).to have_no_button('Rolle übernehmen')
    select 'Account-Admin', from: 'Rolle'
    expect(page).to have_css('#membership-role-summary', text: I18n.t('member_management.grant_admin'))
    select 'Projektleitung', from: 'Rolle'
    expect(page).to have_no_text(I18n.t('member_management.grant_admin'))
    expect(page).to have_css('#membership-role-summary', text: /Anna Berg.*Standard-Benutzer.*Projektleitung/)
    expect(page).to have_css('.members-row--selected', text: @role.title)
    expect(@membership.reload.role_id).to eq(@role.id)
    capture_memberships('role-draft')
    click_button 'Abbrechen'
    expect(page).to have_select('Rolle', selected: @role.title)
    expect(page).to have_no_button('Rolle übernehmen')

    select 'Projektleitung', from: 'Rolle'
    click_button 'Rolle übernehmen'
    expect(page).to have_css('#membership-save-status[role="status"]', text: 'Rolle gespeichert.')
    expect(page).to have_css("#membership_#{@membership.id}.members-row--selected", text: @other_role.title)
    expect(page).to have_css('.members-table', text: /Anna Berg.*Zoe Zorn/m)
    expect(page).to have_no_button('Rolle übernehmen')
    expect(@membership.reload.role_id).to eq(@other_role.id)
  end

  it 'guards a pending role on tab and person changes, without transferring it to a new selection' do
    visit organisation_memberships_path(@organisation, membership_id: @membership.id)
    wait_for_stimulus('#members_workspace', 'membership-workspace')
    select 'Projektleitung', from: 'Rolle'
    dismiss_confirm(/Anna Berg/) { within('.members-panel') { click_link 'Aktivitäten' } }
    expect(page).to have_css('.members-panel', text: 'Anna Berg')
    expect(page).to have_select('Rolle', selected: @other_role.title)
    expect(page).to have_button('Rolle übernehmen')
    expect(page).to have_current_path(/membership_id=#{@membership.id}/)
    dismiss_confirm(/Rollenwechsel für Anna Berg/) { click_button 'Zugang sperren …' }
    expect(page).to have_select('Rolle', selected: @other_role.title)
    expect(@membership.reload).to be_active

    accept_confirm(/Anna Berg/) { find('.members-row', text: 'Ben Klein').click }
    expect(page).to have_css('.members-panel', text: 'Ben Klein')
    expect(page).to have_select('Rolle', selected: @role.title)
    expect(page).to have_no_button('Rolle übernehmen')
    expect(@membership.reload.role_id).to eq(@role.id)
  end

  it 'can cancel Back from a direct detail link and try again without losing a role draft' do
    overview = organisation_access_matrix_index_path(@organisation)
    detail = organisation_memberships_path(@organisation, membership_id: @membership.id)
    visit overview
    page.execute_script('Turbo.visit(arguments[0])', detail)
    expect(page).to have_css('.members-panel', text: 'Anna Berg')
    wait_for_stimulus('#members_workspace', 'membership-workspace')
    select 'Projektleitung', from: 'Rolle'
    dismiss_confirm(/Anna Berg/) { page.execute_script('history.back()') }
    expect(page).to have_current_path(detail)
    expect(page).to have_select('Rolle', selected: @other_role.title)
    expect_workspace_idle
    accept_confirm(/Anna Berg/) { page.execute_script('history.back()') }
    expect(page).to have_current_path(overview)
    expect(page).to have_no_css('.members-panel')
    expect(@membership.reload.role_id).to eq(@role.id)
  end

  it 'restores the selected member when returning from the access overview' do
    visit organisation_memberships_path(@organisation)
    wait_for_stimulus('#members_workspace', 'membership-workspace')
    find("#membership_#{@membership.id} [data-member-link]").click
    expect(page).to have_css('.members-panel', text: 'Anna Berg')
    click_link 'Zugriffsübersicht'
    expect(page).to have_no_css('.members-panel')
    page.go_back
    expect(page).to have_current_path(/membership_id=#{@membership.id}/)
    expect(page).to have_css('.members-panel', text: 'Anna Berg')
  end

  it 'requests a handover separately from blocking and restoring access' do
    visit organisation_memberships_path(@organisation)
    page.execute_script("localStorage.setItem('lb-theme', 'light')")
    page.refresh
    wait_for_stimulus('#members_workspace', 'membership-workspace')
    expect(page).to have_css('.members-row', count: 6)
    capture_memberships('list')
    member = find("#membership_#{@membership.id} [data-member-link]")
    name_x = member.rect.x
    member.click
    expect(page).to have_css('.members-panel', text: 'Anna Berg')
    expect(page).to have_current_path(/membership_id=#{@membership.id}/)
    expect(page).to have_css('.members-row--selected', count: 1)
    expect(find('.members-row--selected > td:first-child').evaluate_script('getComputedStyle(this).borderInlineStartWidth')).to eq('0px')
    expect(find('.members-row--selected [data-member-link]').rect.x).to eq(name_x)
    expect(page.evaluate_script("getComputedStyle(document.querySelector('.members-row--selected')).backgroundColor")).not_to eq(page.evaluate_script("getComputedStyle(document.querySelector('.members-row:not(.members-row--selected)')).backgroundColor"))
    wait_until_still('.members-panel')
    expect_aligned_membership_actions
    capture_memberships('panel')
    dismiss_confirm(/Anna Berg/) { click_button 'Um Übergabe bitten …' }
    expect(page).to have_button('Um Übergabe bitten …')
    accept_confirm(/Anna Berg/) { click_button 'Um Übergabe bitten …' }
    expect(page).to have_css('.members-panel', text: 'Heute um Übergabe gebeten')
    expect(page).to have_no_button('Um Übergabe bitten …')
    expect(@membership.reload).to be_active

    dismiss_confirm(/Anna Berg.*Die gesendete Bitte bestätigt keine Übergabe./) { click_button 'Zugang sperren …' }
    expect(page).to have_css('#membership_access', text: 'aktiv')
    accept_confirm(/Anna Berg/) { click_button 'Zugang sperren …' }
    expect(page).to have_css('#membership-save-status', text: 'Zugang gesperrt.')
    expect(page).to have_css('.members-row--selected', text: 'gesperrt')
    expect(@membership.reload).not_to be_active
    accept_confirm(/Standard-Benutzer/) { click_button 'Zugang freigeben …' }
    expect(page).to have_css('#membership-save-status', text: 'Zugang aktiviert.')
    expect(page).to have_css('.members-row--selected', text: 'aktiv')
    expect(@membership.reload).to be_active
  end

  it 'edits a role on a phone and returns to the same filtered list with focus on the member' do
    page.driver.browser.execute_cdp('Emulation.setDeviceMetricsOverride', width: 390, height: 844, deviceScaleFactor: 1, mobile: true)
    list = organisation_memberships_path(@organisation, q: 'Anna', sort: 'name')
    visit list
    wait_for_stimulus('#members_workspace', 'membership-workspace')
    find("#membership_#{@membership.id} [data-member-link]").click
    expect(page).to have_css('.members-panel', text: 'Anna Berg')
    wait_until_still('.members-panel')
    expect_aligned_membership_actions
    capture_memberships('mobile')
    expect(page.evaluate_script('document.documentElement.scrollWidth <= window.innerWidth')).to be true
    expect(find('.members-panel').evaluate_script('this.getBoundingClientRect().bottom')).to eq(844)
    select 'Projektleitung', from: 'Rolle'
    click_button 'Rolle übernehmen'
    expect(page).to have_css('#membership-save-status[role="status"]', text: 'Rolle gespeichert.')
    expect(page).to have_select('Rolle', selected: @other_role.title)
    click_link 'Zur Mitgliederliste'
    expect(page).not_to have_css('.members-panel')
    expect(page).to have_current_path(list)
    expect_workspace_idle
    expect(page).to have_css("#membership_#{@membership.id} [data-member-link]:focus")
    expect(@membership.reload.role_id).to eq(@other_role.id)
  end

  it 'keeps blocked access legible at 320px and all actions reachable in landscape' do
    page.driver.browser.execute_cdp('Emulation.setDeviceMetricsOverride', width: 320, height: 568, deviceScaleFactor: 1, mobile: true)
    visit organisation_memberships_path(@organisation)
    wait_for_stimulus('#members_workspace', 'membership-workspace')
    expect(page).to have_css('.members-row .members-access-compact', text: 'gesperrt')
    expect(page).to have_no_css('.members-col-since, .members-col-access')
    expect(page.evaluate_script('document.documentElement.scrollWidth <= innerWidth')).to be(true)
    find("#membership_#{@membership.id} [data-member-link]").click
    expect(page).to have_css('.members-panel', text: 'Anna Berg')
    wait_until_still('.members-panel')
    expect_aligned_membership_actions
    page.driver.browser.execute_cdp('Emulation.setDeviceMetricsOverride', width: 568, height: 320, deviceScaleFactor: 1, mobile: true)
    dismiss_confirm(/Anna Berg/) { click_button 'Aus Organisation entfernen …' }
    click_link 'Zur Mitgliederliste'
    expect(page).to have_no_css('.members-panel')
  end

  it 'shows a pending save, then restores the last confirmed value when the connection fails' do
    visit organisation_memberships_path(@organisation, membership_id: @membership.id)
    wait_for_stimulus('#members_workspace', 'membership-workspace')
    page.execute_script(<<~JS, organisation_membership_path(@organisation, @membership))
      const path = arguments[0]
      const originalFetch = window.fetch.bind(window)
      window.fetch = (...args) => {
        if (new URL(args[0], location.href).pathname !== path) return originalFetch(...args)
        window.fetch = originalFetch
        return new Promise((resolve, reject) => { window.failSave = () => reject(new TypeError("Offline")) })
      }
    JS
    select 'Projektleitung', from: 'Rolle'
    click_button 'Rolle übernehmen'
    expect(page).to have_css('#membership-save-status', text: 'Wird gespeichert …')
    expect(page).to have_css('.members-panel select:disabled', count: 1)
    expect(page).to have_css('.members-row--selected', text: @role.title)
    page.execute_script('window.failSave()')
    expect(page).to have_css('#membership-save-status[role="alert"]', text: 'Speichern nicht bestätigt.')
    within('.members-panel') do
      expect(page).to have_select('Rolle', selected: @role.title, disabled: false)
      select 'Projektleitung', from: 'Rolle'
      dismiss_confirm(/Anna Berg/) { click_link 'Aktivitäten' }
      click_button 'Rolle übernehmen'
    end
    expect(page).to have_css('#membership-save-status', text: 'Rolle gespeichert.')
    expect(@membership.reload.role_id).to eq(@other_role.id)
  end

  it 'draws no keyboard ring on the close button after a mouse click, but keeps one for the keyboard' do
    visit organisation_memberships_path(@organisation)
    wait_for_stimulus('#members_workspace', 'membership-workspace')
    close = '.members-panel a[aria-label="Mitgliedschaft schließen"]'
    outline_of_focus = 'getComputedStyle(document.activeElement).outlineStyle'

    # A click on the row, beside the name: the row opens the panel through the link.
    find("#membership_#{@membership.id} .members-col-since").click
    expect(page).to have_css('.members-panel', text: 'Anna Berg')
    expect(page).to have_css('.members-panel:focus, .members-panel :focus')
    expect(page.evaluate_script("getComputedStyle(document.querySelector('#{close}')).outlineStyle")).to eq('none')
    expect(page.evaluate_script(outline_of_focus)).to eq('none')
    page.driver.browser.action.send_keys(:escape).perform
    expect(page).not_to have_css('.members-panel')

    find("#membership_#{@membership.id} [data-member-link]").send_keys(:enter)
    expect(page).to have_css('.members-panel', text: 'Anna Berg')
    expect(page).to have_css("#{close}:focus")
    expect(page.evaluate_script(outline_of_focus)).to eq('solid')
  end

  it 'keeps initials when an avatar fails' do
    @member.avatar.attach(io: Rails.root.join('spec/fixtures/files/test_avatar.png').open, filename: 'avatar.png', content_type: 'image/png')
    visit organisation_memberships_path(@organisation)
    row = "#membership_#{@membership.id}"
    expect(page).to have_css("#{row} .neo-user-avatar img")
    page.execute_script("document.querySelector(arguments[0]).dispatchEvent(new Event('error'))", "#{row} img")
    expect(page).to have_css("#{row} [data-avatar-fallback-target='initials']", text: 'AB')
    expect(page).not_to have_css("#{row} img")
  end

  it 'edits a pending invitation in its own detail without membership or activity tabs' do
    visit organisation_memberships_path(@organisation)
    wait_for_stimulus('#members_workspace', 'membership-workspace')
    within('#pending-invitations') do
      expect(page).to have_no_css('select, form, details', visible: :all)
      click_link @invitation.email
    end
    wait_until_still('.members-invitation-panel')
    expect(find('.members-invitation-row.members-row--selected').evaluate_script('getComputedStyle(this).borderInlineStartWidth')).to eq('0px')
    within('.members-invitation-panel') do
      expect(page).to have_no_link('Aktivitäten')
      expect(page).to have_no_link('Mitgliedschaft')
      select 'Projektleitung', from: 'Rolle'
      select 'English', from: 'Sprache'
      capture_memberships('invitation')
    end
    dismiss_confirm(/einladung@example.com/) { find("#membership_#{@membership.id} [data-member-link]").click }
    expect(page).to have_select('Sprache', selected: 'English')
    expect(@invitation.reload.role_id).to be_nil
    within('.members-invitation-panel') { click_button 'Speichern' }
    expect(page).to have_css('#pending-invitations', text: @other_role.title)
    expect(page).to have_css('.members-invitation-panel', text: @invitation.email)
    expect(@invitation.reload).to have_attributes(role_id: @other_role.id, locale: 'en')
    expect(ActiveJob::Base.queue_adapter.enqueued_jobs).to be_empty
  end

  it 'copies an invitation on demand and confirms resending and withdrawing separately' do
    visit organisation_memberships_path(@organisation)
    wait_for_stimulus('#members_workspace', 'membership-workspace')
    # Capture the browser clipboard write without requiring OS clipboard permission.
    page.execute_script(<<~JS)
      window.invitationClipboard = null;
      Object.defineProperty(navigator, 'clipboard', { configurable: true, value: {
        write: async (items) => { window.invitationClipboard = await (await items[0].getType('text/plain')).text(); }
      }});
    JS
    within('#pending-invitations') { click_link @invitation.email }
    wait_until_still('.members-invitation-panel')
    within('.members-invitation-panel') do
      click_button 'Link kopieren'
      expect(page).to have_button('kopiert')
      expect(page.evaluate_script('window.invitationClipboard')).to include(@invitation.token)
      expect(page).not_to have_text(@invitation.token)
      dismiss_confirm { click_button 'Erneut senden' }
      expect(ActiveJob::Base.queue_adapter.enqueued_jobs).to be_empty
      accept_confirm { click_button 'Erneut senden' }
    end
    expect(page).to have_css('[role="status"]', text: 'Einladung')
    # Ask for the delivery job instead of naming the Rails class: since 19.09.2026
    # the mails run through MailDeliveryJob (keeps tokens out of the log),
    # and a comparison against ActionMailer::MailDeliveryJob then counted zero.
    expect(ActiveJob::Base.queue_adapter.enqueued_jobs.count { |job| job[:job] == ActionMailer::Base.delivery_job }).to eq(1)
    within('.members-invitation-panel') do
      accept_confirm { click_button 'Einladung zurückziehen …' }
    end
    expect(page).not_to have_css('#pending-invitations')
  end

  # The count above the list ("12 offene Einladungen") leads to the invitations below it.
  # Until 2026-12-07 it was a bare #anchor inside the workspace frame: Turbo took the click
  # as a load of that frame and the page stayed where it was. On a phone the heading of the
  # list must land below the fixed head, not under it (lib/jump_to.js).
  it 'jumps to the pending invitations from the count above the list, below the head of a phone' do
    ActsAsTenant.with_tenant(@organisation) do
      11.times do |index|
        create(:invitation, organisation: @organisation, inviter: @admin, email: "weitere#{index}@example.com",
                            sent_at: Time.current)
      end
    end
    # Is the heading of the list on screen and the topmost thing at its own place?
    heading_shown = <<~JS
      (() => {
        const box = document.getElementById('invitations-heading').getBoundingClientRect()
        const hit = document.elementFromPoint(box.left + 4, box.top + box.height / 2)
        return box.top >= 0 && box.bottom <= window.innerHeight && Boolean(hit && hit.closest('#pending-invitations'))
      })()
    JS

    [[1440, 520], [390, 600]].each do |width, height|
      page.current_window.resize_to(width, height)
      visit organisation_memberships_path(@organisation)
      expect(page).to have_css('.members-row', count: 6)
      expect(page.evaluate_script(heading_shown)).to be(false)

      click_link '12 offene Einladungen'

      # The jump scrolls smoothly: measure once the list has come to rest.
      wait_until_still('#pending-invitations')
      expect(page.evaluate_script(heading_shown)).to be(true), "the heading is hidden at #{width} px"
      expect(page).to have_css('#pending-invitations:focus')
      expect(page).to have_current_path(organisation_memberships_path(@organisation))
    end
  end

  it 'removes a membership from the lane and keeps reload on the member list' do
    visit organisation_memberships_path(@organisation, membership_id: @membership.id)
    wait_for_stimulus('#members_workspace', 'membership-workspace')
    expect(page).to have_css('#members_count', text: '6', exact_text: true)
    within('.members-panel') do
      dismiss_confirm(/Anna Berg.*UX Demo Agentur/) { click_button 'Aus Organisation entfernen …' }
      expect(page).to have_css('#membership_access', text: 'aktiv')
      accept_confirm(/Aufgaben bleiben zugewiesen/) { click_button 'Aus Organisation entfernen …' }
    end
    expect(page).not_to have_css("#membership_#{@membership.id}")
    expect(page).to have_css('.members-row [data-member-link]:focus')
    expect(page).to have_current_path(organisation_memberships_path(@organisation))
    expect(page).to have_css('#members_count', text: '5', exact_text: true)
    page.refresh
    expect(page).to have_css('.members-row', count: 5)
    expect(page).not_to have_css('.members-panel')
  end

  def expect_aligned_membership_actions
    role = find('.members-panel select').rect
    expect(find('#membership_access_toggle').rect.x).to eq(role.x)
    handover = find('button#membership_handover').rect
    expect(handover.x).to eq(role.x)
    expect(handover.x + handover.width).to be <= role.x + role.width
  end

  def expect_workspace_idle
    expect(page).to have_no_css('html[aria-busy="true"], html[data-turbo-visit-direction], .turbo-progress-bar', visible: :all)
  end

  def open_activities
    find("#membership_#{@membership.id} [data-member-link]").click
    wait_until_still('.members-panel')
    within('.members-panel') { click_link 'Aktivitäten' }
    expect(page).to have_css('.members-activity', text: @member.full_name)
  end

  def expect_full_height_lane
    wait_until_still('.members-lane')
    # Both views span the title and table, even when the log is empty.
    offsets = page.evaluate_script(<<~JS)
      (() => {
        const box = selector => document.querySelector(selector).getBoundingClientRect()
        const lane = box('.members-lane')
        return {
          top: lane.top - box('main').top, bottom: innerHeight - lane.bottom,
          tabs: box('.members-lane__tabs').bottom - box('.members-page .page-tabs').bottom,
          header: lane.left - box('.page-header').right, table: lane.left - box('.members-table').right,
          right: box('main').right - lane.right
        }
      })()
    JS
    expect(offsets).to eq('top' => 0, 'bottom' => 24, 'tabs' => 0, 'header' => 24, 'table' => 24, 'right' => 24)
  end

  def capture_memberships(view)
    # Review artifacts for this UI change, including the responsive lane.
    page.save_screenshot(Rails.root.join("tmp/memberships-#{view}.png")) # rubocop:disable Lint/Debugger
  end
end
