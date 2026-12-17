# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Tag management', type: :system do
  let(:organisation) { create(:organisation, name: 'Beispielagentur') }
  let(:admin) { create(:user) }

  before do
    driven_by :selenium_chrome_headless_full
    page.driver.browser.execute_cdp('Emulation.clearDeviceMetricsOverride')
    page.current_window.resize_to(1440, 960)
    ActsAsTenant.with_tenant(organisation) do
      create(:membership, organisation: organisation, user: admin, role: create(:admin_role, organisation: organisation))
      %w[kunde-a kunde-b intern].each { |name| create(:tag, organisation: organisation, name: name) }
    end
    login_as(admin, scope: :user)
  end

  it 'opens from a count, switches rows, returns focus and renames inside the filtered list' do
    visit organisation_tags_path(organisation, sort: 'name', direction: 'desc', items: 10)
    wait_for_stimulus('.tags-page', 'tag-editor')
    find('.tags-page [data-fb-search-open-button]').click
    fill_in 'tags-search', with: 'kunde'
    expect(page).to have_css('[data-tag-list] tbody tr', count: 2)
    expect(page).to have_css('#tags-count', text: '2 von 3 Tags')

    # The name link extends over the numeric cells, so click at the position of the total.
    total = find('tr', text: 'kunde-a').find('td:last-child')
    page.driver.browser.action.move_to(total.native).click.perform
    expect(page).to have_css('#tag_editor #tag-name:focus')
    expect(page).to have_field('tag-name', with: 'kunde-a')
    click_link 'kunde-b'
    expect(page).to have_field('tag-name', with: 'kunde-b')
    expect(page).to have_css('[data-tag-list] a[aria-current]', exact_text: 'kunde-b')
    find('#tag-name').send_keys(:escape)
    expect(page).to have_no_css('.tag-editor')
    expect(page).to have_css('[data-tag-list] a:focus', exact_text: 'kunde-b')

    find_link('kunde-b').send_keys(:enter)
    expect(page).to have_css('#tag_editor #tag-name:focus')
    fill_in 'tag-name', with: 'kunde-c'
    click_button 'Umbenennen'
    expect(page).to have_no_css('.tag-editor')
    expect(page).to have_link('kunde-c')
    expect(page).to have_current_path(organisation_tags_path(organisation, q: 'kunde', sort: 'name', direction: 'desc', items: 10))
    expect(page).to have_field('tags-search', with: 'kunde')
    expect(page).to have_no_link('intern')
  end

  it 'keeps an unsaved name when cancelling a switch and closes from the same row' do
    visit organisation_tags_path(organisation)
    click_link 'kunde-a'
    fill_in 'tag-name', with: 'entwurf'
    dismiss_confirm(/kunde-a/) { click_link 'kunde-b' }
    expect(page).to have_field('tag-name', with: 'entwurf')
    dismiss_confirm(/kunde-a/) { click_link 'Zusammenführen' }
    expect(page).to have_field('tag-name', with: 'entwurf')
    accept_confirm(/kunde-a/) { click_link 'kunde-a' }
    expect(page).to have_no_css('.tag-editor')
    expect(page).to have_css('[data-tag-list] a:focus', exact_text: 'kunde-a')
  end

  it 'restores the search when the user keeps the draft, then clears the selection on a new search' do
    visit organisation_tags_path(organisation, q: 'kunde')
    click_link 'kunde-a'
    fill_in 'tag-name', with: 'entwurf'
    dismiss_confirm(/kunde-a/) { fill_in 'tags-search', with: 'intern' }
    expect(page).to have_field('tags-search', with: 'kunde')
    expect(page).to have_field('tag-name', with: 'entwurf')
    accept_confirm(/kunde-a/) { fill_in 'tags-search', with: 'intern' }
    expect(page).to have_link('intern')
    expect(page).to have_no_css('.tag-editor')
    expect(page).to have_no_link('kunde-a')
  end

  it 'keeps a duplicate name error in the editor and preselects the merge target' do
    visit organisation_tags_path(organisation, q: 'kunde-a')
    click_link 'kunde-a'
    fill_in 'tag-name', with: 'Kunde-B'
    click_button 'Umbenennen'
    expect(page).to have_css('#tag_editor #tag-name-error')
    find('#tag-name-error a').click
    expect(page).to have_select('tag-merge-target', selected: 'kunde-b')
    dismiss_confirm(/kunde-a/) { click_button 'Zusammenführen' }
    expect(page).to have_select('tag-merge-target', selected: 'kunde-b')
    accept_confirm(/kunde-a/) { click_button 'Zusammenführen' }
    expect(page).to have_css('#tags-count', text: '0 von 2 Tags')
    click_link 'Suche leeren'
    expect(page).to have_link('kunde-b')
    expect(page).to have_no_link('kunde-a')
  end

  it 'opens over the narrow list and only deletes after confirmation' do
    page.driver.browser.execute_cdp('Emulation.setDeviceMetricsOverride', width: 320, height: 640, deviceScaleFactor: 1, mobile: true)
    visit organisation_tags_path(organisation)
    expect(page).to have_css('[data-tag-list] th', count: 2)
    expect(page).to have_css('[data-tag-list] .tag-row-arrow', count: 3)
    click_link 'intern'
    expect(page).to have_field('tag-name', with: 'intern')
    expect(page).to have_no_css('[data-tag-list]')
    expect(page.evaluate_script('document.documentElement.scrollWidth')).to eq(320)
    find_button('Löschen').send_keys(:tab)
    expect(page).to have_css('.tag-editor a:focus', text: 'Zurück zur Liste')
    find_link('Zurück zur Liste').send_keys(%i[shift tab])
    expect(page).to have_css('.tag-editor button:focus', text: 'Löschen')
    click_link 'Zusammenführen'
    expect(page).to have_select('tag-merge-target', with_options: %w[kunde-a kunde-b])
    click_link 'Zurück zur Liste'
    expect(page).to have_css('[data-tag-list] a:focus', exact_text: 'intern')
    click_link 'intern'
    dismiss_confirm(/intern/) { click_button 'Löschen' }
    expect(page).to have_field('tag-name', with: 'intern')
    accept_confirm(/intern/) { click_button 'Löschen' }
    expect(page).to have_css('#tags-count', text: '2 Tags')
    expect(page).to have_no_link('intern')
  ensure
    page.driver.browser.execute_cdp('Emulation.clearDeviceMetricsOverride')
  end
end
