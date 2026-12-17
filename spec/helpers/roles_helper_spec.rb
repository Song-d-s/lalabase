# frozen_string_literal: true

require 'rails_helper'

RSpec.describe RolesHelper, type: :helper do
  %i[de en].each do |locale|
    context "in #{locale}" do
      around { |example| I18n.with_locale(locale) { example.run } }

      Permission::CATEGORIES.each do |category, actions|
        it "names the category #{category}" do
          expect(helper.category_name(category))
            .to eq(I18n.t("views.helpers.roles.categories.#{category}", raise: true, fallback: false))
        end

        actions.each do |action|
          it "names and describes #{category}.#{action} without a language fallback" do
            expect(helper.permission_name(category, action))
              .to eq(I18n.t("views.helpers.roles.names.#{category}.#{action}", raise: true, fallback: false))
            expect(helper.get_permission_description(category, action))
              .to eq(I18n.t("views.helpers.roles.descriptions.#{category}.#{action}", raise: true, fallback: false))
          end
        end
      end
    end
  end

  describe '#permission_included_by' do
    it 'pairs each project read right with the matching write right in the catalogue' do
      actions = Permission::CATEGORIES.fetch(:projects)
      actions.grep(/\Aread_access_/).each do |read|
        write = helper.permission_included_by(:projects, read)
        expect(actions).to include(write)
        expect(write).to eq(read.sub('read_', 'write_'))
        expect(helper.permission_included_by(:projects, write)).to be_nil
      end
    end

    it 'identifies rights included in managing people and the glossary' do
      expect(helper.permission_included_by(:people, 'view_people')).to eq('manage_people')
      expect(helper.permission_included_by('glossary', 'view_glossary')).to eq('manage_glossary')
      expect(helper.permission_included_by(:tickets, 'move_tickets')).to be_nil
    end
  end

  describe '#role_rights' do
    before { ActsAsTenant.current_tenant = build_stubbed(:organisation) }
    after { ActsAsTenant.current_tenant = nil }

    it 'returns every right for a new role and for the account admin' do
      expect(helper.role_rights(Role.new)).to eq(Permission::CATEGORIES.transform_values { |actions| actions.index_with(false) })
      admin = Role.new(title: Role::ACCOUNT_ADMIN_TITLE)
      expect(helper.role_rights(admin)).to eq(Permission::CATEGORIES.transform_values { |actions| actions.index_with(true) })
    end

    it 'keeps direct grants separate from included rights and ignores obsolete rows' do
      role = Role.new
      role.permissions.build(category: 'people', action: 'manage_people', allowed: true)
      role.permissions.build(category: 'people', action: 'view_people', allowed: false)
      role.permissions.build(category: 'people', action: 'obsolete', allowed: true)
      role.permissions.build(category: 'projects', action: 'write_access_notes_all_projects', allowed: true)

      rights = helper.role_rights(role)
      expect(rights[:people]).to eq('manage_people' => true, 'view_people' => false)
      expect(rights[:projects]).to include('write_access_notes_all_projects' => true, 'read_access_notes_all_projects' => false)
    end
  end

  describe '#editable_role_permission?' do
    let(:organisation) { create(:organisation) }
    let(:editor_role) { create(:admin_role, organisation: organisation) }
    let(:role) { create(:role, organisation: organisation) }

    before do
      ActsAsTenant.current_tenant = organisation
      editor = create(:membership, organisation: organisation, role: editor_role).user
      helper.define_singleton_method(:policy) { |record| RolePolicy.new(editor, record) }
    end

    after { ActsAsTenant.current_tenant = nil }

    it 'locks the account admin and only the restricted categories of a guest' do
      guest = Role.guest_for(organisation)

      expect(helper.editable_role_permission?(editor_role, :people, 'view_people', pending_invitations: 0)).to be(false)
      expect(helper.editable_role_permission?(guest, :accounts, 'manage_users', pending_invitations: 0)).to be(false)
      expect(helper.editable_role_permission?(guest, :projects, 'create_new_projects', pending_invitations: 0)).to be(false)
      expect(helper.editable_role_permission?(guest, :people, 'view_people', pending_invitations: 0)).to be(true)
    end

    it 'blocks new account grants while invitations are pending and still permits revocations' do
      create(:permission, role: role, category: 'accounts', action: 'manage_users', allowed: true)

      expect(helper.editable_role_permission?(role, :accounts, 'close_account', pending_invitations: 1)).to be(false)
      expect(helper.editable_role_permission?(role, :accounts, 'manage_users', pending_invitations: 1)).to be(true)
      expect(helper.editable_role_permission?(role, :projects, 'create_new_projects', pending_invitations: 1)).to be(true)
      expect(helper.editable_role_permission?(Role.new, :accounts, 'close_account', pending_invitations: 0)).to be(true)
    end

    context 'for a role manager' do
      let(:editor_role) do
        create(:role, organisation: organisation).tap do |manager|
          create(:permission, role: manager, category: 'accounts', action: 'add_edit_delete_roles', allowed: true)
          create(:permission, role: manager, category: 'people', action: 'manage_people', allowed: true)
        end
      end

      it 'checks the target role separately from the rights the editor can change' do
        expect(helper.editable_role_permission?(role, :people, 'view_people', pending_invitations: 0)).to be(true)
        expect(helper.editable_role_permission?(editor_role, :people, 'view_people', pending_invitations: 0)).to be(false)
        expect(helper.editable_role_permission?(role, :tickets, 'move_tickets', pending_invitations: 0)).to be(false)
        expect(helper.editable_role_permission?(Role.new, :tickets, 'move_tickets', pending_invitations: 0)).to be(false)
      end

      it 'names the reach, not the invitation, for a granted right the editor does not hold' do
        create(:permission, role: role, category: 'accounts', action: 'manage_users', allowed: true)

        expect(helper.role_permission_lock(role, :accounts, 'manage_users', pending_invitations: 1))
          .to eq(I18n.t('flash.roles.permission_beyond_reach'))
        expect(helper.role_permission_lock(role, :accounts, 'close_account', pending_invitations: 1))
          .to eq(I18n.t('role_workspace.invitation_lock'))
        expect(helper.role_permission_lock(role, :people, 'view_people', pending_invitations: 1)).to be_nil
      end

      it 'renders all cells without more queries after authorization and preloading' do
        helper.policy(Role).index?
        roles = Role.includes(:permissions).where(id: [editor_role.id, role.id]).to_a
        queries = []
        log = ->(*, payload) { queries << payload[:sql] unless payload[:name] == 'SCHEMA' }

        ActiveSupport::Notifications.subscribed(log, 'sql.active_record') do
          roles.each do |target|
            helper.role_rights(target).each do |category, actions|
              actions.each_key { |action| helper.editable_role_permission?(target, category, action, pending_invitations: 1) }
            end
          end
        end

        expect(queries).to be_empty
      end
    end
  end
end
