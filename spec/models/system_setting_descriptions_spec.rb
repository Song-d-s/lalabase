# frozen_string_literal: true

require 'rails_helper'

# What a setting is for is stored beside its value, worded by the locale files
# (SystemSetting.description_of). One row for every reader, so it stands in the instance's
# language. The sentence shown when registration is closed comes from the locale files too,
# in the reader's language, as long as nobody stored one.
RSpec.describe SystemSetting do
  describe '.description_of' do
    described_class::SETTINGS.each_key do |key|
      it "words #{key}" do
        expect(described_class.description_of(key)).to be_present
        expect(described_class.description_of(key)).not_to match(/translation missing/i)
      end
    end

    it 'names the language of each assistant instruction' do
      expect(described_class.description_of(:assistant_additional_instructions_de)).to end_with('(DE)')
      expect(described_class.description_of(:assistant_additional_instructions_en)).to end_with('(EN)')
    end

    it "stores it in the instance's language, whatever the language of the request" do
      I18n.with_locale(:en) { described_class.set(:allow_registration, false) }

      german = I18n.t('models.system_setting.descriptions.allow_registration', locale: :de)
      expect(described_class.find_by(key: 'allow_registration').description).to eq(german)
      expect(german).not_to eq(I18n.t('models.system_setting.descriptions.allow_registration', locale: :en))
    end
  end

  describe '.registration_disabled_message' do
    # The row the defaults write holds no text, so the sentence is the locale file's.
    it "says the sentence of the reader's language while the stored text is empty" do
      described_class.initialize_defaults

      expect(described_class.find_by(key: 'registration_disabled_message').value).to eq('')
      expect(described_class.registration_disabled_message)
        .to eq(I18n.t('models.system_setting.registration_disabled_message', locale: :de))
      expect(I18n.with_locale(:en) { described_class.registration_disabled_message })
        .to eq(I18n.t('models.system_setting.registration_disabled_message', locale: :en))
    end

    it 'keeps a text the operator stored, in every language' do
      described_class.set(:registration_disabled_message, 'Nur mit Einladung.')

      expect(I18n.with_locale(:en) { described_class.registration_disabled_message }).to eq('Nur mit Einladung.')
    end
  end
end
