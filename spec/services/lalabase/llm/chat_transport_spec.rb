# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Explicit organisation chat access', :ci_guard, :chat_wire, :aggregate_failures do
  let(:factory) { Lalabase::Llm::Factory }
  let(:messages) { [{ role: 'user', content: 'Test' }] }
  let(:user) { create(:user) }
  let(:standard) { create(:ai_credential, :active, :not_metered, access_token: wire.key('standard'), default_model: 'gpt-same') }
  let(:primary) { create(:ai_credential, :not_metered, access_token: wire.key('primary')) }
  let(:helper) { create(:ai_credential, :anthropic, :not_metered).tap { |access| access.update_columns(access_token: wire.key('helper')) } }
  let(:package) do
    create(:ai_package, :with_tiers).tap do |plan|
      plan.tier_for('fast').update_columns(position: 2, chat_credential_id: helper.id, chat_model: 'claude-fast')
      plan.tier_for('thorough').update_columns(position: 1, chat_credential_id: primary.id, chat_model: 'gpt-main')
    end.reload
  end
  let(:member) { own('unused', ai_package: package, ai_package_tier_key: 'thorough') }

  def own(marker, **options)
    create(:organisation, **{ ai_provider: 'openai', ai_access_token: wire.key(marker),
                              preferred_chat_model: 'gpt-same' }.merge(options))
  end

  def openai_request(marker, model = 'gpt-same', host = 'api.openai.com')
    ['POST', host, '/v1/chat/completions', model, marker]
  end

  def send_chat(org, feature = :chat)
    options = feature == :repository_indexing ? { lane: :chat } : {}
    factory.for_feature(feature, org, **options).chat(messages: messages)
  end

  def refused(org, reason, feature = :chat)
    before = wire.calls.dup
    expect { send_chat(org, feature) }.to raise_error(Lalabase::Llm::Factory::MissingCredentialError)
    expect(wire.calls).to eq(before)
    gate = org.ai_available_for?(feature)
    expect(gate).not_to be_available
    expect(gate.reason).to eq(reason)
    expect(Organisation.find(org.id).ai_available_for?(feature)).to eq(gate)
  end

  def remove(org)
    ActsAsTenant.with_tenant(org) do
      expect(Actors::RemoveAiConfiguration.call(organisation: org, current_user: user)).to be_success
    end
  end

  regular = %i[chat ask_ai_post customer_description meeting_summary meeting_analysis glossary_extraction]
  utility = %i[document_summary ticket_summary meeting_participant_detection meeting_ticket_suggestions
               repository_indexing draft_translation]

  it 'classifies every chat feature, including the chat half of repository indexing' do
    expect(Lalabase::Llm::FeatureRegistry.all.select { |row| row.lanes.include?(:chat) }.map(&:key))
      .to match_array(regular + utility)
  end

  (regular + utility).each do |feature|
    fast = utility.include?(feature)

    it "routes #{feature} only to its assigned tier even with reversed positions and an unused key" do
      expect(member.ai_available_for?(feature)).to be_available
      send_chat(member, feature)
      target = fast ? ['POST', 'api.anthropic.com', '/v1/messages', 'claude-fast', 'helper'] : openai_request('primary', 'gpt-main')
      expect(wire.calls).to eq([target])

      package.tier_for(fast ? 'fast' : 'thorough').delete
      refused(member.reload, fast ? :missing_utility_tier : :missing_tier, feature)
      send_chat(member, fast ? :chat : :ticket_summary)
      expect(wire.calls.last).to eq(fast ? openai_request('primary', 'gpt-main') : ['POST', 'api.anthropic.com', '/v1/messages', 'claude-fast', 'helper'])
    end
  end

  [nil, '', 'retired'].each do |choice|
    it "refuses a stored #{choice.inspect} tier while allowing the package's fast task" do
      member.update_columns(ai_package_tier_key: choice)
      refused(member, :missing_tier)
      expect { factory.chat_probe(member) }.to raise_error(Lalabase::Llm::Factory::MissingCredentialError)
      send_chat(member, :ticket_summary)
      expect(wire.calls).to eq([['POST', 'api.anthropic.com', '/v1/messages', 'claude-fast', 'helper']])
    end
  end

  it 'distinguishes a broken reference from leaving the package for a valid own access' do
    standard
    # The foreign key prevents a dangling package ID in storage. Exercise
    # that read state in memory and persist a malformed package separately.
    record = Organisation.find(member.id)
    record.ai_package_id = SecureRandom.uuid
    expect(record.ai_available_for?(:chat).reason).to eq(:unsuitable_access)
    expect(factory.chat_recipient_label(record)).to be_nil

    package.update_columns(kind: 'retired')
    refused(member.reload, :unsuitable_access)
    package.update_columns(kind: 'curated')
    package.tier_for('thorough').update_columns(chat_credential_id: nil)
    refused(member.reload, :unsuitable_access)
    expect(wire.calls).to be_empty

    member.update!(ai_package: nil, ai_package_tier_key: nil)
    send_chat(member)
    expect(wire.calls).to eq([openai_request('unused')])
  end

  it 'rejects malformed configuration on a linked credential without reading an alternate key' do
    primary.update_columns(additional_config: ['legacy'])
    refused(member.reload, :unsuitable_access)
    expect(wire.calls).to be_empty
  end

  it 'rejects a held package after opt-out or a key change even on an identical endpoint' do
    held = factory.for_chat(member)
    primary.update_columns(access_token: wire.key('new'))
    expect { held.chat(messages: messages) }.to raise_error(Lalabase::Llm::Factory::MissingCredentialError) do |e|
      expect(e.reason).to eq(:access_changed)
    end
    fresh = factory.for_chat(member)
    fresh.chat(messages: messages)
    member.update_columns(ai_enabled: false)
    expect { fresh.chat(messages: messages) }.to raise_error(Lalabase::Llm::Factory::MissingCredentialError)
    expect(wire.calls).to eq([openai_request('new', 'gpt-main')])
  end

  it 'uses the linked credential model only when the tier has none' do
    primary.update_columns(default_model: 'gpt-linked')
    package.tier_for('thorough').update_columns(chat_model: ' ')
    send_chat(member)
    expect(wire.calls).to eq([openai_request('primary', 'gpt-linked')])
  end

  it 'keeps the operator connectivity check separate from the organisation choice' do
    org = create(:organisation, :ai_disabled)
    expect(standard.test_connection).to be(true)
    expect(wire.calls).to eq([['GET', 'api.openai.com', '/v1/models', nil, 'standard']])
    expect { send_chat(org) }.to raise_error(Lalabase::Llm::AiDisabledError)
    expect(wire.calls.size).to eq(1)
    expect(AiUsage.count).to be_zero
  end

  it 'allows a compatible list probe but no answers on a legacy key with no model' do
    org = own('private', ai_provider: 'openai_compatible', ai_api_base: 'https://west.invalid/v1', preferred_chat_model: nil)
    refused(org, :missing_model)
    probe = factory.own_chat_probe(org)
    expect(probe).to be_a(Lalabase::Llm::OpenAiCompatibleProvider)
    expect { probe.chat(messages: messages, model: 'gpt-test') }.to raise_error(Lalabase::Llm::Provider::Error)
    expect(wire.calls).to be_empty
  end

  it 'keeps the existing database default with a complete historical key and choice' do
    org = create(:organisation, ai_access_token: wire.key('legacy'), preferred_chat_model: 'gpt-same')
    expect(org.reload.ai_provider).to eq('openai')
    send_chat(org)
    expect(wire.calls).to eq([openai_request('legacy')])
  end

  it 'refuses a new or removed access after reload, stale reads and reactivation, even with a system account' do
    standard
    org = own('first')
    stale = Organisation.find(org.id)
    expect(stale.ai_available_for?(:chat)).to be_available
    send_chat(org)
    remove(org)
    refused(org.reload, :no_chat_access)
    # A stale UI snapshot has no authority at the transport, even before reload.
    expect { send_chat(stale) }.to raise_error(Lalabase::Llm::Factory::MissingCredentialError)
    refused(stale.reload, :no_chat_access)
    refused(create(:organisation), :no_chat_access)
    org.update!(ai_enabled: false)
    expect(org.reload.ai_available_for?(:chat).reason).to eq(:ai_disabled)
    expect { send_chat(org) }.to raise_error(Lalabase::Llm::AiDisabledError)
    org.update!(ai_enabled: true)
    refused(org.reload, :no_chat_access)
    expect(factory.activation_recipients(org).keys).not_to include(:chat, :utility)
    expect(factory.translation_recipient(org)).to be_nil
    org.update!(ai_access_token: wire.key('second'), preferred_chat_model: 'gpt-same')
    send_chat(org)
    expect(wire.calls).to eq([openai_request('first'), openai_request('second')])
  end

  ['OPENAI', ' OpenAI ', 'openai'].each do |name|
    it "keeps the key on #{name.inspect} across tenant changes on an identical endpoint and model" do
      standard
      a = own('alice')
      a.update_columns(ai_provider: name)
      b = own('bob')
      send_chat(Organisation.find(a.id))
      send_chat(Organisation.find(b.id))
      send_chat(b.reload)
      send_chat(a.reload)
      expect(wire.calls).to eq(%w[alice bob bob alice].map { |marker| openai_request(marker) })
      a.update_columns(ai_provider: 'openai')
      remove(a)
      refused(a.reload, :no_chat_access)
      send_chat(b.reload)
      send_chat(Organisation.find(b.id))
      refused(Organisation.find(a.id), :no_chat_access)
      expect(wire.calls).to eq(%w[alice bob bob alice bob bob].map { |marker| openai_request(marker) })
    end
  end

  [nil, '', '  ', 'unknown'].each do |name|
    it "refuses #{name.inspect} as a provider even for a probe" do
      standard
      org = own('alice')
      expect(org.ai_available_for?(:chat)).to be_available
      org.update_columns(ai_provider: name)
      refused(org.reload, name.blank? ? :missing_provider : :unsupported_provider)
      expect(factory.own_chat_probe(org)).to be_nil
      expect { factory.chat_probe(org) }.to raise_error(Lalabase::Llm::Factory::MissingCredentialError)
      expect(wire.calls).to be_empty
    end
  end

  %w[openai anthropic].each do |name|
    it "allows listing during #{name} setup but no chat, caller override or answer" do
      org = create(:organisation)
      params = { ai_provider: name, ai_access_token: wire.key('first') }
      ActsAsTenant.with_tenant(org) do
        expect(Actors::SaveAiConfiguration.call(organisation: org, params: params, current_user: user)).to be_success
      end
      refused(org.reload, :missing_model)
      probe = factory.own_chat_probe(org)
      expect(probe.chat_models).not_to be_empty
      expect { probe.chat(messages: messages, model: 'override') }.to raise_error(Lalabase::Llm::Provider::Error)
      expect { probe.answer_check }.to raise_error(Lalabase::Llm::Provider::Error)
      expect(wire.calls).to eq([['GET', "api.#{name}.com", '/v1/models', nil, 'first']])
      org.update!(preferred_chat_model: name == 'openai' ? 'gpt-same' : 'claude-test')
      send_chat(org, :ticket_summary)
      expect(wire.calls.last).to eq(name == 'openai' ? openai_request('first') : ['POST', 'api.anthropic.com', '/v1/messages', 'claude-test', 'first'])
    end
  end

  %w[openai anthropic openai_compatible google].each do |name|
    it "refuses a #{name} package without an effective model before authentication" do
      primary.update_columns(provider: name, default_model: ' ', access_token: name == 'google' ? wire.service_account : wire.key('primary'),
                             api_base: name == 'openai_compatible' ? 'https://west.invalid/v1' : nil,
                             additional_config: { 'project_id' => 'sample', 'location' => 'europe-west3' })
      package.tier_for('thorough').update_columns(chat_model: nil)
      refused(member, :missing_model)
      expect { factory.chat_probe(member) }.to raise_error(Lalabase::Llm::Factory::MissingCredentialError)
      expect(wire.calls).to be_empty
    end
  end

  it 'keeps a configured Vertex package and rejects an own service account at the gate and in the connection test' do
    org = own('vertex', ai_provider: 'google', ai_access_token: wire.service_account, preferred_chat_model: 'gemini-test')
    refused(org, :own_vertex)
    expect(Lalabase::Llm::ConnectionCheck.call(organisation: org).outcome).to eq(:missing_credential)
    expect(wire.calls).to be_empty
    primary.update_columns(provider: 'google', access_token: wire.service_account, default_model: nil,
                           additional_config: { 'project_id' => 'sample', 'location' => 'europe-west3' })
    package.tier_for('thorough').update_columns(chat_model: 'gemini-test')
    send_chat(member)
    expect(wire.calls).to eq([['POST', 'www.googleapis.com', '/oauth2/v4/token', nil, 'mint'],
                              ['POST', 'europe-west3-aiplatform.googleapis.com',
                               '/v1/projects/sample/locations/europe-west3/publishers/google/models/gemini-test:generateContent',
                               'gemini-test', 'vertex']])
  end

  it 'rejects an embedding default and even a legacy speech default, and checks purpose on the linked access' do
    access = create(:ai_credential, :embedding_only, :active, :not_metered, access_token: wire.key('embedding'))
    refused(create(:organisation), :no_chat_access)
    access.update_columns(purpose: 'speech') # A speech default cannot be published today.
    refused(create(:organisation), :no_chat_access)
    primary.update_columns(purpose: 'speech')
    refused(member.reload, :unsuitable_access)
    primary.update_columns(purpose: 'embedding')
    refused(member.reload, :unsuitable_access)
    primary.update_columns(purpose: 'chat', enabled: false)
    refused(member.reload, :unsuitable_access)
    primary.update_columns(enabled: true)
    send_chat(member.reload)
    expect(wire.calls).to eq([openai_request('primary', 'gpt-main')])
  end

  it 'keeps two compatible package endpoints distinct for regular, translation and helper work' do
    primary.update_columns(provider: 'openai_compatible', api_base: 'https://west.invalid/private/v1')
    helper.update_columns(provider: 'openai_compatible', api_base: 'https://east.invalid/v1')
    east = create(:ai_package, :with_tiers)
    east.tier_for('fast').update_columns(chat_credential_id: primary.id, chat_model: 'claude-fast')
    east.tier_for('thorough').update_columns(chat_credential_id: helper.id, chat_model: 'gpt-main')
    other = own('unused', ai_package: east, ai_package_tier_key: 'thorough')
    check_recipients = lambda do |record|
      org = Organisation.find(record.id)
      west = record == member
      recipients = factory.activation_recipients(org)
      expect(recipients[:chat]).to include(west ? 'west.invalid' : 'east.invalid')
      expect(factory.translation_recipient(org).label).to include(west ? 'east.invalid' : 'west.invalid')
      expect(recipients.to_s).not_to include('/private')
      send_chat(org)
      send_chat(org, :draft_translation)
      targets = [['west.invalid', '/private/v1/chat/completions', 'primary'], ['east.invalid', '/v1/chat/completions', 'helper']]
      targets.reverse! unless west
      expect(wire.calls.last(2)).to eq(targets.zip(%w[gpt-main claude-fast]).map { |(host, path, key), model| ['POST', host, path, model, key] })
    end
    check_recipients.call(member)
    check_recipients.call(other)
    check_recipients.call(other)
    check_recipients.call(member)
    expect(wire.calls.size).to eq(8)
  end

  it 'stops a held provider on key rotation without timestamps and routes a new call using fresh data' do
    org = own('old')
    adapter = factory.for_chat(org)
    ActiveRecord::Base.cache do
      send_chat(org)
      Organisation.find(org.id).update_columns(ai_access_token: wire.key('rotated'))
      expect { adapter.chat(messages: messages) }.to raise_error(Lalabase::Llm::Factory::MissingCredentialError)
      send_chat(org)
      send_chat(org.reload)
    end
    expect(wire.calls).to eq([openai_request('old'), openai_request('rotated'), openai_request('rotated')])
  end
end
