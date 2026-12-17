# frozen_string_literal: true

require 'rails_helper'

# What: the instance's additional instructions for the assistant, one SystemSetting
#   row per chat language (SystemSetting::ASSISTANT_INSTRUCTION_KEYS), read by
#   ChatResponseJob for every answer and written by the admin form.
# Why: the chat reads exactly the setting of its own language, a language without
#   a setting reads nothing, and the write keeps the text out of the SQL log.
RSpec.describe SystemSetting do
  describe 'ASSISTANT_INSTRUCTION_KEYS' do
    it 'has one setting for every chat language' do
      expect(described_class::ASSISTANT_INSTRUCTION_KEYS.keys).to eq(Lalabase::Languages::SUPPORTED)
    end

    described_class::ASSISTANT_INSTRUCTION_KEYS.each do |locale, key|
      it "declares #{key} as an empty text setting" do
        expect(described_class::SETTINGS.fetch(key)).to include(default: '', data_type: 'string')
        expect(described_class.find_by(key: key.to_s)).to be_nil
        expect(described_class.assistant_instructions_for(locale)).to eq('')
      end
    end
  end

  describe '.assistant_instructions_for' do
    it 'reads the setting of the language named as a string or a symbol' do
      described_class.set(:assistant_additional_instructions_de, 'Deutsch')
      described_class.set(:assistant_additional_instructions_en, 'English')

      expect(described_class.assistant_instructions_for('de')).to eq('Deutsch')
      expect(described_class.assistant_instructions_for(:en)).to eq('English')
    end

    it 'reads nothing for a language that has no setting' do
      described_class.set(:assistant_additional_instructions_de, 'Deutsch')

      expect(described_class.assistant_instructions_for('fr')).to be_nil
      expect(described_class.assistant_instructions_for(nil)).to be_nil
    end
  end

  describe '.assistant_instructions' do
    it 'names every language, with nil where nothing was saved' do
      described_class.set(:assistant_additional_instructions_en, 'English')

      expect(described_class.assistant_instructions).to eq('de' => nil, 'en' => 'English')
    end
  end

  describe '.set_assistant_instructions' do
    it 'stores each submitted text without surrounding whitespace' do
      described_class.set_assistant_instructions('de' => "  Nenne das Projekt.\n  ", 'en' => " \n\t")

      expect(described_class.get(:assistant_additional_instructions_de)).to eq('Nenne das Projekt.')
      expect(described_class.get(:assistant_additional_instructions_en)).to eq('')
      expect(described_class.find_by(key: 'assistant_additional_instructions_de')).to have_attributes(
        data_type: 'string', description: described_class::SETTINGS[:assistant_additional_instructions_de][:description]
      )
    end

    it 'writes nothing when no known language is submitted' do
      expect { described_class.set_assistant_instructions('fr' => 'Français') }.not_to change(described_class, :count)
    end

    context 'with the SQL log at debug level' do
      let(:log) { StringIO.new }
      let!(:previous_logger) { ActiveRecord::Base.logger }

      before { ActiveRecord::Base.logger = ActiveSupport::Logger.new(log).tap { |logger| logger.level = Logger::DEBUG } }
      after { ActiveRecord::Base.logger = previous_logger }

      it 'keeps the text out of the log' do
        # The control: the same bulk write outside the method shows its text in the log.
        described_class.upsert_all([{ key: 'log_probe', value: 'Sichtbar im Protokoll', data_type: 'string' }], unique_by: :key)
        expect(log.string).to include('Sichtbar im Protokoll')

        described_class.set_assistant_instructions('de' => 'Vertraulicher Hinweis', 'en' => 'Confidential note')

        expect(described_class.get(:assistant_additional_instructions_de)).to eq('Vertraulicher Hinweis')
        expect(log.string).not_to include('Vertraulicher Hinweis')
        expect(log.string).not_to include('Confidential note')
      end
    end
  end
end
