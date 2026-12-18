# frozen_string_literal: true

# What: Request spec for the provider dropdown of "Eigene Konfiguration".
# Type: Request spec — S1 "honest facade" regression guard.
# The administrator can choose from providers that work with an organisation's
# own key. Vertex needs fields that are available only on an operator account.
# Check the initial form and the one rendered after validation fails.

require 'rails_helper'

RSpec.describe 'Organisations::AiConfigurations provider dropdown (S1 honest facade)', type: :request do
  let(:organisation) { create(:organisation) }
  let(:admin) { create(:user) }

  let(:admin_role) { ActsAsTenant.with_tenant(organisation) { create(:admin_role, organisation: organisation) } }

  let!(:admin_membership) do
    ActsAsTenant.with_tenant(organisation) do
      create(:membership, user: admin, organisation: organisation, role: admin_role, active: true)
    end
  end

  before { sign_in admin }

  describe 'GET #show' do
    it 'offers only supported own providers and starts without a choice' do
      get organisation_ai_configuration_path(organisation)

      expect(response).to have_http_status(:ok)
      field = Nokogiri::HTML(response.body).at_css('#ai_provider')
      expect(field.css('option').map { |option| option['value'] })
        .to contain_exactly('', 'openai', 'anthropic', 'openai_compatible')
      expect(field.at_css('option[selected]')&.[]('value')).to be_blank
      expect(field.at_css('option')['value']).to eq('')
    end
  end

  describe 'PATCH #update failure re-render' do
    # The 422 branch rebuilds @provider_options independently of #show — this
    # pins the second assignment site to the same implemented-only source.
    it 'still offers only implemented providers' do
      # An unknown provider is now refused by Actors::SaveAiConfiguration
      # (:unknown_provider) instead of by the org's inclusion validation — the actor
      # asks BEFORE the write rather than letting the record answer afterwards.
      patch organisation_ai_configuration_path(organisation), params: { ai_provider: 'martian_llm' }

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).not_to include('value="cohere"')
      expect(response.body).to include('value="openai"')
      expect(response.body).not_to include('value="google"')
    end
  end
end
