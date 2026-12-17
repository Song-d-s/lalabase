# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Organisation settings in the admin directory', :ci_guard, type: :request do
  let(:operator) { create(:beuser) }
  let(:organisation) do
    create(:organisation, code_indexing_enabled: true, ai_quota_credits_override: 10, ai_quota_buffer_override: 5)
  end
  let(:frame_headers) { { 'Turbo-Frame' => 'admin_directory_panel' } }
  let(:save_path) { update_settings_admin_organisation_path(organisation) }

  def sign_in_operator
    post admin_log_in_path, params: { email: operator.email, password: operator.password }
    expect(response).to redirect_to(admin_dashboard_path)
  end

  def panel
    Nokogiri::HTML(response.body).at_css('turbo-frame#admin_directory_panel')
  end

  def submit_panel(attributes)
    patch save_path, params: { organisation: attributes },
                     headers: frame_headers.merge('Accept' => 'text/vnd.turbo-stream.html, text/html')
  end

  it 'requires an operator session for both reading and saving' do
    sign_in create(:user)
    get panel_admin_organisation_path(organisation), headers: frame_headers
    expect(response).to redirect_to(admin_log_in_path)

    submit_panel(assistant_enabled: '1')
    expect(response).to redirect_to(admin_log_in_path)
    expect(organisation.reload.assistant_enabled?).to be(false)
  end

  it 'checks operator access again when a previously opened panel is saved' do
    sign_in_operator
    get panel_admin_organisation_path(organisation), headers: frame_headers
    expect(response).to have_http_status(:ok)
    expect(panel.at_css('form')['action']).to eq(save_path)
    expect(panel.at_css('input[name="organisation[code_indexing_enabled]"][type="checkbox"]')['checked']).to be_present

    create(:beuser) # The last active administrator cannot be deactivated.
    operator.update!(active: false)
    submit_panel(code_indexing_enabled: '0')
    expect(response).to redirect_to(admin_log_in_path)
    expect(organisation.reload.code_indexing_enabled?).to be(true)
  end

  context 'with all five settings submitted' do
    let(:attributes) do
      { data_import_enabled: '1', code_indexing_enabled: '0', assistant_enabled: '1',
        ai_quota_credits_override: '10', ai_quota_buffer_override: '6' }
    end

    before { sign_in_operator }

    it 'sets independent flags and resumes paused jobs when only the buffer raises the limit' do
      expect(AiQuotaResumeJob).to receive(:perform_later).with(organisation).once

      submit_panel(attributes)

      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq('text/html')
      # The answer carries the row of the list as it is now.
      row = panel.at_css('template[data-admin-directory-target="row"] tr')
      expect(row['data-id']).to eq(organisation.id)
      expect(row.at_css('td[data-column="features"]').text).to eq('Datenimport, Assistent')
      expect(panel.at_css('#org-usage').text).to eq(I18n.t('admin.organisations.panel_quota.used', used: 0, limit: 16))
      expect(organisation.reload).to have_attributes(data_import_enabled: true, assistant_enabled: true,
                                                     code_indexing_enabled: false, ai_quota_buffer_override: 6)
    end

    it 'keeps the saved flags and queues no further job when the same values arrive again' do
      organisation.update!(data_import_enabled: true, assistant_enabled: true, code_indexing_enabled: false,
                           ai_quota_buffer_override: 6)
      expect(AiQuotaResumeJob).not_to receive(:perform_later)

      submit_panel(attributes)

      expect(response).to have_http_status(:ok)
      expect(organisation.reload).to have_attributes(data_import_enabled: true, assistant_enabled: true,
                                                     code_indexing_enabled: false, ai_quota_buffer_override: 6)
    end
  end

  it 'only changes submitted settings, ignoring unrelated attributes and honouring a hard zero' do
    sign_in_operator
    original_name = organisation.name
    organisation.update!(assistant_enabled: true)
    expect(AiQuotaResumeJob).not_to receive(:perform_later)
    patch save_path, params: { organisation: { ai_quota_credits_override: '0', name: 'Other', ai_enabled: '0' } }

    expect(response).to redirect_to(admin_organisations_path)
    expect(flash[:notice]).to eq(I18n.t('admin.organisations.directory.saved', name: original_name))
    expect(organisation.reload).to have_attributes(name: original_name, ai_enabled: true, assistant_enabled: true,
                                                   ai_quota_credits_override: 0, ai_quota_buffer_override: 5)
  end

  it 'restores the system limit on clearing both fields' do
    sign_in_operator
    SystemSetting.set_ai_quota_monthly_credits(8)
    SystemSetting.set_ai_quota_grace_buffer_credits(2)
    expect(AiQuotaResumeJob).not_to receive(:perform_later)
    submit_panel(ai_quota_credits_override: '', ai_quota_buffer_override: '')

    expect(panel.at_css('#org-usage').text).to eq(I18n.t('admin.organisations.panel_quota.used', used: 0, limit: 10))
    expect(organisation.reload).to have_attributes(ai_quota_credits_override: nil, ai_quota_buffer_override: nil)
  end

  it 'allows a partial feature edit even if the existing limit predates input validation' do
    sign_in_operator
    organisation.update_columns(ai_quota_buffer_override: -1)
    submit_panel(assistant_enabled: '1')

    expect(response).to have_http_status(:ok)
    expect(organisation.reload).to have_attributes(assistant_enabled: true, ai_quota_buffer_override: -1)
  end

  # The toggles the panel replaced wrote through Admin::Organisation, which never
  # validated the embedding settings. A provider that left the registry ('cohere')
  # is the organisation's own setting to fix, not a reason to refuse a switch.
  it 'switches a feature although a stored setting the panel does not write is no longer valid' do
    sign_in_operator
    organisation.update_columns(embedding_provider: 'cohere')
    submit_panel(assistant_enabled: '1')

    expect(response).to have_http_status(:ok)
    expect(panel.at_css('#dir-errors')).to be_nil
    expect(organisation.reload).to have_attributes(assistant_enabled: true, embedding_provider: 'cohere')
  end

  it 'lets the detail form change the budget although it sends back a legacy buffer unchanged' do
    sign_in_operator
    organisation.update_columns(ai_quota_buffer_override: -1)
    patch admin_organisation_path(organisation),
          params: { organisation: { ai_quota_credits_override: '12', ai_quota_buffer_override: '-1' } }

    expect(response).to redirect_to(admin_organisation_path(organisation))
    expect(organisation.reload).to have_attributes(ai_quota_credits_override: 12, ai_quota_buffer_override: -1)
  end

  it 'preserves the proposed changes for correction but uses the persisted limit for consumption on a failed save' do
    sign_in_operator
    expect(AiQuotaResumeJob).not_to receive(:perform_later)
    submit_panel(assistant_enabled: '1', ai_quota_credits_override: '50', ai_quota_buffer_override: '-1')

    expect(response).to have_http_status(:unprocessable_content)
    expect(panel.at_css('[role="alert"]').text).to include(Organisation.human_attribute_name(:ai_quota_buffer_override))
    expect(panel.at_css('#org-budget')['value']).to eq('50')
    expect(panel.at_css('#org-usage').text).to eq(I18n.t('admin.organisations.panel_quota.used', used: 0, limit: 15))
    # The switch shows the proposal, but remembers the stored state as its original.
    switch = panel.at_css('#org-assistant')
    expect(switch['checked']).to be_present
    expect(switch['data-original']).to eq('0')
    # Nothing was saved, so the list keeps its row.
    expect(panel.at_css('template')).to be_nil
    # The quota error opens the quota tab.
    expect(panel.at_css('#dir-tab-quota')['aria-selected']).to eq('true')
    expect(panel.at_css('#dir-section-quota')['hidden']).to be_nil
    expect(panel.at_css('#dir-section-overview')['hidden']).to be_present
    expect(organisation.reload).to have_attributes(assistant_enabled: false, ai_quota_credits_override: 10,
                                                   ai_quota_buffer_override: 5)
  end

  it 'keeps the overview tab open when only a switch is refused' do
    sign_in_operator
    submit_panel(assistant_enabled: 'maybe')

    expect(response).to have_http_status(:unprocessable_content)
    expect(panel.at_css('#dir-tab-overview')['aria-selected']).to eq('true')
    expect(panel.at_css('#dir-section-quota')['hidden']).to be_present
    expect(panel.at_css('#dir-errors').text).to include(Organisation.human_attribute_name(:assistant_enabled))
  end

  it 'accepts the largest override the column holds' do
    sign_in_operator
    allow(AiQuotaResumeJob).to receive(:perform_later)
    submit_panel(ai_quota_buffer_override: Organisation::MAX_QUOTA_CREDITS.to_s)

    expect(response).to have_http_status(:ok)
    expect(organisation.reload.ai_quota_buffer_override).to eq(Organisation::MAX_QUOTA_CREDITS)
  end

  # The raw values a checkbox can send. Rails casts almost anything to a boolean,
  # so each accepted spelling must still arrive as the state it names.
  { '1' => true, 'true' => true, '0' => false, 'false' => false }.each do |raw, state|
    it "accepts the switch value #{raw.inspect} as #{state}" do
      sign_in_operator
      organisation.update!(assistant_enabled: !state)
      submit_panel(assistant_enabled: raw)

      expect(response).to have_http_status(:ok)
      expect(organisation.reload.assistant_enabled).to be(state)
    end
  end

  {
    'an invalid switch' => { assistant_enabled: 'maybe' },
    'the browser default of a checkbox without a value' => { assistant_enabled: 'on' },
    'a negative budget' => { ai_quota_credits_override: '-1' },
    'fractional credits' => { ai_quota_credits_override: '2.5' },
    'a buffer outside the database range' => { ai_quota_buffer_override: '2147483648' }
  }.each do |description, invalid|
    it "refuses #{description} without partial writes" do
      sign_in_operator
      submit_panel(invalid.merge(data_import_enabled: '1'))
      expect(response).to have_http_status(:unprocessable_content)
      expect(organisation.reload.data_import_enabled?).to be(false)
    end
  end

  it 'keeps the existing detail form limited to quota overrides' do
    sign_in_operator
    patch admin_organisation_path(organisation), params: { organisation: { ai_quota_credits_override: '9', assistant_enabled: '1' } }
    expect(organisation.reload).to have_attributes(ai_quota_credits_override: 9, assistant_enabled: false)
  end
end
