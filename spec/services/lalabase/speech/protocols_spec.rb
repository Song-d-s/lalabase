# frozen_string_literal: true

require 'rails_helper'

# Which service for live speech recognition an access reaches, and what the two
# services say and hear (pure: no socket).
RSpec.describe Lalabase::Speech::Protocols do
  def service(provider, api_base = nil)
    described_class.for(provider: provider, api_base: api_base)
  end

  it 'knows Mistral by its host on the openai_compatible rail' do
    expect(service('openai_compatible', 'https://api.mistral.ai/v1')).to eq(Lalabase::Speech::MistralProtocol)
    expect(service('openai_compatible', ' https://API.mistral.ai ')).to eq(Lalabase::Speech::MistralProtocol)
  end

  it 'knows OpenAI by its provider, with its own address or none' do
    expect(service('openai')).to eq(Lalabase::Speech::OpenAiProtocol)
    expect(service('openai', '')).to eq(Lalabase::Speech::OpenAiProtocol)
    expect(service('openai', 'https://api.openai.com/v1')).to eq(Lalabase::Speech::OpenAiProtocol)
  end

  it 'answers none for every other access, also for a host that only looks like one' do
    ['https://openai.inference.example.com/v1', 'https://api.mistral.ai.example.com/v1', 'https://example.com/api.mistral.ai',
     'http://127.0.0.1:11434/v1', 'not an address', '', nil].each do |address|
      expect(service('openai_compatible', address)).to be_nil, address.inspect
    end
    expect(service('openai', 'https://llm.example.com/v1')).to be_nil
    expect(service('anthropic')).to be_nil
    expect(service('google')).to be_nil
    expect(service(nil)).to be_nil
  end

  it 'connects to an encrypted address of the very host it was matched by' do
    described_class::ALL.each do |protocol|
      address = URI.parse(protocol.new(model: protocol.default_model).address)
      expect([address.scheme, address.host]).to eq(['wss', protocol::HOST])
    end
  end

  describe Lalabase::Speech::MistralProtocol do
    subject(:wire) { described_class.new(model: 'voxtral & co') }

    it 'names the model in the address, encoded' do
      expect(wire.address).to end_with('/v1/audio/transcriptions/realtime?model=voxtral+%26+co')
    end

    it 'answers the greeting with its settings and is ready' do
      reading = wire.read({ type: 'session.created' }.to_json)

      expect(reading.kind).to eq(:ready)
      settings = JSON.parse(reading.replies.sole)
      expect(settings['type']).to eq('session.update')
      expect(settings.dig('session', 'audio_format')).to eq('encoding' => 'pcm_s16le', 'sample_rate' => 16_000)
      expect(settings['session']).not_to have_key('language')
    end

    it 'reads the words with the spaces they bring, and the end' do
      expect(wire.read({ type: 'transcription.text.delta', text: ' Morgen' }.to_json).text).to eq(' Morgen')
      expect(wire.read({ type: 'transcription.done', text: 'Guten Morgen' }.to_json)).to have_attributes(kind: :done, text: nil)
    end

    it 'says the code of an error and never its sentence' do
      reading = wire.read({ type: 'error', error: { code: 'overloaded', message: 'Guten Morgen' } }.to_json)

      expect(reading).to have_attributes(kind: :failed, code: 'overloaded')
      expect(reading.inspect).not_to include('Guten Morgen')
    end

    it 'sends audio as base64 and ends it with a flush and an end' do
      expect(JSON.parse(wire.audio("\x01\x02"))).to eq('type' => 'input_audio.append', 'audio' => 'AQI=')
      expect(wire.finish.map { |message| JSON.parse(message)['type'] }).to eq(%w[input_audio.flush input_audio.end])
    end
  end

  describe Lalabase::Speech::OpenAiProtocol do
    subject(:wire) { described_class.new(model: 'gpt-live-transcribe') }

    def piece(text, item: 'one')
      wire.read({ type: 'conversation.item.input_audio_transcription.delta', item_id: item, delta: text }.to_json)
    end

    def completed(text, item: 'one')
      wire.read({ type: 'conversation.item.input_audio_transcription.completed', item_id: item, transcript: text }.to_json)
    end

    it 'sends its settings on the greeting and is ready only once they are taken' do
      greeting = wire.read({ type: 'session.created' }.to_json)

      expect(greeting.kind).to eq(:nothing)
      input = JSON.parse(greeting.replies.sole).dig('session', 'audio', 'input')
      expect(input).to eq('format' => { 'type' => 'audio/pcm', 'rate' => 24_000 },
                          'transcription' => { 'model' => 'gpt-live-transcribe' }, 'turn_detection' => nil)
      expect(wire.read({ type: 'session.updated' }.to_json).kind).to eq(:ready)
    end

    it 'does not write the whole text again after its pieces' do
      expect(piece('Guten').text).to eq('Guten')
      expect(completed('Guten Morgen')).to have_attributes(kind: :done, text: nil)
    end

    it 'writes the whole text of a turn that came without any piece' do
      expect(completed('Guten Morgen')).to have_attributes(kind: :done, text: 'Guten Morgen')
    end

    it 'takes an error for the end once the person has ended the turn, and for a failure before' do
      too_short = { type: 'error', error: { code: 'input_audio_buffer_commit_empty' } }.to_json

      expect(wire.read(too_short).kind).to eq(:failed)
      expect(wire.finish.map { |message| JSON.parse(message)['type'] }).to eq(%w[input_audio_buffer.commit])
      expect(wire.read(too_short).kind).to eq(:done)
    end
  end

  it 'reads nothing into a message it does not know' do
    described_class::ALL.each do |protocol|
      wire = protocol.new(model: 'm')
      ['{', '[]', '"text"', '{}', { type: 'ping' }.to_json].each do |message|
        expect(wire.read(message)).to have_attributes(kind: :nothing, replies: []), message
      end
    end
  end
end
