# frozen_string_literal: true

require 'rails_helper'

# What:  ConversationsHelper#conversation_compact_time, the short time of a row in a
#        narrow list of conversations (a phone, or the list beside an open conversation).
# Why:   three cases and two boundaries: the clock for today only, the day without the
#        year from yesterday back to the first of January, and the full date before.
# How:   a fixed "now" in the helper's zone, the German formats.
RSpec.describe ConversationsHelper, type: :helper do
  include ActiveSupport::Testing::TimeHelpers

  before { helper.extend(PeopleHelper) }

  around do |example|
    I18n.with_locale(:de) { travel_to(Time.zone.local(2026, 6, 15, 12, 0)) { example.run } }
  end

  it 'shows the clock for a message of today, also at its first minute' do
    expect(helper.conversation_compact_time(Time.zone.local(2026, 6, 15, 8, 5))).to eq('08:05')
    expect(helper.conversation_compact_time(Time.zone.local(2026, 6, 15, 0, 0))).to eq('00:00')
  end

  it 'shows the day without the year from yesterday to the first of January' do
    expect(helper.conversation_compact_time(Time.zone.local(2026, 6, 14, 23, 59))).to eq('14.06.')
    expect(helper.conversation_compact_time(Time.zone.local(2026, 1, 1, 0, 0))).to eq('01.01.')
  end

  it 'shows the full date for a message of an earlier year' do
    expect(helper.conversation_compact_time(Time.zone.local(2025, 12, 31, 23, 59))).to eq('31.12.2025')
  end
end
