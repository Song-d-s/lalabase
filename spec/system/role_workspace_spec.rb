# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Organisation role workspace', type: :system do
  let(:list) { organisation_roles_path(@organisation) }
  let(:matrix) { organisation_roles_path(@organisation, view: 'matrix') }
  let(:tickets) { 'input[type="checkbox"][name="permissions[tickets][delete_tickets]"]' }
  let(:projects) { 'input[type="checkbox"][name="permissions[projects][delete_projects]"]' }

  before do
    driven_by :selenium_chrome_headless_full
    page.driver.browser.execute_cdp('Emulation.clearDeviceMetricsOverride')
    @organisation = create(:organisation, name: 'Beispielagentur')
    admin = create(:user, first_name: 'Anna', last_name: 'Berg')
    ActsAsTenant.with_tenant(@organisation) do
      create(:membership, organisation: @organisation, user: admin, role: create(:admin_role, organisation: @organisation))
      @role = create(:role, organisation: @organisation, title: 'Projektleitung')
      @other = create(:role, organisation: @organisation, title: 'Beobachter')
      @ticket_right = @role.permissions.create!(category: 'tickets', action: 'delete_tickets', allowed: true)
      @project_right = @role.permissions.create!(category: 'projects', action: 'delete_projects', allowed: true)
    end
    login_as(admin, scope: :user)
  end

  it 'opens beside the list and returns focus to the selected role on Escape and Back' do
    visit_workspace
    table = MotionHelpers.box(find('#list-view table'))
    open_role(@role)
    expect(find('.role-panel').rect.x).to be >= find('#list-view table').evaluate_script('this.getBoundingClientRect().right')
    page.driver.browser.action.send_keys(:escape).perform
    expect_list_focus(@role)
    expect(MotionHelpers.box(find('#list-view table'))).to eq(table)

    open_role(@other)
    page.go_back
    expect_list_focus(@other)
  end

  it 'revokes ticket and project rights through the visible checkboxes and keeps them off after reload' do
    visit_workspace
    open_role(@role)
    # The old project tab rendered a second checked input with the same name.
    expect(page).to have_css(projects, count: 1, visible: :all)
    { tickets => 'Tickets löschen', projects => 'Projekte löschen' }.each do |selector, label|
      fill_in 'permission-search', with: label
      box = find(selector)
      expect(box.native.accessible_name).to include(label)
      expect(box).to be_checked
      box.click
      expect(box).not_to be_checked
    end
    save_role
    expect(page).to have_current_path(list)
    page.refresh
    wait_for_stimulus('#roles_workspace', 'role-workspace')
    open_role(@role)
    expect(find(tickets, visible: :all)).not_to be_checked
    expect(find(projects, visible: :all)).not_to be_checked
    expect(@ticket_right.reload.allowed).to be(false)
    expect(@project_right.reload.allowed).to be(false)
  end

  it 'keeps the name, description and rights when the name is taken and saves the corrected draft' do
    visit_workspace
    open_role(@role)
    fill_in 'permission-search', with: 'Tickets löschen'
    find(tickets).click
    click_button 'Rollendetails'
    fill_in 'role_title', with: @other.title
    fill_in 'role_description', with: 'Betreut laufende Projekte'
    within('.role-panel') { click_button 'Speichern' }
    expect(page).to have_css('.role-panel [role="alert"]')
    expect(page).to have_field('role_title', with: @other.title)
    expect(page).to have_field('role_description', with: 'Betreut laufende Projekte')
    expect(find(tickets, visible: :all)).not_to be_checked
    expect(@ticket_right.reload.allowed).to be(true)

    fill_in 'role_title', with: 'Beratung'
    save_role
    expect(page).to have_css(row(@role), text: 'Beratung')
    expect(@ticket_right.reload.allowed).to be(false)
    expect(@project_right.reload.allowed).to be(true)
  end

  it 'preserves one draft when switching from list to comparison and back, then persists both edits' do
    visit_workspace
    open_role(@role)
    fill_in 'permission-search', with: 'Tickets löschen'
    find(tickets).click
    click_button 'Rollendetails'
    fill_in 'role_title', with: 'Projektteam'

    within('.role-views') { find_link(href: edit_organisation_role_path(@organisation, @role, view: 'matrix')).click }
    expect(find("#matrix-view td.editing #{tickets}")).not_to be_checked
    find("#matrix-view td.editing #{projects}").click
    within('.role-views') { find_link(href: edit_organisation_role_path(@organisation, @role)).click }
    expect(page).to have_css('#list-view')
    wait_until_still('.role-panel')
    expect(find(tickets, visible: :all)).not_to be_checked
    expect(find(projects, visible: :all)).not_to be_checked
    click_button 'Rollendetails'
    expect(page).to have_field('role_title', with: 'Projektteam')
    save_role
    expect(page).to have_current_path(list)
    page.refresh
    expect(page).to have_css(row(@role), text: 'Projektteam')
    expect(@ticket_right.reload.allowed).to be(false)
    expect(@project_right.reload.allowed).to be(false)
  end

  it 'edits only one comparison column and returns to the comparison after saving' do
    visit_workspace(matrix)
    find("#matrix-view #{row(@role)} a").click
    checkbox = "#matrix-view td.editing #{tickets}"
    expect(find(checkbox)).to be_checked
    expect(find(checkbox).native.accessible_name).to include('Tickets löschen', @role.title)
    expect(page).to have_css(tickets, count: 1, visible: :all)
    find(checkbox).click
    dismiss_confirm { find("#matrix-view #{row(@other)} a").click }
    expect(find(checkbox)).not_to be_checked
    expect(@ticket_right.reload.allowed).to be(true)
    save_role
    expect(page).to have_current_path(matrix)
    expect(page).to have_css('#matrix-view')
    expect(page).to have_no_css('#matrix-view td.editing')
    expect(@ticket_right.reload.allowed).to be(false)
    expect(@project_right.reload.allowed).to be(true)
  end

  it 'keeps a changed right visible when the draft resolves the difference and the details are open' do
    visit_workspace(matrix)
    find('#matrix-view .more-menu > summary').click
    uncheck 'Account-Admin'
    find('#matrix-view .more-menu > summary').click
    check 'differences'
    find("#matrix-view #{row(@role)} a").click
    field = "#matrix-view td.editing #{tickets}"
    find(field).click
    click_button 'Rollendetails'
    expect(find(field)).not_to be_checked
    uncheck 'differences'
    check 'differences'
    click_button 'Rechte'
    expect(find(field)).not_to be_checked
    save_role
    expect(page).to have_no_css('#matrix-view [data-permission="tickets_delete_tickets"]')
    expect(@ticket_right.reload.allowed).to be(false)
  end

  it 'compares only the chosen roles and combines differences with the permission search' do
    visit_workspace(matrix)
    find('#matrix-view .more-menu > summary').click
    uncheck 'Account-Admin'
    find('#matrix-view .more-menu > summary').click
    check 'differences'
    expect(page).to have_no_css('#matrix-view [data-matrix-head]', text: 'Account-Admin')
    expect(page).to have_css('#matrix-view [data-permission]', count: 2)
    fill_in 'matrix-search', with: 'Tickets löschen'
    expect(page).to have_css('#matrix-view [data-permission]', count: 1)
    expect(page).to have_css('#matrix-view [data-permission]', text: 'Tickets löschen')
    uncheck 'differences'
    fill_in 'matrix-search', with: ''
    expect(page).to have_css('#matrix-view [data-permission]', text: 'Rollen verwalten')
  end

  it 'counts blocked memberships and only deletes an unused role after confirmation by name' do
    ActsAsTenant.with_tenant(@organisation) do
      create(:membership, organisation: @organisation, role: @role, active: false)
    end
    visit_workspace
    expect(page).to have_css(row(@role), text: '1 Mitglied')
    expect(page).to have_css(row(@other), text: '0 Mitglieder')
    open_role(@role)
    click_button 'Rollendetails'
    expect(page).to have_css('#role-details', text: 'Ein zugeordnetes Mitglied ist gesperrt.')
    expect(page).to have_no_button('Rolle löschen', disabled: false)
    click_link 'Rolle schließen'
    expect_list_focus(@role)

    open_role(@other)
    click_button 'Rollendetails'
    dismiss_confirm(/Beobachter/) { click_button 'Rolle löschen' }
    expect(page).to have_field('role_title', with: @other.title)
    accept_confirm(/Beobachter/) { click_button 'Rolle löschen' }
    expect(page).to have_no_css('.role-panel')
    expect(page).to have_no_css(row(@other))
    expect(page).to have_current_path(list)
    page.refresh
    expect(page).to have_css(row(@role))
    expect(page).to have_no_css(row(@other))
  end

  it 'explains why a role with no members but a pending invitation cannot be deleted' do
    ActsAsTenant.with_tenant(@organisation) do
      create(:invitation, organisation: @organisation, role: @other, sent_at: 4.days.ago)
    end
    visit_workspace
    expect(page).to have_css(row(@other), text: /0 Mitglieder.*1 offene Einladung/m)
    open_role(@other)
    click_button 'Rollendetails'
    expect(page).to have_css('#role-details', text: I18n.t('role_workspace.withdraw', count: 1))
    expect(page).to have_no_button('Rolle löschen')
  end

  it 'creates a role with its initial rights and switches the default in one step' do
    ActsAsTenant.with_tenant(@organisation) { @other.update!(is_default: true) }
    visit_workspace
    find_link(href: new_organisation_role_path(@organisation)).click
    wait_until_still('.role-panel')
    fill_in 'role_title', with: 'Redaktion'
    check 'make_default'
    click_button 'Rechte'
    fill_in 'permission-search', with: 'Tickets löschen'
    find(tickets).click
    within('.role-panel') { click_button 'Rolle erstellen' }
    expect(page).to have_css('#list-view', text: 'Redaktion')
    ActsAsTenant.with_tenant(@organisation) do
      created = @organisation.roles.default_roles.sole
      expect(created.title).to eq('Redaktion')
      expect(created.has_permission?('tickets', 'delete_tickets')).to be(true)
    end
  end

  it 'does not restore a right another admin revoked while the description was being edited' do
    visit_workspace
    open_role(@role)
    expect(find(tickets, visible: :all)).to be_checked
    click_button 'Rollendetails'
    fill_in 'role_description', with: 'Neue Aufgabenverteilung'
    ActsAsTenant.with_tenant(@organisation) do
      @ticket_right.update!(allowed: false)
      @role.update!(title: 'Projektkoordination')
    end

    save_role
    expect(page).to have_css(row(@role), text: 'Projektkoordination')
    expect(page).to have_css(row(@role), text: 'Neue Aufgabenverteilung')
    expect(@ticket_right.reload.allowed).to be(false)
    expect(@project_right.reload.allowed).to be(true)
  end

  it 'shows a new role alongside the chosen comparison columns' do
    visit_workspace(matrix)
    find('#matrix-view .more-menu > summary').click
    uncheck 'Account-Admin'
    find('#matrix-view .more-menu > summary').click
    find_link(href: new_organisation_role_path(@organisation, view: 'matrix')).click
    wait_until_still('.role-panel')
    fill_in 'role_title', with: 'Buchhaltung'
    within('.role-panel') { click_button 'Rolle erstellen' }
    expect(page).to have_current_path(matrix)
    expect(page).to have_css('#matrix-view [data-matrix-head]', text: 'Buchhaltung')
    expect(page).to have_css('#matrix-view [data-matrix-head]', text: @role.title)
    expect(page).to have_no_css('#matrix-view [data-matrix-head]', text: 'Account-Admin')
  end

  it 'uses the whole phone screen and guards the draft when going back to the list' do
    page.driver.browser.execute_cdp('Emulation.setDeviceMetricsOverride', width: 390, height: 844, deviceScaleFactor: 1, mobile: true)
    visit_workspace
    open_role(@role)
    expect(MotionHelpers.box(find('.role-panel'))).to eq([0, 0, 390, 844])
    expect(page.evaluate_script('document.documentElement.scrollWidth')).to be <= 390
    fill_in 'permission-search', with: 'Projekte löschen'
    find(projects).click
    dismiss_confirm { click_link 'Zurück zur Liste' }
    expect(find(projects)).not_to be_checked
    accept_confirm { click_link 'Zurück zur Liste' }
    expect_list_focus(@role)
    expect(@project_right.reload.allowed).to be(true)
  ensure
    page.driver.browser.execute_cdp('Emulation.clearDeviceMetricsOverride')
  end

  it 'opens a comparison on a narrow phone and returns from the role to the comparison' do
    page.driver.browser.execute_cdp('Emulation.setDeviceMetricsOverride', width: 320, height: 568, deviceScaleFactor: 1, mobile: true)
    visit_workspace(matrix)
    expect(page.evaluate_script('document.documentElement.scrollWidth')).to be <= 320
    # The last right must be reachable inside the grid, above the fixed phone bar.
    find('.role-grid').execute_script('this.scrollTop = this.scrollHeight')
    last_right = find('.role-grid tbody:last-of-type tr:last-child summary')
    expect(last_right.evaluate_script(<<~JS)).to be(true)
      ((box) => document.elementFromPoint(box.x + 4, box.y + box.height / 2)?.closest('summary') === this)(
        this.getBoundingClientRect()
      )
    JS
    expect(page.evaluate_script('document.documentElement.scrollHeight')).to be <= 568
    find("#matrix-view #{row(@other)} a").click
    wait_until_still('.role-panel')
    expect(page).to have_css('.role-panel', text: @other.title)
    expect(page).to have_field('permission-search')
    expect(page).to have_no_css('#matrix-view td.editing input')
    click_link 'Zurück zum Vergleich'
    expect(page).to have_no_css('.role-panel')
    expect(page).to have_current_path(matrix)
    expect(page).to have_css("#matrix-view #{row(@other)} a:focus")
  ensure
    page.driver.browser.execute_cdp('Emulation.clearDeviceMetricsOverride')
  end

  def row(role)
    %([data-role-id="#{role.id}"])
  end

  def visit_workspace(path = list)
    visit path
    wait_for_stimulus('#roles_workspace', 'role-workspace')
  end

  def open_role(role)
    find("#list-view #{row(role)} a").click
    expect(page).to have_css('.role-panel', text: role.title)
    wait_until_still('.role-panel')
  end

  def save_role
    within('.role-panel') { click_button 'Speichern' }
    expect(page).to have_no_css('.role-panel')
  end

  def expect_list_focus(role)
    expect(page).to have_no_css('.role-panel')
    expect(page).to have_current_path(list)
    expect(page).to have_css("#list-view #{row(role)} a:focus")
  end
end
