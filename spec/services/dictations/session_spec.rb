# frozen_string_literal: true

require 'rails_helper'

# One dictation against a service that speaks the real protocol over a real socket
# (spec/support/fake_speech_service.rb): the order of the events, the words, every
# way it can end, what it costs, and that nothing anybody said reaches the log.
RSpec.describe Dictations::Session, :ci_guard do
  let(:organisation) { create(:organisation, ai_enabled: true) }
  let(:user) { create(:user) }
  let!(:credential) { create(:ai_credential, :speech) }
  let(:service) { FakeSpeechService.new(words: ['Guten', ' Morgen', ' Bert']) }
  # What the page is told, as it is told.
  let(:events) { Queue.new }
  let(:heard) { [] }

  before { stub_const('Lalabase::Speech::MistralProtocol::ADDRESS', service.address) }

  after do
    @session&.cancel
    @session&.join(5)
    service.stop
  end

  def recipient
    Lalabase::Llm::Factory.speech_recipient(organisation).key
  end

  def open_session(**options)
    @session = described_class.open(organisation: organisation, user: user, recipient: recipient, **options) { |event| events << event }
    @session.start
    @session
  end

  # The next event of this kind; the ones before it are kept in `heard`.
  def wait_for(kind, seconds: 5)
    loop do
      event = events.pop(timeout: seconds)
      raise "no #{kind} event; heard #{heard.inspect}" unless event

      heard << event
      return event if event[:event] == kind
    end
  end

  # A tenth of a second at 16 kHz.
  def piece(byte = "\x01")
    Base64.strict_encode64(byte * 3200)
  end

  def spoken
    heard.select { |event| event[:event] == 'text' }.pluck(:text).join
  end

  def usage
    AiUsage.where(organisation: organisation, action: 'dictation')
  end

  describe 'a dictation' do
    it 'says when to speak, hands the words back while somebody speaks, and the last ones after the end' do
      session = open_session

      expect(wait_for('ready')).to eq(event: 'ready', sample_rate: 16_000)
      session.audio(0, piece)
      expect(wait_for('text')[:text]).to eq('Guten')
      session.audio(1, piece)
      expect(wait_for('text')[:text]).to eq(' Morgen')
      session.finish(2)

      expect(wait_for('ended')).to eq(event: 'ended', reason: 'done')
      expect(spoken).to eq('Guten Morgen Bert')
    end

    it 'speaks to the service with the key and the model of the credential' do
      open_session
      wait_for('ready')

      expect(service.requests.sole).to eq(path: '/v1/audio/transcriptions/realtime?model=voxtral-mini-transcribe-realtime-3',
                                          authorization: 'Bearer speech-token-1234567890')
    end

    it 'passes the audio on in the order it was spoken, whatever order it came in' do
      session = open_session
      wait_for('ready')
      session.audio(1, piece("\x02"))
      session.audio(2, piece("\x03"))
      session.audio(0, piece("\x01"))
      session.finish(3)
      wait_for('ended')

      expect(service.audio).to eq(("\x01" * 3200) + ("\x02" * 3200) + ("\x03" * 3200))
    end

    it 'waits a moment for audio that is still on its way when the person has stopped' do
      session = open_session
      wait_for('ready')
      session.audio(0, piece)
      session.finish(2)
      session.audio(1, piece("\x02"))

      expect(wait_for('ended')[:reason]).to eq('done')
      expect(service.audio.bytesize).to eq(6400)
    end

    it 'ends without the missing piece when it never comes' do
      stub_const("#{described_class}::LATE_AUDIO_SECONDS", 0.1)
      session = open_session
      wait_for('ready')
      session.audio(0, piece)
      session.finish(5)

      expect(wait_for('ended')[:reason]).to eq('done')
      expect(spoken).to eq('Guten Morgen Bert')
    end

    it 'is over at once when nothing was said' do
      session = open_session
      wait_for('ready')
      session.finish(0)

      expect(wait_for('ended')[:reason]).to eq('done')
      expect(session.join(5)).to be_truthy
      expect(usage).to be_empty
    end

    it 'tells a page that threw it away nothing more' do
      session = open_session
      wait_for('ready')
      session.cancel
      expect(session.join(5)).to be_truthy

      expect(events).to be_empty
    end
  end

  describe 'what it costs' do
    it 'books one row with the seconds of audio, the price of the credential and a credit per started minute' do
      stub_const("#{described_class}::HEAD_START_SECONDS", 120)
      session = open_session
      wait_for('ready')
      # 61 pieces of a second.
      second = Base64.strict_encode64("\x01" * 32_000)
      61.times { |number| session.audio(number, second) }
      session.finish(61)
      wait_for('ended')
      session.join(5)

      expect(usage.sole).to have_attributes(provider: 'openai_compatible', user: user, ai_credential_id: credential.id,
                                            model_used: 'voxtral-mini-transcribe-realtime-3', tokens_used: 0, credits_used: 2)
      expect(usage.sole.cost_cents).to eq(BigDecimal('0.61'))
      expect(usage.sole.metadata).to include('audio_seconds' => 61.0)
    end

    it 'books what the service was sent also when the person threw the dictation away' do
      session = open_session
      wait_for('ready')
      session.audio(0, piece)
      wait_for('text')
      session.cancel
      session.join(5)

      expect(usage.sole).to have_attributes(credits_used: 1)
    end

    it 'gives the place back, whatever happened' do
      session = open_session
      expect(Dictations::Slots.held(user.id)).to eq(1)
      session.cancel
      session.join(5)

      expect(Dictations::Slots.held(user.id)).to eq(0)
    end
  end

  describe 'what ends it' do
    def shorten(limit, seconds)
      stub_const("#{described_class}::#{limit}", seconds)
    end

    it 'ends after its longest time, with the last words' do
      shorten(:MAX_SECONDS, 0.2)
      session = open_session
      wait_for('ready')
      session.audio(0, piece)

      expect(wait_for('ended')[:reason]).to eq('max_duration')
      expect(spoken).to eq('Guten Morgen Bert')
    end

    it 'ends when nobody says a word' do
      shorten(:SILENCE_SECONDS, 0.2)
      open_session
      wait_for('ready')

      expect(wait_for('ended')[:reason]).to eq('silence')
    end

    it 'ends when the page sends nothing any more' do
      shorten(:STARVED_SECONDS, 0.2)
      session = open_session
      wait_for('ready')
      session.audio(0, piece)

      expect(wait_for('ended')[:reason]).to eq('no_audio')
    end

    it 'ends when more audio comes than time has passed' do
      shorten(:HEAD_START_SECONDS, 0.2)
      session = open_session
      wait_for('ready')
      5.times { |number| session.audio(number, piece) }

      expect(wait_for('ended')[:reason]).to eq('failed')
    end

    it 'ends on audio that is none' do
      session = open_session
      wait_for('ready')
      session.audio(0, 'no audio')

      expect(wait_for('ended')[:reason]).to eq('failed')
    end
  end

  describe 'a service that does not do its part' do
    it 'ends when the service hangs up in the middle, and keeps the words until then' do
      service.stop
      dropping = FakeSpeechService.new(words: ['Guten'], hang_up_after: 2)
      stub_const('Lalabase::Speech::MistralProtocol::ADDRESS', dropping.address)
      session = open_session
      wait_for('ready')
      session.audio(0, piece)
      wait_for('text')
      session.audio(1, piece)

      expect(wait_for('ended')[:reason]).to eq('failed')
      expect(spoken).to eq('Guten')
    ensure
      dropping&.stop
    end

    { 401 => 'rejected', 403 => 'rejected', 404 => 'rejected', 429 => 'failed', 500 => 'failed' }.each do |status, reason|
      it "answers #{reason} when it is turned away with #{status}" do
        refusing = FakeSpeechService.new(status: status)
        stub_const('Lalabase::Speech::MistralProtocol::ADDRESS', refusing.address)
        open_session

        expect(wait_for('ended')[:reason]).to eq(reason)
      ensure
        refusing&.stop
      end
    end

    it 'ends when nobody answers at its address' do
      service.stop
      open_session

      expect(wait_for('ended')[:reason]).to eq('failed')
    end

    it 'ends when it opens and never says that it is ready' do
      stub_const("#{described_class}::READY_SECONDS", 0.2)
      mute = FakeSpeechService.new(silent: true)
      stub_const('Lalabase::Speech::MistralProtocol::ADDRESS', mute.address)
      open_session

      expect(wait_for('ended')[:reason]).to eq('failed')
    ensure
      mute&.stop
    end
  end

  describe 'what it refuses before anybody speaks' do
    def refusal(**options)
      open_session(**options)
      nil
    rescue Dictations::Refused => e
      e.reason
    end

    it 'refuses an organisation without live speech recognition, and connects to nobody' do
      credential.update!(enabled: false)

      expect(refusal_with_key('any')).to eq(:unavailable)
      expect(service.requests).to be_empty
    end

    it 'refuses an organisation that has not switched its AI on' do
      key = recipient
      organisation.update!(ai_enabled: false)

      expect(refusal_with_key(key)).to eq(:unavailable)
    end

    it 'refuses when the page named another service to the person' do
      key = recipient
      credential.update!(display_name: 'Somebody else')

      expect(refusal_with_key(key)).to eq(:recipient_changed)
      expect(refusal_with_key(nil)).to eq(:recipient_changed)
    end

    it 'refuses when the budget of the month is used up' do
      allow(Lalabase::Llm::QuotaLedger).to receive(:for).and_return(instance_double(Lalabase::Llm::QuotaLedger, hard_exhausted?: true))

      expect(refusal).to eq(:quota_exceeded)
    end

    it 'refuses a third dictation of one person at once' do
      others = Prosopite.pause { Array.new(2) { open_session } }
      expect(refusal).to eq(:busy)
    ensure
      others&.each(&:cancel)
      others&.each { |session| session.join(5) }
    end

    # The process would count the place as taken until it ends.
    it 'gives the place back when a dictation cannot even be put together' do
      allow(IO).to receive(:pipe).and_raise(Errno::EMFILE)

      expect { open_session }.to raise_error(Errno::EMFILE)
      expect(Dictations::Slots.held(user.id)).to eq(0)
    end

    def refusal_with_key(key)
      described_class.open(organisation: Organisation.find(organisation.id), user: user, recipient: key) { nil }
      nil
    rescue Dictations::Refused => e
      e.reason
    end
  end

  describe 'the log' do
    let(:lines) { StringIO.new }

    it 'holds no word and no sentence of the service, also when the service fails' do
      allow(Rails).to receive(:logger).and_return(ActiveSupport::Logger.new(lines, level: :debug))
      failing = FakeSpeechService.new(words: ['Guten'], error_after: 2)
      stub_const('Lalabase::Speech::MistralProtocol::ADDRESS', failing.address)
      session = open_session
      wait_for('ready')
      session.audio(0, piece)
      wait_for('text')
      session.audio(1, piece)
      wait_for('ended')
      session.join(5)

      expect(heard.last[:reason]).to eq('failed')
      expect(lines.string).to include('code "overloaded"')
      expect(lines.string).not_to include('what was said')
      expect(lines.string).not_to include('Guten')
      expect(lines.string).not_to include('speech-token')
    ensure
      failing&.stop
    end
  end
end
