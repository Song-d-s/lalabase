# frozen_string_literal: true

module Conversations
  # The same two people stay beside a conversation whoever wrote last.
  # Both lists supply the participants in joining order through the read rule.
  class RowPeople
    attr_reader :pictured, :remaining

    def self.for_list(conversations, viewer:)
      rows = conversations.to_h { |conversation| [conversation.id, new(conversation.people.reject { |person| person.id == viewer.id })] }
      # Keep each instance of an account read in several organisations.
      users = rows.values.flat_map(&:pictured)
      ActiveRecord::Associations::Preloader.new(records: users, associations: { avatar_attachment: :blob }).call
      rows
    end

    def initialize(others)
      @pictured = others.first(2)
      @remaining = others.size - pictured.size
    end

    def sole_counterpart?(author)
      pictured.one? && pictured.first == author
    end
  end
end
