# frozen_string_literal: true

module Organisations
  module RoleWorkspace
    extend ActiveSupport::Concern

    included do
      helper_method :workspace_path, :role_view_params
    end

    private

    def render_workspace(status: :ok)
      @view = role_view_params[:view] || 'list'
      roles = policy_scope(Role)
      roles = roles.preload(:permissions) if @view == 'matrix'
      @roles = roles.to_a.sort_by { |role| [role.account_admin? ? 0 : 1, role.is_default? ? 0 : 1, role.title] }
      # Only rows that name a role: a fetch for an unsaved role (id nil) must find 0.
      @member_counts = current_organisation.memberships.where.not(role_id: nil).group(:role_id).count
      @invitation_counts = current_organisation.invitations.pending.where.not(role_id: nil).group(:role_id).count
      # Keep the stored identity for policy checks and headings, even after a
      # rejected rename. Only the form fields represent the attempted values.
      if @role
        @stored_role = @role.persisted? ? @roles.find { |role| role.id == @role.id } : current_organisation.roles.build
        @permissions = view_context.role_rights(@stored_role)
        @blocked_count = @role.persisted? ? @stored_role.memberships.inactive.count : 0
      end
      render :index, status: status
    end

    def role_view_params
      params[:view] == 'matrix' ? { view: 'matrix' } : {}
    end

    def workspace_path
      organisation_roles_path(current_organisation, role_view_params)
    end
  end
end
