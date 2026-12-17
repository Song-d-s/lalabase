# frozen_string_literal: true

require 'rails_helper'

# What a model writes for people is English, for everybody. The language is decided here and
# nowhere else: a feature that read its instructions through I18n.t would answer in the
# language of whoever asked, or of the job that happened to run.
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

  it 'asks for English, whatever the language of the person or the job' do
    %i[de en].each do |language|
      I18n.with_locale(language) do
        written_for_people.each do |key, values|
          expect(described_class.text(key, **values.index_with('x'))).to match(/\bEnglish\b/), "#{key} in #{language}"
        end
      end
    end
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
