# frozen_string_literal: true

require 'rails_helper'

# What a model writes for people is written in the language of the person who asked for it.
# The language is decided here and nowhere else: a feature that named a language of its own
# would answer a German reader in English, or an English one in German.
RSpec.describe Lalabase::Llm::Prompts do
  # The instructions whose answer a person reads, and what the sentence needs.
  let(:written_for_people) do
    { 'customer_description.with_ticket' => %i[length_rule ticket_title ticket_details communication user_description length],
      'customer_description.without_ticket' => %i[length_rule user_description length],
      'document_summary' => %i[text],
      'meetings.analysis.instructions' => [],
      'meetings.summary.instructions' => [],
      'meetings.ticket_suggestions.instructions' => %i[max],
      'ticket_answer.instructions' => [],
      'ticket_summary.instructions' => [] }
  end

  let(:language_named) { { de: /\b(Deutsch|deutsch)\b/, en: /\bEnglish\b/ } }

  it 'asks for the language of the person who asked, whatever the language of the source' do
    I18n.available_locales.each do |language|
      I18n.with_locale(language) do
        written_for_people.each do |key, values|
          expect(described_class.text(key, **values.index_with('x'))).to match(language_named.fetch(language)), "#{key} in #{language}"
        end
      end
    end
  end

  it 'never asks a German reader for English or an English reader for German' do
    written_for_people.each do |key, values|
      german = I18n.with_locale(:de) { described_class.text(key, **values.index_with('x')) }
      english = I18n.with_locale(:en) { described_class.text(key, **values.index_with('x')) }

      expect(german).not_to match(language_named[:en]), key
      expect(english).not_to match(language_named[:de]), key
    end
  end

  # A job nobody started (a recurring one, a webhook) carries no language of a person.
  it 'asks in German where nobody asked' do
    expect(described_class.language).to eq(:de)
    expect(described_class.text('ticket_summary.instructions')).to match(language_named[:de])
  end

  it 'leaves the language of the request alone' do
    I18n.with_locale(:de) do
      described_class.text('meetings.participants')

      expect(I18n.locale).to eq(:de)
    end
  end

  # The index of a repository takes its language from Lalabase::Languages.
  it 'is the only reader of the instructions, the index of a repository aside' do
    readers = Rails.root.glob('{app,lib}/**/*.{rb,erb,rake}').select { |file| file.read.match?(/\bt\(\s*['"]prompts\./) }

    expect(readers.map { |file| file.relative_path_from(Rails.root).to_s }).to contain_exactly(
      'app/services/lalabase/indexer/capability_generator.rb',
      'app/services/lalabase/indexer/vision_generator.rb',
      'app/services/lalabase/llm/prompts.rb'
    )
  end
end
