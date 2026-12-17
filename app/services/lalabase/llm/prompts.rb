# frozen_string_literal: true

# The instructions the AI features send to a model on a person's behalf, and the one place
# that says in which language: what a model writes for people (summaries, meeting analyses,
# ticket suggestions, customer descriptions, the AI answer in a ticket) is English, whatever
# the language of the person who asked, of the source or of the job.
#
# Not here: the chat of the assistant, which answers in the language of the chat, the
# translation of a message, which has a language of its own to reach, and the index of a
# repository, which takes its language from Lalabase::Languages.
#
# Entry point: .text
module Lalabase
  module Llm
    module Prompts
      LANGUAGE = :en

      # key: the part below "prompts" in config/locales/prompts.*.yml.
      def self.text(key, **)
        I18n.t("prompts.#{key}", locale: LANGUAGE, **)
      end
    end
  end
end
