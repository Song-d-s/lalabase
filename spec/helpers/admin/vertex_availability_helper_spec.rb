# frozen_string_literal: true

require 'rails_helper'

# One cell of the Vertex probe: available, a clear no (404), or unknown with the
# status that said nothing about the model.
RSpec.describe Admin::VertexAvailabilityHelper, type: :helper do
  let(:scope) { 'views.admin.ai_credentials.show' }

  def mark(html)
    Nokogiri::HTML.fragment(html).at_css('span.mark')
  end

  it 'calls an answering model available and keeps its status in the title' do
    cell = mark(helper.vertex_cell(available: true, status_code: 400))

    expect(cell['class'].split).to eq(%w[mark available])
    expect(cell.text).to eq(I18n.t("#{scope}.availability_cell_available"))
    expect(cell['title']).to eq(I18n.t("#{scope}.availability_cell_status", code: 400))
    expect(cell.at_css('i.bi-check-circle[aria-hidden="true"]')).to be_present
  end

  it 'calls a 404 a clear no' do
    cell = mark(helper.vertex_cell(available: false, status_code: 404))

    expect(cell['class'].split).to eq(%w[mark unavailable attention])
    expect(cell.text).to eq(I18n.t("#{scope}.availability_cell_unavailable"))
    expect(cell['title']).to eq(I18n.t("#{scope}.availability_cell_status", code: 404))
  end

  it 'names any other status and says nothing about the model' do
    cell = mark(helper.vertex_cell(available: false, status_code: 403))

    expect(cell['class'].split).to eq(%w[mark unknown muted])
    expect(cell.text).to eq(I18n.t("#{scope}.availability_cell_status", code: 403))
    expect(cell['title']).to be_nil
  end

  it 'calls a probe without an answer an error' do
    cell = mark(helper.vertex_cell(available: false, status_code: nil))

    expect(cell['class'].split).to eq(%w[mark unknown muted])
    expect(cell.text).to eq(I18n.t("#{scope}.availability_cell_error"))
  end
end
