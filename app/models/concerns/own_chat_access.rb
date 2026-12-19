# frozen_string_literal: true

# Shared by the organisation and its admin view. A stored key may still
# need a model before it can serve chat.
module OwnChatAccess
  # An own endpoint: HTTPS, a host, and no credentials inside the address.
  # Asked on save (Actors::SaveAiConfiguration) and on every read below.
  def self.https_endpoint?(uri)
    uri.is_a?(URI::HTTPS) && uri.hostname.present? && uri.userinfo.nil?
  end

  # Has this organisation set up its OWN access, i.e. is a key stored behind
  # "Eigene Konfiguration" (doc/ki_zugang_umbau_plan.md D7)? Read without
  # decrypting. NOT the same question as `ai_package_id.blank?`, which says
  # nothing about whether a key exists, and not whether that key can serve
  # chat yet (a native key may still wait for its model).
  def ai_custom_access_configured?
    has_attribute?(:ai_access_token) && read_attribute_before_type_cast(:ai_access_token).present?
  end

  def own_ai_credentials?(provider = AiCredential::PROVIDER_OPENAI)
    name = AiCredential.normalize_provider(ai_provider)
    name.present? && name == AiCredential.normalize_provider(provider) && ai_access_token.present?
  end

  # Existing callers include CostCalculator's lane-specific predicates.
  alias has_own_ai_credentials? own_ai_credentials?

  # The same local shape checks on save and on read. Public addresses are
  # checked again by the transport before connecting to a customer endpoint.
  def own_ai_token_usable?(provider)
    return false unless own_ai_credentials?(provider)

    case AiCredential.normalize_provider(provider)
    when AiCredential::PROVIDER_OPENAI
      ai_access_token.length > 20 && ai_access_token.start_with?('sk-', 'org-')
    when AiCredential::PROVIDER_OPENAI_COMPATIBLE
      OwnChatAccess.https_endpoint?(URI.parse(ai_api_base.to_s))
    when AiCredential::PROVIDER_ANTHROPIC
      true
    else
      false
    end
  rescue URI::InvalidURIError
    false
  end
end
