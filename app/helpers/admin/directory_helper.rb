# frozen_string_literal: true

module Admin
  # What a page hands to the shared frame of an admin list
  # (app/views/admin/directory): a table that is searched, filtered, ordered and
  # paged in the browser, with a panel beside it that edits one row.
  module DirectoryHelper
    # The one frame beside the list.
    DIRECTORY_FRAME = 'admin_directory_panel'

    # text:    what the cell shows.
    # sort:    what its column is ordered by, where that is not the text.
    # compact: what the one line of a narrow list says in its place, where that
    #          is not the text ("3 members", not "3").
    # tone:    :muted or :attention.
    Cell = Data.define(:text, :sort, :compact, :tone) do
      def initialize(text:, sort: nil, compact: nil, tone: nil) = super
    end

    # A column of the list. The first one names the row and always shows.
    Column = Data.define(:key, :label, :default)

    # A select of the filter menu. options: [[label, value], ...]; a row answers
    # with its values under the same key.
    Filter = Data.define(:key, :label, :all, :options)

    # A tab of the panel, drawn by a partial that gets the form.
    Tab = Data.define(:key, :label, :partial, :locals)

    def directory_cell(text, **)
      Cell.new(text: text, **)
    end

    def directory_columns(keys, default:)
      keys.map { |key| Column.new(key: key, label: yield(key), default: default.include?(key)) }
    end

    def directory_filter(key, label:, all:, options:)
      Filter.new(key: key, label: label, all: all, options: options)
    end

    def directory_tab(key, label:, partial:, **locals)
      Tab.new(key: key, label: label, partial: partial, locals: locals)
    end

    # row_filters: { source: [:byok, :broken] }, the values of one row.
    def directory_filter_data(row_filters)
      row_filters.to_h { |key, values| ["filter-#{key}", Array(values).join(' ')] }
    end
  end
end
