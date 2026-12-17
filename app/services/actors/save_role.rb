# frozen_string_literal: true

module Actors
  # The role, its permissions and an optional change of default commit together.
  class SaveRole < BaseActor
    def initialize(role:, role_params:, permissions:, current_user:, make_default: false)
      super()
      @role = role
      @role_params = role_params
      @permissions = permissions
      @current_user = current_user
      @make_default = make_default
    end

    def record
      @role
    end

    def perform
      # Two simultaneous choices of default must agree on which one they replace.
      # Take the organisation lock before either role, even for the first default.
      @role.organisation.lock! if @make_default
      @role.lock! if @role.persisted?
      @role.assign_attributes(@role_params)
      guard_admin_role!
      refuse_rights_beyond_reach!
      @role.save!
      RolePermissionSync.call(role: @role, permissions: @permissions)
      set_default! if @make_default
    end

    private

    # The title itself grants all rights. It is reserved even in an organisation
    # where the account admin role has yet to be created.
    def guard_admin_role!
      return unless @role.account_admin? || @role.title_in_database == Role::ACCOUNT_ADMIN_TITLE

      @role.restore_title!
      raise ActorError, I18n.t('flash.roles.account_admin_no_change')
    end

    # Ask about the complete set of rights after the sync, including rights
    # the editor could not change and therefore did not submit.
    def set_default!
      raise ActorError, I18n.t('flash.roles.guest_no_default') if @role.guest?
      raise ActorError, I18n.t('flash.roles.permission_beyond_reach') unless RolePolicy.new(current_user, @role).set_default?

      @role.organisation.roles.default_roles.where.not(id: @role.id).update_all(is_default: false)
      @role.update!(is_default: true)
    end

    # Every right the form actually CHANGES (granted or removed) must be one the
    # editor may change (RolePolicy#change_permission?). A submitted value equal
    # to the stored one is no change, so a full form round trip from a manager
    # passes as long as they only touch their own rights.
    def refuse_rights_beyond_reach!
      policy = RolePolicy.new(current_user, @role)
      @permissions.each do |category, actions|
        actions.each do |action, value|
          next if (value == '1') == @role.has_permission?(category, action)
          next if policy.change_permission?(category, action)

          raise ActorError, I18n.t('flash.roles.permission_beyond_reach')
        end
      end
    end
  end
end
