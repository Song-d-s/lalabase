# frozen_string_literal: true

require 'rails_helper'

# Guard: every text exists in German and in English, and both say it with the same values.
#
# Nothing else says so. config/initializers/i18n.rb falls back to German, so a key that is
# missing in English renders a German sentence on an English page, without an error and
# without a "translation missing". Until 17.12.2026 the whole summary of the indexing page
# stood there in German that way, 17 keys of it.
#
# Four questions, each about the files as they are written, before a fallback can hide
# anything:
#
# 1. Is every key in both languages?
# 2. Does a sentence take the same values? A placeholder that one language lacks is either a
#    value its reader is not told, or a sentence that raises for a missing value in one
#    language only. VALUES_DIFFER holds the sentences that differ on purpose.
# 3. Is a value the same kind of thing? A bare `Off`, `No` or `Yes` is a boolean to YAML and
#    not a word: the English page of the organisation's colours offered "false" for "Off".
# 4. Is a text empty in one language only?
#
# ⚠️ Not seen: a translation that says something else, or an English value that was pasted
# in German. Words are for the person who reads the diff.
module LocaleMatch
  FILES = Dir[Rails.root.join('config/locales/**/*.yml')].freeze
  PLACEHOLDER = /%\{(\w+)\}|%<(\w+)>/

  # Every caller passes the values of both languages (NotificationPresenter#message and the
  # broadcast card; SmartFolders' filter sentences), and the languages pick other ones.
  VALUES_DIFFER = {
    'notifications.messages.document_added' => 'the German sentence names the document',
    'notifications.messages.mention' => 'the German sentence quotes, the English one names the place',
    'notifications.messages.project_announcement' => 'the German sentence quotes the announcement',
    'notifications.messages.system_message' => 'the German sentence quotes the message',
    'notifications.messages.ticket_assigned' => 'ticket and notifiable name the same ticket',
    'notifications.messages.ticket_assigned_grouped' => 'the English sentence is passive',
    'notifications.messages.ticket_blocker' => 'ticket and notifiable name the same ticket',
    'notifications.messages.ticket_blocker_grouped' => 'the German sentence names nobody',
    'notifications.messages.ticket_commented' => 'the German sentence quotes, the English one names the ticket',
    'notifications.messages.ticket_commented_grouped' => 'the English sentence names the ticket',
    'notifications.messages.ticket_status_changed' => 'the German sentence names the new status',
    'notifications.messages.ticket_unassigned' => 'ticket and notifiable name the same ticket',
    'notifications.messages.ticket_unassigned_grouped' => 'the English sentence is passive',
    'services.filter_sentence.fields.assignee.not.one' => '"weder … noch" joins other words than "not … or"',
    'services.filter_sentence.fields.assignee.not.other' => '"weder … noch" joins other words than "not … or"'
  }.freeze

  module_function

  def texts(locale)
    FILES.each_with_object({}) do |path, found|
      tree = YAML.unsafe_load_file(path)
      flatten(tree[locale], [], found) if tree.is_a?(Hash) && tree[locale].is_a?(Hash)
    end
  end

  def flatten(tree, trail, found)
    tree.each do |key, value|
      path = trail + [key.to_s]
      value.is_a?(Hash) ? flatten(value, path, found) : found[path.join('.')] = value
    end
  end

  def placeholders(value) = value.to_s.scan(PLACEHOLDER).flatten.compact.uniq.sort
end

RSpec.describe 'German and English locale files' do
  let(:german) { LocaleMatch.texts('de') }
  let(:english) { LocaleMatch.texts('en') }
  let(:shared) { german.keys & english.keys }

  def listed(keys) = keys.sort.map { |key| "  - #{key}" }.join("\n")

  it 'reads the locale files' do
    expect(german.size).to be > 5000
    expect(LocaleMatch.placeholders(german['datetime.distance_in_words.x_days.other'])).to eq(%w[count])
  end

  it 'holds every key in both languages' do
    only_german = german.keys - english.keys
    only_english = english.keys - german.keys

    expect(only_german + only_english).to be_empty, <<~MSG
      A text exists in one language only. An English page shows the German sentence for a
      missing key and says nothing. Add the other language.

      Only in German:
      #{listed(only_german)}

      Only in English:
      #{listed(only_english)}
    MSG
  end

  it 'takes the same values in both languages' do
    differing = shared.reject { |key| LocaleMatch.placeholders(german[key]) == LocaleMatch.placeholders(english[key]) }
    unexpected = differing - LocaleMatch::VALUES_DIFFER.keys

    expect(unexpected).to be_empty, <<~MSG
      A sentence takes other values (%{...}) in German than in English. One language then
      leaves something out, or raises for a value nobody passes.

      #{unexpected.sort.map { |key| "  - #{key}\n      de: #{german[key]}\n      en: #{english[key]}" }.join("\n")}
    MSG
  end

  it 'keeps the list of sentences that differ on purpose honest' do
    same = LocaleMatch::VALUES_DIFFER.keys.select do |key|
      LocaleMatch.placeholders(german[key]) == LocaleMatch.placeholders(english[key])
    end

    expect(same).to be_empty, "These entries of VALUES_DIFFER no longer differ, delete them:\n#{listed(same)}"
  end

  it 'holds the same kind of value in both languages' do
    differing = shared.reject { |key| german[key].instance_of?(english[key].class) }
    booleans = shared.select { |key| [german[key], english[key]].any? { |value| [true, false].include?(value) } }
    words = booleans.reject { |key| key.start_with?('number.') }

    expect(differing | words).to be_empty, <<~MSG
      A word was read as something else. YAML takes a bare Off, On, Yes and No for a
      boolean: put it in quotes.

      #{listed(differing | words)}
    MSG
  end

  it 'leaves no text empty in one language only' do
    one_sided = shared.reject { |key| german[key].to_s.strip.empty? == english[key].to_s.strip.empty? }

    expect(one_sided).to be_empty, <<~MSG
      A text is empty in one language. A word that only one language needs belongs into
      the sentence around it (the German clock and its "Uhr" are one text with the time in it).

      #{listed(one_sided)}
    MSG
  end
end
