# frozen_string_literal: true

class Organisations::RolesController < Organisations::BaseController
  include Organisations::RoleWorkspace

  before_action :set_role, only: %i[show edit update destroy set_default]

  def index
    authorize Role
    render_workspace
  end

  def show
    authorize @role
  end

  def new
    @role = current_organisation.roles.new
    authorize @role
    render_workspace
  end

  def edit
    authorize @role
    return redirect_to workspace_path, alert: t('flash.roles.account_admin_no_edit') if @role.account_admin?

    render_workspace
  end

  def create
    @role = current_organisation.roles.new
    authorize @role
    save_role(t('flash.roles.created'))
  end

  def update
    authorize @role
    return redirect_to workspace_path, alert: t('flash.roles.account_admin_no_change'), status: :see_other if @role.account_admin?

    save_role(t('flash.roles.updated'))
  end

  def destroy
    authorize @role
    # Recheck under the row lock. A new assignment must not slip in between
    # these checks and the dependent nullification on destroy.
    @role.with_lock do
      if @role.account_admin?
        redirect_to workspace_path, alert: t('flash.roles.account_admin_no_delete'), status: :see_other
      elsif @role.is_default?
        redirect_to workspace_path, alert: t('flash.roles.default_no_delete'), status: :see_other
      elsif @role.memberships.any?
        redirect_to workspace_path, alert: t('flash.roles.has_members'), status: :see_other
      elsif @role.invitations.pending.exists?
        redirect_to workspace_path, alert: t('flash.roles.has_invitations'), status: :see_other
      else
        @role.destroy!
        redirect_to workspace_path, notice: t('flash.roles.deleted'), status: :see_other
      end
    end
  rescue ActiveRecord::RecordNotDestroyed => e
    redirect_to workspace_path, alert: t('flash.shared.delete_error', error: e.record.errors.full_messages.to_sentence), status: :see_other
  end

  def set_default
    authorize @role, :set_default?
    return redirect_to workspace_path, alert: t('flash.roles.account_admin_no_default'), status: :see_other if @role.account_admin?

    result = Actors::SaveRole.call(role: @role, role_params: {}, permissions: {}, current_user: current_user, make_default: true)
    if result.success?
      redirect_to workspace_path, notice: t('flash.roles.default_set'), status: :see_other
    else
      redirect_to workspace_path, alert: result.errors.to_sentence, status: :see_other
    end
  end

  private

  def save_role(notice)
    @make_default = params[:make_default] == '1'
    @submitted_permissions = submitted_permission_params
    result = Actors::SaveRole.call(
      role: @role, role_params: role_params, permissions: @submitted_permissions,
      current_user: current_user, make_default: @make_default
    )

    if result.success?
      redirect_to workspace_path, notice: notice, status: :see_other
    else
      flash.now[:alert] = t('flash.shared.save_error', error: result.errors.to_sentence)
      render_workspace(status: :unprocessable_entity)
    end
  end

  def set_role
    @role = current_organisation.roles.find(params[:id])
  end

  # GUARD-RAIL: do NOT add :billable to this permit list without first
  # authorizing against RolePolicy#update_billable? (Account-Owner-only, D10,
  # doc/billing_agentur_konto_plan.md), separately from the `authorize @role`
  # call above. That call only checks the NORMAL role-editing permission
  # (any org-admin) -- adding :billable here without the extra check would
  # let any org-admin flip billable and self-serve a free tier, exactly the
  # cost bypass D10 exists to prevent. There is currently NO UI for changing
  # billable at all (Phase 1 scope, T6), so this permit list is deliberately
  # missing it, not an oversight.
  def role_params
    # A permission-only edit leaves the name and description out of the PATCH.
    return {} if @role&.persisted? && !params.key?(:role)

    params.require(:role).permit(:title, :description)
  end

  def permission_params
    params.require(:permissions).permit(Permission::CATEGORIES)
  end

  # Whitelisted permissions submitted with the role form, or {} when none were submitted.
  # Using permission_params (not raw params[:permissions]) strips actions not in
  # Permission::CATEGORIES, so a tampered/injected action no longer fails the whole update.
  def submitted_permission_params
    return {} if params[:permissions].blank?

    permission_params.to_h
  end
end
