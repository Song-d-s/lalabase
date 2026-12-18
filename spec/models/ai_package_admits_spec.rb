# frozen_string_literal: true

require 'rails_helper'

# What:  AiPackage#admits?, the question whether a credential the package does
#        not reference (the operator's live speech recognition) may serve its
#        customers beside it.
# Why:   a customer chose the package for what its card says: where the data
#        goes and what happens to it there. A microphone that sends their voice
#        to a service the card does not describe would make the card untrue.
#        Each axis is asked on its own: a rung that promises nothing on an axis
#        must not refuse there, and one that promises must not let anything pass.
RSpec.describe AiPackage, '#admits?', :ci_guard do
  def credential(company:, region:, **terms)
    record = create(:ai_credential, company_domicile: company, region: region)
    create(:ai_credential_contract, ai_credential: record, **terms) if terms.any?
    record
  end

  # The best answers on all three questions, so any weaker one shows.
  let(:promised) do
    { training_usage: AiCredentialContract::TRAINING_EXCLUDED,
      retention_policy: AiCredentialContract::RETENTION_NONE,
      subprocessors_disclosure: AiCredentialContract::SUBPROCESSORS_DISCLOSED }
  end

  def package_of(*credentials, jurisdiction: AiPackage::EU_NATIVE)
    package = build(:ai_package, embedding_credential: credentials.first, jurisdiction: jurisdiction)
    credentials.drop(1).each_with_index do |chat, index|
      key = AiPackageTier::KEYS[index]
      package.tiers.build(key: key, label: AiPackageTier.default_label(key), chat_credential: chat)
    end
    package
  end

  def eu_native_package(**terms)
    package_of(credential(company: 'eu', region: 'eu', **terms), credential(company: 'eu', region: 'eu', **terms))
  end

  describe 'where the data goes' do
    it 'admits on an EU package only a service of an EU company that processes in the EU' do
      package = eu_native_package(**promised)
      expect(package.effective_jurisdiction).to eq(AiPackage::EU_NATIVE)

      expect(package.admits?(credential(company: 'eu', region: 'eu', **promised))).to be(true)
      { 'seat outside' => %w[non_eu eu], 'processing outside' => %w[eu us],
        'seat nobody recorded' => [nil, 'eu'], 'processing nobody recorded' => ['eu', nil] }.each do |case_name, (company, region)|
        expect(package.admits?(credential(company: company, region: region, **promised))).to be(false), case_name
      end
    end

    it 'asks only the seat where the package promises an EU company and nothing about processing' do
      package = package_of(credential(company: 'eu', region: 'us', **promised), jurisdiction: AiPackage::EU_PROVIDER_FOREIGN_REGION)
      expect(package.effective_jurisdiction).to eq(AiPackage::EU_PROVIDER_FOREIGN_REGION)

      expect(package.admits?(credential(company: 'eu', region: 'us', **promised))).to be(true)
      expect(package.admits?(credential(company: 'non_eu', region: 'eu', **promised))).to be(false)
    end

    it 'asks only the processing where the package promises EU processing and nothing about the seat' do
      package = package_of(credential(company: 'non_eu', region: 'eu', **promised), jurisdiction: AiPackage::EU_REGION_FOREIGN_PROVIDER)
      expect(package.effective_jurisdiction).to eq(AiPackage::EU_REGION_FOREIGN_PROVIDER)

      expect(package.admits?(credential(company: 'non_eu', region: 'eu', **promised))).to be(true)
      expect(package.admits?(credential(company: 'eu', region: 'us', **promised))).to be(false)
    end

    it 'asks neither where the package promises neither' do
      package = package_of(credential(company: 'non_eu', region: 'us', **promised), jurisdiction: AiPackage::NON_EU)
      expect(package.effective_jurisdiction).to eq(AiPackage::NON_EU)

      expect(package.admits?(credential(company: 'non_eu', region: 'us', **promised))).to be(true)
    end

    it 'admits nothing on a self-hosted package, whatever the service promises' do
      package = package_of(credential(company: 'eu', region: 'eu', **promised), jurisdiction: AiPackage::SELF_HOSTED)

      expect(package.admits?(credential(company: 'eu', region: 'eu', **promised))).to be(false)
    end
  end

  describe 'what happens to the data there' do
    it 'refuses a service that weakens any one of the three answers of the card' do
      package = eu_native_package(**promised)

      # One package asked about three services in turn reads the contracts of each
      # on its own, which Prosopite counts as N+1; a page asks about one at a time.
      Prosopite.pause do
        { training_usage: AiCredentialContract::TRAINING_USED,
          retention_policy: AiCredentialContract::RETENTION_UNLIMITED,
          subprocessors_disclosure: AiCredentialContract::SUBPROCESSORS_UNDISCLOSED }.each do |question, weaker|
          expect(package.admits?(credential(company: 'eu', region: 'eu', **promised, question => weaker))).to be(false), question.inspect
        end
      end
    end

    it 'refuses a service nobody assessed beside a package whose credentials were' do
      expect(eu_native_package(**promised).admits?(credential(company: 'eu', region: 'eu'))).to be(false)
    end

    it 'refuses a longer retention where the card names a number of days' do
      limited = promised.merge(retention_policy: AiCredentialContract::RETENTION_LIMITED, retention_days: 30)
      package = eu_native_package(**limited)

      expect(package.admits?(credential(company: 'eu', region: 'eu', **limited))).to be(true)
      expect(package.admits?(credential(company: 'eu', region: 'eu', **limited, retention_days: 31))).to be(false)
    end

    it 'compares with what the card says, so a package that promises nothing loses nothing' do
      expect(eu_native_package.admits?(credential(company: 'eu', region: 'eu'))).to be(true)
    end

    it 'reads the contracts in force on the day it is asked about' do
      package = eu_native_package(**promised)
      speech = credential(company: 'eu', region: 'eu')
      create(:ai_credential_contract, ai_credential: speech, **promised, starts_on: Date.current + 7)

      expect(package.admits?(speech)).to be(false)
      expect(package.admits?(speech, Date.current + 7)).to be(true)
    end
  end
end
