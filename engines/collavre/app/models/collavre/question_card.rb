# frozen_string_literal: true

module Collavre
  # A set of typed questions an agent asks in one message (comments.question_card).
  # The chat renders it as a slide form, one question per card, and the answers
  # go back as an ordinary text message that quotes each question.
  #
  #   { "title" => "Release plan",
  #     "questions" => [
  #       { "id" => "q1", "type" => "single_choice", "header" => "Database",
  #         "question" => "Which database should we use?", "allow_other" => true,
  #         "options" => [ { "label" => "PostgreSQL", "description" => "...", "recommended" => true },
  #                        { "label" => "SQLite" } ] },
  #       { "id" => "q2", "type" => "number", "question" => "How many workers?",
  #         "default" => 4, "min" => 1, "max" => 32 } ] }
  class QuestionCard
    CHOICE_TYPES = %w[single_choice multiple_choice].freeze
    TYPES = (CHOICE_TYPES + %w[text number confirm]).freeze
    MAX_QUESTIONS = 10
    OPTION_RANGE = (2..8)
    LIMITS = { title: 120, header: 40, question: 1000, label: 120, description: 500, text: 500 }.freeze
    TRUE_VALUES = [ true, "true", 1, "1" ].freeze
    BOOLEAN_VALUES = (TRUE_VALUES + [ false, "false", 0, "0" ]).freeze

    def self.normalize(questions:, title: nil)
      new(questions, title).normalize
    end

    # Plain-text form of the card, used as the message body: readable where the
    # form is not rendered (notifications, mirrored channels, other agents).
    def self.markdown(card)
      lines = card["questions"].each_with_index.flat_map do |question, index|
        text = question["question"].gsub("\n", "\n   ")
        heading = question["header"] ? "**#{question['header']}** — #{text}" : text
        [ "#{index + 1}. #{heading}", *suggestion_lines(question) ]
      end
      [ ("**#{card['title']}**\n" if card["title"]), *lines ].compact.join("\n")
    end

    def self.suggestion_lines(question)
      options = question["options"] || [ default_option(question) ].compact
      options.map do |option|
        label = [ ("★" if option["recommended"]), option["label"] ].compact.join(" ")
        "   - #{[ label, option['description'] ].compact.join(' — ')}"
      end
    end

    def self.default_option(question)
      default = question["default"]
      return if default.nil?

      label = question["type"] == "confirm" ? I18n.t("collavre.question_card.#{default ? 'yes' : 'no'}") : default.to_s
      { "label" => label, "recommended" => true }
    end

    def initialize(questions, title)
      @questions = questions
      @title = title
    end

    def normalize
      unless @questions.is_a?(Array) && @questions.any? && @questions.size <= MAX_QUESTIONS
        raise ArgumentError, I18n.t("collavre.question_card.errors.questions_required", max: MAX_QUESTIONS)
      end

      { "title" => text(@title, :title),
        "questions" => @questions.each_with_index.map { |question, index| normalize_question(question, index + 1) } }.compact
    end

    private

    def normalize_question(raw, number)
      fail!(number, :invalid_question) unless raw.respond_to?(:to_h)

      raw = raw.to_h.stringify_keys
      type = (raw["type"].presence || (raw["options"].present? ? "single_choice" : "text")).to_s
      fail!(number, :invalid_type, types: TYPES.join(", ")) unless TYPES.include?(type)

      question = text(raw["question"], :question) || fail!(number, :question_required)
      { "id" => "q#{number}", "type" => type, "header" => text(raw["header"], :header), "question" => question }
        .merge(send("#{type}_fields", raw, number)).compact
    end

    def single_choice_fields(raw, number)
      fields = choice_fields(raw, number)
      fail!(number, :one_recommended) if fields["options"].count { |option| option["recommended"] } > 1
      fields
    end

    def multiple_choice_fields(raw, number) = choice_fields(raw, number)

    def choice_fields(raw, number)
      options = Array(raw["options"]).map { |option| normalize_option(option, number) }
      unless OPTION_RANGE.cover?(options.size) && options.map { |option| option["label"] }.uniq.size == options.size
        fail!(number, :invalid_options, min: OPTION_RANGE.min, max: OPTION_RANGE.max)
      end

      { "options" => options, "allow_other" => raw.fetch("allow_other", true).then { |value| TRUE_VALUES.include?(value) } }
    end

    def normalize_option(option, number)
      option = option.respond_to?(:to_h) ? option.to_h.stringify_keys : { "label" => option }
      label = text(option["label"], :label) || fail!(number, :option_label_required)
      { "label" => label, "description" => text(option["description"], :description),
        "recommended" => (true if TRUE_VALUES.include?(option["recommended"])) }.compact
    end

    def text_fields(raw, _number)
      { "default" => text(raw["default"], :text), "placeholder" => text(raw["placeholder"], :text) }
    end

    def number_fields(raw, number)
      default, min, max = %w[default min max].map { |key| numeric(raw[key], number) }
      fail!(number, :invalid_number) if min && max && min > max
      fail!(number, :invalid_number) if default && ((min && default < min) || (max && default > max))
      { "default" => default, "min" => min, "max" => max, "placeholder" => text(raw["placeholder"], :text) }
    end

    def confirm_fields(raw, number)
      default = raw["default"]
      return {} if default.nil?

      fail!(number, :invalid_confirm) unless BOOLEAN_VALUES.include?(default)
      { "default" => TRUE_VALUES.include?(default) }
    end

    def numeric(value, number)
      return if value.nil? || value == ""

      parsed = Float(value, exception: false) || fail!(number, :invalid_number)
      parsed == parsed.to_i ? parsed.to_i : parsed
    end

    def text(value, limit)
      value.to_s.strip.first(LIMITS.fetch(limit)).presence
    end

    def fail!(number, key, **options)
      raise ArgumentError, I18n.t("collavre.question_card.errors.#{key}", number: number, **options)
    end
  end
end
