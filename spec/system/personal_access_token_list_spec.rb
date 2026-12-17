# frozen_string_literal: true

require 'rails_helper'

# The list of the API tokens gives up columns as it gets narrower
# (components/personal_access_tokens.css), and what leaves a column stands under the name.
# Only a browser knows which of the two copies shows: each fact has to show once, at
# every width, and the page must not scroll sideways. The lane that explains the page takes
# its share of that width while it is open, and only a browser opens and closes it.
RSpec.describe 'Personal access token list', type: :system do
  before { Prosopite.pause }
  after  { Prosopite.resume }

  let(:organisation) { create(:organisation, name: 'Alpha GmbH') }
  let(:user) { create(:user) }
  let!(:token) { create(:personal_access_token, user: user, organisations: [organisation], name: 'Mein Token') }

  before do
    ActsAsTenant.with_tenant(organisation) do
      create(:membership, user: user, organisation: organisation, role: create(:admin_role, organisation: organisation),
                          active: true)
    end
    sign_in user
  end

  def index_text(name, **)
    I18n.t("views.users.personal_access_tokens.index.#{name}", **)
  end

  def open_list(width)
    page.driver.browser.manage.window.resize_to(width, 900)
    visit users_personal_access_tokens_path
    expect(page).to have_css('[data-token-row]', count: 1)
  end

  def explainer_title = index_text('explainer.title')
  def explainer = find('#token-explainer', visible: :all)
  def left_edge(element) = element.evaluate_script('this.getBoundingClientRect().left')

  # The answer to the PATCH reaches nobody: the page moves at once and asks for nothing.
  def wait_for_remembered(state)
    page.document.synchronize(5, errors: [RSpec::Expectations::ExpectationNotMetError]) do
      expect(user.reload.preferences['token_explainer']).to eq(state)
    end
  end

  it 'shows the scope, the end and the last use once each, at every width, beside the explainer and alone' do
    facts = ['Alpha GmbH', I18n.l(token.expires_at.to_date), index_text(:never_used)]
    columns = %w[open closed].index_with do |state|
      user.preference_store.set!('token_explainer', state)
      [1800, 1440, 1100, 500].map do |width|
        open_list(width)
        facts.each { |fact| expect(find('[data-token-row]')).to have_text(fact, count: 1) }
        expect(page.evaluate_script('document.documentElement.scrollWidth - innerWidth')).to be <= 0
        all('[data-token-row] > td').size
      end
    end

    expect(columns).to eq('open' => [6, 5, 3, 3], 'closed' => [6, 6, 5, 3])
  end

  it 'closes the explainer for good and brings it back with the "?"' do
    open_list(1440)
    expect(explainer).to have_text(explainer_title)
    expect(left_edge(explainer)).to be > left_edge(find('[data-token-list]'))

    click_button index_text(:close_explainer)
    expect(page).to have_no_css('#token-explainer', visible: :visible)
    expect(page).to have_css('[data-explainer-lane-target="trigger"][aria-expanded="false"]:focus')
    wait_for_remembered('closed')

    open_list(1440)
    expect(page).to have_no_css('#token-explainer', visible: :visible)
    click_button explainer_title
    expect(page).to have_css('#token-explainer', visible: :visible, text: explainer_title)
    expect(page).to have_css('[data-explainer-lane-target="trigger"][aria-expanded="true"]')
    wait_for_remembered('open')
  end

  it 'opens the explainer above the list where there is no room beside it' do
    open_list(500)

    expect(explainer.rect.y + explainer.rect.height).to be <= find('[data-token-list]').rect.y
    click_button index_text(:close_explainer)
    expect(page).to have_no_css('#token-explainer', visible: :visible)
  end

  it 'opens the rename page from the menu of a row' do
    open_list(1440)
    find("summary[aria-label='#{index_text(:more_actions, name: 'Mein Token')}']").click
    click_link index_text(:edit)

    expect(page).to have_current_path(edit_users_personal_access_token_path(token))
    expect(page).to have_field('personal_access_token[name]', with: 'Mein Token')
  end
end
