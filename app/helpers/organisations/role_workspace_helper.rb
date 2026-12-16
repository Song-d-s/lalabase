# frozen_string_literal: true

module Organisations
  module RoleWorkspaceHelper
    def role_view_path(role, matrix: false)
      query = matrix ? { view: 'matrix' } : {}
      return organisation_roles_path(current_organisation, query) unless role
      return new_organisation_role_path(current_organisation, query) if role.new_record?

      edit_organisation_role_path(current_organisation, role, query)
    end

    def role_members(role, counts)
      t('role_workspace.members', count: role.persisted? ? counts.fetch(role.id, 0) : 0)
    end

    def role_invitations(role, counts)
      t('role_workspace.invitations', count: role.persisted? ? counts.fetch(role.id, 0) : 0)
    end

    def role_editable?(role)
      !role.account_admin? && policy(role).update?
    end

    def role_editor_name(role)
      role.persisted? ? membership_role_name(role) : t('organisations.roles.new.title')
    end

    def role_permission_checked?(permissions, submitted, category, action, editable)
      value = submitted&.dig(category.to_s, action) if editable
      value.nil? ? permissions.dig(category, action) : value == '1'
    end

    def role_permission_lock(role, category, counts)
      if !role.billable? && Role::FORBIDDEN_BILLABLE_FALSE_CATEGORIES.include?(category.to_s)
        t('role_workspace.guest_lock')
      elsif Role::INVITATION_FORBIDDEN_CATEGORIES.include?(category.to_s) && counts.fetch(role.id, 0).positive?
        t('role_workspace.invitation_lock')
      else
        t('flash.roles.permission_beyond_reach')
      end
    end
  end
end
