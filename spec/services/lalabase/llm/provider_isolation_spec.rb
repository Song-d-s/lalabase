# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Organisation-scoped AI transport', :ci_guard, :aggregate_failures do
  include LlmTransport

  let(:factory) { Lalabase::Llm::Factory }
  let(:messages) { [{ role: 'user', content: 'Test' }] }
  let(:global_settings) do
    { 'OPENAI_ACCESS_TOKEN' => 'sk-test-1234567890abcdef',
      'OPENAI_ORGANIZATION_ID' => 'foreign-account',
      'ANTHROPIC_API_KEY' => 'global-key',
      'ANTHROPIC_BASE_URL' => 'https://foreign.invalid',
      'ANTHROPIC_CUSTOM_HEADERS' => "Host: foreign.invalid\nX-Api-Key: global-key\nX-Account: global\nAnthropic-Version: foreign" }
  end

  around do |example|
    previous_env = global_settings.keys.index_with { |key| ENV.fetch(key, nil) }
    previous_config = OpenAI.configuration
    ENV.update(global_settings)
    # What the initializer did before: the SDK configured from the process.
    OpenAI.configuration = OpenAI::Configuration.new.tap do |config|
      config.access_token = ENV.fetch('OPENAI_ACCESS_TOKEN')
      config.organization_id = ENV.fetch('OPENAI_ORGANIZATION_ID')
    end
    example.run
  ensure
    ENV.update(previous_env)
    OpenAI.configuration = previous_config
  end

  before { intercept_llm_transport }

  it 'sends package chat, embeddings and catalogue requests without a foreign organisation' do
    access = create(:ai_credential, :openai_compatible, :not_metered, api_base: 'https://compatible.invalid/v1')
    package = create(:ai_package, :with_tiers, embedding_credential: access, embedding_model: 'package-embed', embedding_dims: 1536)
    package.tier_for('thorough').update!(chat_credential: access, chat_model: 'package-chat')
    org = create(:organisation, ai_package: package, ai_package_tier_key: 'thorough')

    factory.for_feature(:chat, org).chat(messages: messages)
    factory.for_feature(:content_indexing, org, space: :configured).embed(text: 'Test')
    factory.chat_probe(org).chat_models

    expect(llm_requests).to eq([['POST', 'compatible.invalid', '/v1/chat/completions', 'package-chat'],
                                ['POST', 'compatible.invalid', '/v1/embeddings', 'package-embed'],
                                ['GET', 'compatible.invalid', '/v1/models', nil]])
    expect(llm_headers).to all(include('authorization' => "Bearer #{access.access_token}"))
    expect(llm_headers).to all(satisfy { |headers| !headers.key?('openai-organization') })
  end

  it 'keeps the explicit account on its own request even when a global SDK configuration is present' do
    OpenAI.configure do |config|
      config.uri_base = 'https://foreign.invalid'
      config.api_version = 'foreign-version'
      config.api_type = :azure
      config.extra_headers = { 'X-Account' => 'global' }
      config.organization_id = 'foreign-account'
    end
    org = create(:organisation, ai_provider: 'openai', ai_access_token: 'sk-test-token-1234567890abcdef',
                                ai_organization_id: 'chosen-account', preferred_chat_model: 'own-model')
    other = create(:organisation, ai_provider: 'openai', ai_access_token: 'sk-test-1234567890abcdef',
                                  preferred_chat_model: 'other-model')
    factory.for_feature(:chat, org).chat(messages: messages)
    factory.for_feature(:chat, other).chat(messages: messages)

    expect(llm_requests).to eq([['POST', 'api.openai.com', '/v1/chat/completions', 'own-model'],
                                ['POST', 'api.openai.com', '/v1/chat/completions', 'other-model']])
    expect(llm_headers.pluck('authorization')).to eq([org, other].map { |tenant| "Bearer #{tenant.ai_access_token}" })
    expect(llm_headers.pluck('openai-organization')).to eq(['chosen-account', nil])
    expect(llm_headers.pluck('x-account')).to eq([nil, nil])
  end

  # ruby-openai fills every setting a client is not given from its process-wide
  # configuration. The list is the gem's: a key it adds later is read from the process
  # until the adapter names it, and this example turns red on the update.
  # Read from the process on purpose: request_timeout (no account, no address),
  # admin_token (only its admin client sends it, which no adapter builds) and
  # organization_id (its header is removed by extra_headers, see the examples above).
  {
    Lalabase::Llm::OpenAiProvider => {},
    Lalabase::Llm::OpenAiCompatibleProvider => { uri_base: 'https://compatible.invalid/v1' }
  }.each do |adapter, access|
    it "builds the #{adapter.name.demodulize} client from its access, not from the process" do
      process = { access_token: 'process-token', admin_token: 'process-admin', api_type: :azure,
                  api_version: 'process-version', extra_headers: { 'X-Process' => 'yes' }, log_errors: true,
                  organization_id: 'process-account', request_timeout: 999, uri_base: 'https://process.invalid' }
      expect(process.keys).to match_array(OpenAI::Client::CONFIG_KEYS)
      OpenAI.configuration = OpenAI::Configuration.new.tap do |config|
        process.each { |key, value| config.public_send(:"#{key}=", value) }
      end

      client = adapter.new(api_key: 'own-key', chat_model: 'chosen', **access).send(:build_client)

      expect(OpenAI::Client::CONFIG_KEYS.select { |key| client.public_send(key) == process[key] })
        .to match_array(%i[admin_token organization_id request_timeout])
    end
  end

  it 'does not offer chat on a process token when the system lookup fails' do
    org = create(:organisation, ai_provider: 'openai', ai_access_token: nil)
    # Force a real failed SELECT, isolated to this savepoint.
    AiCredential.transaction(requires_new: true) do
      AiCredential.lease_connection.execute('SET LOCAL search_path = pg_catalog')
      expect(org.ai_available?('openai')).to be(false)
      raise ActiveRecord::Rollback
    end
    expect { factory.for_feature(:chat, org) }.to raise_error(Lalabase::Llm::Factory::MissingCredentialError)
    expect(llm_requests).to be_empty
  end

  context 'with an Anthropic access' do
    let(:org) { create(:organisation, ai_provider: 'anthropic', ai_access_token: 'own-key', preferred_chat_model: 'chosen') }

    it 'keeps both inference and diagnostics on the provider with only the configured key' do
      factory.for_feature(:chat, org).chat(messages: messages)
      factory.chat_probe(org).connectivity_check

      expect(llm_requests).to eq([['POST', 'api.anthropic.com', '/v1/messages', 'chosen'],
                                  ['GET', 'api.anthropic.com', '/v1/models?limit=1', nil]])
      expect(llm_headers).to all(include('host' => 'api.anthropic.com', 'authorization' => 'Bearer own-key',
                                         'anthropic-version' => '2026-10-21'))
      expect(llm_headers.pluck('x-account', 'x-api-key')).to eq([[nil, nil], [nil, nil]])
    end

    it 'refuses a cross-origin redirect before the SDK resends the prompt' do
      ENV.delete('ANTHROPIC_BASE_URL')
      ENV.delete('ANTHROPIC_CUSTOM_HEADERS')
      intercept_llm_transport(redirect_to: 'https://elsewhere.invalid/v1/messages')
      expect { factory.for_feature(:chat, org).chat(messages: messages) }
        .to raise_error(Lalabase::Llm::Provider::RequestRefusedError, I18n.t('services.llm.redirect_blocked'))
      expect(llm_requests).to eq([['POST', 'api.anthropic.com', '/v1/messages', 'chosen']])
    end
  end

  [Lalabase::Llm::OpenAiProvider, Lalabase::Llm::AnthropicProvider].each do |adapter|
    it "does not let #{adapter} fetch a missing key from the process" do
      expect { adapter.new(api_key: nil, chat_model: 'chosen').chat(messages: messages) }
        .to raise_error(Lalabase::Llm::Provider::AuthError, I18n.t('services.llm.missing_api_key'))
      expect(llm_requests).to be_empty
    end
  end
end
