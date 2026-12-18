# frozen_string_literal: true

# app/services/actors/remove_ai_configuration.rb
#
# "Zugang entfernen" — the companion Actors::SaveAiConfiguration deliberately refuses to
# be (doc/ki_bereich_navigation_plan.md, decision E2 Weg A, sharpened by E2a).
#
# Revocation clears only the organisation's own credentials and the last
# connection verdict. A package, if selected, continues to govern chat.
module Actors
  class RemoveAiConfiguration < BaseActor
    # The provider remains metadata, including for the speech restriction.
    # It cannot authorize chat once the key has been removed.
    CLEARED = (AiConfigurationAudit::COLUMNS - %i[ai_provider]).freeze

    def initialize(organisation:, current_user:)
      super()
      @organisation = organisation
      @current_user = current_user
    end

    def record
      @organisation
    end

    def perform
      # Same lock and the same reason as Actors::SaveAiConfiguration#perform: the audit
      # row's "from" side is a comparison against a stored state, and that comparison is
      # a lie if the row has moved under this request. lock! reloads, so it runs before
      # anything is read.
      @organisation.lock!

      # Revocation must also work when the previous key cannot be decrypted
      # or unrelated legacy fields fail validation. The audit needs only its
      # presence, so compare against the stored ciphertext on removal.
      previous = AiConfigurationAudit.snapshot(@organisation, removing: true)
      cleared = CLEARED.index_with(nil).merge(ai_connection_status: nil, ai_connection_checked_at: nil,
                                              updated_at: Time.current)
      raise ActiveRecord::StaleObjectError.new(@organisation, 'update') unless @organisation.update_columns(cleared)

      AiConfigurationAudit.call(organisation: @organisation, current_user: @current_user,
                                before: previous, after: AiConfigurationAudit.snapshot(@organisation))
    end
  end
end
