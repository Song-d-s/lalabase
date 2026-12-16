# frozen_string_literal: true

# What a request to hand over one's conversations is ("Um Übergabe bitten" in the
# membership): one inbox row of the member, a system
# message whose subject is the organisation and whose payload names this action
# (written by Actors::RequestConversationHandover). The row names no conversation
# and holds no id of one: the admin who asks must not learn whether there is one.
#
# The membership shows only whether the viewing admin sent this request today.
# Use the same key as the writer, regardless of the state of the inbox row.
#
# Entry point: row?, requested_today?, fingerprint
module Conversations
  module HandoverRequest
    ACTION = 'conversation_handover_requested'
    SUBJECT_TYPE = 'Organisation'

    module_function

    def fingerprint(membership:, current_user:)
      Digest::SHA256.hexdigest([ACTION, membership.organisation_id, current_user.id, membership.user_id, Date.current.iso8601].join(':'))
    end

    def requested_today?(membership:, current_user:)
      Notification.exists?(organisation_id: membership.organisation_id, recipient_id: membership.user_id,
                           channel: Notifications::Constants::CHANNEL_IN_APP,
                           dedupe_fingerprint: fingerprint(membership: membership, current_user: current_user))
    end

    def row?(notification)
      notification.event_type.to_s == Notifications::Constants::EVENT_TYPE_SYSTEM_MESSAGE &&
        notification.notifiable_type == SUBJECT_TYPE &&
        notification.payload.is_a?(Hash) && notification.payload['action'] == ACTION
    end
  end
end
