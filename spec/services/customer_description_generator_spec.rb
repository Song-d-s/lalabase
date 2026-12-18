# frozen_string_literal: true

require 'rails_helper'

RSpec.describe CustomerDescriptionGenerator, type: :service do
  let!(:organisation) { create(:organisation) }
  let!(:project) do
    ActsAsTenant.with_tenant(organisation) do
      create(:project, organisation: organisation)
    end
  end
  let!(:user) do
    ActsAsTenant.with_tenant(organisation) do
      create(:user, organisation: organisation)
    end
  end
  let!(:ticket) do
    ActsAsTenant.with_tenant(organisation) do
      create(:ticket, project: project)
    end
  end
  let!(:time_session) do
    ActsAsTenant.with_tenant(organisation) do
      create(:time_session,
             organisation: organisation,
             project: project,
             ticket: ticket,
             creator: user,
             description: 'Test description',
             duration: 60) # 1 hour in minutes
    end
  end

  # Set tenant for all tests
  around do |example|
    ActsAsTenant.with_tenant(organisation) do
      example.run
    end
  end

  describe '#clean_and_truncate' do
    subject(:generator) { described_class.new(time_session) }

    context 'when text is within flexible limit' do
      it 'returns the full text' do
        text = 'Dies ist ein kurzer Satz.'
        result = generator.send(:clean_and_truncate, text)
        expect(result).to eq(text)
      end
    end

    context 'when text exceeds limit but has sentence endings' do
      it 'truncates at last complete sentence' do
        # Create text that exceeds MAX_LENGTH (250) but has sentence boundaries
        text = 'Dies ist der erste Satz. ' * 10 + 'Dies ist der letzte sehr lange Satz der abgeschnitten werden sollte.'
        result = generator.send(:clean_and_truncate, text)

        # Should end with a period (complete sentence)
        expect(result).to end_with('.')
        # Should not contain the last incomplete part
        expect(result).not_to include('abgeschnitten werden sollte')
        # Should be within flexible limit (250 * 1.2 = 300)
        expect(result.length).to be <= 300
      end

      it 'handles multiple sentence endings (., !, ?)' do
        # Create text with mixed endings that stays within flexible limit
        text = 'Erster Satz! Zweiter Satz? Dritter Satz.'
        result = generator.send(:clean_and_truncate, text)

        expect(result).to match(/[.!?]\z/)
        expect(result).to eq(text)
      end
    end

    context 'when text has no sentence endings within limit' do
      it 'falls back to hard truncate with warning' do
        # Single long sentence without periods
        text = 'Dies ist ein sehr sehr sehr langer Satz ohne Punkt oder andere Satzzeichen ' * 10

        expect(Rails.logger).to receive(:warn).with(/Could not find sentence boundary/)

        result = generator.send(:clean_and_truncate, text)
        expect(result).to end_with('...')
        expect(result.length).to be <= CustomerDescriptionGenerator::MAX_LENGTH
      end
    end

    context 'when text is nil or blank' do
      it 'returns nil for nil' do
        result = generator.send(:clean_and_truncate, nil)
        expect(result).to be_nil
      end

      it 'returns nil for blank string' do
        result = generator.send(:clean_and_truncate, '   ')
        expect(result).to be_nil
      end
    end

    context 'when text has leading/trailing quotes' do
      it 'removes surrounding quotes' do
        text = '"Dies ist ein Satz."'
        result = generator.send(:clean_and_truncate, text)
        expect(result).to eq('Dies ist ein Satz.')
      end

      it 'removes single quotes' do
        text = "'Dies ist ein Satz.'"
        result = generator.send(:clean_and_truncate, text)
        expect(result).to eq('Dies ist ein Satz.')
      end
    end

    context 'for long sessions (> 2 hours)' do
      let!(:long_time_session) do
        ActsAsTenant.with_tenant(organisation) do
          create(:time_session,
                 organisation: organisation,
                 project: project,
                 ticket: ticket,
                 creator: user,
                 description: 'Test description',
                 duration: 150) # 2.5 hours = 150 minutes
        end
      end

      subject(:long_generator) { described_class.new(long_time_session) }

      it 'allows longer text (MIN_LENGTH_FOR_LONG_SESSIONS)' do
        # Create text around 500 characters
        text = 'Dies ist ein Satz für eine lange Session. ' * 12
        result = long_generator.send(:clean_and_truncate, text)

        # Should allow up to MIN_LENGTH_FOR_LONG_SESSIONS * 1.2 = 600
        expect(result.length).to be <= 600
        expect(result).to end_with('.')
      end
    end
  end

  describe '#generate', :ci_guard, :aggregate_failures do
    subject(:generate) { described_class.new(time_session).generate }

    let(:requests) { [] }
    let(:answer) { 'Wir haben den Login-Fehler behoben.' }
    let(:status) { 200 }
    let(:reply) do
      { choices: [{ message: { content: answer }, finish_reason: 'stop' }],
        usage: { prompt_tokens: 30, completion_tokens: 12, total_tokens: 42 } }
    end

    # Intercept below the SDKs. Keep URL construction, serialisation, response
    # parsing, the factory, quota and billing real. No socket may open on a bad route.
    before do
      ActsAsTenant.current_tenant = organisation
      organisation.update!(ai_provider: 'openai', ai_access_token: 'sk-test-1234567890abcdef', preferred_chat_model: 'gpt-4.1-mini')
      # Some clients read the response inside a different fiber.
      captured = requests
      payload = reply
      code = status
      allow_any_instance_of(Net::HTTP).to receive(:connect)
      allow_any_instance_of(Net::HTTP).to receive(:transport_request) do |http, request, &block|
        body = JSON.parse(request.body || request.body_stream.read)
        captured << [request.method, http.address, request.path, body]
        response_for(code, payload, &block)
      end
    end

    def response_for(code, payload)
      raise payload if payload.is_a?(Exception)

      json = JSON.generate(payload)
      wire = "HTTP/1.1 #{code} Response\r\nContent-Type: application/json\r\nContent-Length: #{json.bytesize}\r\n\r\n#{json}"
      socket = Net::BufferedIO.new(StringIO.new(wire))
      response = Net::HTTPResponse.read_new(socket)
      response.reading_body(socket, true) { yield response }
      response
    end

    def routes
      requests.map { |method, host, path, body| [method, host, path, body['model']] }
    end

    def use_anthropic
      organisation.update!(ai_provider: 'anthropic', ai_access_token: "sk-ant-#{'a' * 95}", preferred_chat_model: 'claude-org')
      create(:ai_credential, :active, provider: 'openai')
    end

    it 'makes no request and records no usage when AI is disabled' do
      organisation.update!(ai_enabled: false)
      expect(Lalabase::Llm::Factory).not_to receive(:for_feature)
      expect(generate).to be_nil
      expect(requests).to be_empty
      expect(AiUsage.count).to eq(0)
    end

    it 'sends nothing when the quota for the selected credential is exhausted' do
      organisation.update!(ai_access_token: nil, ai_quota_credits_override: 10, ai_quota_buffer_override: 5)
      credential = create(:ai_credential, :active, provider: 'openai', included_in_quota: true)
      AiUsage.create!(organisation: organisation, provider: 'openai', ai_credential: credential,
                      credits_used: 20, used_at: Time.current)

      expect { generate }.not_to change(AiUsage, :count)
      expect(generate).to be_nil
      expect(requests).to be_empty
    end

    it 'records the chosen provider and model once for the owning organisation and session' do
      expect { generate }.to change(AiUsage, :count).by(1)
      expect(generate).to eq(answer)
      expect(AiUsage.sole).to have_attributes(organisation: organisation, subject: time_session, tokens_used: 42,
                                              provider: 'openai', model_used: 'gpt-4.1-mini', ai_credential: nil)
    end

    it 'sends one request using the chosen model without forcing a reasoning setting' do
      expect(generate).to eq(answer)
      expect(routes).to eq([['POST', 'api.openai.com', '/v1/chat/completions', 'gpt-4.1-mini']])
      expect(requests.sole.last).to include('max_tokens' => 1000)
      expect(requests.sole.last).not_to have_key('reasoning_effort')
    end

    it 'leaves the reasoning dialect and the reserve to the adapter when the organisation chooses such a model' do
      organisation.update!(preferred_chat_model: 'gpt-6-luna')
      expect(generate).to eq(answer)
      expect(routes).to eq([['POST', 'api.openai.com', '/v1/chat/completions', 'gpt-6-luna']])
      expect(requests.sole.last).to include('max_completion_tokens' => 1000 + Lalabase::Llm::OpenAiProvider::REASONING_RESERVE)
      expect(requests.sole.last.keys).not_to include('max_tokens', 'temperature', 'reasoning_effort')
    end

    it 'sends the localised system prompt and the session context as the user message' do
      expect(generate).to eq(answer)
      messages = requests.sole.last.fetch('messages')
      expect(messages.pluck('role')).to eq(%w[system user])
      expect(messages.first['content']).to eq(Lalabase::Llm::Prompts.text('customer_description.system'))
      expect(messages.last['content']).to include(ticket.title, 'Test description')
    end

    it 'skips an exhausted quota without logging an error' do
      allow(Rails.logger).to receive(:error)
      organisation.update!(ai_access_token: nil, ai_quota_credits_override: 10, ai_quota_buffer_override: 5)
      credential = create(:ai_credential, :active, provider: 'openai', included_in_quota: true)
      AiUsage.create!(organisation: organisation, provider: 'openai', ai_credential: credential,
                      credits_used: 20, used_at: Time.current)

      expect(generate).to be_nil
      expect(Rails.logger).not_to have_received(:error)
    end

    it 'routes by the customer description feature key' do
      expect(Lalabase::Llm::Factory).to receive(:for_feature).with(:customer_description, organisation).once.and_call_original
      expect(generate).to eq(answer)
      expect(routes.size).to eq(1)
    end

    context 'with an Anthropic key and a competing OpenAI system credential' do
      let(:reply) do
        { id: 'm', type: 'message', role: 'assistant', content: [{ type: 'text', text: answer }],
          stop_reason: 'end_turn', model: 'claude-org', usage: { input_tokens: 30, output_tokens: 12 } }
      end

      it 'sends only to Anthropic and bills the own-key route' do
        use_anthropic
        expect(generate).to eq(answer)
        expect(routes).to eq([['POST', 'api.anthropic.com', '/v1/messages', 'claude-org']])
        expect(requests.sole.last.keys).not_to include('reasoning_effort', 'max_completion_tokens', 'temperature')
        expect(AiUsage.sole).to have_attributes(provider: 'anthropic', model_used: 'claude-org', ai_credential: nil)
      end

      it 'resolves a queued group against the configuration at execution' do
        group = create(:time_session_group, organisation: organisation, creator: user)
        time_session.update!(time_session_group: group, customer_description: nil)
        use_anthropic

        GenerateCustomerDescriptionsJob.perform_now(time_session_group_id: group.id)

        expect(routes).to eq([['POST', 'api.anthropic.com', '/v1/messages', 'claude-org']])
        expect(time_session.reload.customer_description).to eq(answer)
        expect(AiUsage.sole.organisation).to eq(organisation)
      end
    end

    it 'uses the selected package tier, its exact endpoint and its billing credential over own and fast defaults' do
      package = create(:ai_package, :with_tiers)
      credential = create(:ai_credential, :openai_compatible, :eu_company, api_base: 'https://chat.example.org/eu/v1')
      package.tiers.find_by!(key: 'thorough').update!(chat_credential: credential, chat_model: 'package-thorough')
      package.update!(active: true)
      organisation.update!(ai_package: package.reload, ai_package_tier_key: 'thorough')

      expect(generate).to eq(answer)
      expect(routes).to eq([['POST', 'chat.example.org', '/eu/v1/chat/completions', 'package-thorough']])
      expect(AiUsage.sole).to have_attributes(provider: 'openai_compatible', model_used: 'package-thorough', ai_credential: credential)
    end

    context 'with a regional Vertex credential' do
      let(:reply) do
        { candidates: [{ content: { parts: [{ text: answer }] }, finishReason: 'STOP' }],
          usageMetadata: { promptTokenCount: 30, candidatesTokenCount: 12, totalTokenCount: 42 } }
      end

      it 'uses the configured regional path and model without a request to another provider' do
        credential = create(:ai_credential, :active, :google, default_model: 'gemini-2.5-flash')
        organisation.update!(ai_provider: 'google', ai_access_token: nil, preferred_chat_model: nil)
        allow_any_instance_of(Lalabase::Llm::GoogleVertexProvider).to receive(:fresh_access_token).and_return('synthetic-oauth')

        expect(generate).to eq(answer)
        path = '/v1/projects/lala-eu/locations/europe-west3/publishers/google/models/gemini-2.5-flash:generateContent'
        expect(routes).to eq([['POST', 'europe-west3-aiplatform.googleapis.com', path, nil]])
        expect(AiUsage.sole).to have_attributes(provider: 'google', model_used: 'gemini-2.5-flash', ai_credential: credential)
      end
    end

    context 'when the configured provider refuses authentication' do
      let(:status) { 401 }
      let(:reply) { { error: { message: 'synthetic rejection' } } }

      it 'leaves the description empty without retry or fallback' do
        expect(generate).to be_nil
        expect(routes).to eq([['POST', 'api.openai.com', '/v1/chat/completions', 'gpt-4.1-mini']])
        expect(AiUsage.count).to eq(0)
      end
    end

    context 'when the selected model is no longer served' do
      let(:status) { 404 }
      let(:reply) { { error: { message: 'Model is unavailable' } } }

      it 'logs the error class and status without the provider sentence' do
        logged = []
        allow(Rails.logger).to receive(:error) { |message| logged << message }

        expect(generate).to be_nil
        failure = logged.grep(/CustomerDescriptionGenerator failed for TimeSession #{time_session.id}/).sole
        expect(failure).to include('Lalabase::Llm::Provider::RequestRefusedError (HTTP 404)')
        expect(failure).not_to include('Model is unavailable')
      end

      it 'keeps the existing description and makes no attempt on another model or tier' do
        group = create(:time_session_group, organisation: organisation, creator: user)
        time_session.update!(time_session_group: group, customer_description: 'Existing text.')
        organisation.update!(preferred_chat_model: 'gpt-unavailable')

        result = BulkCustomerDescriptionGenerator.new(group, regenerate: true).generate_all

        expect(routes).to eq([['POST', 'api.openai.com', '/v1/chat/completions', 'gpt-unavailable']])
        expect(result).to include(failed: 1, success: 0)
        expect(time_session.reload.customer_description).to eq('Existing text.')
        expect(AiUsage.count).to eq(0)
      end
    end

    context 'when the connection times out' do
      let(:reply) { Net::ReadTimeout.new }

      it 'does not repeat the billable request in the generator' do
        expect(generate).to be_nil
        expect(routes).to eq([['POST', 'api.openai.com', '/v1/chat/completions', 'gpt-4.1-mini']])
      end
    end

    context 'when the reply consumes the budget before emitting text' do
      let(:reply) do
        { choices: [{ message: { content: nil }, finish_reason: 'length' }],
          usage: { prompt_tokens: 30, completion_tokens: 12, total_tokens: 42 } }
      end

      it 'leaves the description empty and records the billable call once' do
        expect(generate).to be_nil
        expect(routes).to eq([['POST', 'api.openai.com', '/v1/chat/completions', 'gpt-4.1-mini']])
        expect(AiUsage.sole).to have_attributes(tokens_used: 42, subject: time_session)
      end
    end
  end

  describe '#truncate_at_sentence_end' do
    subject(:generator) { described_class.new(time_session) }

    it 'finds last sentence ending within limit' do
      text = 'Erster Satz. Zweiter Satz. Dritter Satz.'
      result = generator.send(:truncate_at_sentence_end, text, 27)

      # Should include first two sentences (up to position 26)
      expect(result).to eq('Erster Satz. Zweiter Satz.')
    end

    it 'returns nil when no sentence ending found' do
      text = 'Ein langer Satz ohne Punkt'
      result = generator.send(:truncate_at_sentence_end, text, 15)

      expect(result).to be_nil
    end

    it 'returns original text if within limit' do
      text = 'Kurzer Satz.'
      result = generator.send(:truncate_at_sentence_end, text, 100)

      expect(result).to eq(text)
    end

    it 'handles exclamation marks' do
      text = 'Wichtig! Noch wichtiger! Zu lang.'
      result = generator.send(:truncate_at_sentence_end, text, 25)

      # Should include first two sentences (up to position 24)
      expect(result).to eq('Wichtig! Noch wichtiger!')
    end

    it 'handles question marks' do
      text = 'Frage eins? Frage zwei? Frage drei?'
      result = generator.send(:truncate_at_sentence_end, text, 24)

      # Should include first two sentences
      expect(result).to eq('Frage eins? Frage zwei?')
    end

    it 'avoids very short truncations (abbreviation protection)' do
      text = 'z.B. dies ist ein Beispiel. Hier ist ein weiterer Satz.'
      # If it would truncate at "z.B." (position 3), it should skip to next sentence
      result = generator.send(:truncate_at_sentence_end, text, 30)

      # Should skip the abbreviation and go to the next real sentence
      expect(result.length).to be > 10
    end
  end
end
