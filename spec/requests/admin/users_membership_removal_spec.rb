# frozen_string_literal: true

require 'rails_helper'

# Admin::UsersController#destroy_membership: the operator takes a person out of
# an organisation. Until 2026-12-17 the action named the organisation's first
# account admin as the one who acts, an Admin::User, which does not answer
# account_admin_in?. Every removal from an organisation with an account admin
# failed with "undefined method" in the flash and the membership stayed.
RSpec.describe 'Admin::Users#destroy_membership', :ci_guard, type: :request do
  let(:operator) { create(:beuser) }
  let(:organisation) { create(:organisation, name: 'Falkenatelier') }
  let(:account_admin) { create(:user) }
  let(:member) { create(:user) }

  before do
    post admin_log_in_path, params: { email: operator.email, password: operator.password }
    expect(response).to redirect_to(admin_dashboard_path)
  end

  def join(user, role: nil, active: true)
    ActsAsTenant.with_tenant(organisation) do
      role ||= create(:role, organisation: organisation)
      create(:membership, user: user, organisation: organisation, role: role, active: active)
    end
  end

  def join_as_admin(user, **)
    role = ActsAsTenant.with_tenant(organisation) { organisation.find_or_create_account_admin_role }
    join(user, role: role, **)
  end

  def remove(membership)
    delete membership_admin_user_path(membership.user_id, membership.id)
    expect(response).to redirect_to(admin_user_path(membership.user_id))
  end

  it 'removes a member of an organisation that has an account admin' do
    join_as_admin(account_admin)
    membership = join(member)

    remove(membership)

    expect(flash[:alert]).to be_nil
    expect(flash[:notice]).to include(member.email, organisation.name)
    expect(Membership.exists?(membership.id)).to be(false)
    expect(member.reload.deletion_recommended).to be(true)
  end

  it 'says that the account was flagged for review only when no membership is left' do
    join_as_admin(account_admin)
    last = join(member)
    remove(last)
    expect(flash[:notice]).to end_with(I18n.t('flash.admin.users.deletion_recommended'))

    still_elsewhere = create(:user)
    elsewhere = create(:organisation)
    ActsAsTenant.with_tenant(elsewhere) { create(:membership, user: still_elsewhere, organisation: elsewhere) }
    remove(join(still_elsewhere))
    expect(flash[:notice]).to include(still_elsewhere.email)
    expect(flash[:notice]).not_to include(I18n.t('flash.admin.users.deletion_recommended').strip)
    expect(still_elsewhere.reload.deletion_recommended).to be(false)
  end

  it 'removes an account admin while another active one remains' do
    membership = join_as_admin(account_admin)
    join_as_admin(member)

    remove(membership)

    expect(flash[:alert]).to be_nil
    expect(Membership.exists?(membership.id)).to be(false)
  end

  it 'removes a member of an organisation without an account admin' do
    membership = join(member)

    remove(membership)

    expect(flash[:alert]).to be_nil
    expect(Membership.exists?(membership.id)).to be(false)
  end

  # The members page drops them through ::Membership; this door destroys the
  # Admin::Membership twin, which has to do the same (the project grant survives
  # a removal, so a kept row came back with the next invitation).
  it "drops the person's time rights on this organisation's projects and no others" do
    join_as_admin(account_admin)
    membership = join(member)
    project = ActsAsTenant.with_tenant(organisation) { create(:project, organisation: organisation) }
    elsewhere = create(:organisation)
    foreign_project = ActsAsTenant.with_tenant(elsewhere) do
      create(:membership, user: member, organisation: elsewhere, active: true)
      create(:project, organisation: elsewhere)
    end
    create(:time_session_permission, user: member, project: project, can_view_all: true)
    create(:time_session_permission, user: member, project: foreign_project, can_view_all: true)

    remove(membership)

    expect(flash[:alert]).to be_nil
    expect(TimeSessionPermission.where(user: member, project: project)).not_to exist
    expect(TimeSessionPermission.where(user: member, project: foreign_project)).to exist
  end

  # Admin::User asks for both names, ::User for neither, and the flag for review
  # is written inside the removal: a refused flag undid the removal.
  it 'removes the last membership of somebody without a last name' do
    join_as_admin(account_admin)
    member.update!(last_name: nil)
    membership = join(member)

    remove(membership)

    expect(flash[:alert]).to be_nil
    expect(Membership.exists?(membership.id)).to be(false)
    expect(member.reload.deletion_recommended).to be(true)
  end

  it 'keeps the last active account admin and says why' do
    membership = join_as_admin(account_admin)
    join_as_admin(member, active: false)

    remove(membership)

    expect(flash[:alert]).to include(I18n.t('flash.memberships.last_active_admin', organisation: organisation.name))
    expect(Membership.exists?(membership.id)).to be(true)
  end

  it 'leaves the membership alone for somebody who is not signed in to the backend' do
    join_as_admin(account_admin)
    membership = join(member)
    get admin_log_out_path

    delete membership_admin_user_path(member, membership)

    expect(response).to redirect_to(admin_log_in_path)
    expect(Membership.exists?(membership.id)).to be(true)
  end
end
