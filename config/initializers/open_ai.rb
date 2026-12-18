# frozen_string_literal: true

OpenAI.configure do |config|
  # Credentials and account headers belong to a single resolved access.
  # ruby-openai would send global defaults to compatible endpoints too.
  # Off on purpose. Switched on, the client writes every error answer to standard
  # output, whole. Lalabase::Llm::OpenAiProvider#with_mapped_errors decides what of an
  # answer is said and logged: the status and the provider's sentence, and the status
  # alone for a key that was not taken (the sentence of a 401 quotes characters of the
  # key) and for an endpoint a customer typed. The client's own line held all of it.
  # Guard: spec/services/lalabase/llm/open_ai_provider_http_errors_spec.rb.
  config.log_errors = false
end
