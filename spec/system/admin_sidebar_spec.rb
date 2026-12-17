# frozen_string_literal: true

require 'rails_helper'

# The menu of the admin area in a browser: one element, a sidebar beside the page from
# 1024 px on and a drawer below that (components/admin_shell.css).
RSpec.describe 'Admin sidebar', type: :system do
  let(:operator) { create(:beuser) }
  let(:menu_button) { I18n.t('views.admin.navigation.open_main_menu') }

  before do
    driven_by :selenium_chrome_headless_full
    visit admin_log_in_path
    fill_in 'email', with: operator.email
    fill_in 'password', with: operator.password
    click_on I18n.t('views.admin.sessions.new.submit')
    expect(page).to have_current_path(admin_dashboard_path)
  end

  def box(selector)
    page.evaluate_script("document.querySelector(#{selector.to_json}).getBoundingClientRect().toJSON()")
  end

  it 'stands beside the page, over its whole height' do
    expect(page).to have_no_button(menu_button)
    expect(box('#admin-navigation')).to include('left' => 0, 'top' => 0, 'width' => 224, 'bottom' => page.evaluate_script('innerHeight'))
    expect(box('main')).to include('left' => 224, 'top' => 0)

    click_on I18n.t('views.admin.navigation.users')
    expect(page).to have_current_path(admin_users_path)
    expect(page).to have_css('#admin-navigation a[aria-current="page"]', text: I18n.t('views.admin.navigation.users'))

    # The account menu opens upwards; a click beside it closes it.
    find('.admin-account summary').click
    expect(page).to have_link(I18n.t('views.admin.navigation.change_password'))
    expect(box('.admin-account__menu')['bottom']).to be < box('.admin-account summary')['top']
    find('main h1').click
    expect(page).to have_no_link(I18n.t('views.admin.navigation.change_password'))
  end

  context 'on a phone' do
    before do
      page.driver.browser.execute_cdp('Emulation.setDeviceMetricsOverride', width: 390, height: 844, deviceScaleFactor: 1, mobile: true)
      visit admin_dashboard_path
    end

    after { page.driver.browser.execute_cdp('Emulation.clearDeviceMetricsOverride') }

    it 'is closed until its button opens it, and closes by the cross, Escape and a tap beside it' do
      expect(page).to have_no_css('#admin-navigation')
      expect(box('main')['left']).to eq(0)

      {
        'the cross' => -> { click_on I18n.t('views.admin.navigation.close_main_menu') },
        'Escape' => -> { page.send_keys(:escape) },
        'a tap beside it' => -> { page.driver.browser.action.move_to_location(370, 500).click.perform }
      }.each_value do |close|
        click_on menu_button
        expect(page).to have_css('#admin-navigation:popover-open')
        close.call
        expect(page).to have_no_css('#admin-navigation')
      end
      expect(page).to have_current_path(admin_dashboard_path)
    end

    it 'leads to a page and is closed there' do
      click_on menu_button
      click_on I18n.t('views.admin.navigation.system_settings')

      expect(page).to have_current_path(admin_system_settings_path)
      expect(page).to have_no_css('#admin-navigation')
      expect(page).to have_button(menu_button)
    end

    # The pages had no viewport of their own until the menu came: a phone drew them at
    # 980 px and shrank them.
    it 'keeps every page it leads to inside the width of the phone' do
      organisation = create(:organisation)
      user = create(:user, email: 'a.rather.long.address@example.com')
      paths = page.all('#admin-navigation nav a', visible: :all).map { |link| URI(link['href']).path } - ['/admin/jobs']
      paths += [admin_organisation_path(organisation), admin_user_path(user), new_admin_user_path, admin_user_user_activities_path(user)]

      wide = paths.select do |path|
        visit path
        expect(page).to have_css('main')
        page.evaluate_script('document.documentElement.scrollWidth') > 390
      end
      expect(wide).to be_empty
    end
  end
end
