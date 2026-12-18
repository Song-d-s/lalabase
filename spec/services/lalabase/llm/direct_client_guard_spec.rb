# frozen_string_literal: true

# Only the adapters may construct clients. The factory checks opt-in and resolves
# the organisation's access before adapter construction. The OpenAI-compatible
# adapter shares the OpenAI client's isolation rules via super.

require 'rails_helper'
require 'prism'

RSpec.describe 'LLM vendor client instantiation guard', :ci_guard do
  # The gated seams. Anything new goes through Lalabase::Llm::Factory instead of
  # joining this list — shrink-only, it never grows back. Three entries have
  # already left: Organisation#ai_client in S2 (the legacy chat seam is gone),
  # AiCredential#client_instance, whose only caller — the per-model
  # #test_connection — now probes through a Factory-built provider instead
  # (AiCredentialConnectivity), and OpenAiCompatibleProvider, which builds its
  # client through OpenAiProvider#build_client. Only three providers remain.
  ALLOWED_CLIENT_FILES = %w[
    app/services/lalabase/llm/open_ai_provider.rb
    app/services/lalabase/llm/anthropic_provider.rb
    app/services/lalabase/llm/google_vertex_provider.rb
  ].freeze

  # Google has no single vendor client class (the provider speaks REST via
  # Faraday) — its gate-relevant constructor is the service-account credential
  # mint: without Google::Auth there is no Vertex token, so matching it covers
  # the whole vendor path. A bare Faraday.new is NOT matched (Faraday serves
  # non-LLM HTTP all over the app).
  CLIENT_PATTERN = /OpenAI::Client\.new|Anthropic::Client\.new|Google::Auth::ServiceAccountCredentials/

  let(:runtime_files) { Rails.root.glob('{app,lib,config}/**/*.{rb,rake}') }

  it 'does not read a vendor key, recipient or organisation from the process' do
    settings = /\b(?:OPENAI_(?:API_KEY|ACCESS_TOKEN|ORGANIZATION_ID|BASE_URL)|ANTHROPIC_(?:BASE_URL|CUSTOM_HEADERS|API_KEY|AUTH_TOKEN))\b/
    offenders = runtime_files.select do |path|
      source = path.read
      next unless source.match?(settings)

      Prism.lex(source).value.any? { |token, _| token.type == :STRING_CONTENT && token.value.match?(settings) }
    end
    expect(offenders).to be_empty
  end

  it 'finds vendor client constructors only in the allowlisted gated seams' do
    offenders = runtime_files.select do |path|
      relative = path.relative_path_from(Rails.root).to_s
      next false if ALLOWED_CLIENT_FILES.include?(relative)

      path.read.match?(CLIENT_PATTERN)
    end

    expect(offenders).to be_empty, <<~MSG
      Direct LLM client instantiation outside the gated seams:
      #{offenders.join("\n")}
      Route the call through Lalabase::Llm::Factory (chat: for_chat /
      embeddings: for_embeddings) so the GDPR opt-in gate and BYOK routing apply.
    MSG
  end

  it 'still sees the allowlisted seams (guard must not go stale)' do
    # If a seam file is renamed/deleted (or an allowlist entry stops matching
    # the pattern), the guard silently shrinks and the first test passes
    # vacuously — pin that EVERY entry exists and matches. This also forces a
    # pattern extension when a new vendor path is allowlisted (allowlist-only
    # additions would leave the vendor path uncovered elsewhere).
    matching = ALLOWED_CLIENT_FILES.select do |relative|
      path = Rails.root.join(relative)
      File.exist?(path) && File.read(path).match?(CLIENT_PATTERN)
    end
    expect(matching).to match_array(ALLOWED_CLIENT_FILES)
  end
end
