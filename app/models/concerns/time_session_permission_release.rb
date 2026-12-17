# frozen_string_literal: true

# Leaving an organisation ends the time rights on its projects. The project
# grants themselves survive a removal (a re-invited member finds them again),
# but the time rights were the grant that outlived every exit, so they go.
# Deactivation keeps them: it is reversible, and every reader already refuses
# a deactivated member.
#
# Included by ::Membership AND Admin::Membership: both classes map to the
# `memberships` table and never share a save cycle. Until 2026-12-17 the
# callback stood in ::Membership alone, and a removal by the operator
# (Admin::UsersController#destroy_membership) or an erasure in the backend
# kept the rows. As a concern it is held by the twin parity guard
# (spec/models/admin_twin_concern_parity_guard_spec.rb).
module TimeSessionPermissionRelease
  extend ActiveSupport::Concern

  included do
    after_destroy :drop_time_session_permissions
  end

  private

  def drop_time_session_permissions
    project_ids = Project.unscoped.where(organisation_id: organisation_id).select(:id)
    TimeSessionPermission.where(user_id: user_id, project_id: project_ids).delete_all
  end
end
