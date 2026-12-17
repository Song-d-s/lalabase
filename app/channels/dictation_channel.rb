# frozen_string_literal: true

# The microphone button of a page: audio comes in, words go out, both only
# between this one page and the server. There is no stream here and nothing is
# broadcast: what somebody says is told to the page they say it in.
#
# The page subscribes with the organisation it writes in (`organisation_id`), the
# key of the service it named to the person (`recipient`) and a token of its own
# (`dictation`, so two in one page are two subscriptions). It then sends
#   audio   { number:, pcm: }   a piece, numbered 0, 1, 2 ... (Dictations::IncomingAudio)
#   finish  { count: }          the person stopped; the last words follow
#   cancel                      throw it away
# and hears the events of Dictations::Session, or { event: 'refused', reason: } and
# the rejection of its subscription.
#
# ⚠️ What a person says is in these messages. Action Cable writes a message into
# the log in four places; each is closed:
# * the line of an action (debug level): the key `pcm` is filtered
#   (config/initializers/filter_parameter_logging.rb);
# * the line of a transmission (debug level): #tell hands the message to the
#   connection itself instead of calling #transmit;
# * the two error lines that repeat a whole incoming message, after an action that
#   raised (every action here is rescued) and for a message that comes after the
#   subscription or the socket is gone (ApplicationCable::Connection).
class DictationChannel < ApplicationCable::Channel
  def subscribed
    organisation = organisation_to_write_in
    return refuse(:unavailable) unless organisation

    @session = Dictations::Session.open(organisation: organisation, user: current_user, recipient: params[:recipient]) { |event| tell(event) }
    @session.start
    # The socket closed while the questions above were asked: #unsubscribed ran
    # before there was anything to end.
    @session.cancel if unsubscribed?
  rescue Dictations::Refused => e
    refuse(e.reason)
  rescue StandardError => e
    # Action Cable would log it and answer nothing, and the page would go on waiting.
    Rails.logger.error "DictationChannel: #{e.class} at #{e.backtrace&.first}"
    tell(event: 'ended', reason: 'failed')
    reject
  end

  def unsubscribed
    @session&.cancel
  end

  def audio(data)
    quietly { @session&.audio(data['number'], data['pcm']) }
  end

  def finish(data)
    quietly { @session&.finish(data['count'].is_a?(Integer) ? data['count'] : 0) }
  end

  def cancel
    quietly { @session&.cancel }
  end

  private

  # The organisation named, when this person writes in it now. A cable connection
  # outlives a sign-out elsewhere and the end of a membership, so both are asked
  # here. nil for anything else, and one answer for all of it.
  def organisation_to_write_in
    id = params[:organisation_id]
    return nil unless id.is_a?(String) && session_current?

    organisation = Organisation.find_by(id: id)
    return nil unless organisation

    organisation if ActsAsTenant.with_tenant(organisation) { DictationPolicy.new(current_user, organisation).create? }
  end

  # See Conversations::LiveChannel: signing out raises users.session_version.
  def session_current?
    User.where(id: current_user.id, session_version: current_user.session_version).exists?
  end

  def refuse(reason)
    tell(event: 'refused', reason: reason.to_s)
    reject
  end

  # What #transmit does, without its log line: that one prints the words.
  def tell(event)
    connection.transmit(identifier: @identifier, message: event)
  end

  # An action that raised is logged by Action Cable with the message it was sent.
  def quietly
    yield
  rescue StandardError => e
    Rails.logger.error "DictationChannel: #{e.class} at #{e.backtrace&.first}"
    @session&.cancel
  end
end
