# frozen_string_literal: true

require 'rails_helper'

# How many dictations one person and one process may run at once.
RSpec.describe Dictations::Slots do
  let(:taken) { [] }

  after { taken.each { |id| described_class.release(id) } }

  def take(id)
    described_class.take(id).tap { |given| taken << id if given }
  end

  it 'gives a person two places and a third only when one is given back' do
    expect([take('ada'), take('ada'), take('ada')]).to eq([true, true, false])
    expect(take('ben')).to be(true)

    described_class.release(taken.delete_at(taken.index('ada')))
    expect(take('ada')).to be(true)
  end

  it 'has an end for the whole process' do
    stub_const('Dictations::Slots::PER_PROCESS', 3)

    expect([take('a'), take('b'), take('c'), take('d')]).to eq([true, true, true, false])
  end

  it 'remembers nobody who holds no place' do
    take('ada')
    described_class.release(taken.pop)

    expect(described_class.held('ada')).to eq(0)
  end
end
