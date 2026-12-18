# frozen_string_literal: true

require 'rails_helper'

# Request spec for the admin AI-credentials form, focused on the openai_compatible
# provider + its endpoint URL (additional_config['uri_base']) wiring added for the
# embedding-provider abstraction.
RSpec.describe 'Admin::AiCredentials', type: :request do
  let(:admin_beuser) { create(:beuser) } # role 'admin'

  def log_in_admin
    post admin_log_in_path, params: { email: admin_beuser.email, password: admin_beuser.password }
    expect(response).to redirect_to(admin_dashboard_path)
  end

  describe 'GET /admin/ai_credentials' do
    it 'renders purpose, billing and 30d-usage columns with a compact key fingerprint (no asterisk wall)' do
      credential = create(:admin_ai_credential,
                          name: 'Prod OpenAI',
                          access_token: "sk-proj-#{'x' * 150}9aB2",
                          provider: 'openai',
                          purpose: 'both',
                          included_in_quota: true,
                          input_cost_per_1m_cents: 10,
                          output_cost_per_1m_cents: 30,
                          embedding_cost_per_1m_cents: 2)
      organisation = create(:organisation)
      create(:admin_ai_usage, ai_credential: credential, organisation: organisation,
                              provider: 'openai', tokens_used: 60_328, cost_cents: 42, used_at: 5.days.ago)
      log_in_admin

      get admin_ai_credentials_path

      expect(response).to have_http_status(:ok)
      row = Nokogiri::HTML(response.body).at_css('tbody tr')
      cell = ->(column) { row.at_css(%([data-column="#{column}"])).text.squish }
      expect(cell.call(:purpose)).to include(I18n.t('views.admin.ai_credentials.seam.purpose_both'))
      # Per-1M prices for the metered credential are surfaced
      expect(cell.call(:billing)).to include(I18n.t('admin.ai_credentials.billing.metered'))
        .and include(I18n.t('admin.ai_credentials.billing.chat', in: 10, out: 30))
      # 30d consumption is rendered per credential
      expect(cell.call(:usage)).to include('60.328')
      # Compact fingerprint instead of the old scroll-breaking wall of asterisks
      expect(cell.call(:name)).to include(credential.key_fingerprint)
      expect(response.body).not_to match(/\*{20,}/)
      # The row opens the panel, and the panel leads to the page with the availability matrix.
      expect(row.at_css('a.dir-link')['href']).to eq(panel_admin_ai_credential_path(credential))
      expect(response.body).not_to include('translation missing')
    end
  end

  describe 'GET /admin/ai_credentials/new' do
    it 'offers the openai_compatible provider and an endpoint-URL field' do
      log_in_admin

      get new_admin_ai_credential_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('openai_compatible')
      expect(response.body).to include('ai_credential[additional_config][uri_base]')
      expect(response.body).not_to include('translation missing')
    end

    # S2 EU presets: the new form carries the preset select (one option per
    # EU_PRESETS entry) plus the Stimulus controller that copies the
    # selected preset into the form fields.
    it 'renders the EU preset select with one option per preset' do
      log_in_admin

      get new_admin_ai_credential_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('eu_chat_preset')
      expect(response.body).to include('admin-ai-credential-preset')
      AiCredential::EU_PRESETS.each do |key, preset|
        expect(response.body).to include(%(value="#{key}")),
                                 "Expected an option for preset '#{key}'"
        expect(response.body).to include(preset[:display_name])
      end
      # Field ids the Stimulus controller fills — pins the JS<->markup seam.
      %w[provider api_base default_model display_name region purpose].each do |field|
        expect(response.body).to include(%(id="ai_credential_#{field}")),
                                 "Expected form field id ai_credential_#{field}"
      end
      expect(response.body).not_to include('translation missing')
    end
  end

  describe 'POST /admin/ai_credentials' do
    it 'stores the endpoint URL in additional_config for an openai_compatible credential' do
      log_in_admin

      post admin_ai_credentials_path, params: {
        ai_credential: {
          name: 'Sovereign Embeddings',
          provider: 'openai_compatible',
          access_token: 'sk-local',
          default_model: 'bge-m3-1536',
          additional_config: { uri_base: 'https://llm.internal/v1' }
        }
      }

      credential = AiCredential.find_by(name: 'Sovereign Embeddings')
      expect(credential).to be_present
      expect(credential.provider).to eq('openai_compatible')
      expect(credential.additional_config['uri_base']).to eq('https://llm.internal/v1')
    end

    it 'stores a credential for live speech recognition with its price per hour, and names both in the list' do
      log_in_admin

      post admin_ai_credentials_path, params: {
        ai_credential: { name: 'Voices', provider: 'openai_compatible', access_token: 'speech-token', purpose: 'speech',
                         api_base: 'https://api.mistral.ai/v1', default_model: 'voxtral-mini-transcribe-realtime-3',
                         included_in_quota: '1', audio_cost_per_hour_cents: '36' }
      }

      expect(AiCredential.find_by(name: 'Voices')).to have_attributes(purpose: 'speech', audio_cost_per_hour_cents: 36)

      get edit_admin_ai_credential_path(AiCredential.find_by(name: 'Voices'))
      expect(response.body).to match(/<input[^>]*value="36"[^>]*id="ai_credential_audio_cost_per_hour_cents"/)
      get admin_ai_credentials_path
      row = Nokogiri::HTML(response.body).at_css('tbody tr')
      expect(row.text).to include('Voices')
      expect(row.at_css('[data-column="billing"]').text).to include(I18n.t('admin.ai_credentials.billing.audio', audio: 36))
      expect(response.body).not_to include('translation missing')
    end

    # A dictation is booked with a cost and without tokens.
    it 'names what speech recognition cost in the list and in the panel, never as unused' do
      log_in_admin
      post admin_ai_credentials_path, params: {
        ai_credential: { name: 'Voices', provider: 'openai_compatible', access_token: 'speech-token', purpose: 'speech',
                         api_base: 'https://api.mistral.ai/v1', default_model: 'voxtral-mini-transcribe-realtime-3',
                         included_in_quota: '1', audio_cost_per_hour_cents: '36' }
      }
      credential = Admin::AiCredential.find_by!(name: 'Voices')
      create(:admin_ai_usage, ai_credential: credential, organisation: create(:organisation),
                              provider: credential.provider, tokens_used: 0, cost_cents: 42, used_at: 1.day.ago)
      cost = ApplicationController.helpers.format_price_cents(42)

      get admin_ai_credentials_path
      expect(Nokogiri::HTML(response.body).at_css('tbody tr [data-column="usage"]').text.squish).to eq(cost)

      get panel_admin_ai_credential_path(credential), headers: { 'Turbo-Frame' => Admin::DirectoryHelper::DIRECTORY_FRAME }
      panel = Nokogiri::HTML(response.body).text
      expect(panel).to include(cost).and include(I18n.t('admin.ai_credentials.billing.audio', audio: 36))
      expect(panel).not_to include(I18n.t('admin.ai_credentials.panel.unused'))
    end

    it 'refuses speech recognition at an address it cannot speak to, and says so' do
      log_in_admin

      post admin_ai_credentials_path, params: {
        ai_credential: { name: 'Voices', provider: 'openai_compatible', access_token: 'speech-token', purpose: 'speech',
                         api_base: 'https://llm.example.com/v1', default_model: 'some-model', audio_cost_per_hour_cents: '36' }
      }

      expect(response).to have_http_status(:unprocessable_content)
      expect(AiCredential.find_by(name: 'Voices')).to be_nil
      expect(CGI.unescapeHTML(response.body)).to include(AiCredential.new.errors.generate_message(:purpose, :speech_service_unknown))
    end
  end

  describe 'GET /admin/ai_credentials/:id/edit' do
    # The subtitle uses a *_html translation: t() escapes the interpolated name itself.
    # Pinned so the view can do without a trailing .html_safe (a Brakeman XSS warning).
    it 'escapes the credential name in the subtitle' do
      credential = create(:ai_credential, name: '<script>alert(1)</script>')
      log_in_admin

      get edit_admin_ai_credential_path(credential)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('<strong>&lt;script&gt;alert(1)&lt;/script&gt;</strong>')
      expect(response.body).not_to include('<script>alert(1)</script>')
    end

    it 'renders the endpoint-URL field with its current value (no missing translations)' do
      credential = create(:ai_credential, provider: 'openai_compatible',
                                          default_model: 'bge-m3-1536',
                                          additional_config: { 'uri_base' => 'https://existing/v1' })
      log_in_admin

      get edit_admin_ai_credential_path(credential)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('ai_credential[additional_config][uri_base]')
      expect(response.body).to include('https://existing/v1')
      expect(response.body).not_to include('translation missing')
    end

    it 'does not render the EU preset select (prefill is a new-form aid only)' do
      credential = create(:ai_credential, provider: 'openai_compatible',
                                          default_model: 'bge-m3-1536')
      log_in_admin

      get edit_admin_ai_credential_path(credential)

      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include('eu_chat_preset')
    end
  end

  # Both pages looked the stats up by the provider name, a key the hash never
  # has, and showed 0 for every credential, however much it was used.
  describe 'the usage of the last 30 days on the detail and edit pages' do
    let(:credential) { create(:admin_ai_credential) }
    let(:tokens_in_window) { ActiveSupport::NumberHelper.number_to_delimited(60_328) }

    before do
      organisation = create(:organisation)
      create(:admin_ai_usage, ai_credential: credential, organisation: organisation,
                              tokens_used: 1_500, used_at: 2.days.ago)
      create(:admin_ai_usage, ai_credential: credential, organisation: organisation,
                              tokens_used: 58_828, used_at: 20.days.ago)
      # Neither of these counts: one is older than 30 days, the other belongs
      # to another credential.
      create(:admin_ai_usage, ai_credential: credential, organisation: organisation,
                              tokens_used: 9_999, used_at: 40.days.ago)
      create(:admin_ai_usage, organisation: organisation, tokens_used: 7_777, used_at: 1.day.ago)
      log_in_admin
    end

    def usage_text(label_key)
      label = Nokogiri::HTML(response.body).css('dt').find { |dt| dt.text.strip == I18n.t(label_key) }
      expect(label).to be_present
      label.parent.at_css('dd').text.squish
    end

    it 'shows the tokens of the last 30 days on the detail page' do
      get admin_ai_credential_path(credential)

      expect(response).to have_http_status(:ok)
      expect(usage_text('admin.ai_credentials.directory.columns.usage'))
        .to eq(I18n.t('admin.ai_credentials.directory.tokens', count: 60_328, number: tokens_in_window))
    end

    it 'shows the tokens of the last 30 days on the edit page' do
      get edit_admin_ai_credential_path(credential)

      expect(response).to have_http_status(:ok)
      expect(usage_text('views.admin.ai_credentials.edit.stat_usage_30d'))
        .to eq(I18n.t('views.admin.ai_credentials.edit.stat_usage_tokens', count: tokens_in_window))
    end
  end

  describe 'PATCH /admin/ai_credentials/:id' do
    it 'updates the endpoint URL' do
      credential = create(:ai_credential, provider: 'openai_compatible',
                                          default_model: 'bge-m3-1536',
                                          additional_config: { 'uri_base' => 'https://old/v1' })
      log_in_admin

      patch admin_ai_credential_path(credential), params: {
        ai_credential: { additional_config: { uri_base: 'https://new/v1' } }
      }

      expect(credential.reload.additional_config['uri_base']).to eq('https://new/v1')
    end
  end

  # E12 (doc/ki_pakete_plan.md §3.3): the second jurisdiction axis. The rejected
  # alternative was deriving the firm seat from the provider NAME — impossible
  # for the three EU presets that all run as openai_compatible. So it is a stored
  # field, and a field only exists if the form renders it AND the permit list
  # takes it: the two halves fail independently and both fail silently.
  describe 'company_domicile (the provider firm seat)' do
    it 'renders the select on the edit form' do
      credential = create(:ai_credential, provider: 'openai_compatible', company_domicile: 'eu')
      log_in_admin

      get edit_admin_ai_credential_path(credential)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('ai_credential[company_domicile]')
      expect(response.body).to include(I18n.t('views.admin.ai_credentials.seam.label_company_domicile'))
      expect(response.body).not_to include('translation missing')
    end

    it 'persists the submitted domicile' do
      credential = create(:ai_credential, provider: 'openai_compatible', company_domicile: nil)
      log_in_admin

      patch admin_ai_credential_path(credential), params: {
        ai_credential: { company_domicile: 'non_eu' }
      }

      expect(credential.reload.company_domicile).to eq('non_eu')
    end
  end

  # REGRESSION (KI-Pakete P0): this is the app's ONLY destroy path for AI
  # credentials, and it loads Admin::AiCredential — the class that did not carry
  # the last-active guard. Deleting a provider's only active credential therefore
  # succeeded silently and left runtime traffic without a credential.
  describe 'DELETE /admin/ai_credentials/:id' do
    it 'refuses to delete the last active credential of a provider and names the reason' do
      credential = create(:admin_ai_credential, :active, provider: 'openai')
      log_in_admin

      delete admin_ai_credential_path(credential)

      expect(response).to redirect_to(admin_ai_credentials_path)
      expect(flash[:alert]).to eq(
        I18n.t('flash.shared.delete_error',
               error: I18n.t('activerecord.errors.models.ai_credential.cannot_delete_last_active', provider: 'openai'))
      )
      # Not the bare RecordNotDestroyed text — that says nothing an admin can act on.
      expect(flash[:alert]).not_to include('Failed to destroy')
      expect(Admin::AiCredential.find_by(id: credential.id)).to be_present
    end

    it 'deletes an inactive credential' do
      credential = create(:admin_ai_credential, active: false, region: 'eu')
      log_in_admin

      delete admin_ai_credential_path(credential)

      expect(response).to redirect_to(admin_ai_credentials_path)
      expect(flash[:notice]).to eq(I18n.t('flash.admin.ai_credentials.deleted'))
      expect(Admin::AiCredential.find_by(id: credential.id)).to be_nil
    end

    # KI-Pakete P1 (§7b.2): the show page disables the button, but the route
    # stays reachable (bookmark, second tab, a package pinned after the page was
    # rendered). The callback is the line that actually holds — and it must name
    # the packages, because "Failed to destroy" tells an operator nothing.
    it 'refuses to delete a credential referenced by a package and names the package' do
      credential = create(:admin_ai_credential, active: false, region: 'eu')
      package = create(:ai_package, embedding_credential_id: credential.id)
      log_in_admin

      delete admin_ai_credential_path(credential)

      expect(response).to redirect_to(admin_ai_credentials_path)
      expect(flash[:alert]).to eq(
        I18n.t('flash.shared.delete_error',
               error: I18n.t('activerecord.errors.models.ai_credential.cannot_delete_referenced_by_package',
                             packages: package.name))
      )
      expect(flash[:alert]).to include(package.name)
      expect(Admin::AiCredential.find_by(id: credential.id)).to be_present
    end
  end

  # What the panel offers is what the model would do (AiCredentialDestroyProtection).
  describe 'GET /admin/ai_credentials/:id/panel' do
    let(:frame) { { 'Turbo-Frame' => Admin::DirectoryHelper::DIRECTORY_FRAME } }

    before { log_in_admin }

    def open_panel(credential)
      get panel_admin_ai_credential_path(credential), headers: frame
      Nokogiri::HTML(response.body)
    end

    def deletes(panel, credential)
      panel.css(%(form[action="#{admin_ai_credential_path(credential)}"] input[name=_method][value=delete]))
    end

    def toggles(panel, credential)
      panel.css(%(form[action="#{toggle_enabled_admin_ai_credential_path(credential)}"]))
    end

    it 'asks for the sign-in of the backend' do
      credential = create(:admin_ai_credential)
      get admin_log_out_path

      get panel_admin_ai_credential_path(credential), headers: frame

      expect(response).to redirect_to(admin_log_in_path)
    end

    it 'offers every action for a credential nothing holds on to, and asks before the delete' do
      credential = create(:admin_ai_credential, active: false)

      panel = open_panel(credential)

      expect(panel.at_css('#dir-panel')['data-id']).to eq(credential.id)
      expect(panel.at_css('.admin-directory')).to be_nil
      expect(response.body).not_to include('<body')
      expect(deletes(panel, credential).size).to eq(1)
      expect(deletes(panel, credential).first.parent['data-turbo-confirm']).to be_present
      expect(toggles(panel, credential).size).to eq(1)
      expect(panel.css(%(form[action="#{activate_admin_ai_credential_path(credential)}"])).size).to eq(1)
    end

    it 'keeps the default of a provider and says why' do
      credential = create(:admin_ai_credential, active: true)

      panel = open_panel(credential)

      expect(deletes(panel, credential)).to be_empty
      expect(panel.css(%(form[action="#{activate_admin_ai_credential_path(credential)}"]))).to be_empty
      expect(panel.text).to include(I18n.t('admin.ai_credentials.panel.default_kept'))
    end

    it 'keeps what a package uses, switched on, and says why' do
      credential = create(:admin_ai_credential, active: false, region: 'eu')
      create(:ai_package, embedding_credential_id: credential.id)

      panel = open_panel(credential)

      expect(deletes(panel, credential)).to be_empty
      expect(toggles(panel, credential)).to be_empty
      expect(panel.text).to include(I18n.t('admin.ai_credentials.panel.in_use'))
    end

    # A credential that is off can be switched on again, whatever uses it: only
    # switching it off is refused (AiCredentialDestroyProtection).
    it 'offers to switch on what a package uses while it is off, and names the package before the default' do
      credential = create(:admin_ai_credential, :active, region: 'eu')
      create(:ai_package, embedding_credential_id: credential.id)
      credential.update_column(:enabled, false)

      panel = open_panel(credential)

      expect(toggles(panel, credential).size).to eq(1)
      expect(toggles(panel, credential).first.text).to include(I18n.t('admin.ai_credentials.panel.enable'))
      expect(deletes(panel, credential)).to be_empty
      expect(panel.text).to include(I18n.t('admin.ai_credentials.panel.in_use'))
      expect(panel.text).not_to include(I18n.t('admin.ai_credentials.panel.default_kept'))
    end

    %w[de en].each do |locale|
      it "never holds the key, and has every text in #{locale}" do
        credential = create(:admin_ai_credential, active: false, access_token: "sk-test-#{'x' * 24}")

        I18n.with_locale(locale) { get panel_admin_ai_credential_path(credential) }

        expect(response).to have_http_status(:ok)
        expect(response.body).not_to include(credential.access_token)
        expect(response.body).not_to match(/translation[ _]missing/i)
      end
    end
  end

  # The default of a provider that is switched off is what somebody has to see.
  describe 'the state of a credential in the list' do
    {
      [true, true] => %i[default],
      [true, false] => %i[default disabled],
      [false, true] => %i[enabled],
      [false, false] => %i[disabled]
    }.each do |(active, enabled), states|
      it "names #{states.join(' and ')} for a credential #{active ? 'that is the default' : 'beside the default'}, " \
         "switched #{enabled ? 'on' : 'off'}" do
        credential = create(:admin_ai_credential, active: active, enabled: enabled)
        log_in_admin

        get admin_ai_credentials_path

        cell = Nokogiri::HTML(response.body).at_css(%(tr[data-id="#{credential.id}"] [data-column="status"]))
        expect(cell.text.squish).to eq(states.map { |state| I18n.t("admin.ai_credentials.states.#{state}") }.join(', '))
      end
    end
  end

  # The credential list answers "which of these three openai_compatible rows is
  # which?" by what uses them — the packages column (§7b.2).
  describe 'package references in the credential masks' do
    describe 'of a package' do
      let(:embedding_credential) { create(:admin_ai_credential, active: false, region: 'eu', name: 'Mistral EU') }
      let(:chat_credential) { create(:admin_ai_credential, active: false, region: 'eu', name: 'Vertex Frankfurt') }
      let!(:package) do
        create(:ai_package, embedding_credential_id: embedding_credential.id).tap do |package|
          create(:ai_package_tier, ai_package: package, chat_credential_id: chat_credential.id,
                                   key: 'thorough', label: AiPackageTier.default_label('thorough'))
        end
      end

      before { log_in_admin }

      it 'names the package on the list, at each credential it uses' do
        get admin_ai_credentials_path

        cells = Nokogiri::HTML(response.body).css('tbody [data-column="packages"]').map { |cell| cell.text.strip }
        expect(cells).to eq([package.name, package.name])
      end

      # Embedding slot and chat tier are told apart by the role beside the package.
      it 'links the package in the panel of the embedding credential, with that role' do
        expect_package_in_panel(embedding_credential, I18n.t('views.admin.ai_credentials.shared.package_role_embedding'))
      end

      it 'links the package in the panel of the chat credential, with its tier' do
        expect_package_in_panel(chat_credential, AiPackageTier.default_label('thorough'))
      end

      def expect_package_in_panel(credential, role)
        get panel_admin_ai_credential_path(credential)

        entry = Nokogiri::HTML(response.body).at_css('#credential-packages li')
        expect(entry.at_css('a')['href']).to eq(admin_ai_package_path(package))
        expect(entry.at_css('small').text.strip).to eq(role)
        expect(response.body).not_to include('translation missing')
      end
    end

    it 'shows the effective name next to the routing key (three EU presets share one provider)' do
      create(:admin_ai_credential, name: 'eu-compat-2', display_name: 'Mistral (EU)',
                                   provider: 'openai_compatible', default_model: 'bge-m3-1536')
      log_in_admin

      get admin_ai_credentials_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('Mistral (EU)')
    end

    it 'marks unreferenced credentials with a quiet dash rather than an empty cell' do
      create(:admin_ai_credential, active: false, region: 'eu')
      log_in_admin

      get admin_ai_credentials_path

      expect(response).to have_http_status(:ok)
      expect(Nokogiri::HTML(response.body).at_css('tbody [data-column="packages"]').text.strip).to eq('–')
      expect(response.body).not_to include('translation missing')
    end

    # Guards the grouped lookup: a per-row call would scale with the list.
    it 'resolves the whole page in two package queries, not one per credential' do
      # Paused for the SETUP only — three package saves each validate their own
      # credential, which is per-record work and not the N+1 under test. The
      # request below stays scanned, so Prosopite still guards the render.
      Prosopite.pause do
        3.times do
          credential = create(:admin_ai_credential, active: false, region: 'eu')
          create(:ai_package, embedding_credential_id: credential.id)
        end
      end
      log_in_admin

      package_queries = 0
      counter = lambda do |_name, _started, _finished, _id, payload|
        package_queries += 1 if payload[:sql]&.match?(/"ai_packages"|"ai_package_tiers"/)
      end

      ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') do
        get admin_ai_credentials_path
      end

      expect(response).to have_http_status(:ok)
      expect(package_queries).to eq(2)
    end

    def detail_page(credential)
      log_in_admin
      get admin_ai_credential_path(credential)
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include('translation missing')
      Nokogiri::HTML(response.body)
    end

    def delete_form(page, credential)
      page.at_css(%(form[action="#{admin_ai_credential_path(credential)}"] input[name=_method][value=delete]))
    end

    it 'lists the referencing packages on the detail page, which then offers no delete and says why' do
      credential = create(:admin_ai_credential, active: false, region: 'eu')
      package = create(:ai_package, embedding_credential_id: credential.id)

      page = detail_page(credential)
      entry = page.at_css('#credential-packages li')

      expect(entry.at_css('a').text).to eq(package.name)
      expect(entry.at_css('a')['href']).to eq(admin_ai_package_path(package))
      expect(entry.at_css('small').text).to eq(I18n.t('views.admin.ai_credentials.shared.package_role_embedding'))
      expect(delete_form(page, credential)).to be_nil
      expect(page.at_css('#credential-kept').text).to eq(I18n.t('admin.ai_credentials.panel.in_use'))
    end

    it 'offers to delete it while no package references the credential' do
      credential = create(:admin_ai_credential, active: false, region: 'eu')

      page = detail_page(credential)

      expect(page.at_css('#credential-packages').text).to include(I18n.t('views.admin.ai_credentials.show.packages_none'))
      expect(delete_form(page, credential)).to be_present
      expect(delete_form(page, credential).parent['data-turbo-confirm']).to eq(I18n.t('views.confirm.delete_ai_credential'))
      expect(page.at_css('#credential-kept')).to be_nil
    end

    # AiCredentialDestroyProtection refuses that one as well. Until 2026-12-17 this
    # page offered it all the same, and the refusal came after the click.
    it 'offers no delete for the default of a provider' do
      credential = create(:admin_ai_credential, active: true, region: 'eu')

      page = detail_page(credential)

      expect(delete_form(page, credential)).to be_nil
      expect(page.at_css('#credential-kept').text).to eq(I18n.t('admin.ai_credentials.panel.default_kept'))
    end
  end

  # Until 2026-12-17 the ten rows were any ten of the last seven days.
  it 'shows the newest requests of the last seven days on the detail page, the newest first' do
    credential = create(:admin_ai_credential)
    organisation = create(:organisation)
    rows = (1..11).to_a.shuffle(random: Random.new(1)).map do |hours|
      { ai_credential_id: credential.id, organisation_id: organisation.id, provider: credential.provider,
        tokens_used: 1000 + hours, used_at: hours.hours.ago }
    end
    Admin::AiUsage.insert_all!(rows)
    log_in_admin

    get admin_ai_credential_path(credential)

    tokens = Nokogiri::HTML(response.body).css('#credential-usage tbody tr').map { |row| row.css('td')[3].text.delete('.') }
    expect(tokens).to eq((1001..1010).map(&:to_s))
  end

  # ---------------------------------------------------------------------------
  # Google Vertex AI (Slice 3): SA-JSON textarea + project_id/location fields,
  # and the masked-token write-back guard for the JSON secret (plan §9 risk 10).
  # ---------------------------------------------------------------------------
  describe 'google credential form (Vertex AI)' do
    it 'renders the SA-JSON textarea and the project_id/location fields on the new form' do
      log_in_admin

      get new_admin_ai_credential_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('ai_credential_access_token_sa_json')
      expect(response.body).to include('ai_credential[additional_config][project_id]')
      expect(response.body).to include('ai_credential[additional_config][location]')
      expect(response.body).to include('admin-ai-credential-token-field')
      expect(response.body).not_to include('translation missing')
    end

    it 'creates a google credential with SA JSON and regional routing config' do
      log_in_admin

      sa_json = { type: 'service_account', project_id: 'lala-eu',
                  private_key: 'PEM', client_email: 'svc@lala-eu.iam.gserviceaccount.com' }.to_json
      post admin_ai_credentials_path, params: {
        ai_credential: {
          name: 'Vertex EU',
          provider: 'google',
          access_token: sa_json,
          default_model: 'gemini-2.0-flash',
          additional_config: { project_id: 'lala-eu', location: 'europe-west3' }
        }
      }

      credential = AiCredential.find_by(name: 'Vertex EU')
      expect(credential).to be_present
      expect(credential.access_token).to eq(sa_json)
      expect(credential.additional_config).to include('project_id' => 'lala-eu', 'location' => 'europe-west3')
    end

    it 'rejects a google credential whose token is not a service-account JSON' do
      log_in_admin

      post admin_ai_credentials_path, params: {
        ai_credential: {
          name: 'Vertex broken', provider: 'google',
          access_token: 'AIzaSyNotAllowed', default_model: 'gemini-2.0-flash'
        }
      }

      expect(response).to have_http_status(:unprocessable_content)
      expect(AiCredential.find_by(name: 'Vertex broken')).to be_nil
    end

    it 'keeps the stored SA JSON when the masked value round-trips on update (write-back guard)' do
      credential = create(:ai_credential, :google)
      original_json = credential.access_token
      log_in_admin

      patch admin_ai_credential_path(credential), params: {
        ai_credential: { access_token: credential.masked_token, description: 'rotated nothing' }
      }

      expect(credential.reload.access_token).to eq(original_json)
      expect(credential.description).to eq('rotated nothing')
    end

    it 'replaces the SA JSON when a fresh (unmasked) JSON is submitted' do
      credential = create(:ai_credential, :google)
      log_in_admin

      new_json = { type: 'service_account', project_id: 'lala-eu',
                   private_key: 'NEWPEM', client_email: 'rotated@lala-eu.iam.gserviceaccount.com' }.to_json
      patch admin_ai_credential_path(credential), params: {
        ai_credential: { access_token: new_json }
      }

      expect(credential.reload.access_token).to eq(new_json)
    end

    it 'renders the SA-JSON textarea (not the API-key field) as the enabled secret input on edit' do
      credential = create(:ai_credential, :google)
      log_in_admin

      get edit_admin_ai_credential_path(credential)

      expect(response).to have_http_status(:ok)
      doc = Nokogiri::HTML(response.body)
      sa_textarea = doc.at_css('#ai_credential_access_token_sa_json')
      api_key_input = doc.at_css('#ai_credential_access_token')
      # Exactly ONE of the two access_token inputs may be enabled — otherwise
      # the browser would submit two values for the same attribute.
      expect(sa_textarea).to be_present
      expect(sa_textarea['disabled']).to be_nil
      expect(api_key_input['disabled']).to be_present
      expect(response.body).not_to include('translation missing')
    end
  end
