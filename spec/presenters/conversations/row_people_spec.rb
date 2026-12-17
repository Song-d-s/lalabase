# frozen_string_literal: true

require 'rails_helper'

# What:  Conversations::RowPeople, the people a row of a list of conversations shows
#        beside its subject: the first two others in the order they came, and how many
#        more there are.
# Why:   the row leaves the author out of its last line only where the row already
#        names that one person (#sole_counterpart?), and the counts decide whether
#        "n more" is said. Each boundary (one, two, three others) is a different row.
# How:   .new with plain accounts for the counts; .for_list with real accounts and
#        plain stand-ins for the two kinds of conversation (both answer #people).
RSpec.describe Conversations::RowPeople do
  let(:ada) { build_stubbed(:user) }
  let(:ben) { build_stubbed(:user) }
  let(:cleo) { build_stubbed(:user) }

  describe '.new' do
    it 'pictures nobody and counts nobody without others' do
      people = described_class.new([])

      expect([people.pictured, people.remaining]).to eq([[], 0])
      expect(people.sole_counterpart?(nil)).to be(false)
    end

    it 'names one other person as the sole counterpart, and only that person' do
      people = described_class.new([ada])

      expect([people.pictured, people.remaining]).to eq([[ada], 0])
      expect(people.sole_counterpart?(ada)).to be(true)
      expect(people.sole_counterpart?(ben)).to be(false)
      expect(people.sole_counterpart?(nil)).to be(false)
    end

    it 'pictures two others without a rest and names neither as the sole counterpart' do
      people = described_class.new([ada, ben])

      expect([people.pictured, people.remaining]).to eq([[ada, ben], 0])
      expect(people.sole_counterpart?(ada)).to be(false)
    end

    it 'pictures the first two of three others and counts the third' do
      people = described_class.new([ada, ben, cleo])

      expect([people.pictured, people.remaining]).to eq([[ada, ben], 1])
    end
  end

  describe '.for_list' do
    let(:viewer) { create(:user) }
    let(:first) { create(:user) }
    let(:second) { create(:user) }
    let(:third) { create(:user) }

    def conversation(id, people) = Struct.new(:id, :people).new(id, people)

    it 'leaves the viewer out by id, keeps the order and keys the rows by conversation' do
      rows = described_class.for_list([conversation('a', [first, User.find(viewer.id), second]),
                                       conversation('b', [viewer])], viewer: viewer)

      expect(rows.keys).to eq(%w[a b])
      expect(rows['a'].pictured).to eq([first, second])
      expect(rows['b'].pictured).to be_empty
    end

    it 'loads the pictures of the pictured people only' do
      ids = [first, second, third].map(&:id)
      shown = User.where(id: ids).index_by(&:id).values_at(*ids)
      rows = described_class.for_list([conversation('a', shown)], viewer: viewer)

      expect(rows['a'].remaining).to eq(1)
      expect(shown.map { |user| user.association(:avatar_attachment).loaded? }).to eq([true, true, false])
    end
  end
end
