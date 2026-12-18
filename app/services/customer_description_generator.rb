# frozen_string_literal: true

# Builds client-facing summaries in the requester's language, using the
# organisation's selected chat tier. Failures leave the description empty.
class CustomerDescriptionGenerator
  MAX_LENGTH = 250 # Maximum 250 characters for complete sentences
  MIN_LENGTH_FOR_LONG_SESSIONS = 500 # For sessions > 2 hours
  LONG_SESSION_THRESHOLD = 7200 # 2 hours in seconds

  def initialize(time_session)
    @time_session = time_session
    @ticket = time_session.ticket
    @organisation = time_session.organisation
  end

  def generate
    # GDPR opt-in gate: skip quietly for KI-off orgs so the seam's AiDisabledError
    # doesn't land in the rescue below as per-time-session error-log noise.
    return nil unless @organisation&.ai_enabled?

    prompt = build_prompt(build_context)
    clean_and_truncate(call_chat(prompt))
  rescue Lalabase::Llm::QuotaExceededError
    # Quota paused: best-effort feature, skip quietly (customer_description stays
    # empty) rather than logging an error for an expected state.
    Rails.logger.debug { "CustomerDescriptionGenerator: skipping TimeSession #{@time_session.id} — AI quota exhausted" }
    nil
  rescue StandardError => e
    Rails.logger.error("CustomerDescriptionGenerator failed for TimeSession #{@time_session.id}: " \
                       "#{Lalabase::Llm::Provider.error_kind(e)}")
    nil
  end

  private

  # Build context data from ticket, posts, and user description
  #
  # @return [Hash] Context data for prompt generation
  def build_context
    {
      ticket_title: @ticket&.title,
      ticket_content: extract_ticket_content,
      relevant_posts: fetch_relevant_posts,
      user_description: @time_session.description,
      has_ticket: @ticket.present?
    }
  end

  # Extract plain text from ticket content (ActionText)
  #
  # @return [String, nil] Plain text content or nil
  def extract_ticket_content
    return nil unless @ticket&.content

    @ticket.content.to_plain_text
  end

  # Fetch posts that are relevant for this time session
  # Only includes:
  # - Public posts (is_private = false)
  # - ALL posts created before or on the day of the time session
  #
  # @return [Array<String>] Array of post plain text content
  def fetch_relevant_posts
    return [] unless @ticket

    # Get end of day for the occurred_on date to include all posts from that day
    end_of_session_day = @time_session.occurred_on.end_of_day

    @ticket.posts
           .public_posts
           .where('created_at <= ?', end_of_session_day)
           .order(created_at: :asc)
           .pluck(:plain_text_version) # No limit - include all relevant posts
  end

  # Build the user prompt
  #
  # @param context [Hash] Context data
  # @return [String] Formatted prompt
  def build_prompt(context)
    if context[:has_ticket]
      build_prompt_with_ticket(context)
    else
      build_prompt_without_ticket(context)
    end
  end

  # Build prompt when ticket context is available
  #
  # @param context [Hash] Context data
  # @return [String] Formatted prompt
  def build_prompt_with_ticket(context)
    ticket_details = prompt_text('ticket_details', content: truncate_text(context[:ticket_content], 500)) if context[:ticket_content].present?
    communication = prompt_text('communication', posts: format_posts(context[:relevant_posts])) if context[:relevant_posts].any?

    prompt_text('with_ticket', ticket_title: context[:ticket_title], ticket_details: ticket_details,
                               communication: communication, user_description: context[:user_description], **length_texts)
  end

  # Build prompt when no ticket is linked
  #
  # @param context [Hash] Context data
  # @return [String] Formatted prompt
  def build_prompt_without_ticket(context)
    prompt_text('without_ticket', **length_texts, user_description: context[:user_description])
  end

  # The length the description has to keep to: a floor for a long session, a cap for any other.
  def length_texts
    kind, characters = long_session? ? [:long, MIN_LENGTH_FOR_LONG_SESSIONS] : [:short, MAX_LENGTH]
    { length_rule: prompt_text("length_rule_#{kind}", characters: characters),
      length: prompt_text("length_#{kind}", characters: characters) }
  end

  def long_session?
    @time_session.duration && @time_session.duration > LONG_SESSION_THRESHOLD
  end

  # The wording lives in config/locales/prompts.*.yml; its language is decided in Prompts.
  def prompt_text(key, **)
    Lalabase::Llm::Prompts.text("customer_description.#{key}", **)
  end

  # Format posts for inclusion in prompt
  #
  # @param posts [Array<String>] Post contents
  # @return [String] Formatted posts
  def format_posts(posts)
    # Include ALL posts, but truncate each to 300 characters for better context
    posts.map.with_index do |post, index|
      truncated = truncate_text(post, 300)
      prompt_text('post', number: index + 1, text: truncated)
    end.join("\n---\n")
  end

  # Truncate text to specified length
  #
  # @param text [String] Text to truncate
  # @param length [Integer] Max length
  # @return [String] Truncated text
  def truncate_text(text, length)
    return '' if text.blank?

    text.strip.truncate(length, omission: '...')
  end

  def call_chat(prompt)
    provider = Lalabase::Llm::Factory.for_feature(:customer_description, @organisation)

    start_time = Time.current
    result = provider.chat(
      messages: [
        { role: 'system', content: system_prompt },
        { role: 'user', content: prompt }
      ],
      max_tokens: 1000
    )
    track_usage(provider, result)

    duration = Time.current - start_time
    log_api_call(duration, result)

    result[:content].to_s.strip.presence
  rescue Lalabase::Llm::Provider::TruncatedError => e
    # A reply that used the whole budget before emitting text is still billable.
    track_usage(provider, e.result)
    nil
  end

  def track_usage(provider, result)
    Lalabase::Llm::UsageTracking.record(
      organisation: @organisation, provider: provider,
      token_usage: result[:token_usage], model: result[:model_used],
      call_type: 'customer_description',
      action: Lalabase::Llm::ActionRegistry::CUSTOMER_DESCRIPTION, subject: @time_session
    )
  end

  # System prompt
  #
  # @return [String] System prompt
  def system_prompt
    prompt_text('system')
  end

  # Clean and truncate response to appropriate length
  # Only truncates at sentence boundaries to avoid incomplete sentences
  #
  # @param text [String] Raw response
  # @return [String, nil] Cleaned and truncated text or nil if blank
  def clean_and_truncate(text)
    return nil if text.blank?

    # Remove quotes if present
    cleaned = text.gsub(/^["']|["']$/, '').strip

    # For long sessions, don't truncate aggressively
    max_length = long_session? ? MIN_LENGTH_FOR_LONG_SESSIONS : MAX_LENGTH

    # Allow 20% buffer for sentence completion
    flexible_max = (max_length * 1.2).to_i

    # Check if text ends with proper sentence ending
    ends_with_sentence = cleaned.match?(/[.!?]\s*\z/)

    # If text is within flexible limit AND ends properly, keep as-is
    return cleaned if cleaned.length <= flexible_max && ends_with_sentence

    # Text is too long OR doesn't end properly - find last complete sentence
    truncated = truncate_at_sentence_end(cleaned, flexible_max)

    # If we still couldn't find a good sentence boundary, fall back to hard truncate
    # This should be rare if the AI follows instructions
    # Only fall back if result is blank or extremely short (< 50 chars)
    if truncated.blank? || truncated.length < 50
      Rails.logger.warn("CustomerDescriptionGenerator: Could not find sentence boundary for TimeSession #{@time_session.id}, using hard truncate")
      cleaned.truncate(max_length, omission: '...')
    else
      truncated
    end
  end

  # Truncate text at the last complete sentence within max_length
  # Recognizes sentence endings: . ! ?
  # Avoids truncating at abbreviations like "z.B." or "etc."
  #
  # @param text [String] Text to truncate
  # @param max_length [Integer] Maximum length
  # @param force_sentence_end [Boolean] If true, always truncates at last sentence even if text is shorter than max_length
  # @return [String, nil] Truncated text or nil if no sentence boundary found
  def truncate_at_sentence_end(text, max_length, force_sentence_end: false)
    # Find all sentence endings (., !, ?) within the text or max_length
    # Use regex to find sentence endings followed by space or end of string
    sentence_pattern = /[.!?](?=\s|$)/

    # Determine search space
    search_text = if force_sentence_end || text.length > max_length
                    text[0...max_length]
                  else
                    text
                  end

    # If text is within limit and ends properly, keep as-is (unless forced)
    return text if !force_sentence_end && text.length <= max_length && text.match?(/[.!?]\s*\z/)

    # Find all sentence ending positions
    matches = search_text.to_enum(:scan, sentence_pattern).map { Regexp.last_match.begin(0) }

    return nil if matches.empty?

    # Get the position of the last sentence ending
    last_sentence_end = matches.last

    # Extract text up to and including the sentence ending character
    truncated = text[0..last_sentence_end].strip

    # Abbreviation protection: only skip if the result is VERY short (< 30% of original text length)
    # and we have alternatives
    original_length = text.length < max_length ? text.length : max_length
    if truncated.length < (original_length * 0.3).to_i && matches.length > 1
      previous_sentence_end = matches[-2]
      truncated = text[0..previous_sentence_end].strip
    end

    truncated
  end

  # Log API call for monitoring
  #
  # @param duration [Float] API call duration in seconds
  # @param result [Hash] Chat response
  def log_api_call(duration, result)
    usage = result[:token_usage] || {}
    Rails.logger.info(
      'CustomerDescriptionGenerator API call: ' \
      "time_session_id=#{@time_session.id} " \
      "duration_ms=#{(duration * 1000).round} " \
      "tokens=#{usage[:total_tokens]} " \
      "model=#{result[:model_used]}"
    )
  end
end
