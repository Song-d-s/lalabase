# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Organisations::RoleWorkspaceHelper, type: :helper do
  describe '#role_permission_checked?' do
    let(:stored) { { tickets: { 'move_tickets' => true, 'delete_tickets' => false } } }

    it 'shows what an editable checkbox was sent with after a refused save' do
      submitted = { 'tickets' => { 'move_tickets' => '0', 'delete_tickets' => '1' } }

      expect(helper.role_permission_checked?(stored, submitted, :tickets, 'move_tickets', true)).to be(false)
      expect(helper.role_permission_checked?(stored, submitted, :tickets, 'delete_tickets', true)).to be(true)
    end

    it 'shows the stored value of a locked checkbox, whatever the request sent' do
      submitted = { 'tickets' => { 'move_tickets' => '0', 'delete_tickets' => '1' } }

      expect(helper.role_permission_checked?(stored, submitted, :tickets, 'move_tickets', false)).to be(true)
      expect(helper.role_permission_checked?(stored, submitted, :tickets, 'delete_tickets', false)).to be(false)
    end

    it 'falls back to the stored value when nothing or another right was sent' do
      expect(helper.role_permission_checked?(stored, nil, :tickets, 'move_tickets', true)).to be(true)
      expect(helper.role_permission_checked?(stored, { 'people' => {} }, :tickets, 'move_tickets', true)).to be(true)
    end
  end

  describe '#role_members and #role_invitations' do
    let(:organisation) { build_stubbed(:organisation) }
    let(:role) { build_stubbed(:role, organisation: organisation) }

    before { ActsAsTenant.current_tenant = organisation }
    after { ActsAsTenant.current_tenant = nil }

    it 'counts the saved role and nothing for an unsaved one, even beside rows without a role' do
      counts = { role.id => 2, nil => 5 }

      expect(helper.role_invitations(role, counts)).to eq(I18n.t('role_workspace.invitations', count: 2))
      expect(helper.role_members(Role.new, counts)).to eq(I18n.t('role_workspace.members', count: 0))
      expect(helper.role_invitations(Role.new, counts)).to eq(I18n.t('role_workspace.invitations', count: 0))
    end
  end
end
