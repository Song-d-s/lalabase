# frozen_string_literal: true

require 'rails_helper'

# What the microphone button says beside its field. Pinned here: the script holds no
# text, so every reason the server or the browser can end a dictation with has its
# sentence in the markup, in both languages; and nothing is shown at rest.
RSpec.describe Neo::Dictation::PanelComponent, type: :component do
  # The codes of lib/dictation/microphone.js and neo_dictation_controller.js.
  let(:of_the_page) { %w[microphone_denied microphone_missing microphone_failed insecure unsupported offline missing_organisation] }
  # Dictations::Refused and the endings of a session; "done" says nothing.
  let(:of_the_server) do
    %w[unavailable recipient_changed busy quota_exceeded] + Dictations::Session::ENDINGS.map(&:to_s) - %w[done]
  end

  def texts = JSON.parse(page.find('[data-neo-dictation-target="line"]', visible: :all)['data-texts'])

  %i[de en].each do |locale|
    it "has a sentence of its own for every way a dictation ends (#{locale})" do
      I18n.with_locale(locale) { render_inline(described_class.new) }

      expect(texts.keys).to match_array(of_the_page + of_the_server + %w[connecting finishing])
      expect(texts.values).to all(be_present)
      expect(texts.values.grep(/translation missing/i)).to be_empty
      expect(texts.values.uniq.size).to eq(texts.size)
    end
  end

  it 'names the length from the limit itself' do
    stub_const('Dictations::Session::MAX_SECONDS', 180)
    render_inline(described_class.new)

    expect(texts['max_duration']).to include('3 Minuten')
  end

  it 'shows nothing at rest, and holds no button that submits' do
    render_inline(described_class.new(classes: 'mb-1'))

    parts = %w[line consent notice].map { |name| page.find(%([data-neo-dictation-target="#{name}"]), visible: :all) }
    expect(parts.map { |part| part[:class].split }).to all(include('hidden', 'mb-1'))
    expect(parts.first[:role]).to eq('status')
    expect(page.all('button', visible: :all).map { |button| button['type'] }).to eq(%w[button button])
  end
end
