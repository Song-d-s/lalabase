# frozen_string_literal: true

require 'rails_helper'

# The four pages of the API tokens (Mein Konto › API-Tokens) in the shapes of the rest
# of the application (2026-11-12). Until then each built a title box of its own under a
# top gap of its own, the tokens and the form's sections were cards with hard shadows,
# and the submit buttons were built by hand. What the pages DO is held by
# personal_access_tokens_spec.rb; this file holds how they are put together, where a
# guard cannot see it: one head for the area, the crumb line on the pages below the
# list, flat rows, one main action per page. Since 2026-12-17 the list is the table of the
# other lists: heads that name the dates, the rarer actions behind "···".
RSpec.describe 'API token pages', type: :request do
  let(:organisation) { create(:organisation) }
  let(:user) { create(:user) }
  let(:role) { create(:role, organisation: organisation) }
  let(:area) { I18n.t('navigation.settings_api_tokens') }

  before do
    ActsAsTenant.with_tenant(organisation) do
      create(:membership, user: user, organisation: organisation, role: role, active: true)
    end
    sign_in user
    ActsAsTenant.current_tenant = organisation
  end

  def doc
    Nokogiri::HTML(response.body)
  end

  def key(name)
    I18n.t("views.users.personal_access_tokens.#{name}")
  end

  # The title names the area on every page of it; a page below the list names itself in
  # the crumb line, with the way back to the list (organisations/shared/_section_crumb).
  def expect_area_head(page: nil)
    expect(response).to have_http_status(:ok)
    expect(doc.css('main h1').map { |h1| h1.text.squish }).to eq([area])
    crumb = doc.at_css('main [data-section-crumb]')
    return expect(crumb).to(be_nil) if page.nil?

    expect(crumb.at_css('a')['href']).to eq(users_personal_access_tokens_path)
    expect(crumb.at_css('a').text.squish).to end_with(area)
    expect(crumb.at_css('[aria-current="page"]').text.squish).to eq(page)
  end

  # No hard shadow written into the page: a hard shadow says "press me", and neither a
  # row nor a section of a form is pressed. The main action carries its token instead.
  def expect_flat(node = doc.at_css('main'))
    expect(node.to_html).not_to include('shadow-[')
  end

  # The rows of the list, by the name of the token.
  def rows
    doc.css('main [data-token-list] [data-token-row]').index_by { |tr| tr.at_css('[data-token-name]').text.squish }
  end

  def row(name) = rows.fetch(name)

  def expiry(name) = row(name).at_css('[data-token-expiry]')

  def main_actions
    doc.css('main a, main button').select { |control| control['class'].to_s.include?('shadow-press') }
  end

  describe 'the list' do
    let!(:active) { create(:personal_access_token, user: user, organisations: [organisation], name: 'Aktiver Token') }
    let!(:expired) { create(:personal_access_token, :expired, user: user, organisations: [organisation], name: 'Alter Token') }
    let!(:revoked) { create(:personal_access_token, :revoked, user: user, organisations: [organisation], name: 'Widerrufener Token') }

    before { get users_personal_access_tokens_path }

    it 'has the area head, with the new token as its one main action' do
      expect_area_head
      expect(main_actions.map { |action| action['href'] }).to eq([new_users_personal_access_token_path])
      expect(doc.at_css('main').text).to include(key('index.subtitle'))
    end

    # Three tokens on purpose: the scope line read the organisations once per token
    # until 2026-11-12, which a list of one cannot show (Prosopite fails this example).
    it 'shows the tokens as flat rows of one list, each with its state' do
      expect_flat(doc.at_css('main [data-token-list]'))
      expect(rows.transform_values { |tr| tr.at_css('[data-token-state]')['data-token-state'] })
        .to eq('Aktiver Token' => 'active', 'Alter Token' => 'expired', 'Widerrufener Token' => 'revoked')
    end

    it 'is a table whose heads name every column, the dates too' do
      heads = doc.css('main table.list-table[data-token-list] > thead th.column-head')

      expect(heads.map { |head| head.text.squish })
        .to eq([*%w[name scope status expires last_used].map { |column| key("index.col_#{column}") }, I18n.t('views.common.actions')])
      expect(rows.values.map { |tr| tr.css('> td').size }.uniq).to eq([heads.size])
      expect(doc.at_css('main .list-ruling')).to be_present
    end

    it 'says when a token was made, when it ends and when it was last used' do
      active.update_columns(last_used_at: 3.days.ago)
      get users_personal_access_tokens_path

      ago = I18n.t('views.common.relative_time_ago', time: ActionController::Base.helpers.time_ago_in_words(3.days.ago))
      expect(row('Aktiver Token').at_css('td').text.squish)
        .to include(I18n.t('views.users.personal_access_tokens.index.created_on', date: I18n.l(active.created_at.to_date)))
      expect(expiry('Aktiver Token').text.squish).to eq(I18n.l(active.expires_at.to_date))
      expect(row('Aktiver Token').at_css('td.token-list__used').text.squish).to eq(ago)
      expect(row('Alter Token').at_css('td.token-list__used').text.squish).to eq(key('index.never_used'))
    end

    it 'offers rename and revoke only for a token that still works' do
      links = doc.css('main [data-token-list] a').map { |link| link['href'] }

      expect(links).to contain_exactly(edit_users_personal_access_token_path(active),
                                       users_personal_access_token_path(active))
    end

    # Revoking cannot be undone: it asks first, and it is the last, red row of the menu.
    it 'keeps both behind "···", named by the token, and asks before it revokes' do
      menu = row('Aktiver Token').at_css('details.more-menu')
      revoke = menu.css('.more-menu__items a').last

      expect(menu.at_css('summary')['aria-label'])
        .to eq(I18n.t('views.users.personal_access_tokens.index.more_actions', name: 'Aktiver Token'))
      expect(menu.css('.more-menu__items a').map { |link| link.text.squish }).to eq([key('index.edit'), key('index.revoke')])
      expect(revoke['class']).to eq('more-menu__danger')
      expect(revoke.to_h).to include('data-turbo-method' => 'delete', 'data-turbo-confirm' => key('index.revoke_confirm'))
      expect(doc.css('main [data-token-list] details.more-menu').size).to eq(1)
    end
  end

  it 'says so, in a quiet frame, when there is no token yet' do
    get users_personal_access_tokens_path

    expect(doc.at_css('main [data-token-list]')).to be_nil
    expect(doc.at_css('main').text).to include(key('index.empty'), key('index.empty_hint'))
    expect_flat
  end

  # The lane that explains the page is drawn as the person left it; opening and closing it
  # is the browser's half (spec/system/personal_access_token_list_spec.rb).
  describe 'the explainer' do
    def drawn_open
      get users_personal_access_tokens_path
      trigger = doc.at_css('main [data-explainer-lane-target="trigger"]')
      expect(trigger['aria-controls']).to eq(doc.at_css('main .token-page__explainer')['id'])
      [doc.at_css('main [data-controller="explainer-lane"]')['data-explainer-lane-open-value'], trigger['aria-expanded']]
    end

    it 'is open until the person closes it, with tokens and without' do
      expect(drawn_open).to eq(%w[true true])
      create(:personal_access_token, user: user, organisations: [organisation])
      expect(drawn_open).to eq(%w[true true])
    end

    it 'stays as the person left it, for that person alone' do
      patch user_preferences_path, params: { preferences: { token_explainer: 'closed' } }, as: :json
      expect(response.parsed_body).to include('success' => true)
      expect(drawn_open).to eq(%w[false false])

      patch user_preferences_path, params: { preferences: { token_explainer: 'open' } }, as: :json
      expect(drawn_open).to eq(%w[true true])
      expect(create(:user).preference_store).to be_token_explainer_open
    end

    it 'keeps no state it does not know' do
      patch user_preferences_path, params: { preferences: { token_explainer: 'gone' } }, as: :json

      expect(user.reload.preferences).not_to have_key('token_explainer')
    end
  end

  describe 'the form for a new token' do
    before { get new_users_personal_access_token_path }

    it 'keeps the area head and names itself in the crumb line' do
      expect_area_head(page: key('new.title'))
    end

    it 'is flat, with the submit as its one main action' do
      expect_flat
      expect(main_actions.map { |action| action.text.squish }).to eq([key('new.submit')])
      expect(main_actions.first['type']).to eq('submit')
    end

    # The boxes and the round buttons of the form are the ink tick of the application
    # (NeoCheckboxComponent), not the browser's grey ones it had until 2026-12-17.
    it 'ticks with the ink box and chooses with its round sibling' do
      boxes = doc.css('main form input[type="checkbox"]')
      radios = doc.css('main form input[type="radio"]')

      expect(boxes.size).to be >= 2
      expect(radios.size).to be >= 4
      boxes.each { |box| expect(box['class'].split).to include(*NeoCheckboxComponent::TICK_CLASSES.split), box['name'] }
      radios.each { |radio| expect(radio['class'].split).to match_array(NeoCheckboxComponent::RADIO_CLASSES.split), radio['name'] }
    end
  end

  describe 'the rename form' do
    let(:token) { create(:personal_access_token, user: user, organisations: [organisation], name: 'Mein Token') }

    before { get edit_users_personal_access_token_path(token) }

    it 'keeps the area head and names itself in the crumb line' do
      expect_area_head(page: key('edit.title'))
    end

    it 'is flat, with the submit as its one main action, and says what a rename cannot change' do
      expect_flat
      expect(main_actions.map { |action| action.text.squish }).to eq([key('edit.submit')])
      expect(doc.at_css('main dl').text).to include(organisation.name, I18n.l(token.expires_at.to_date))
    end

    # The box shows the token as it is, and an unticked box still says "0": without it,
    # a token could not be made writable again from this form.
    [true, false].each do |read_only|
      it "shows a #{read_only ? 'read-only' : 'writing'} token as it is, and sends 0 for an unticked box" do
        token.update!(read_only: read_only)
        get edit_users_personal_access_token_path(token)

        field = 'personal_access_token[read_only]'
        expect(doc.at_css(%(main form input[type="checkbox"][name="#{field}"])).key?('checked')).to be(read_only)
        expect(doc.at_css(%(main form input[type="hidden"][name="#{field}"]))['value']).to eq('0')
      end
    end
  end

  describe 'the page of a token just created' do
    before do
      post users_personal_access_tokens_path, params: {
        current_password: user.password,
        personal_access_token: { name: 'Neuer Token', expires_preset: '30', organisation_ids: [organisation.id],
                                 project_mode: { organisation.id => 'all' } }
      }
    end

    it 'keeps the area head and names itself in the crumb line' do
      expect_area_head(page: key('created.title'))
    end

    it 'shows the token once, in a field, with the copy as its one main action' do
      token = PersonalAccessToken.order(:created_at).last
      field = doc.at_css('main input[readonly][data-clipboard-target="source"]')

      expect(field['value']).to start_with(token.token_prefix)
      expect_flat
      expect(main_actions.map { |action| action.text.squish }).to eq([key('created.copy')])
      expect(main_actions.first['data-action']).to eq('click->clipboard#copy')
      expect(doc.at_css('main [role="alert"]').text).to include(key('created.warning_title'))
    end
  end

  # A device signed in through an app (kind app_session) stands in the same list. It is
  # marked, it is revoked here, and it is never renamed or switched to read-only. The
  # personal token beside it is the control of every refusal.
  describe 'a device token' do
    let!(:personal) { create(:personal_access_token, user: user, organisations: [organisation], name: 'Mein Token') }
    let!(:device) { create(:personal_access_token, :app_session, user: user, name: 'iPhone') }

    def ends_at(token)
      I18n.t('views.users.personal_access_tokens.index.ends_at', date: I18n.l(token.ends_at.to_date))
    end

    it 'is marked as an app in the list, a personal token is not' do
      get users_personal_access_tokens_path

      expect(row('iPhone').at_css('[data-token-kind="app_session"]').text.squish).to eq(key('index.kind_app_session'))
      expect(row('Mein Token').at_css('[data-token-kind]')).to be_nil
      expect_flat(doc.at_css('main [data-token-list]'))
    end

    it 'says that it expires after its last use and when it ends, with the days of the model' do
      get users_personal_access_tokens_path

      days = PersonalAccessToken::MAX_LIFETIME.in_days.to_i
      rule = I18n.t('views.users.personal_access_tokens.index.expires_after_last_use', days: days)
      expect(expiry('iPhone')['data-token-expiry']).to eq('sliding')
      expect(expiry('iPhone').text.squish).to eq("#{rule}, #{ends_at(device)}")
      expect(expiry('Mein Token')['data-token-expiry']).to eq('fixed')
      expect(expiry('Mein Token').text.squish).to eq(I18n.l(personal.expires_at.to_date))
      expect(doc.at_css('main [data-explainer-point="devices"]').text.squish)
        .to eq(I18n.t('views.users.personal_access_tokens.index.explainer.point_devices', days: days))
    end

    # "Expired", then the rule of a live device and an end months ahead: the row of
    # a device that is over contradicted itself. It says when it ended, like every token.
    it 'shows when a device that is over ended, not the rule of a live one' do
      expired = create(:personal_access_token, :app_session, user: user, name: 'Altes iPad', expires_at: 2.days.ago)
      revoked = create(:personal_access_token, :app_session, user: user, name: 'Altes iPhone', revoked_at: 1.day.ago)

      get users_personal_access_tokens_path

      [expired, revoked].each do |token|
        expect(row(token.name).at_css('[data-token-kind="app_session"]')).to be_present
        expect(expiry(token.name)['data-token-expiry']).to eq('fixed')
        expect(expiry(token.name).text.squish).to eq(I18n.l(token.expires_at.to_date))
        expect(row(token.name).text).not_to include(ends_at(token))
      end
      # The control: the live device beside them keeps its rule.
      expect(expiry('iPhone')['data-token-expiry']).to eq('sliding')
      expect(expiry('iPhone').text).to include(ends_at(device))
    end

    # Nobody makes a device on the token page, and no form turns a token into one:
    # `kind` is a parameter of neither form.
    it 'makes a personal token whatever kind the form names, and renames one without changing it' do
      post users_personal_access_tokens_path, params: {
        current_password: user.password,
        personal_access_token: { name: 'Geschmuggelt', kind: 'app_session', read_only: '0', expires_preset: '30',
                                 organisation_mode: 'all' }
      }
      expect(response).to have_http_status(:ok)
      expect(PersonalAccessToken.find_by!(name: 'Geschmuggelt')).to have_attributes(kind: 'personal')

      patch users_personal_access_token_path(personal),
            params: { personal_access_token: { name: 'Umbenannt', kind: 'app_session' } }
      expect(response).to redirect_to(users_personal_access_tokens_path)
      expect(personal.reload).to have_attributes(name: 'Umbenannt', kind: 'personal')
      expect(PersonalAccessToken.app_sessions.where(user: user)).to contain_exactly(device)
    end

    it 'offers revoke but no rename, a personal token offers both' do
      get users_personal_access_tokens_path

      expect(row('iPhone').css('a').map { |link| link['href'] }).to eq([users_personal_access_token_path(device)])
      expect(row('Mein Token').css('a').map { |link| link['href'] })
        .to eq([edit_users_personal_access_token_path(personal), users_personal_access_token_path(personal)])
    end

    # A token whose only organisation is gone fails its own validation; the list
    # must still be able to revoke it (it raised into a 500 before).
    it 'revokes a personal token that no longer passes its validation' do
      PersonalAccessTokenOrganisation.where(personal_access_token_id: personal.id).delete_all
      expect(personal.reload).not_to be_valid

      delete users_personal_access_token_path(personal)

      expect(response).to redirect_to(users_personal_access_tokens_path)
      expect(personal.reload).to be_revoked
      expect(device.reload).not_to be_revoked
    end

    it 'is revoked from the list' do
      delete users_personal_access_token_path(device)

      expect(response).to redirect_to(users_personal_access_tokens_path)
      expect(device.reload).to be_revoked
      expect(personal.reload).not_to be_revoked
    end

    it 'refuses the rename form' do
      get edit_users_personal_access_token_path(device)
      expect(response).to have_http_status(:redirect)
      expect(flash[:alert]).to eq(I18n.t('shared.errors.not_authorized'))

      get edit_users_personal_access_token_path(personal)
      expect(response).to have_http_status(:ok)
    end

    it 'refuses a PATCH: neither the name nor read-only changes' do
      patch users_personal_access_token_path(device),
            params: { personal_access_token: { name: 'Renamed', read_only: '1' } }

      expect(response).to have_http_status(:redirect)
      expect(flash[:alert]).to eq(I18n.t('shared.errors.not_authorized'))
      expect(device.reload).to have_attributes(name: 'iPhone', read_only: false)

      # The control: the same PATCH changes a personal token.
      patch users_personal_access_token_path(personal),
            params: { personal_access_token: { name: 'Renamed', read_only: '0' } }
      expect(response).to redirect_to(users_personal_access_tokens_path)
      expect(personal.reload).to have_attributes(name: 'Renamed', read_only: false)
    end
  end
end
