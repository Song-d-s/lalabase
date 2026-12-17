# frozen_string_literal: true

module RolesHelper
  def category_name(category)
    I18n.t("views.helpers.roles.categories.#{category}", default: category.to_s.humanize)
  end

  def permission_name(category, action)
    I18n.t("views.helpers.roles.names.#{category}.#{action}")
  end

  def get_permission_description(category, action)
    I18n.t("views.helpers.roles.descriptions.#{category}.#{action}", default: :'views.helpers.roles.descriptions.none_available')
  end

  # Project access treats writing as reading too (RoleProjectRightsService#can_read?).
  # Keep the display of included rights separate from the grants the form submits.
  def permission_included_by(category, action)
    if category.to_s == 'projects' && action.to_s.start_with?('read_access_')
      write_action = action.to_s.sub(/\Aread_/, 'write_')
      return write_action if Permission::CATEGORIES[:projects].include?(write_action)
    end

    Permission::IMPLIED_BY[[category.to_s, action.to_s]]&.first
  end

  # Index the preloaded grants once per role, including explicit false values
  # for every missing entry so the matrix and editor start from the same state.
  def role_rights(role)
    rights = Permission::CATEGORIES.transform_values { |actions| actions.index_with(role.account_admin?) }
    return rights if role.account_admin?

    role.permissions.each do |permission|
      actions = rights[permission.category.to_sym]
      actions[permission.action] = permission.allowed? if actions&.key?(permission.action)
    end
    rights
  end

  # Why the editor cannot change this right of the role, or nil when they can.
  # ONE rule for the checkbox and the sentence beside a locked one.
  def role_permission_lock(role, category, action, pending_invitations:)
    category = category.to_s
    return t('flash.roles.account_admin_no_change') if role.account_admin?
    return t('role_workspace.guest_lock') if !role.billable? && Role::FORBIDDEN_BILLABLE_FALSE_CATEGORIES.include?(category)
    # While an invitation names the role, a right it forbids may still be revoked, never granted.
    if pending_invitations.positive? && Role::INVITATION_FORBIDDEN_CATEGORIES.include?(category) &&
       !role.has_permission?(category, action)
      return t('role_workspace.invitation_lock')
    end
    return if role_editability[role] && permission_editability[[category, action.to_s]]

    t('flash.roles.permission_beyond_reach')
  end

  def editable_role_permission?(role, category, action, pending_invitations:)
    role_permission_lock(role, category, action, pending_invitations: pending_invitations).nil?
  end

  private

  def role_editability
    @role_editability ||= Hash.new do |cache, role|
      cache[role] = role.new_record? ? policy(role).create? : policy(role).update?
    end
  end

  # The editor's own grants, the same for every role they look at.
  def permission_editability
    @permission_editability ||= Hash.new do |cache, key|
      cache[key] = policy(Role).change_permission?(*key)
    end
  end
end
