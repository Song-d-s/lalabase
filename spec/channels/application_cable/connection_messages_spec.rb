# frozen_string_literal: true

require 'rails_helper'

# What:  messages of a page that come after its socket or its subscription is gone.
# Why:   Action Cable drops them and prints each one into the log, whole, at error
#        level. For a dictation that is a piece of somebody's voice, and it happens
#        whenever a page is closed while somebody speaks. If this spec goes red after
#        an update of Rails, the lines of Action Cable have moved: read
#        ActionCable::Connection::Base#dispatch_websocket_message and
#        Subscriptions#execute_command before changing anything.
RSpec.describe ApplicationCable::Connection, :ci_guard do
  subject(:connection) { described_class.new(ActionCable.server, Rack::MockRequest.env_for('/cable')) }

  let(:lines) { StringIO.new }
  let(:identifier) { { channel: 'DictationChannel', dictation: 'one' }.to_json }
  let(:message) { { command: 'message', identifier: identifier, data: { action: 'audio', pcm: 'AQIDBA==' }.to_json }.to_json }
  let(:alive) { true }

  before do
    connection.instance_variable_set(:@logger, ActiveSupport::Logger.new(lines, level: :debug))
    allow(connection.send(:websocket)).to receive(:alive?) { alive }
  end

  it 'drops a message for a subscription that is gone without a word about it' do
    connection.dispatch_websocket_message(message)

    expect(lines.string).to eq('')
  end

  context 'when the socket is closed' do
    let(:alive) { false }

    it 'drops a message without a word about it' do
      connection.dispatch_websocket_message(message)

      expect(lines.string).to eq('')
    end
  end

  it 'passes a message on to a subscription that is there' do
    channel = instance_double(ActionCable::Channel::Base, perform_action: nil)
    connection.subscriptions.instance_variable_get(:@subscriptions)[identifier] = channel
    connection.dispatch_websocket_message(message)

    expect(channel).to have_received(:perform_action).with({ 'action' => 'audio', 'pcm' => 'AQIDBA==' })
  end

  it 'still says when a page sends a command nobody knows' do
    connection.dispatch_websocket_message({ command: 'dance' }.to_json)

    expect(lines.string).to include('Received unrecognized command')
  end
end
