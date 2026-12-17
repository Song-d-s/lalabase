# frozen_string_literal: true

require 'rails_helper'

RSpec.describe RolePermissionSync, type: :service do
  let(:organisation) { create(:organisation) }
  let(:role) { create(:role, organisation: organisation) }

  before { ActsAsTenant.current_tenant = organisation }
  after  { ActsAsTenant.current_tenant = nil }

  def rows
    role.permissions.reload.pluck(:category, :action, :allowed)
  end

  it 'writes no row for a right that is unchecked and was never granted' do
    described_class.call(role: role, permissions: { 'tickets' => { 'move_tickets' => '0' } })

    expect(rows).to be_empty
  end

  it 'grants a new right with one row' do
    described_class.call(role: role, permissions: { 'tickets' => { 'move_tickets' => '1' } })

    expect(rows).to eq([%w[tickets move_tickets] + [true]])
  end

  it 'revokes a stored grant by keeping its row with allowed false' do
    grant = role.permissions.create!(category: 'tickets', action: 'move_tickets', allowed: true)

    described_class.call(role: role, permissions: { 'tickets' => { 'move_tickets' => '0' } })

    expect(grant.reload.allowed).to be(false)
    expect(rows.size).to eq(1)
  end

  it 'grants again on the row of an earlier revocation' do
    revoked = role.permissions.create!(category: 'tickets', action: 'move_tickets', allowed: false)

    described_class.call(role: role, permissions: { 'tickets' => { 'move_tickets' => '1' } })

    expect(revoked.reload.allowed).to be(true)
    expect(rows.size).to eq(1)
  end

  it 'finds the stored row for symbol keys instead of writing a second one' do
    grant = role.permissions.create!(category: 'tickets', action: 'move_tickets', allowed: true)

    described_class.call(role: role, permissions: { tickets: { move_tickets: '0' } })

    expect(grant.reload.allowed).to be(false)
    expect(rows.size).to eq(1)
  end

  it 'does not touch a row whose value did not change' do
    grant = role.permissions.create!(category: 'tickets', action: 'move_tickets', allowed: true)
    grant.update_columns(updated_at: 1.day.ago)
    before = grant.reload.updated_at

    described_class.call(role: role, permissions: { 'tickets' => { 'move_tickets' => '1' } })

    expect(grant.reload.updated_at).to eq(before)
  end

  it 'reads only "1" as a grant' do
    described_class.call(role: role, permissions: { 'tickets' => { 'move_tickets' => 'true', 'delete_tickets' => '' } })

    expect(rows).to be_empty
  end
end