end

# ---------------------------------------------------------------------------
# Regressions from the pre-landing review of PR #399.
# ---------------------------------------------------------------------------
RSpec.describe 'Admin::AiCredentials review regressions', type: :request do
  let(:admin_beuser) { create(:beuser) }

  def log_in_admin
    post admin_log_in_path, params: { email: admin_beuser.email, password: admin_beuser.password }
    expect(response).to redirect_to(admin_dashboard_path)
  end

  # The delete guard covered `destroy` only. Disabling has the same runtime
  # effect — the package's own validations reject a disabled credential — so the
  # operator could take a published package's credential out from under it with
  # one click, and the package was then unsaveable from its own form.
  describe 'PATCH toggle_enabled on a credential a package references' do
    it 'refuses, reports the package, and leaves the credential enabled' do
      credential = create(:admin_ai_credential, active: false, region: 'eu')
      package = create(:ai_package, :with_tiers, embedding_credential_id: credential.id, active: true)
      log_in_admin

      patch toggle_enabled_admin_ai_credential_path(credential)

      expect(credential.reload.enabled).to be(true)
      expect(flash[:alert]).to include(package.name)
    end

    it 'still allows disabling an unreferenced credential' do
      credential = create(:admin_ai_credential, active: false, region: 'eu')
      log_in_admin

      patch toggle_enabled_admin_ai_credential_path(credential)

      expect(credential.reload.enabled).to be(false)
    end
  end

  # The delete control is a link_to + data-turbo-method, so Turbo issues a real
  # DELETE fetch. A 302 makes the browser RE-ISSUE the DELETE against the
  # redirect target, and DELETE /admin/ai_credentials has no route — the
  # operator saw a routing error after a successful delete. 303 downgrades to GET.
  describe 'DELETE responds with See Other so Turbo follows it as a GET' do
    it 'answers 303 on success' do
      credential = create(:admin_ai_credential, active: false, region: 'eu')
      log_in_admin

      delete admin_ai_credential_path(credential)

      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(admin_ai_credentials_path)
    end

    it 'answers 303 when the package guard refuses' do
      credential = create(:admin_ai_credential, active: false, region: 'eu')
      create(:ai_package, embedding_credential_id: credential.id)
      log_in_admin

      delete admin_ai_credential_path(credential)

      expect(response).to have_http_status(:see_other)
      expect(credential.reload).to be_present
    end
  end
end
