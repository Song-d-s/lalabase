# frozen_string_literal: true

require 'rails_helper'

# The audio of a dictation in the order it was spoken, whatever order it arrives in.
RSpec.describe Dictations::IncomingAudio do
  subject(:incoming) { described_class.new(bytes_per_second: 32) }

  def encoded(bytes)
    Base64.strict_encode64(bytes)
  end

  it 'hands a piece on at once when nothing before it is missing' do
    expect(incoming.take(0, encoded('aa'))).to eq(['aa'])
    expect(incoming.take(1, encoded('bb'))).to eq(['bb'])
  end

  it 'keeps a piece that came too early until the one before it is there' do
    expect(incoming.take(1, encoded('bb'))).to eq([])
    expect(incoming.take(2, encoded('cc'))).to eq([])
    expect(incoming.seconds).to eq(0)
    expect(incoming.take(0, encoded('aa'))).to eq(%w[aa bb cc])
    expect(incoming.seconds).to eq(6 / 32.0)
  end

  it 'knows up to which piece everything came through' do
    incoming.take(0, encoded('aa'))
    incoming.take(2, encoded('cc'))

    expect(incoming.complete_to?(1)).to be(true)
    expect(incoming.complete_to?(2)).to be(false)
    expect(incoming.complete_to?(0)).to be(true)
  end

  it 'takes a piece of one second and none that is longer' do
    expect(incoming.take(0, encoded('a' * 32)).sole.bytesize).to eq(32)
    expect { incoming.take(1, encoded('a' * 34)) }.to raise_error(described_class::Invalid)
    expect { incoming.take(1, 'A' * 1_000_000) }.to raise_error(described_class::Invalid)
  end

  it 'refuses a number that is none, was there already or lies far ahead' do
    incoming.take(0, encoded('aa'))

    [0, -1, '1', 1.5, nil, 1 + described_class::MAX_WAITING].each do |number|
      expect { incoming.take(number, encoded('aa')) }.to raise_error(described_class::Invalid), number.inspect
    end
    expect(incoming.take(described_class::MAX_WAITING, encoded('zz'))).to eq([])
  end

  it 'refuses half a sample, nothing, and what is no base64, without repeating it' do
    ['', encoded('a'), 'not base64!', nil, 7, %w[a]].each do |piece|
      expect { incoming.take(0, piece) }.to raise_error(described_class::Invalid) { |error|
        expect(error.message).not_to include('not base64!')
      }
    end
  end
end
