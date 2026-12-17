# frozen_string_literal: true

module Neo
  module Dictation
    # What the microphone button says, beside its field: one line (where the voice goes
    # while somebody speaks, why a dictation ended), the question before the first
    # dictation, and the place of the notice where there is no speech recognition.
    # All three are empty or hidden at rest.
    #
    # What a place shows there anyway can step back while the line speaks: give it
    # data-neo-dictation-target="rest".
    #
    # The line carries the sentences of the page for the controller, so the script
    # holds no text.
    class PanelComponent < ViewComponent::Base
      # The reasons the server sends (a refusal, the end of a session; "done" says
      # nothing, and "max_duration" names its minutes below), and those of the page
      # itself (lib/dictation/microphone.js, neo_dictation_controller.js).
      OF_THE_SERVER = (::Dictations::Refused::REASONS + ::Dictations::Session::ENDINGS - %i[done max_duration]).map(&:to_s).freeze
      OF_THE_PAGE = %w[offline microphone_denied microphone_missing microphone_failed insecure unsupported
                       missing_organisation].freeze
      ENDINGS = (OF_THE_SERVER + OF_THE_PAGE).freeze

      def initialize(classes: nil)
        super()
        @classes = classes
      end

      def texts
        ENDINGS.index_with { |reason| t("components.dictation.endings.#{reason}") }.merge(
          'max_duration' => t('components.dictation.endings.max_duration', minutes: ::Dictations::Session::MAX_SECONDS / 60),
          'connecting' => t('components.dictation.connecting'),
          'finishing' => t('components.dictation.finishing')
        )
      end
    end
  end
end
