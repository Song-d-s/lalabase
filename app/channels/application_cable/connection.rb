# frozen_string_literal: true

module ApplicationCable
  class Connection < ActionCable::Connection::Base
    identified_by :current_user

    def connect
      self.current_user = find_verified_user
    end

    # A message that was still on its way when the socket closed is dropped. Action
    # Cable drops it as well, and prints it into the log at error level, whole: for a
    # dictation that is a piece of somebody's voice (DictationChannel), and it is no
    # error that a page was closed while somebody spoke.
    def dispatch_websocket_message(websocket_message)
      super if websocket.alive?
    end

    # The same for a message to a subscription that is gone: Action Cable raises, and
    # its rescue prints the message. Nothing of a page waits for the answer to one.
    def handle_channel_command(payload)
      return if payload['command'] == 'message' && subscriptions.identifiers.exclude?(payload['identifier'])

      super
    end

    private

    def find_verified_user
      if (verified_user = env['warden'].user)
        verified_user
      else
        reject_unauthorized_connection
      end
    end
  end
end
