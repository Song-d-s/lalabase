# frozen_string_literal: true

module Admin
  # Whether a Vertex model answers in a region, drawn the same on the page of a
  # credential (every region and model) and on the one of a package (the models it uses).
  module VertexAvailabilityHelper
    ICONS = { available: 'check-circle', unavailable: 'x-circle', unknown: 'exclamation-triangle' }.freeze

    def vertex_mark(state, text, title: nil)
      tag.span(safe_join([tag.i(class: "bi bi-#{ICONS.fetch(state)}", aria: { hidden: true }), text]),
               class: class_names('mark', state, attention: state == :unavailable, muted: state == :unknown), title: title)
    end

    # One cell of the probe's matrix: 404 is a clear no, every other refusal says
    # nothing about the model and names its status.
    def vertex_cell(cell)
      scope = 'views.admin.ai_credentials.show'
      status = t("#{scope}.availability_cell_status", code: cell[:status_code])
      return vertex_mark(:available, t("#{scope}.availability_cell_available"), title: status) if cell[:available]
      return vertex_mark(:unavailable, t("#{scope}.availability_cell_unavailable"), title: status) if cell[:status_code] == 404

      vertex_mark(:unknown, cell[:status_code] ? status : t("#{scope}.availability_cell_error"))
    end
  end
end
