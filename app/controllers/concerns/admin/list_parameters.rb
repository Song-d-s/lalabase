# frozen_string_literal: true

module Admin
  # What the address of a list the server filters says, as far as somebody can
  # filter by it. Anything else is no filter, never an error.
  module ListParameters
    extend ActiveSupport::Concern

    MAX_SEARCH_LENGTH = 100

    private

    def search_param(key = :search)
      params[key].strip[0...MAX_SEARCH_LENGTH].presence if params[key].is_a?(String)
    end

    # A text Date.parse cannot read is no date. Over 128 characters it raises a
    # plain ArgumentError, of which Date::Error is only a part.
    def date_param(key)
      Date.parse(params[key]) if params[key].is_a?(String)
    rescue ArgumentError
      nil
    end
  end
end
