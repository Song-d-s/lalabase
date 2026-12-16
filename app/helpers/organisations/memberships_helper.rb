# frozen_string_literal: true

module Organisations
  module MembershipsHelper
    # What the members list keeps in its address, and what travels only with
    # the history of one person (also read by ConversationHandoverRequestsController).
    LIST_KEYS = %i[q sort direction].freeze
    HISTORY_KEYS = [:page, :items, *MembershipActivityQuery::FILTERS].freeze

    def membership_role_name(role)
      return t('member_management.no_role') unless role

      return role.title if role.title == Role::GUEST_TITLE && !role.guest?

      t("organisations.memberships.index.role_labels.#{role.title}", default: role.title)
    end

    def membership_role_options(membership, roles)
      current = membership_role_name(membership.role)
      name = viewer_display_name(membership.user)
      choices = [nil, *roles].map do |role|
        title = membership_role_name(role)
        change = if role
                   t('member_management.role_change', name: name, previous: current, role: title)
                 else
                   t('member_management.role_removal', name: name, previous: current)
                 end
        [title, role&.id.to_s, { data: { change: change, admin: role&.account_admin?, description: role&.description } }]
      end
      options_for_select(choices, membership.role_id.to_s)
    end

    def membership_access_question(membership, handover_requested:)
      details = { name: viewer_display_name(membership.user), organisation: membership.organisation.name }
      unless membership.active?
        return t('member_management.confirm_unblock_without_role', **details) unless membership.role

        question = t('member_management.confirm_unblock', **details, role: membership_role_name(membership.role))
        return membership.role.account_admin? ? "#{question} #{t('member_management.grant_admin')}" : question
      end
      return t('member_management.confirm_block_self', **details) if membership.user_id == current_user.id

      question = t('member_management.confirm_block', **details)
      handover_requested ? "#{question} #{t('member_management.handover_unconfirmed')}" : question
    end

    # The options of a role select for an invitation. A role an invitation may
    # not carry (Role#grantable_by_invitation?) stays in the list, disabled and
    # marked, so nobody wonders where it went. `roles` come with their rights
    # loaded; `blank` is the text of a first option without a role, or nil.
    def invitation_role_options(roles, selected:, blank: nil)
      refused, given = roles.partition { |role| !role.grantable_by_invitation? }
      choices = roles.map do |role|
        name = membership_role_name(role)
        [given.include?(role) ? name : t('member_management.invitation_role_disabled', role: name), role.id]
      end
      choices.unshift([blank, '']) if blank
      options_for_select(choices, selected: selected.to_s, disabled: refused.map(&:id))
    end

    def invitation_fallback_role(invitation)
      invitation.conversation_only? ? t('organisations.roles.index.role_labels.guest') : t('member_management.default_role')
    end

    def membership_list_path(**changes)
      organisation_memberships_path(current_organisation,
                                    **membership_list_params.merge(changes))
    end

    def membership_list_params
      @membership_list_params ||= begin
        # Existing activity bookmarks use user_id. Keep exactly one selection
        # and carry history filters only between views of the same person.
        selection = %i[user_id membership_id invitation_id].find { |key| params[key].present? }
        keys = [*LIST_KEYS]
        keys << selection if selection
        keys.push(*HISTORY_KEYS) if %i[user_id membership_id].include?(selection)
        params.permit(*keys).to_h.symbolize_keys.compact_blank
      end
    end

    def membership_tab_path(membership, activity:)
      selection = activity ? { user_id: membership.user_id } : { membership_id: membership.id }
      state = membership_list_params.except(:membership_id, :user_id, :invitation_id)
      organisation_memberships_path(current_organisation, **state, **selection)
    end

    def membership_row_path(membership, selected:)
      return membership_panel_path if selected
      return membership_panel_path(user_id: membership.user_id) if membership_list_params.key?(:user_id)

      membership_panel_path(membership_id: membership.id)
    end

    # Close or change person. Only the list's own state survives.
    def membership_panel_path(**selection)
      organisation_memberships_path(current_organisation, **membership_list_params.slice(*LIST_KEYS), **selection)
    end

    def membership_sort_path(column)
      direction = params[:sort] == column && params[:direction] != 'desc' ? 'desc' : 'asc'
      membership_list_path(sort: column, direction: direction)
    end
  end
end
