# frozen_string_literal: true

# app/services/actors/destroy_role.rb
#
# Deletes one role of an organisation. Rights are the caller's (RolePolicy).
# The checks run again under the role's row lock: a membership or an
# invitation that takes the role between the page and the delete must not be
# nullified by the dependents of the destroy. The account admin role, the
# default role and a role somebody holds or is invited with stay.
module Actors
  class DestroyRole < BaseActor
    def initialize(role:, current_user:)
      super()
      @role = role
      @current_user = current_user
    end

    # A destroy leaves no surviving primary record.
    def record
      nil
    end

    def perform
      @role.lock!
      refuse!(:account_admin_no_delete) if @role.account_admin?
      refuse!(:default_no_delete) if @role.is_default?
      refuse!(:has_members) if @role.memberships.exists?
      refuse!(:has_invitations) if @role.invitations.pending.exists?

      @role.destroy!
    rescue ActiveRecord::RecordNotDestroyed => e
      raise ActorError.new(
        [I18n.t('flash.shared.delete_error', error: e.record.errors.full_messages.to_sentence)],
        code: :not_destroyed
      )
    end

    private

    attr_reader :current_user

    def refuse!(code)
      raise ActorError.new([I18n.t("flash.roles.#{code}")], code: code)
    end
  end
end
