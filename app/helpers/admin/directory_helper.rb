# frozen_string_literal: true

module Admin
  # What a page hands to the shared frame of an admin list
  # (app/views/admin/directory): a table that is searched, filtered, ordered and
  # paged in the browser, with a panel beside it that shows or edits one row. A
  # list whose rows do not fit on one page of the browser is searched, filtered
  # and paged by the server instead (ServerList) and looks the same.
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
    # with its values under the same key. In a ServerList the key is the name of
    # the parameter, selected the value the list was filtered by, and a filter
    # without options asks for a date.
    Filter = Data.define(:key, :label, :all, :options, :selected) do
      def date? = options.nil?
    end

    # A list the server searches, filters and pages.
    # page:     the Pagination::Page of the rows shown.
    # path:     from the parameters of a search to its address.
    # search:   what the rows were searched for, nil for nothing; false for a list
    #           without a search.
    # page_url: from a page number to its address; nil: this request's address
    #           with another page.
    ServerList = Data.define(:page, :path, :search, :page_url)

    # A tab of the panel, drawn by a partial that gets the form.
    Tab = Data.define(:key, :label, :partial, :locals)

    def directory_cell(text, **)
      Cell.new(text: text, **)
    end

    def directory_columns(keys, default:)
      keys.map { |key| Column.new(key: key, label: yield(key), default: default.include?(key)) }
    end

    def directory_filter(key, label:, all: nil, options: nil, selected: nil)
      Filter.new(key: key, label: label, all: all, options: options, selected: selected)
    end

    def directory_server_list(page, search: false, page_url: nil, &path)
      ServerList.new(page: page, path: path, search: search, page_url: page_url)
    end

    def directory_tab(key, label:, partial:, **locals)
      Tab.new(key: key, label: label, partial: partial, locals: locals)
    end

    # row_filters: { source: [:byok, :broken] }, the values of one row.
    def directory_filter_data(row_filters)
      row_filters.to_h { |key, values| ["filter-#{key}", Array(values).join(' ')] }
    end

    # The address of a server list with the filters it has now, but one.
    def directory_path_without(server, filters, key)
      kept = filters.reject { |filter| filter.key == key }.to_h { |filter| [filter.key, filter.selected] }
      server.path.call(kept.merge(search: server.search).compact_blank)
    end

    # "Status · Sent", what a filter in effect says.
    def directory_filter_text(filter)
      choice = filter.date? ? l(filter.selected) : filter.options.find { |_, value| value.to_s == filter.selected.to_s }&.first
      "#{filter.label} · #{choice}"
    end
  end
end
