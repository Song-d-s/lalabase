# frozen_string_literal: true

require 'rails_helper'

# What:  who may dictate in an organisation: its active members, whatever their
#        role, and nobody else.
# Why:   a dictation spends the organisation's AI budget and sends a voice to the
#        service the organisation chose. Being known to the organisation is not
#        enough: a deactivated member spends nothing there any more.
RSpec.describe DictationPolicy, :ci_guard do
  let(:organisation) { create(:organisation) }
  let(:person) { create(:user) }

  def may_dictate?(place = organisation)
    ActsAsTenant.with_tenant(place) { described_class.new(person, place).create? }
  end

  def join(place, **attributes)
    ActsAsTenant.with_tenant(place) do
      role = create(:role, organisation: place)
      create(:membership, user: person, organisation: place, role: role, **attributes)
    end
  end

  it 'lets an active member, also one whose role grants nothing' do
    join(organisation)

    expect(may_dictate?).to be(true)
  end

  it 'refuses a deactivated member, a member of another organisation and nobody' do
    join(organisation, active: false)
    elsewhere = create(:organisation)
    expect(may_dictate?(elsewhere)).to be(false)
    join(elsewhere)

    expect(may_dictate?).to be(false)
    expect(may_dictate?(elsewhere)).to be(true)
    expect(described_class.new(person, organisation).create?).to be(false)
    expect { described_class.new(nil, organisation) }.to raise_error(Pundit::NotAuthorizedError)
  end
end
