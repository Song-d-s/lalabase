# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Actors::DestroyRole, type: :service do
  let(:organisation) { create(:organisation) }
  let(:current_user) { create(:user) }
  let(:role) { create(:role, organisation: organisation) }

  before { ActsAsTenant.current_tenant = organisation }
  after  { ActsAsTenant.current_tenant = nil }

  it 'deletes a role nobody holds, with its permission rows' do
    create(:permission, role: role, category: 'people', action: 'view_people', allowed: true)

    result = described_class.call(role: role, current_user: current_user)

    expect(result).to be_success
    expect(Role.exists?(role.id)).to be(false)
    expect(Permission.where(role_id: role.id)).to be_empty
  end

  it 'keeps the account admin role' do
    admin_role = create(:admin_role, organisation: organisation)

    result = described_class.call(role: admin_role, current_user: current_user)

    expect(result.code).to eq(:account_admin_no_delete)
    expect(result.errors).to eq([I18n.t('flash.roles.account_admin_no_delete')])
    expect(Role.exists?(admin_role.id)).to be(true)
  end

  it 'keeps the default role' do
    role.update_columns(is_default: true)

    result = described_class.call(role: role, current_user: current_user)

    expect(result.code).to eq(:default_no_delete)
    expect(Role.exists?(role.id)).to be(true)
  end

  it 'keeps a role a member holds' do
    membership = create(:membership, organisation: organisation, role: role)

    result = described_class.call(role: role, current_user: current_user)

    expect(result.code).to eq(:has_members)
    expect(membership.reload.role_id).to eq(role.id)
  end

  it 'keeps a role a pending invitation gives, and deletes one only an accepted invitation named' do
    invitation = create(:invitation, organisation: organisation, role: role)

    expect(described_class.call(role: role, current_user: current_user).code).to eq(:has_invitations)
    expect(invitation.reload.role_id).to eq(role.id)

    invitation.update_columns(accepted_at: Time.current)
    expect(described_class.call(role: role, current_user: current_user)).to be_success
    expect(invitation.reload.role_id).to be_nil
  end

  it 'asks again under the lock, not from the record it was handed' do
    stale = Role.find(role.id)
    role.update_columns(is_default: true)

    expect(described_class.call(role: stale, current_user: current_user).code).to eq(:default_no_delete)
    expect(Role.exists?(role.id)).to be(true)
  end
end
