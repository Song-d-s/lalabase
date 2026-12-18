# frozen_string_literal: true

require 'rails_helper'

# The nightly reset of the public demo: what visitors wrote goes, the instance's own
# configuration stays, and nothing happens without both latches.
#
# No tenant and no bypass around the examples: the job, the rake task and the setup
# call the reset that way, and a callback that needs a tenant has to fail here too.
RSpec.describe Lalabase::Demo::Reset, :ci_guard do
  include LlmTransport

  let(:fiction) { Lalabase::Demo::Fiction }
  let(:demo_on) { true }

  around do |example|
    flag_was = ENV.fetch(Lalabase::Demo::ENV_FLAG, nil)
    package_was = ENV.delete(described_class::AI_PACKAGE_ENV)
    ENV[Lalabase::Demo::ENV_FLAG] = demo_on ? Lalabase::Demo::ENABLED_VALUE : nil
    example.run
  ensure
    ENV[Lalabase::Demo::ENV_FLAG] = flag_was
    ENV[described_class::AI_PACKAGE_ENV] = package_was
  end

  # What visitors left behind yesterday, and what the operator configured.
  let!(:visitor_organisation) { create(:organisation, name: 'Written by a visitor') }
  let!(:visitor_persona) { create(:prompt_persona, organisation: visitor_organisation) }
  let!(:visitor_file) { ActiveStorage::Blob.create_and_upload!(io: StringIO.new('a file'), filename: 'visitor.txt') }
  let!(:admin) { create(:beuser) }
  let!(:credential) { create(:ai_credential, :active, default_model: 'system-chat') }
  let(:package) do
    endpoint = create(:ai_credential, :openai_compatible, api_base: 'https://demo.example.org/eu/v1')
    create(:ai_package, :with_tiers, active: true, embedding_credential: endpoint,
                                     embedding_model: 'demo-embed', embedding_dims: 1536).tap do |choice|
      choice.default_selection_tier.update!(chat_credential: endpoint, chat_model: 'demo-chat')
    end
  end
  let!(:price_list) { create(:price_list) }
  let!(:product_knowledge) { create(:product_knowledge_entry) }
  # A kept record with a file: its attachment and blob sit in wiped tables.
  let!(:contract_terms) do
    create(:ai_credential_document, ai_credential: credential).tap do |document|
      document.file.attach(io: StringIO.new('%PDF-1.4 terms'), filename: 'terms.pdf', content_type: 'application/pdf')
    end
  end

  before { intercept_llm_transport }

  def chat(organisation)
    Lalabase::Llm::Factory.for_feature(:chat, organisation).chat(messages: [{ role: 'user', content: 'Demo' }])
  end

  def embed(organisation)
    Lalabase::Llm::Factory.for_feature(:content_indexing, organisation, space: :configured).embed(text: 'Demo')
  end

  def mark = SystemSetting.set(Lalabase::Demo::MARKER_KEY, true)

  # The world is written record by record through the actors (see world_spec.rb).
  def reset = Prosopite.pause { described_class.call }

  def stored?(blob) = blob.service.exist?(blob.key)

  describe 'with both latches' do
    before { mark }

    it 'empties what visitors wrote and builds the world again' do
      world = reset

      expect(Organisation.pluck(:id)).to match_array([world.organisation.id, world.partner.id])
      expect(User.pluck(:email)).to match_array(fiction::PEOPLE.keys.map { fiction.email(_1) } +
                                                [fiction::PARTNER[:owner][:email]])
      expect(PromptPersona.exists?(visitor_persona.id)).to be(false)
      expect(ActiveStorage::Blob.exists?(visitor_file.id)).to be(false)
      expect(stored?(visitor_file)).to be(false)
      expect(world.organisation.active_embedding_space_id).to be_nil
    end

    it 'leaves AI off without a demo choice, even with a system credential and a published package', :aggregate_failures do
      package
      world = reset

      expect { chat(world.organisation) }.to raise_error(Lalabase::Llm::AiDisabledError)
      expect { embed(world.organisation) }.to raise_error(Lalabase::Llm::AiDisabledError)
      expect(llm_requests).to be_empty
      expect(world.organisation).to have_attributes(ai_enabled: false, assistant_enabled: false, ai_package_id: nil)
      expect(world.notes).to all(have_attributes(create_embeddings: false))
    end

    shared_examples 'an unavailable demo package' do
      it 'does not activate a substitute or start a backfill', :aggregate_failures do
        ENV[described_class::AI_PACKAGE_ENV] = package.id
        world = reset

        expect { chat(world.organisation) }.to raise_error(Lalabase::Llm::AiDisabledError)
        expect { embed(world.organisation) }.to raise_error(Lalabase::Llm::AiDisabledError)
        expect(llm_requests).to be_empty
        expect(world.organisation.active_embedding_space_id).to be_nil
      end
    end

    context 'when the chosen package has been withdrawn' do
      before { package.update!(active: false) }

      include_examples 'an unavailable demo package'
    end

    context 'when the chosen package has lost its default tier' do
      before { package.default_selection_tier.destroy! }

      include_examples 'an unavailable demo package'
    end

    context 'when the chosen package has lost its embedding credential' do
      before { package.update_column(:embedding_credential_id, nil) }

      include_examples 'an unavailable demo package'
    end

    it 'gives the world the published login and uses only the chosen package for AI', :aggregate_failures do
      ENV[described_class::AI_PACKAGE_ENV] = package.id
      world = reset

      chat(world.organisation)
      embed(world.organisation)
      expect(llm_requests).to eq([['POST', 'demo.example.org', '/eu/v1/chat/completions', 'demo-chat'],
                                  ['POST', 'demo.example.org', '/eu/v1/embeddings', 'demo-embed']])
      expect(world.organisation).to have_attributes(ai_enabled: true, assistant_enabled: true,
                                                    ai_package_id: package.id, ai_package_tier_key: AiPackageTier::DEFAULT_KEY)
      expect(world.organisation.active_embedding_space_id).to be_present
      expect(world.signed_in.email).to eq(Lalabase::Demo.login_email)
      expect(world.signed_in.valid_password?(Lalabase::Demo::PASSWORD)).to be(true)
      expect(world.notes).to all(have_attributes(create_embeddings: true))
    end

    it 'keeps the configuration of the instance, the marker among it' do
      reset

      expect(Beuser.exists?(admin.id)).to be(true)
      expect(AiCredential.exists?(credential.id)).to be(true)
      expect(PriceList.exists?(price_list.id)).to be(true)
      expect(ProductKnowledgeEntry.exists?(product_knowledge.id)).to be(true)
      expect(Lalabase::Demo).to be_marked
    end

    it 'keeps the files of what it keeps' do
      blob = contract_terms.file.blob
      reset

      expect(AiCredentialDocument.find(contract_terms.id).file.blob).to eq(blob)
      expect(stored?(blob)).to be(true)
    end

    it 'brings the global personas back' do
      reset

      expect(PromptPersona.where(organisation_id: nil).pluck(:key)).to include(PromptPersona::DEFAULT_KEY)
    end

    # CASCADE would empty a kept table that references a wiped one instead of refusing.
    it 'never cascades' do
      statements = []
      callback = ->(*, payload) { statements << payload[:sql] if payload[:sql].start_with?('TRUNCATE') }
      ActiveSupport::Notifications.subscribed(callback, 'sql.active_record') { reset }

      expect(statements.size).to eq(1)
      expect(statements.first).not_to match(/CASCADE/i)
    end

    it 'still starts the embeddings when a file cannot be deleted' do
      ENV[described_class::AI_PACKAGE_ENV] = package.id
      allow_any_instance_of(ActiveStorage::Service::DiskService).to receive(:delete).and_raise(Errno::EACCES)

      world = reset
      expect(world.organisation.active_embedding_space_id).to be_present
    end

    it 'leaves yesterday in place when the world fails to build' do
      allow_any_instance_of(Lalabase::Demo::World).to receive(:build).and_raise('broken')

      expect { reset }.to raise_error('broken')
      expect(Organisation.exists?(visitor_organisation.id)).to be(true)
      expect(stored?(visitor_file)).to be(true)
    end
  end

  # What the operator's variable selects, case by case. Read without building a world:
  # each case is one condition of #demo_package, and the resets above already show that
  # the settings reach the organisation and its routes.
  describe 'the package the demo variable selects', :aggregate_failures do
    let(:now) { Time.zone.local(2026, 12, 18, 3, 0) }
    let(:without_ai) do
      { ai_provider: nil, ai_enabled: false, assistant_enabled: false, ai_package: nil,
        ai_package_tier_key: nil, ai_package_selected_at: nil }
    end

    def settings(value)
      ENV[described_class::AI_PACKAGE_ENV] = value
      described_class.new(now: now).send(:organisation_settings)
    end

    # Chat on its own credential, so one condition can fail while the other lane works.
    def separate_chat
      create(:ai_credential, :openai_compatible, purpose: 'chat', api_base: 'https://chat.example.org/v1').tap do |chat|
        package.default_selection_tier.update!(chat_credential: chat, chat_model: 'demo-chat')
      end
    end

    it 'takes the published package by its id, also with the blanks an env file leaves around it' do
      expect(settings(" #{package.id}\n")).to eq(
        ai_provider: nil, ai_enabled: true, assistant_enabled: true, ai_package: package,
        ai_package_tier_key: AiPackageTier::DEFAULT_KEY, ai_package_selected_at: now
      )
    end

    it 'leaves AI off for an id that names no package, says why in the log and keeps the reset going' do
      allow(Rails.logger).to receive(:warn)

      expect(settings('not-a-package')).to eq(without_ai)
      expect(Rails.logger).to have_received(:warn).with(a_string_including(described_class::AI_PACKAGE_ENV))
    end

    it 'does not take a package of an organisation of its own, which the operator never published' do
      package.update_column(:kind, 'custom')

      expect(settings(package.id)).to eq(without_ai)
    end

    it 'does not take a package whose default tier can no longer chat, while its indexing still works' do
      separate_chat.update_column(:enabled, false)

      expect(settings(package.id)).to eq(without_ai)
    end

    it 'does not take a package whose default tier names no chat model' do
      separate_chat.update_column(:default_model, nil)
      package.default_selection_tier.update_column(:chat_model, nil)

      expect(settings(package.id)).to eq(without_ai)
    end

    it 'does not take a package whose indexing access can no longer embed, while its chat still works' do
      separate_chat
      package.embedding_credential.update_column(:enabled, false)

      expect(settings(package.id)).to eq(without_ai)
    end
  end

  describe 'refuses and touches nothing' do
    def expect_refused
      expect { reset }.to raise_error(described_class::Refused)
      expect(Organisation.exists?(visitor_organisation.id)).to be(true)
      expect(stored?(visitor_file)).to be(true)
    end

    it 'without the marker' do
      expect_refused
    end

    context 'without the flag' do
      let(:demo_on) { false }

      it 'even with the marker' do
        mark
        expect_refused
      end
    end
  end
end
