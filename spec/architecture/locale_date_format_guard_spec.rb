# frozen_string_literal: true

require 'rails_helper'

# Guard: a date on a page is written in the reader's language, through I18n.
#
# strftime knows one language. Its month and day names are English on every page, and
# a format a person typed into the code ("%d.%m.%Y") is German on every page. Both
# reached readers: until 17.10.2026 the knowledge list said "14 Oct 2026" on the German
# page, and the open note still says "07.10.2026" on the English one. Each fix was one
# line, and each was found by looking at a page, not by a test.
#
# The rule: a date goes through l() with a named format (date.formats / time.formats
# in config/locales), and the locale files say what the reader expects. A literal
# format survives only where it means the same in every language:
#
# | Call | Allowed literal format |
# |---|---|
# | strftime(...) | ISO date and clock only: "%Y-%m-%d", "%H:%M", "%Y-%m-%dT%H:%M", " UTC" |
# | l(..., format: ...) | the same, and month or day names alone: "%B", "%B %Y", "%a" (I18n translates the names) |
#
# A day next to a month ("%d.%m.", "%d. %B", "%m/%Y"), a name through strftime, and a
# word in the format ("um", "at") are what this guard rejects.
#
# What it reads: every Ruby file and template under app/ that can put a date in front of a
# person, the admin area, the models, the services and the mailers included. Not the style
# guide, which shows samples. A format that names a file or a bucket ("%Y%m%d_%H%M") is
# neutral as well: it has no language.
#
# ⚠️ A format held in a variable is not seen. The one place that does it on purpose
# is display_time, display_time_split and display_date in ApplicationHelper: they print
# the format the reader chose in their own settings ("german", "international",
# custom), which is the reader's language by definition.
#
# There is no list of exceptions. There was one, 51 formats in 29 files on 18.10.2026; it
# was empty on 17.12.2026 and went. A new case needs a named format, not an entry.
module LocaleDateFormatGuard
  SCOPE = %w[app/**/*.{rb,erb}].freeze
  OUT_OF_SCOPE = %r{\Aapp/views/(?:style_guide/|layouts/style_guide)}

  ISO = /\A(?:%Y(?:-%m(?:-%d)?)?)?(?:[ T]?%H:%M(?::%S)?)?(?: UTC|%:?z|Z)?\z/
  FILE_NAME = /\A%Y%m%d(?:[-_]%H%M(?:%S)?)?\z/
  NAMES_ONLY = /\A%[BbAa](?: %Y)?\z/

  STRFTIME = /\bstrftime\(\s*(['"])(.*?)\1\s*\)/
  LOCALIZE = /\b(?:I18n\.)?l(?:ocalize)?\(.*?\bformat:\s*(['"])(.*?)\1/

  module_function

  def files
    paths = SCOPE.flat_map { |glob| Dir[Rails.root.join(glob)] }
    relative = paths.map { |path| Pathname.new(path).relative_path_from(Rails.root).to_s }
    relative.reject! { |path| path.match?(OUT_OF_SCOPE) }
    relative.sort!
  end

  def offenders(path) = offenders_in(File.read(Rails.root.join(path)))

  def offenders_in(source)
    code = strip_comments(source)
    strftime = code.scan(STRFTIME).filter_map { |_, format| format unless neutral?(format) }
    localize = code.scan(LOCALIZE).filter_map { |_, format| format unless neutral?(format) || format.match?(NAMES_ONLY) }
    strftime.map { |format| "strftime(#{format.inspect})" } + localize.map { |format| "l(format: #{format.inspect})" }
  end

  def neutral?(format) = format.empty? || format.match?(ISO) || format.match?(FILE_NAME)

  # <%# ... %> and Ruby comment lines: a comment that names a format is not a call.
  def strip_comments(source) = source.gsub(/<%#.*?%>/m, '').lines.grep_v(/\A\s*#/).join
end

RSpec.describe 'locale date format guard' do
  let(:findings) { LocaleDateFormatGuard.files.index_with { |path| LocaleDateFormatGuard.offenders(path) } }

  it 'reads the files it claims to read' do
    files = LocaleDateFormatGuard.files

    expect(files).to include('app/helpers/application_helper.rb',
                             'app/views/organisations/notes/_note_show.html.erb',
                             'app/components/neo_activity_filter_component.rb',
                             'app/views/admin/users/show.html.erb',
                             'app/models/time_session.rb',
                             'app/mailers/application_mailer.rb')
    expect(files.grep(%r{/style_guide/})).to be_empty
  end

  it 'tells a language-bound format from a neutral one' do
    neutral = ["strftime('%Y-%m-%d %H:%M:%S UTC')", "strftime('%H:%M')", "l(at, format: '%B %Y')",
               "l(at, format: '%Y-%m-%dT%H:%M')", "strftime('%Y%m%d_%H%M')", 'l(at, format: :long)', 'strftime(format)',
               "# strftime('%d.%m.%Y')", "<%# l(at, format: '%d.%m.') %>"]
    bound = ["strftime('%d.%m.%Y')", "strftime('%B %d, %Y')", "l(at, format: '%d. %B %Y')",
             "strftime('%d.%m.%Y um %H:%M')", 'strftime("%m/%Y")', "I18n.l(at, format: '%d.%m.')"]

    expect(neutral.map { |line| LocaleDateFormatGuard.offenders_in(line) }).to all(be_empty)
    expect(bound.map { |line| LocaleDateFormatGuard.offenders_in(line) }).to all(be_present)
  end

  it 'finds no language-bound date format' do
    found = findings.reject { |_, formats| formats.empty? }.map { |path, formats| "  #{path}: #{formats.join(', ')}" }

    expect(found).to be_empty, <<~MSG
      A file writes a date in a fixed language. Use l() with a named format
      (date.formats / time.formats in config/locales), or add a named format there, in
      both languages, when none fits. A literal format is allowed only when it reads the
      same in every language: ISO dates and the clock, the stamp of a file name, or month
      and day names alone through l().

      #{found.join("\n")}
    MSG
  end
end
