# frozen_string_literal: true

# Where an answer without a script leads back to: the page of the conversation, on
# a phone with `viewport=mobile`. A page of a conversation without that word is the
# desk's, and the desk shows a conversation in the lane of its list, which a browser
# without a script does not load. That reader came from the phone page (the lane's
# <noscript> link leads there), and their way back has to name it again; until
# 2026-12-17 every such answer led to the list and the conversation was gone.
#
# The word comes from the request (the reply field sends `viewport`) or from the
# page the form was sent from (ConversationsHelper.referer_query, this host only).
module ConversationPageReturn
  extend ActiveSupport::Concern

  MOBILE = 'mobile'

  private

  def conversation_page_path(conversation)
    organisation_conversation_path(current_organisation, conversation, **phone_page_query)
  end

  def phone_page_query
    asked = params[:viewport].presence || ConversationsHelper.referer_query(request)['viewport']
    asked == MOBILE ? { viewport: MOBILE } : {}
  end
end
