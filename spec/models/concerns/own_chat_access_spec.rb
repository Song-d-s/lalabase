# frozen_string_literal: true

require 'rails_helper'

# The local shape checks of an organisation's own chat access, asked on save
# (Actors::SaveAiConfiguration) and on every read (Lalabase::Llm::Factory). Built,
# never saved: the rules judge what a row holds, whatever wrote it.
RSpec.describe OwnChatAccess, :ci_guard do
  def organisation(**columns)
    build(:organisation, **{ ai_provider: 'openai', ai_access_token: nil, ai_api_base: nil }.merge(columns))
  end

  describe '.https_endpoint?' do
    it 'accepts HTTPS with a host' do
      expect(described_class.https_endpoint?(URI.parse('https://inference.example/v1'))).to be(true)
    end

    {
      'plain HTTP' => 'http://inference.example/v1',
      'no host' => 'https:///v1',
      'a user in the address' => 'https://user@inference.example/v1',
      'a user and password in the address' => 'https://user:secret@inference.example/v1',
      'another scheme' => 'ftp://inference.example/v1',
      'no scheme' => 'inference.example/v1'
    }.each do |what, address|
      it "refuses #{what}" do
        expect(described_class.https_endpoint?(URI.parse(address))).to be(false)
      end
    end
  end

  describe '#own_ai_token_usable?' do
    # 'sk-' plus 17 characters is 20 in all: the rule wants more than 20.
    it 'takes an OpenAI key only above twenty characters' do
      expect(organisation(ai_access_token: "sk-#{'a' * 17}").own_ai_token_usable?('openai')).to be(false)
      expect(organisation(ai_access_token: "sk-#{'a' * 18}").own_ai_token_usable?('openai')).to be(true)
    end

    it 'takes both prefixes OpenAI issues and no other' do
      expect(organisation(ai_access_token: "org-#{'a' * 20}").own_ai_token_usable?('openai')).to be(true)
      expect(organisation(ai_access_token: "pk-#{'a' * 20}").own_ai_token_usable?('openai')).to be(false)
    end

    it 'takes any Anthropic key' do
      expect(organisation(ai_provider: 'anthropic', ai_access_token: 'k').own_ai_token_usable?('anthropic')).to be(true)
    end

    it 'judges a compatible key by its endpoint' do
      access = { ai_provider: 'openai_compatible', ai_access_token: 'k' }
      expect(organisation(**access, ai_api_base: 'https://inference.example/v1')
        .own_ai_token_usable?('openai_compatible')).to be(true)
      expect(organisation(**access, ai_api_base: 'http://inference.example/v1')
        .own_ai_token_usable?('openai_compatible')).to be(false)
      expect(organisation(**access, ai_api_base: 'https://exa mple/v1').own_ai_token_usable?('openai_compatible')).to be(false)
      expect(organisation(**access, ai_api_base: nil).own_ai_token_usable?('openai_compatible')).to be(false)
    end

    it 'never takes an own Vertex key' do
      expect(organisation(ai_provider: 'google', ai_access_token: '{}').own_ai_token_usable?('google')).to be(false)
    end

    it 'asks about the provider the organisation chose, whatever its case and spaces' do
      key = "sk-#{'a' * 20}"
      expect(organisation(ai_provider: ' OpenAI ', ai_access_token: key).own_ai_token_usable?('openai')).to be(true)
      expect(organisation(ai_provider: 'anthropic', ai_access_token: key).own_ai_token_usable?('openai')).to be(false)
      expect(organisation(ai_access_token: nil).own_ai_token_usable?('openai')).to be(false)
    end
  end
end
