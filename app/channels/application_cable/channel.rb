# frozen_string_literal: true

module ApplicationCable
  class Channel < ActionCable::Channel::Base
    private

    # The session this connection was made with is still the person's: signing
    # out raises users.session_version (config/initializers/session_version.rb),
    # and the user of the connection was loaded with the number of its session. A
    # cable connection outlives a sign-out elsewhere, so a channel asks this.
    def session_current?
      User.where(id: current_user.id, session_version: current_user.session_version).exists?
    end
  end
end
