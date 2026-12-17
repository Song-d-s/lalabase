# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Actors::SaveRole, type: :service do
  let(:organisation) { create(:organisation) }
  let(:role) do
    ActsAsTenant.with_tenant(organisation) do
      create(:role, organisation: organisation, title: 'Old Title', description: 'old')
    end
  end
  # An account admin may change any right (RolePolicy#change_permission?); the
  # limits for a role manager are pinned in
  # spec/requests/organisations/privilege_boundaries_spec.rb.
  let(:current_user) do
    create(:user).tap do |user|
      ActsAsTenant.with_tenant(organisation) do
        create(:membership, user: user, organisation: organisation,
                            role: create(:admin_role, organisation: organisation), active: true)
      end
    end
  end

  before { ActsAsTenant.current_tenant = organisation }
  after  { ActsAsTenant.current_tenant = nil }

  describe '#call' do
    it 'updates the role attributes and syncs the permissions' do
      result = described_class.call(
        role: role,
        role_params: { title: 'New Title', description: 'new' },
        permissions: { 'accounts' => { 'manage_users' => '1' } },
        current_user: current_user
      )

      expect(result).to be_success
      expect(role.reload.title).to eq('New Title')
      expect(role.permissions.find_by(category: 'accounts', action: 'manage_users').allowed).to be true
    end

    it 'updates the role with an empty permissions hash' do
      result = described_class.call(role: role, role_params: { title: 'Renamed' }, permissions: {},
                                    current_user: current_user)

      expect(result).to be_success
      expect(role.reload.title).to eq('Renamed')
    end

    it 'creates the role with its rights and transfers the default inside its organisation' do
      previous = create(:role, organisation: organisation, is_default: true)
      foreign = ActsAsTenant.without_tenant { create(:role, organisation: create(:organisation), is_default: true) }
      new_role = organisation.roles.new

      result = described_class.call(
        role: new_role, role_params: { title: 'Editorial' }, make_default: true,
        permissions: { 'tickets' => { 'delete_tickets' => '1', 'move_tickets' => '0' } },
        current_user: current_user
      )

      expect(result).to be_success
      expect(new_role.reload.is_default).to be(true)
      expect(new_role.permissions.pluck(:action, :allowed)).to eq([['delete_tickets', true]])
      expect(previous.reload.is_default).to be(false)
      expect(ActsAsTenant.without_tenant { foreign.reload.is_default }).to be(true)
    end

    it 'removes an explicitly unchecked grant and leaves an omitted grant untouched' do
      %w[delete_tickets move_tickets].each do |action|
        role.permissions.create!(category: 'tickets', action: action, allowed: true)
      end

      result = described_class.call(
        role: role, role_params: {}, permissions: { 'tickets' => { 'delete_tickets' => '0' } },
        current_user: current_user
      )

      expect(result).to be_success
      expect(role.reload.permissions.pluck(:action, :allowed)).to contain_exactly(['delete_tickets', false], ['move_tickets', true])
    end

    it 'rolls back a new role and its earlier grants when a later permission is invalid' do
      previous = create(:role, organisation: organisation, is_default: true)
      new_role = organisation.roles.new
      result = described_class.call(
        role: new_role, role_params: { title: 'Editorial' }, make_default: true,
        permissions: { 'tickets' => { 'delete_tickets' => '1', 'bogus_action' => '1' } },
        current_user: current_user
      )

      expect(result).not_to be_success
      expect(new_role).to be_new_record
      expect(organisation.roles.where(title: 'Editorial')).not_to exist
      expect(Permission.where(action: 'delete_tickets')).not_to exist
      expect(previous.reload.is_default).to be(true)
    end

    it 'refuses a role with the reserved administrator title even if the system role is absent' do
      manager = create(:user)
      manager_role = create(:role, organisation: organisation)
      manager_role.permissions.create!(category: 'accounts', action: 'add_edit_delete_roles', allowed: true)
      create(:membership, organisation: organisation, user: manager, role: manager_role)

      [organisation.roles.new, role].each do |target|
        result = described_class.call(role: target, role_params: { title: Role::ACCOUNT_ADMIN_TITLE },
                                      permissions: {}, current_user: manager)
        expect(result).not_to be_success
      end
      expect(role.reload.title).to eq('Old Title')
      expect(organisation.roles.where(title: Role::ACCOUNT_ADMIN_TITLE)).not_to exist
    end

    it 'refuses to rename the account admin role and puts its title back in memory' do
      admin_role = current_user.memberships.sole.role

      result = described_class.call(role: admin_role, role_params: { title: 'Renamed' }, permissions: {},
                                    current_user: current_user)

      expect(result).not_to be_success
      expect(result.errors).to eq([I18n.t('flash.roles.account_admin_no_change')])
      expect(admin_role.title).to eq(Role::ACCOUNT_ADMIN_TITLE)
      expect(admin_role.reload.title).to eq(Role::ACCOUNT_ADMIN_TITLE)
    end

    it 'refuses the guest role as the default and keeps the previous default' do
      previous = create(:role, organisation: organisation, is_default: true)
      guest = Role.guest_for(organisation)

      result = described_class.call(role: guest, role_params: {}, permissions: {}, current_user: current_user,
                                    make_default: true)

      expect(result.errors).to eq([I18n.t('flash.roles.guest_no_default')])
      expect(guest.reload.is_default).to be(false)
      expect(previous.reload.is_default).to be(true)
    end

    it 'leaves the default alone without make_default' do
      previous = create(:role, organisation: organisation, is_default: true)

      result = described_class.call(role: role, role_params: { title: 'Renamed' }, permissions: {},
                                    current_user: current_user)

      expect(result).to be_success
      expect(role.reload.is_default).to be(false)
      expect(previous.reload.is_default).to be(true)
    end

    it 'rolls the role rename back when a permission is invalid (atomic)' do
      result = described_class.call(
        role: role,
        role_params: { title: 'Should Not Stick' },
        permissions: { 'accounts' => { 'bogus_action' => '1' } },
        current_user: current_user
      )

      expect(result).not_to be_success
      expect(role.reload.title).to eq('Old Title')
    end
  end
end
