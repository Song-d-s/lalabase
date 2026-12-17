# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Organisation role writes', :ci_guard, type: :request do
  let(:organisation) { create(:organisation) }
  let(:editor) { create(:user) }
  let(:editor_role) { create(:admin_role, organisation: organisation) }
  let(:role) { create(:role, organisation: organisation, title: 'Editorial') }
  let(:previous) { create(:role, organisation: organisation, is_default: true) }
  let(:matrix) { organisation_roles_path(organisation, view: 'matrix') }

  before do
    ActsAsTenant.current_tenant = organisation
    create(:membership, organisation: organisation, user: editor, role: editor_role)
    previous
    sign_in editor
  end

  after { ActsAsTenant.current_tenant = nil }

  it 'creates the role with its rights and the new default, returning to the matrix' do
    post matrix,
         params: { role: { title: 'Editorial', billable: '0' }, make_default: '1',
                   permissions: { tickets: { move_tickets: '1', delete_tickets: '0' } } }

    expect(response).to redirect_to(matrix)
    ActsAsTenant.with_tenant(organisation) do
      created = organisation.roles.find_by!(title: 'Editorial')
      expect(created).to be_billable
      expect(created.has_permission?('tickets', 'move_tickets')).to be(true)
      expect(organisation.roles.default_roles.sole).to eq(created)
    end
  end

  it 'revokes the last right and ignores attempts to change the default through role attributes' do
    grant = role.permissions.create!(category: 'tickets', action: 'move_tickets', allowed: true)
    patch organisation_role_path(organisation, role, view: 'matrix'),
          params: { role: { title: 'Review', is_default: '1' }, permissions: { tickets: { move_tickets: '0' } } }

    expect(response).to redirect_to(matrix)
    expect(grant.reload.allowed).to be(false)
    expect(role.reload.title).to eq('Review')
    expect(role.is_default).to be(false)
    expect(previous.reload.is_default).to be(true)
  end

  it 'accepts a permission-only edit without resubmitting the title' do
    patch organisation_role_path(organisation, role), params: { permissions: { tickets: { move_tickets: '1' } } }

    expect(response).to have_http_status(:see_other)
    expect(role.reload.title).to eq('Editorial')
    expect(role.has_permission?('tickets', 'move_tickets')).to be(true)
  end

  it 'does not let a forged default choice partially save a guest edit' do
    guest = Role.guest_for(organisation)
    patch organisation_role_path(organisation, guest),
          params: { role: { description: 'Should roll back' }, make_default: '1',
                    permissions: { glossary: { view_glossary: '1' } } }

    expect(response).to have_http_status(:unprocessable_content)
    expect(guest.reload.description).to be_nil
    expect(guest.permissions).to be_empty
    expect(guest.is_default).to be(false)
    expect(previous.reload.is_default).to be(true)
  end

  it 'offers the account rights of a new role while invitations without a role are pending' do
    create(:invitation, organisation: organisation, role: nil)

    get new_organisation_role_path(organisation)

    page = Nokogiri::HTML(response.body)
    box = page.at_css('#right_accounts_manage_users')
    expect(box).to be_present
    expect(box['disabled']).to be_nil
    expect(response.body).not_to include(I18n.t('role_workspace.invitation_lock'))
  end

  it 'rejects a role of another organisation before any changes' do
    foreign = ActsAsTenant.without_tenant { create(:role, organisation: create(:organisation), title: 'Foreign') }
    patch organisation_role_path(organisation, foreign),
          params: { role: { title: 'Local' }, make_default: '1', permissions: { tickets: { move_tickets: '1' } } }

    expect(response).to have_http_status(:not_found)
    expect(foreign.reload.title).to eq('Foreign')
    expect(foreign.is_default).to be(false)
    expect(foreign.permissions).to be_empty
    expect(previous.reload.is_default).to be(true)
  end

  %i[de en].each do |locale|
    it "keeps the unused default role and explains how to release it (#{locale})" do
      delete organisation_role_path(organisation, previous, view: 'matrix', locale: locale)

      expect(response).to redirect_to(matrix)
      expect(flash[:alert]).to eq(I18n.t!('flash.roles.default_no_delete', locale: locale, fallback: false))
      expect(previous.reload.is_default).to be(true)
    end
  end

  it 'allows deleting the old default once a replacement has been saved' do
    patch organisation_role_path(organisation, role), params: { role: { title: role.title }, make_default: '1' }
    expect(role.reload.is_default).to be(true)

    delete organisation_role_path(organisation, previous)

    expect(flash[:notice]).to eq(I18n.t('flash.roles.deleted'))
    expect(Role.unscoped.exists?(previous.id)).to be(false)
    expect(role.reload.is_default).to be(true)
  end

  it 'keeps a role used only by a blocked member and redirects to the originating view' do
    create(:membership, organisation: organisation, role: role, active: false)

    delete organisation_role_path(organisation, role, view: 'matrix')

    expect(response).to redirect_to(matrix)
    expect(flash[:alert]).to eq(I18n.t('flash.roles.has_members'))
    expect(role.reload.memberships.inactive.count).to eq(1)
  end

  context 'with a role manager' do
    let(:editor_role) do
      create(:role, organisation: organisation).tap do |manager|
        manager.permissions.create!(category: 'accounts', action: 'add_edit_delete_roles', allowed: true)
        manager.permissions.create!(category: 'tickets', action: 'move_tickets', allowed: true)
      end
    end

    it 'asks an admin to release assignments a role manager cannot change' do
      create(:membership, organisation: organisation, role: role)
      get edit_organisation_role_path(organisation, role)

      expect(response).to have_http_status(:ok)
      details = Nokogiri::HTML(response.body).at_css('#role-details')
      expect(details.text).to include(I18n.t('role_workspace.ask_admin'))
      expect(details.text).not_to include(I18n.t('role_workspace.reassign', count: 1))
      expect(details.at_css('[form="delete-role"]')).to be_nil
    end

    it 'can transfer the default while adding a right they hold' do
      patch organisation_role_path(organisation, role),
            params: { role: { title: 'Review' }, make_default: '1', permissions: { tickets: { move_tickets: '1' } } }

      expect(response).to redirect_to(organisation_roles_path(organisation))
      expect(role.reload.is_default).to be(true)
      expect(role.has_permission?('tickets', 'move_tickets')).to be(true)
      expect(previous.reload.is_default).to be(false)
    end

    it 'refuses a default with an omitted right beyond their reach and rolls back the whole edit' do
      role.permissions.create!(category: 'accounts', action: 'manage_users', allowed: true)
      patch organisation_role_path(organisation, role),
            params: { role: { title: 'Review' }, make_default: '1', permissions: { tickets: { move_tickets: '1' } } }

      expect(response).to have_http_status(:unprocessable_content)
      expect(role.reload.title).to eq('Editorial')
      expect(role.is_default).to be(false)
      expect(role.has_permission?('tickets', 'move_tickets')).to be(false)
      expect(previous.reload.is_default).to be(true)
    end

    it 'refuses a new role with a forbidden right and keeps only permitted choices in the draft' do
      post organisation_roles_path(organisation),
           params: { role: { title: 'Editorial' }, make_default: '1',
                     permissions: { tickets: { move_tickets: '1' }, accounts: { manage_users: '1' } } }

      expect(response).to have_http_status(:unprocessable_content)
      expect(Role.unscoped.exists?(organisation: organisation, title: 'Editorial')).to be(false)
      expect(previous.reload.is_default).to be(true)

      form = Nokogiri::HTML(response.body).at_css('#role-editor')
      expect(form.at_css('input[name="role[title]"]')['value']).to eq('Editorial')
      expect(form.at_css('input[name="make_default"][checked]')).to be_present
      expect(form.at_css('input[name="permissions[tickets][move_tickets]"][checked]')).to be_present
      expect(form.at_css('input[name="permissions[accounts][manage_users]"][disabled]:not([checked])')).to be_present
    end
  end
end
