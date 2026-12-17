# frozen_string_literal: true

# An open conversation follows new posts through its own stream source
# (conversation_live_controller.js). The list of the conversations beside the lane
# carries a stream source of its own, so a spec that waits for "a" connected source
# can go on before the conversation listens. Wait for the conversation's.
module ConversationLiveHelpers
  LIVE = '[data-controller~="conversation-live"]'

  def wait_for_conversation_live
    expect(page).to have_css("#{LIVE} turbo-cable-stream-source[connected]", visible: :all)
  end
end

RSpec.configure do |config|
  config.include ConversationLiveHelpers, type: :system
end
