# frozen_string_literal: true

require 'rails_helper'

# Whose speech recognition listens: the organisation's part of the microphone button,
# invisible. Pinned here: it names its own organisation, the service is named before
# anybody speaks and only where there is one, the key is the one the channel asks for,
# and the notice leads to the AI area only whoever may open it.
RSpec.describe Neo::Dictation::SourceComponent, type: :component do
  let(:organisation) { create(:organisation, ai_enabled: true) }
  let(:admin) { member_with(Role::ACCOUNT_ADMIN_TITLE) }
  let(:member) { member_with('Mitarbeit') }
  let(:source) { page.find('[data-neo-dictation-target="source"]', visible: :all) }
  # Read from the markup as it was written: an HTML5 parser keeps what a template
  # holds outside the tree.
  let(:notice) { Capybara.string(rendered_content[%r{<template>(.*)</template>}m, 1]) }

  def member_with(title)
    create(:user).tap do |user|
      ActsAsTenant.with_tenant(organisation) do
        create(:membership, user: user, organisation: organisation, role: create(:role, organisation: organisation, title: title))
      end
    end
  end

  def render_source(user: admin)
    render_inline(described_class.new(organisation: organisation, user: user))
  end

  context 'where somebody can dictate' do
    before { create(:ai_credential, :speech) }

    it 'names its organisation and the service, with the key the channel asks for' do
      render_source
      recipient = Lalabase::Llm::Factory.speech_recipient(organisation)

      expect(source[:hidden]).to be_present
      expect(source['data-organisation']).to eq(organisation.id)
      expect(source['data-available']).to eq('true')
      expect(source['data-recipient']).to eq(recipient.key)
      expect(source['data-consent-text']).to eq(I18n.t('components.dictation.consent.text', provider: recipient.label, raise: true))
      expect(source['data-recording-text']).to eq(I18n.t('components.dictation.recording', provider: recipient.label, raise: true))
      expect(recipient.label).to include('Mistral')
      expect(page).to have_no_css('template', visible: :all)
    end
  end

  context 'where there is no speech recognition' do
    it 'names no service, and says why in the sentence of the registry' do
      render_source

      expect(source['data-available']).to eq('false')
      expect([source['data-recipient'], source['data-consent-text'], source['data-recording-text']]).to all(be_nil)
      expect(notice).to have_text(I18n.t('components.dictation.unavailable.intro', raise: true))
      expect(notice).to have_text(Lalabase::Llm::FeatureRegistry.unavailable_hint(organisation.ai_available_for?(:dictation), organisation))
    end

    it 'leads whoever may open the AI area there, whatever the tenant is, and nobody else' do
      ActsAsTenant.with_tenant(create(:organisation)) { render_source(user: admin) }
      link = notice.find_link(I18n.t('components.dictation.unavailable.link', raise: true))
      expect([link[:href], link[:target]]).to eq(["/org/#{organisation.to_param}/ai", '_blank'])

      render_source(user: member)
      expect(Capybara.string(rendered_content[%r{<template>(.*)</template>}m, 1])).to have_no_css('a')
    end
  end
end
