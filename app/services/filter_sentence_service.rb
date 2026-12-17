# frozen_string_literal: true

# Entry point: .call
#
# Turns a set of filter conditions into ONE readable sentence:
#
#   "Nur Aufgaben, die offen oder in Arbeit und mir zugewiesen sind
#    und die das Etikett Kunde haben."
#
# The rule, and the whole reason this is not string concatenation:
#
#   group by the governing verb, one relative clause per verb group,
#   the verb closes its clause.
#
# Without it two things break. The German is wrong ("die offen sind und mir
# zugewiesen"), and worse, "oder" becomes ambiguous: in "mit dem Etikett Kunde
# oder dringend" it can mean a second value OR a second condition, because the
# same word carries two levels. Once the verb has closed its group, an "oder"
# behind it can only join values.
#
# VERB_GROUPS and the fragments in the locale files are the whole language model:
# one fragment per field plus the verb it governs, about ten entries, no NLP. A field with no entry falls back
# to the genitive clause, which works for every field there will ever be
# ("deren Kundennummer 4711 ist") — and project-configured attributes are
# exactly the fields nobody can enumerate in advance.
#
# The rule generalises across the two languages, the verb only sits elsewhere:
# German closes the clause with it, English opens with it right after the
# relative pronoun ("that are open or in progress"). Same table, one set of
# templates per locale (services.filter_sentence). See doc/filter_phrasen.md.
class FilterSentenceService
  # Beyond this many conditions the sentence stops binding and starts listing:
  # three commas in one breath are not read, they are skipped.
  LIST_FROM = 4

  Segment = Struct.new(:kind, :text, :category, keyword_init: true)

  # segments: the sentence in pieces, so the view can make the values
  # clickable without parsing the sentence back apart.
  # list: true when the conditions are listed instead of bound.
  Sentence = Struct.new(:segments, :list, keyword_init: true) do
    def to_s
      segments.map(&:text).join
    end

    delegate :empty?, to: :segments
  end

  SCOPE = 'services.filter_sentence'

  # The verb that governs each field, the part of the rule both languages share. The words
  # are in the locale files under SCOPE: one clause per verb group (clauses), and per field
  # the fragment WITHOUT its verb (fields.<field>.phrase), its negation where the general one
  # (not) does not fit, and the sentence forms of values whose menu label is not one --
  # "Heute" is a fine label for a menu and wrong in a sentence, which needs "heute erstellt".
  #
  # The waiting states (waiting, blocking) carry one field each: German has no form of
  # "sein" or "haben" for them, and in English each needs a clause of its own -- joined to a
  # status, "that are not waiting ... and holding up ..." reads as one negated pair.
  VERB_GROUPS = {
    'status' => :are,
    'priority' => :are,
    'assignee' => :are,
    'creator' => :were,
    'tag' => :have,
    'created_at' => :were,
    'updated_at' => :were,
    'due_date' => :are,
    'waiting' => :waiting,
    'blocking' => :blocking
  }.freeze

  GROUP_ORDER = %i[are have were waiting blocking].freeze

  def self.call(**kwargs)
    new(**kwargs).call
  end

  # conditions: [{ category:, label:, values: [{ value:, label: }], operator: }]
  #   operator is 'or' (default), 'and' or 'not', exactly as the filter bar
  #   stores it.
  # me_value: the value that means the reader themselves, so the sentence can
  #   say "mir" instead of repeating their own name back at them.
  def initialize(subject:, conditions:, locale: I18n.locale, me_value: nil)
    @subject = subject
    @conditions = Array(conditions).reject { |c| Array(c[:values]).empty? }
    @locale = I18n.available_locales.include?(locale.to_sym) ? locale.to_sym : I18n.default_locale
    @me_value = me_value
  end

  def call
    return Sentence.new(segments: [], list: false) if @conditions.empty?

    items = @conditions.map { |condition| fragment_for(condition) }
    items.length >= LIST_FROM ? listed(items) : bound(items)
  end

  private

  def phrase(key, **) = I18n.t(key, scope: SCOPE, locale: @locale, **)

  # One condition becomes its fragment plus the verb group it belongs to.
  # A field the table does not know keeps its own clause in the genitive.
  def fragment_for(condition)
    field = condition[:category].to_s
    group = VERB_GROUPS[field]
    words = value_words(condition, field)
    negated = condition[:operator].to_s == 'not'
    joined = join_values(words, condition[:operator])

    return { genitive: true, label: condition[:label], text: joined, negated: negated, category: condition[:category] } if group.nil?

    text = negated ? negation(field, words) : phrase("fields.#{field}.phrase", value: joined)

    { group: group, text: text, category: condition[:category], values: joined }
  end

  # "nicht offen oder in Arbeit" can mean either thing; "weder ... noch" cannot. With a
  # single value "weder" does not exist, "nicht" does: the count picks the form, and a
  # template takes the values joined with "noch" (nor) or with "oder" (any).
  def negation(field, words)
    phrase("fields.#{field}.not",
           count: words.length,
           any: words.join(" #{phrase('or')} "),
           nor: words.join(" #{phrase('nor')} "),
           default: :not)
  end

  # The words a value is said with. A date preset needs its own: "Heute" is a
  # label, "heute erstellt" is a sentence.
  def value_words(condition, field)
    forms = VERB_GROUPS.key?(field) ? phrase("fields.#{field}.values", default: {}) : {}

    Array(condition[:values]).map do |value|
      raw = value.is_a?(Hash) ? value[:value] : value
      label = value.is_a?(Hash) ? (value[:label] || value[:value]) : value
      next phrase('me') if @me_value && raw.to_s == @me_value.to_s && %w[assignee creator].include?(field)

      forms[raw.to_s.to_sym] || label.to_s
    end
  end

  def join_values(words, operator)
    join(words, phrase(operator.to_s == 'and' ? 'and' : 'or'))
  end

  # "A", "A oder B", "A, B oder C": the comma carries the middle, the word
  # only the last step.
  def join(list, word)
    return list.first.to_s if list.length < 2

    "#{list[0..-2].join(', ')} #{word} #{list.last}"
  end

  # Under the threshold: group by verb, one clause per group.
  def bound(items)
    clauses = GROUP_ORDER.filter_map do |group|
      texts = items.select { |i| i[:group] == group }
      next if texts.empty?

      clause_segments(group, texts)
    end
    clauses += items.select { |i| i[:genitive] }.map { |i| genitive_segments(i) }

    segments = [Segment.new(kind: :bind, text: phrase('lead', subject: @subject))]
    clauses.each_with_index do |clause, index|
      segments << Segment.new(kind: :bind, text: separator(index, clauses.length)) if index.positive?
      segments.concat(clause)
    end
    segments << Segment.new(kind: :bind, text: '.')
    Sentence.new(segments: segments, list: false)
  end

  # From the threshold on: one clause per condition, as a list. A sentence with
  # three commas is not read, it is skipped.
  def listed(items)
    segments = [Segment.new(kind: :bind, text: phrase('lead', subject: @subject).rstrip)]
    items.each do |item|
      segments << Segment.new(kind: :bind, text: " #{phrase('bullet')} ")
      segments.concat(item[:genitive] ? genitive_segments(item) : clause_segments(item[:group], [item]))
    end
    Sentence.new(segments: segments, list: true)
  end

  # "die " + the fragments + " sind": the values stay their own segments, so
  # the view can hang the click on them and nothing else.
  def clause_segments(group, items)
    body = items.map { |i| i[:text] }
    whole = phrase("clauses.#{group}", body: join(body, phrase('and')))

    split_around_values(whole, items)
  end

  def genitive_segments(item)
    whole = phrase(item[:negated] ? 'clauses.whose_not' : 'clauses.whose', label: item[:label], body: item[:text])
    split_around_values(whole, [item])
  end

  # The sentence is built as one string and then cut along its fragments, so
  # the grammar lives in ONE place and the segments cannot drift from it.
  def split_around_values(whole, items)
    segments = []
    rest = whole
    items.each do |item|
      head, _, tail = rest.partition(item[:text])
      segments << Segment.new(kind: :bind, text: head) unless head.empty?
      segments << Segment.new(kind: :value, text: item[:text], category: item[:category])
      rest = tail
    end
    segments << Segment.new(kind: :bind, text: rest) unless rest.empty?
    segments
  end

  def separator(index, total)
    return " #{phrase('and')} " if index == total - 1

    ', '
  end
end
