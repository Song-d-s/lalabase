# frozen_string_literal: true

require 'rails_helper'

# What:  who may dictate over the cable connection of a page (DictationChannel),
#        what a page hears, and what of it all reaches the log.
# Why:   a dictation opens a connection to an outside service on the account of
#        the organisation the page names, and carries somebody's voice. A cable
#        connection outlives a sign-out and the end of a membership, and no
#        request filter of the application sees what comes over it.
RSpec.describe DictationChannel, :ci_guard, type: :channel do
  let(:organisation) { create(:organisation, ai_enabled: true) }
  let(:ada) { member('Ada') }
  let(:service) { FakeSpeechService.new(words: ['Guten', ' Morgen']) }
  let(:recipient) { Lalabase::Llm::Factory.speech_recipient(organisation).key }

  before do
    create(:ai_credential, :speech)
    stub_const('Lalabase::Speech::MistralProtocol::ADDRESS', service.address)
  end

  after do
    subscription&.unsubscribe_from_channel
    session = subscription&.instance_variable_get(:@session)
    session&.join(5)
    service.stop
  end

  def member(first_name, of: organisation, active: true)
    ActsAsTenant.with_tenant(of) do
      create(:user, first_name: first_name).tap do |user|
        create(:membership, user: user, organisation: of, role: create(:role, organisation: of), active: active)
      end
    end
  end

  def dictate_as(user, **params)
    stub_connection current_user: user
    subscribe(organisation_id: organisation.id, recipient: recipient, dictation: 'one', **params)
  end

  # The events the page was sent so far, oldest first.
  def told
    connection.transmissions.filter_map { |line| line['message'] if line.key?('message') }
  end

  def wait_until_told(event, seconds: 5)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
    until (line = told.detect { |message| message['event'] == event })
      raise "never told #{event}; told #{told.inspect}" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

      sleep 0.01
    end
    line
  end

  def piece
    Base64.strict_encode64("\x01" * 3200)
  end

  it 'takes the audio of a member and tells the words to this page alone' do
    dictate_as(ada)
    expect(subscription).to be_confirmed
    expect(subscription).not_to have_streams

    expect(wait_until_told('ready')).to include('sample_rate' => 16_000)
    perform :audio, number: 0, pcm: piece
    expect(wait_until_told('text')).to include('text' => 'Guten')
    perform :finish, count: 1
    expect(wait_until_told('ended')).to include('reason' => 'done')
    expect(told.select { |message| message['event'] == 'text' }.pluck('text').join).to eq('Guten Morgen')
  end

  it 'ends when the page is gone' do
    dictate_as(ada)
    wait_until_told('ready')
    unsubscribe

    expect(subscription.instance_variable_get(:@session).join(5)).to be_truthy
    expect(Dictations::Slots.held(ada.id)).to eq(0)
  end

  it 'ends when the person throws it away' do
    dictate_as(ada)
    wait_until_told('ready')
    perform :cancel

    expect(subscription.instance_variable_get(:@session).join(5)).to be_truthy
  end

  # The page would say "speak now" until its own clock runs out.
  it 'tells the page at once when the start fails for a reason nobody foresaw' do
    key = recipient
    allow(Dictations::Session).to receive(:open).and_raise(Errno::EMFILE)
    dictate_as(ada, recipient: key)

    expect(subscription).to be_rejected
    expect(told).to eq([{ 'event' => 'ended', 'reason' => 'failed' }])
  end

  describe 'who is refused, with one answer for all of them' do
    def expect_refusal(reason = 'unavailable')
      expect(subscription).to be_rejected
      expect(told).to eq([{ 'event' => 'refused', 'reason' => reason }])
      expect(service.requests).to be_empty
    end

    it 'refuses somebody who is no member of the organisation' do
      dictate_as(member('Ben', of: create(:organisation)))

      expect_refusal
    end

    it 'refuses a member who was deactivated' do
      dictate_as(member('Cleo', active: false))

      expect_refusal
    end

    it 'refuses a session that was signed out elsewhere' do
      signed_in = User.find(ada.id)
      ada.update!(session_version: ada.session_version + 1)
      dictate_as(signed_in)

      expect_refusal
    end

    it 'refuses an organisation nobody named, or that does not exist' do
      [nil, '', 'not an id', SecureRandom.uuid, { 'id' => organisation.id }].each do |id|
        Prosopite.pause { dictate_as(ada, organisation_id: id) }

        expect_refusal
      end
    end

    it 'refuses an organisation whose AI is off' do
      key = recipient
      organisation.update!(ai_enabled: false)
      dictate_as(ada, recipient: key)

      expect_refusal
    end

    it 'refuses a page that named another service to the person' do
      dictate_as(ada, recipient: 'another')

      expect_refusal('recipient_changed')
    end

    it 'refuses everybody in the public demo' do
      key = recipient
      allow(Lalabase::Demo).to receive(:enabled?).and_return(true)
      dictate_as(ada, recipient: key)

      expect_refusal
    end
  end

  describe 'the log' do
    let(:lines) { StringIO.new }
    let(:logger) { ActiveSupport::TaggedLogging.new(ActiveSupport::Logger.new(lines, level: :debug)) }

    it 'holds neither the audio nor the words, at the lowest level' do
      stub_connection current_user: ada
      allow(connection).to receive_messages(logger: logger, config: ActionCable.server.config)
      allow(Rails).to receive(:logger).and_return(logger)
      subscribe(organisation_id: organisation.id, recipient: recipient, dictation: 'one')
      wait_until_told('ready')
      perform :audio, number: 0, pcm: piece
      wait_until_told('text')
      perform :audio, number: 1, pcm: 'a piece nobody can decode'
      wait_until_told('ended')

      expect(lines.string).to include('DictationChannel#audio', 'FILTERED')
      expect(lines.string).not_to include(piece.first(40))
      expect(lines.string).not_to include('a piece nobody can decode')
      expect(lines.string).not_to include('Guten')
    end

    it 'names the error of an action that raised, and not what it was sent' do
      stub_connection current_user: ada
      allow(Rails).to receive(:logger).and_return(logger)
      subscribe(organisation_id: organisation.id, recipient: recipient, dictation: 'one')
      wait_until_told('ready')
      allow(subscription.instance_variable_get(:@session)).to receive(:audio).and_raise("could not take #{piece}")
      perform :audio, number: 0, pcm: piece

      expect(lines.string).to include('DictationChannel: RuntimeError')
      expect(lines.string).not_to include(piece.first(40))
    end
  end
end
