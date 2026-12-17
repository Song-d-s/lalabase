# frozen_string_literal: true

# Who may dictate in an organisation (DictationChannel): every active member. The
# audio and the words are the person's own and no record is read, so there is no
# further right to ask. Whether the organisation has live speech recognition at
# all is not a right; the registry answers that
# (organisation.ai_available_for?(:dictation)).
class DictationPolicy < ApplicationPolicy
  def create?
    return false unless organisation

    AccessCheck::ProjectAccessService.active_member?(user, organisation)
  end
end
