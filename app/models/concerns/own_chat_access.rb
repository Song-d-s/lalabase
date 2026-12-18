# frozen_string_literal: true

# Shared by the organisation and its admin view. A stored key may still
# need a model before it can serve chat.
module OwnChatAccess
  def own_ai_credentials?(provider = AiCredential::PROVIDER_OPENAI)
    name = AiCredential.normalize_provider(ai_provider)
    name.present? && name == AiCredential.normalize_provider(provider) && ai_access_token.present?
  end

  # Existing callers include CostCalculator's lane-specific predicates.
  alias has_own_ai_credentials? own_ai_credentials?

  def ai_provider_display_name
    AiCredential.provider_display_names[AiCredential.normalize_provider(ai_provider)]
  end

  # The same local shape checks on save and on read. Public addresses are
  # checked again by the transport before connecting to a customer endpoint.
  def own_ai_token_usable?(provider)
    return false unless own_ai_credentials?(provider)

    case AiCredential.normalize_provider(provider)
    when AiCredential::PROVIDER_OPENAI
      ai_access_token.length > 20 && ai_access_token.start_with?('sk-', 'org-')
    when AiCredential::PROVIDER_OPENAI_COMPATIBLE
      uri = URI.parse(ai_api_base.to_s)
      uri.is_a?(URI::HTTPS) && uri.hostname.present? && uri.userinfo.nil?
    when AiCredential::PROVIDER_ANTHROPIC
      true
    else
      false
    end
  rescue URI::InvalidURIError
    false
  end
end
