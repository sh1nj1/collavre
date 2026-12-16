# frozen_string_literal: true

require "test_helper"

module Collavre
  class QuestionCardTest < ActiveSupport::TestCase
    def normalize(*questions, title: nil) = QuestionCard.normalize(questions: questions, title: title)
    def error(*questions) = assert_raises(ArgumentError) { normalize(*questions) }.message
    def t(key, **options) = I18n.t("collavre.question_card.errors.#{key}", **options)

    test "normalizes every question type" do
      card = normalize(
        { "question" => " Which database? ", "header" => "Database", "options" => [
          { "label" => "PostgreSQL", "description" => "Managed", "recommended" => true }, "SQLite"
        ] },
        { question: "Which checks?", type: "multiple_choice", allow_other: false,
          options: [ { label: "Lint", recommended: true }, { label: "Tests", recommended: "true" } ] },
        { question: "Branch name?", default: "main", placeholder: "feature/..." },
        { question: "Workers?", type: "number", default: "4", min: 1, max: 32.5 },
        { question: "Deploy now?", type: "confirm", default: "false" },
        { question: "Sure?", type: "confirm" },
        title: " Release plan "
      )

      assert_equal "Release plan", card["title"]
      assert_equal %w[q1 q2 q3 q4 q5 q6], card["questions"].pluck("id")
      assert_equal(
        { "id" => "q1", "type" => "single_choice", "header" => "Database", "question" => "Which database?",
          "options" => [ { "label" => "PostgreSQL", "description" => "Managed", "recommended" => true },
                         { "label" => "SQLite" } ],
          "allow_other" => true },
        card["questions"][0]
      )
      assert_equal false, card["questions"][1]["allow_other"]
      assert_equal [ true, true ], card["questions"][1]["options"].pluck("recommended")
      assert_equal({ "id" => "q3", "type" => "text", "question" => "Branch name?", "default" => "main",
                     "placeholder" => "feature/..." }, card["questions"][2])
      assert_equal({ "id" => "q4", "type" => "number", "question" => "Workers?", "default" => 4, "min" => 1,
                     "max" => 32.5 }, card["questions"][3])
      assert_equal false, card["questions"][4]["default"]
      assert_equal({ "id" => "q6", "type" => "confirm", "question" => "Sure?" }, card["questions"][5])
    end

    test "leaves out a blank title and limits text lengths" do
      card = normalize({ question: "Q" * 2000, header: "H" * 100 }, title: " ")

      assert_not card.key?("title")
      assert_equal QuestionCard::LIMITS[:question], card["questions"][0]["question"].length
      assert_equal QuestionCard::LIMITS[:header], card["questions"][0]["header"].length
    end

    test "requires one to ten questions" do
      message = t(:questions_required, max: QuestionCard::MAX_QUESTIONS)

      assert_equal message, assert_raises(ArgumentError) { QuestionCard.normalize(questions: []) }.message
      assert_equal message, assert_raises(ArgumentError) { QuestionCard.normalize(questions: "What?") }.message
      assert_equal message, error(*Array.new(11) { { question: "Q" } })
    end

    test "rejects malformed questions, naming the question" do
      assert_equal t(:invalid_question, number: 2), error({ question: "Ok" }, "What?")
      assert_equal t(:question_required, number: 1), error({ question: " " })
      assert_equal t(:invalid_type, number: 1, types: QuestionCard::TYPES.join(", ")), error({ question: "Q", type: "date" })
    end

    test "rejects malformed options" do
      options = t(:invalid_options, number: 1, min: 2, max: 8)

      assert_equal options, error({ question: "Q", type: "single_choice" })
      assert_equal options, error({ question: "Q", options: [ "A" ] })
      assert_equal options, error({ question: "Q", options: %w[A A] })
      assert_equal options, error({ question: "Q", options: ("a".."i").to_a })
      assert_equal t(:option_label_required, number: 1), error({ question: "Q", options: [ "A", { description: "x" } ] })
      assert_equal t(:one_recommended, number: 1),
                   error({ question: "Q", options: [ { label: "A", recommended: true }, { label: "B", recommended: true } ] })
    end

    test "rejects malformed defaults" do
      number = t(:invalid_number, number: 1)

      assert_equal number, error({ question: "Q", type: "number", default: "many" })
      assert_equal number, error({ question: "Q", type: "number", min: 5, max: 1 })
      assert_equal number, error({ question: "Q", type: "number", default: 0, min: 1 })
      assert_equal number, error({ question: "Q", type: "number", default: 9, max: 5 })
      assert_equal t(:invalid_confirm, number: 1), error({ question: "Q", type: "confirm", default: "maybe" })
    end

    test "markdown lists the questions with their suggested answers" do
      card = normalize(
        { question: "Which database?\nFor production.", header: "Database",
          options: [ { label: "PostgreSQL", description: "Managed", recommended: true }, "SQLite" ] },
        { question: "Workers?", type: "number", default: 4 },
        { question: "Deploy now?", type: "confirm", default: true },
        { question: "Roll back?", type: "confirm", default: false },
        { question: "Anything else?" },
        title: "Release plan"
      )

      assert_equal <<~MARKDOWN.strip, QuestionCard.markdown(card)
        **Release plan**

        1. **Database** — Which database?
           For production.
           - ★ PostgreSQL — Managed
           - SQLite
        2. Workers?
           - ★ 4
        3. Deploy now?
           - ★ Yes
        4. Roll back?
           - ★ No
        5. Anything else?
      MARKDOWN
      assert_equal "1. Q", QuestionCard.markdown(normalize({ question: "Q" }))
    end
  end
end
