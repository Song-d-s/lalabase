# frozen_string_literal: true

module Organisations
  # "Um Übergabe bitten" in the membership detail: an account
  # admin asks an active member to hand over their conversations before they leave
  # (Actors::RequestConversationHandover, one row in the member's inbox).
  #
  # It reads no conversation, and the answer is the same for everybody it is
  # allowed for: the members list as it stood, with one sentence, whether the member has
  # conversations or not, and also when the request of today exists already. A
  # refusal is the page's own (Pundit, as for the other writes of the members
  # page); a membership of another organisation is not found.
  class ConversationHandoverRequestsController < BaseController
    # What the members list keeps in its address (Organisations::MembershipsHelper#membership_list_params).
    LIST_STATE = [*MembershipsHelper::LIST_KEYS, :membership_id, *MembershipsHelper::HISTORY_KEYS].map(&:to_s).freeze

    def create
      membership = policy_scope(Membership).find(params[:membership_id])
      authorize membership, :request_handover?

      result = Actors::RequestConversationHandover.call(membership: membership, current_user: current_user)
      # The actor asks the same policy question again, under a lock of the member's
      # row; its refusal is the page's.
      # Anything else that went wrong is no refusal: a 500, its text stays in the log.
      unless result.success?
        raise Pundit::NotAuthorizedError if result.code == :forbidden

        return head(:internal_server_error)
      end

      notice = t('member_management.handover_requested', name: helpers.viewer_display_name(membership.user))
      redirect_to organisation_memberships_path(current_organisation, **list_state), status: :see_other, notice: notice
    end

    private

    # Old clients omit the panel id. Only reopen the member actually asked,
    # and keep that person's activity filters across the request.
    def list_state
      state = request.request_parameters.slice(*LIST_STATE).select { |_key, value| value.is_a?(String) }.symbolize_keys
      state[:membership_id] == params[:membership_id] ? state : state.slice(*MembershipsHelper::LIST_KEYS)
    end
  end
end
