# frozen_string_literal: true

module Neo
  module Dictation
    # The microphone button of a field: a click, and what somebody says is written at
    # the caret while they speak. Markup only; neo_dictation_controller.js on the form
    # does the work (its head comment says what and why).
    #
    # The button is always there, like the translate button, also where the organisation
    # has no live speech recognition: a click then says why (Neo::Dictation::SourceComponent).
    #
    # It holds the sign of every state, and `data-state` picks one in CSS: the
    # microphone at rest, a turning ring while something is on its way, and while
    # somebody speaks the square that stops it, with the time.
    #
    # Looks, after the place it stands in:
    #   :button  in a row of buttons, beside "Translate"
    #   :word    in a row of words, as the footer of the comment field
    #   :field   inside the field, beside its send button; no room for the time
    class ControlComponent < ViewComponent::Base
      LOOKS = {
        button: 'h-8 min-w-8 px-2 rounded-md border border-cream-300 bg-surface-raised text-sm text-body hover:border-cream-400 ' \
                'hover:bg-cream-100 hover:text-heading',
        word: 'rounded text-cream-600 transition-colors hover:text-cream-900',
        field: 'h-7 min-w-7 px-1.5 rounded-full text-sm text-muted hover:bg-cream-100 hover:text-heading'
      }.freeze
      # While somebody speaks the button is marked, whatever it looks like at rest.
      SPEAKING = 'data-[state=listening]:bg-selected data-[state=listening]:text-ink'
      SHARED = 'group inline-flex items-center justify-center gap-1.5 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ink'

      def initialize(look: :button)
        super()
        @look = look
      end

      def classes
        [SHARED, LOOKS.fetch(@look), (SPEAKING unless word?)].compact.join(' ')
      end

      def word?
        @look == :word
      end

      def field?
        @look == :field
      end

      def button_data
        { neo_dictation_target: 'button', action: 'click->neo-dictation#toggle', state: 'idle',
          idle_label: t('components.dictation.button'), stop_label: t('components.dictation.stop'),
          # The part that runs in the audio thread is loaded by its address, not by name.
          worklet_url: helpers.asset_path('worklets/dictation_capture.js') }
      end
    end
  end
end
