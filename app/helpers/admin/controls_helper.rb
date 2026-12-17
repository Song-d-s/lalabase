# frozen_string_literal: true

module Admin
  # The labelled fields of the admin area's forms and the buttons of its panels,
  # drawn by components/admin_controls.css.
  module ControlsHelper
    # as:      the method of the form builder that draws the field.
    # choices: makes it a select.
    # draft:   the field stands in the panel beside a list, which tells an edited
    #          field from its saved value (admin_directory_controller.js).
    def admin_field(form, attribute, label:, as: :text_field, choices: nil, hint: nil, draft: false, **options)
      options = admin_field_options(form, attribute, hint: hint, draft: draft, **options)
      control = choices ? form.select(attribute, choices, {}, options) : form.public_send(as, attribute, options)

      tag.div(class: 'field') do
        safe_join([form.label(attribute, tag.span(label), for: options[:id]), control,
                   (tag.p(hint, id: "#{options[:id]}-hint", class: 'hint') if hint)])
      end
    end

    # A button with a form of its own, for a panel that has nothing to save (a form
    # cannot stand in the one of a panel). Its answer is a page, not the panel.
    def admin_action(label, path, icon:, method: :post, confirm: nil, danger: false, **)
      button_to path, method: method, class: class_names('dir-tool', danger: danger),
                      form: { data: { turbo_frame: '_top', turbo_confirm: confirm } }, ** do
        admin_icon_label(icon, label)
      end
    end

    # A link out of a panel to a page of its own.
    def admin_action_link(label, path, icon:, **)
      link_to admin_icon_label(icon, label), path, class: 'dir-tool', data: { turbo_frame: '_top' }, **
    end

    # The quiet link at the end of a section, to the page that says more.
    def admin_more_link(label, path, **)
      link_to safe_join([label, tag.i(class: 'bi bi-chevron-right', aria: { hidden: true })]), path,
              class: 'plain more', data: { turbo_frame: '_top' }, **
    end

    # What a field was before anybody typed, as the browser reports its value: a
    # text area turns every line break into a single "\n".
    def admin_draft_original(value)
      { original: value.to_s.gsub(/\r\n?/, "\n") }
    end

    private

    def admin_icon_label(icon, label)
      safe_join([tag.i(class: "bi bi-#{icon}", aria: { hidden: true }), label])
    end

    def admin_field_options(form, attribute, hint:, draft:, **options)
      options[:id] ||= form.field_id(attribute)
      options[:aria] = { describedby: "#{options[:id]}-hint" } if hint
      options[:data] = admin_draft_original(form.object.attribute_in_database(attribute)) if draft
      options
    end
  end
end
