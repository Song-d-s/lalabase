# frozen_string_literal: true

# Apply only submitted changes. An explicit '0' revokes a grant. A missing
# checkbox (for example a locked right) leaves the stored permission alone.
class RolePermissionSync
  def self.call(role:, permissions:)
    stored = role.permissions.index_by { |permission| [permission.category, permission.action] }
    permissions.each do |category, actions|
      actions.each do |action, value|
        permission = stored[[category.to_s, action.to_s]]
        allowed = value == '1'
        next if (permission&.allowed || false) == allowed

        permission ||= role.permissions.build(category: category, action: action)
        permission.update!(allowed: allowed)
      end
    end
    role
  end
end
