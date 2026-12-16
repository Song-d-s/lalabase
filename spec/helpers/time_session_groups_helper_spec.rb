# frozen_string_literal: true

require 'rails_helper'

# The address and the period of an open billing (PR #483).
RSpec.describe TimeSessionGroupsHelper, type: :helper do
  describe '#billing_period_label' do
    it 'names a day once when the first and the last time fall on it' do
      first = Time.zone.local(2026, 5, 4, 8, 0)
      last = Time.zone.local(2026, 5, 4, 17, 30)

      expect(helper.billing_period_label(first, last)).to eq(I18n.l(Date.new(2026, 5, 4)))
    end

    it 'names both days when the times end on the next day' do
      first = Time.zone.local(2026, 5, 4, 23, 0)
      last = Time.zone.local(2026, 5, 5, 0, 30)

      expect(helper.billing_period_label(first, last))
        .to eq("#{I18n.l(Date.new(2026, 5, 4))} – #{I18n.l(Date.new(2026, 5, 5))}")
    end
  end

  describe '#billing_lane_path' do
    let(:organisation) { build_stubbed(:organisation) }
    let(:group) { ActsAsTenant.with_tenant(organisation) { build_stubbed(:time_session_group, organisation: organisation) } }

    # Both are the controller's (helper_method), so the view gets them from there.
    before do
      org = organisation
      helper.define_singleton_method(:current_organisation) { org }
      helper.define_singleton_method(:billing_list_state) { { 'search' => 'April', 'page' => '2' } }
    end

    def query(path) = Rack::Utils.parse_nested_query(URI(path).query)

    it 'opens the default view without naming it, beside the filtered list' do
      path = helper.billing_lane_path(group)

      expect(URI(path).path).to eq("/org/#{organisation.to_param}/time_session_groups")
      expect(query(path)).to eq('search' => 'April', 'page' => '2', 'time_session_group_id' => group.id)
    end

    %i[aggregated customer_export].each do |view|
      it "names the #{view} view" do
        expect(query(helper.billing_lane_path(group, view)))
          .to include('billing_view' => view.to_s, 'time_session_group_id' => group.id)
      end
    end

    it 'leaves the chronological view out also when it is named' do
      expect(query(helper.billing_lane_path(group, :chronological))).not_to have_key('billing_view')
    end
  end
end
