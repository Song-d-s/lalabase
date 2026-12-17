# frozen_string_literal: true

require 'rails_helper'

# The microphone button (markup only; spec/system/dictation_spec.rb clicks it).
# Pinned here: what it is called, that it submits nothing, that every sign of its
# states stands in the markup for the stylesheet to pick from, and that the part of
# the audio thread is served by this instance.
RSpec.describe Neo::Dictation::ControlComponent, type: :component do
  let(:button) { page.find('button') }

  it 'is a button of its own that does not submit, at rest, named in both languages' do
    render_inline(described_class.new)

    expect(button['type']).to eq('button')
    expect(button['data-state']).to eq('idle')
    expect([button['aria-label'], button['title'], button['data-idle-label']]).to all(eq('Diktieren'))
    expect(button['data-stop-label']).to eq(I18n.t('components.dictation.stop', raise: true))
    expect(I18n.t('components.dictation.button', locale: :en, raise: true)).to eq('Dictate')
  end

  # The script flips the state and repaints nothing.
  it 'holds a sign for every state, each hidden until its state shows it' do
    render_inline(described_class.new)

    signs = page.all('i.bi')
    expect(signs.map { |sign| sign[:class][/bi-[\w-]+/] }).to eq(%w[bi-mic bi-stop-fill bi-arrow-repeat])
    expect(signs.map { |sign| sign[:class].split }).to match([include('hidden'), include('hidden'), include('group-aria-[busy=false]:hidden')])
    expect(button['aria-busy']).to eq('false')
    expect(signs.map { |sign| sign['aria-hidden'] }).to all(eq('true'))
  end

  it 'loads the part of the audio thread from this instance' do
    render_inline(described_class.new)

    expect(button['data-worklet-url']).to match(%r{\A/assets/worklets/dictation_capture-\h+\.js\z})
  end

  it 'shows the time and the word where there is room for them' do
    shown = %i[button word field].to_h do |look|
      render_inline(described_class.new(look: look))
      [look, { time: page.has_css?('[data-neo-dictation-target="time"]'), word: page.has_css?('span', text: 'Diktieren') }]
    end

    expect(shown).to eq(button: { time: true, word: false }, word: { time: true, word: true }, field: { time: false, word: false })
  end

  it 'refuses a look it does not know' do
    expect { render_inline(described_class.new(look: :huge)) }.to raise_error(KeyError)
  end
end
