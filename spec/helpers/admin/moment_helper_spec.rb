# frozen_string_literal: true

require 'rails_helper'

# A moment in the admin area: how long ago within one day, the date before that.
RSpec.describe Admin::MomentHelper, type: :helper do
  include ActiveSupport::Testing::TimeHelpers

  around { |example| freeze_time { example.run } }

  it 'says how long ago, one day back included' do
    expect(helper.admin_moment(1.day.ago)).to eq('vor einem Tag')
    expect(helper.admin_moment(2.minutes.ago)).to eq('vor 2 Minuten')
  end

  it 'names the date from the moment before that' do
    moment = 1.day.ago - 1.second

    expect(helper.admin_moment(moment)).to eq(I18n.l(moment.to_date))
  end
end
