# frozen_string_literal: true

# The instructions the AI features send to a model on a person's behalf, and the one place
# that says in which language: what a model writes for people (summaries, meeting analyses,
# ticket suggestions, customer descriptions, the AI answer in a ticket) is written in the
# language of the person who asked for it, whatever the language of the source. That is the
# language of the request (ApplicationController#switch_locale: the profile language of the
# person signed in; for a token, its owner's). A job keeps the language of the request that
# enqueued it (Active Job carries I18n.locale); one that nobody started runs in the default
# language.
#
# Not here: the chat of the assistant, which answers in the language of the chat, the
# translation of a message, which has a language of its own to reach, and the index of a
# repository, which takes its language from Lalabase::Languages.
#
# Entry point: .text
module Lalabase
  module Llm
    module Prompts
      # key: the part below "prompts" in config/locales/prompts.*.yml.
      def self.text(key, **)
        I18n.t("prompts.#{key}", locale: language, **)
      end

      # The language the answer is written in: the one of the person who asked.
      def self.language
        I18n.locale
      end
    end
  end
end
