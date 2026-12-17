# frozen_string_literal: true

require 'rails_helper'

# Unit render of the shared plain-language explainer aside (first-time empty
# states). It resolves ALL texts from an i18n scope, so the two things worth
# guarding are: (1) the optional blocks (intro / not-box / reassure) key off
# key PRESENCE — a scope without `not_title` must not render an empty box —
# and (2) DE and EN never drift apart per scope, because the partial would
# then raise (or fall back) only in ONE language at runtime.
RSpec.describe 'shared/_explainer_panel', type: :view do
  # Mirrors the call sites (knowledge/tickets/time_sessions/meetings results
  # partials) — extend when a new area adopts the panel.
  let(:explainer_scopes) do
    %w[
      views.organisations.knowledge.index.explainer
      views.organisations.tickets.tickets_results.explainer
      views.organisations.time_sessions.index_table.explainer
      views.organisations.meetings.index.explainer
      views.users.personal_access_tokens.index.explainer
    ]
  end

  def render_panel(**locals)
    render partial: 'shared/explainer_panel', locals: locals
    Nokogiri::HTML.fragment(rendered)
  end

  it 'renders title, one icon bullet per point and the not-box (knowledge scope has one)' do
    doc = render_panel(i18n_scope: 'views.organisations.knowledge.index.explainer',
                       points: { files: 'file-earmark', notes: 'pencil', search: 'search', chat: 'robot' })

    expect(doc.at_css('h3').text.strip).to eq(I18n.t('views.organisations.knowledge.index.explainer.title'))
    expect(doc.css('ul li').size).to eq(4)
    expect(doc.at_css('i.bi-file-earmark')).not_to be_nil
    expect(doc.text).to include(I18n.t('views.organisations.knowledge.index.explainer.not_title'))
    expect(doc.text).to include(I18n.t('views.organisations.knowledge.index.explainer.not_body'))
  end

  it 'omits the optional blocks when the scope has no such keys (time_sessions scope)' do
    doc = render_panel(i18n_scope: 'views.organisations.time_sessions.index_table.explainer',
                       points: { capture: 'stopwatch', ticket: 'check2-square' })

    # No not-box (its distinctive inner container) and no italic reassure line.
    expect(doc.css('div.bg-cream-100')).to be_empty
    expect(doc.css('p.italic')).to be_empty
    expect(doc.css('ul li').size).to eq(2)
  end

  # A number of a model (the days of a token) reaches the text of its point.
  it 'fills the placeholders of a point from values' do
    doc = render_panel(i18n_scope: 'views.users.personal_access_tokens.index.explainer',
                       points: { devices: 'phone' }, values: { days: 41 })

    expect(doc.at_css('[data-explainer-point="devices"]').text.squish)
      .to eq(I18n.t('views.users.personal_access_tokens.index.explainer.point_devices', days: 41))
    expect(doc.text).to include('41')
  end

  # An explainer that can be put away (the lane of the API tokens) brings its button,
  # beside the title; the others have none.
  it 'puts the close button of the caller beside the title, and none without one' do
    scope = 'views.users.personal_access_tokens.index.explainer'
    closable = render_panel(i18n_scope: scope, points: {}, close: '<button data-probe="close">x</button>'.html_safe)
    expect(closable.at_css('h3 + [data-probe="close"]')).to be_present

    plain = render_panel(i18n_scope: scope, points: {})
    expect(plain.css('button')).to be_empty
  end

  it 'keeps DE and EN explainer keys in sync for every adopting area' do
    explainer_scopes.each do |scope|
      de = I18n.t(scope, locale: :de)
      en = I18n.t(scope, locale: :en)

      expect(de).to be_a(Hash), "missing DE explainer block for #{scope}"
      expect(en).to be_a(Hash), "missing EN explainer block for #{scope}"
      expect(en.keys).to match_array(de.keys), "DE/EN explainer keys drift for #{scope}"
      expect(de.keys).to include(:title)
    end
  end
end
