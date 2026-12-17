# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Organisations::RolesController, type: :controller do
  before do
    Rails.application.routes.draw do
      namespace :organisations do
        resources :roles do
          member do
            post :set_default
          end
        end
      end
    end
  end

  after do
    Rails.application.reload_routes!
  end
  # Test authentication without hitting controller actions
  describe 'authentication' do
    before do
      @request.env['devise.mapping'] = Devise.mappings[:user]

      # Mock the BaseController behavior to prevent it from trying to access current_user.organisations
      allow(controller).to receive(:set_organisation).and_return(true)
      allow(controller).to receive(:set_current_membership).and_return(true)
      allow(controller).to receive(:current_user).and_return(nil)
      allow(controller).to receive(:user_signed_in?).and_return(false)
      allow(controller).to receive(:authenticate_user!).and_call_original
    end

    it 'requires authentication' do
      get :index, params: { organisation_id: '123' }
      expect(response).to be_redirect
    end
  end

  # Test controller private methods with minimal auth mocking
  describe 'private methods' do
    let(:organisation) { create(:organisation) }
    let(:user) { create(:user) }
    let(:role) { create(:role, organisation: organisation, title: 'Standard User') }
    let(:admin_role) { create(:role, organisation: organisation, title: 'account_admin') }

    before do
      # Set up the mapping for Devise
      @request.env['devise.mapping'] = Devise.mappings[:user]

      # Set tenant
      ActsAsTenant.current_tenant = organisation

      # Mock authentication
      allow(controller).to receive(:current_user).and_return(user)
      allow(controller).to receive(:user_signed_in?).and_return(true)
      allow(controller).to receive(:current_organisation).and_return(organisation)
      allow(controller).to receive(:authenticate_user!).and_return(true)

      # Mock BaseController methods
      allow(controller).to receive(:set_organisation).and_return(organisation)
      allow(controller).to receive(:set_current_membership).and_return(true)

      # Mock authorization by default
      allow(controller).to receive(:authorize).and_return(true)
      allow(controller).to receive(:policy_scope).and_return(Role.all)
    end

    after do
      ActsAsTenant.current_tenant = nil
    end

    describe '#set_role' do
      it 'finds the role by id' do
        # Mock params with role id
        allow(controller).to receive(:params).and_return(ActionController::Parameters.new(
                                                           id: role.id
                                                         ))

        # Call the method
        controller.send(:set_role)

        # Verify that role is assigned
        expect(controller.instance_variable_get(:@role)).to eq(role)
      end
    end

    describe '#role_params' do
      it 'permits the correct parameters' do
        # Mock params with role attributes
        allow(controller).to receive(:params).and_return(ActionController::Parameters.new(
                                                           role: {
                                                             title: 'New Role',
                                                             description: 'Role description'
                                                           }
                                                         ))

        # Call the method
        result = controller.send(:role_params)

        # Verify permitted parameters
        expect(result.to_h).to include(
          'title' => 'New Role',
          'description' => 'Role description'
        )
      end
    end

    describe '#permission_params' do
      it 'permits valid permission actions' do
        permissions_hash = {
          'accounts' => {
            'add_edit_delete_roles' => '1',
            'create_account_admins' => '0'
          }
        }

        allow(controller).to receive(:params).and_return(ActionController::Parameters.new(
                                                           permissions: permissions_hash
                                                         ))

        result = controller.send(:permission_params)

        expect(result.to_h).to eq(permissions_hash)
      end

      it 'rejects actions not in Permission::CATEGORIES' do
        permissions_hash = {
          'accounts' => {
            'add_edit_delete_roles' => '1',
            'injected_action' => '1'
          }
        }

        allow(controller).to receive(:params).and_return(ActionController::Parameters.new(
                                                           permissions: permissions_hash
                                                         ))

        result = controller.send(:permission_params)

        expect(result.to_h).to eq({ 'accounts' => { 'add_edit_delete_roles' => '1' } })
      end
    end
  end

  # Test specific controller behavior with minimal authorization mocking
  describe 'controller actions' do
    let(:organisation) { create(:organisation) }
    let(:user) { create(:user) }
    let(:role) { create(:role, organisation: organisation, title: 'Standard User', is_default: true) }
    let(:admin_role) { create(:role, organisation: organisation, title: 'account_admin') }
    let(:other_role) { create(:role, organisation: organisation, title: 'Other Role') }

    before do
      # Set up the mapping for Devise
      @request.env['devise.mapping'] = Devise.mappings[:user]

      # Set tenant
      ActsAsTenant.current_tenant = organisation

      # Mock authentication
      allow(controller).to receive(:current_user).and_return(user)
      allow(controller).to receive(:user_signed_in?).and_return(true)
      allow(controller).to receive(:current_organisation).and_return(organisation)
      allow(controller).to receive(:authenticate_user!).and_return(true)

      # Mock BaseController methods
      allow(controller).to receive(:set_organisation) { ActsAsTenant.current_tenant = organisation }
      allow(controller).to receive(:set_current_membership).and_return(true)

      # Mock authorization — stub Pundit's verify_authorized so the after_action
      # callback does not raise AuthorizationNotPerformedError when we stub `authorize`.
      allow(controller).to receive(:authorize).and_return(true)
      allow(controller).to receive(:verify_authorized).and_return(true)
      allow(controller).to receive(:policy_scope).and_return(Role.all)

      # Mock controller methods
      allow(controller).to receive(:set_role).and_return(true)

      allow(controller).to receive(:workspace_path).and_return('/mocked/roles/path')
    end

    after do
      ActsAsTenant.current_tenant = nil
    end

    describe 'GET #edit' do
      it 'redirects when role is account_admin' do
        # Mock params with admin role
        allow(controller).to receive(:params).and_return(ActionController::Parameters.new(
                                                           id: admin_role.id
                                                         ))

        # Set role instance variable
        controller.instance_variable_set(:@role, admin_role)

        # Call the action
        get :edit, params: { organisation_id: organisation.id, id: admin_role.id }

        # Verify redirect
        expect(response).to redirect_to('/mocked/roles/path')
      end

      it 'initializes permissions hash for standard role' do
        # Mock params with standard role
        allow(controller).to receive(:params).and_return(ActionController::Parameters.new(
                                                           id: role.id
                                                         ))

        # Set role instance variable
        controller.instance_variable_set(:@role, role)

        get :edit, params: { organisation_id: organisation.id, id: role.id }

        # Verify that permissions hash is initialized
        permissions = controller.instance_variable_get(:@permissions)
        expect(permissions).to be_a(Hash)
        expect(permissions).to have_key(:accounts)
        expect(permissions).to have_key(:projects)
      end
    end

    describe 'PUT #update' do
      it 'redirects when role is account_admin' do
        # Mock params with admin role
        allow(controller).to receive(:params).and_return(ActionController::Parameters.new(
                                                           id: admin_role.id
                                                         ))

        # Set role instance variable
        controller.instance_variable_set(:@role, admin_role)

        # Call the action
        put :update, params: { organisation_id: organisation.id, id: admin_role.id }

        # Verify redirect
        expect(response).to redirect_to('/mocked/roles/path')
      end

      # Regression guard for the whitelist gap closed in PR 3: roles#update now syncs only
      # whitelisted permission actions (via permission_params), so a tampered/injected action
      # is stripped and the update still succeeds — instead of failing the whole update on the
      # Permission validation, as the previous raw params[:permissions] loop did.
      it 'strips a non-whitelisted permission action and still updates the role' do
        controller.instance_variable_set(:@role, role)
        # Actors::SaveRole lets an account admin change any right (a manager only
        # their own); `authorize` is stubbed here, the actor asks RolePolicy itself,
        # which needs the tenant the real set_organisation sets.
        create(:membership, user: user, organisation: organisation, role: admin_role, active: true)

        put :update, params: {
          organisation_id: organisation.id,
          id: role.id,
          role: { title: 'Renamed Role', description: 'updated' },
          permissions: { 'accounts' => { 'manage_users' => '1', 'injected_action' => '1' } }
        }

        expect(response).to redirect_to('/mocked/roles/path')
        expect(role.reload.title).to eq('Renamed Role')
        expect(role.permissions.find_by(category: 'accounts', action: 'manage_users')&.allowed).to be true
        expect(role.permissions.where(action: 'injected_action')).to be_empty
      end

      # Guards submitted_permission_params' blank branch: a role update WITHOUT a permissions
      # key must still succeed. Dropping the `return {} if params[:permissions].blank?` guard
      # would let permission_params' `params.require(:permissions)` raise ParameterMissing here.
      it 'updates role attributes when no permissions are submitted (blank guard)' do
        controller.instance_variable_set(:@role, role)

        put :update, params: {
          organisation_id: organisation.id,
          id: role.id,
          role: { title: 'Only Attrs', description: 'no perms' }
        }

        expect(response).to redirect_to('/mocked/roles/path')
        expect(role.reload.title).to eq('Only Attrs')
      end

      it 'rolls back and re-renders the workspace with the submitted draft when the role update is invalid' do
        create(:membership, user: user, organisation: organisation, role: admin_role)
        controller.instance_variable_set(:@role, role)

        put :update, params: {
          organisation_id: organisation.id,
          id: role.id,
          role: { title: '', description: 'no title' },
          permissions: { 'accounts' => { 'manage_users' => '1' } }
        }

        expect(response).to have_http_status(:unprocessable_content)
        expect(response).to render_template(:index)
        expect(controller.instance_variable_get(:@role).description).to eq('no title')
        expect(controller.instance_variable_get(:@permissions).dig(:accounts, 'manage_users')).to be(false)
        expect(controller.instance_variable_get(:@submitted_permissions).dig('accounts', 'manage_users')).to eq('1')
        expect(role.reload.title).to eq('Standard User')
        expect(flash[:alert]).to be_present
      end
    end

    describe 'DELETE #destroy' do
      it 'redirects when role is account_admin' do
        # Mock params with admin role
        allow(controller).to receive(:params).and_return(ActionController::Parameters.new(
                                                           id: admin_role.id
                                                         ))

        # Set role instance variable
        controller.instance_variable_set(:@role, admin_role)

        # Call the action
        delete :destroy, params: { organisation_id: organisation.id, id: admin_role.id }

        # Verify redirect
        expect(response).to redirect_to('/mocked/roles/path')
      end

      it 'rechecks a role that became the default after the initial lookup' do
        controller.instance_variable_set(:@role, other_role)
        Role.find(other_role.id).update!(is_default: true)

        delete :destroy, params: { organisation_id: organisation.id, id: other_role.id }

        expect(flash[:alert]).to eq(I18n.t('flash.roles.default_no_delete'))
        expect(other_role.reload.is_default).to be(true)
      end

      it 'redirects when role has memberships' do
        create(:membership, organisation: organisation, role: other_role)
        controller.instance_variable_set(:@role, other_role)

        delete :destroy, params: { organisation_id: organisation.id, id: other_role.id }

        expect(response).to redirect_to('/mocked/roles/path')
        expect(flash[:alert]).to eq(I18n.t('flash.roles.has_members'))
        expect(other_role.reload.memberships.count).to eq(1)
      end

      it 'destroys role and redirects when role has no memberships' do
        controller.instance_variable_set(:@role, other_role)

        delete :destroy, params: { organisation_id: organisation.id, id: other_role.id }

        expect(response).to redirect_to('/mocked/roles/path')
        expect(flash[:notice]).to eq(I18n.t('flash.roles.deleted'))
        expect(Role.unscoped.exists?(other_role.id)).to be(false)
      end
    end

    describe 'POST #set_default' do
      it 'redirects when role is account_admin' do
        # Mock params with admin role
        allow(controller).to receive(:params).and_return(ActionController::Parameters.new(
                                                           id: admin_role.id
                                                         ))

        # Set role instance variable
        controller.instance_variable_set(:@role, admin_role)

        # Call the action
        post :set_default, params: { organisation_id: organisation.id, id: admin_role.id }

        # Verify redirect
        expect(response).to redirect_to('/mocked/roles/path')
      end

      it 'updates roles and redirects when using standard role' do
        create(:membership, user: user, organisation: organisation, role: admin_role)
        previous = role
        controller.instance_variable_set(:@role, other_role)

        post :set_default, params: { organisation_id: organisation.id, id: other_role.id }

        expect(response).to redirect_to('/mocked/roles/path')
        expect(flash[:notice]).to eq(I18n.t('flash.roles.default_set'))
        expect(previous.reload.is_default).to be(false)
        expect(other_role.reload.is_default).to be(true)
      end
    end
  end
end
