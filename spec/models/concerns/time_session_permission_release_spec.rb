# frozen_string_literal: true

require 'rails_helper'

# TimeSessionPermissionRelease: the end of a membership ends the person's time
# rights in that organisation's projects, and nothing else. It runs on both
# twins of the memberships table: the members page destroys a ::Membership, the
# backend (an operator's removal, an erasure) an Admin::Membership. Until
# 2026-12-17 the callback stood in ::Membership alone.
RSpec.describe TimeSessionPermissionRelease, :ci_guard, type: :model do
  let(:organisation) { create(:organisation) }
  let(:elsewhere) { create(:organisation) }
  let(:member) { create(:user) }
  let(:colleague) { create(:user) }
  let(:project) { ActsAsTenant.with_tenant(organisation) { create(:project, organisation: organisation) } }
  let(:foreign_project) { ActsAsTenant.with_tenant(elsewhere) { create(:project, organisation: elsewhere) } }

  let!(:own_time_right) { create(:time_session_permission, user: member, project: project, can_view_all: true) }
  let!(:colleague_time_right) { create(:time_session_permission, user: colleague, project: project) }
  let!(:foreign_time_right) { create(:time_session_permission, user: member, project: foreign_project) }

  before do
    ActsAsTenant.with_tenant(organisation) do
      create(:membership, user: member, organisation: organisation, active: true)
      create(:membership, user: colleague, organisation: organisation, active: true)
    end
    ActsAsTenant.with_tenant(elsewhere) { create(:membership, user: member, organisation: elsewhere, active: true) }
  end

  def remaining(*rights)
    TimeSessionPermission.where(id: rights.map(&:id)).pluck(:id)
  end

  { 'the members page (::Membership)' => Membership,
    'the backend (Admin::Membership)' => Admin::Membership }.each do |door, twin|
    context "through #{door}" do
      let(:membership) do
        ActsAsTenant.without_tenant { twin.find_by!(user_id: member.id, organisation_id: organisation.id) }
      end

      it "drops the person's time rights in this organisation's projects only" do
        ActsAsTenant.without_tenant { membership.destroy! }

        expect(remaining(own_time_right)).to be_empty
        expect(remaining(colleague_time_right, foreign_time_right))
          .to contain_exactly(colleague_time_right.id, foreign_time_right.id)
      end

      it 'keeps the project grant, which a re-invited member finds again' do
        ActsAsTenant.without_tenant { membership.destroy! }

        expect(ProjectPermission.unscoped.where(user_id: member.id, project_id: project.id, deleted_at: nil))
          .to exist
      end

      it 'keeps the time rights when the membership is only deactivated' do
        ActsAsTenant.without_tenant { membership.update!(active: false) }

        expect(remaining(own_time_right)).to eq([own_time_right.id])
      end
    end
  end
end
