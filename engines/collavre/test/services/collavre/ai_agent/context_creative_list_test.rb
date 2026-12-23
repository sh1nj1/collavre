# frozen_string_literal: true

require "test_helper"

module Collavre
  module AiAgent
    class ContextCreativeListTest < ActiveSupport::TestCase
      FOOTER = "(+N) = N sub-items omitted. If relevant to the task, read first with creative_retrieval_service(id)."

      setup do
        @user = users(:one)
        Current.user = @user
        @env = create("Dev environment")
        create("Source path", parent: @env)
        @git = create("Git rules", parent: @env)
        create("Use a worktree", parent: @git)
        create("Squash merge", parent: @git)
        @preview = create("PR Preview")
      end

      def create(description, **attributes)
        Creative.create!(description: description, user: @user, **attributes)
      end

      def list(*creatives, levels: 0, budget: 10_000, prune: ->(_) { false })
        ContextCreativeList.new(creatives, levels: levels, budget: budget, prune: prune)
      end

      def text(...)
        list(...).message.dig(:parts, 0, :text)
      end

      test "lists every creative on one line and explains the omitted counts once" do
        rules = create("Rules")
        create("Only rule", parent: rules)

        assert_equal <<~TEXT.chomp, text(@env, @preview, rules)
          Context Creatives:
          [#{@env.id}] Dev environment (+2)
          [#{@preview.id}] PR Preview
          [#{rules.id}] Rules (+1)
          #{FOOTER}
        TEXT
      end

      test "marks the exact line whose children the level cuts off" do
        assert_equal <<~TEXT.chomp, text(@env, levels: 1)
          Context Creatives:
          [#{@env.id}] Dev environment
            - Source path
            - Git rules (+2)
          #{FOOTER}
        TEXT
      end

      test "gives no instruction when nothing is omitted" do
        assert_equal <<~TEXT.chomp, text(@env, @preview, levels: 6)
          Context Creatives:
          [#{@env.id}] Dev environment
            - Source path
            - Git rules
              - Use a worktree
              - Squash merge
          [#{@preview.id}] PR Preview
        TEXT
      end

      test "a negative level still lists the creative" do
        assert_includes text(@env, levels: -1), "Dev environment (+2)"
      end

      test "pruned children are neither shown nor counted" do
        prune = ->(node) { node == @git }

        assert_includes text(@env, prune: prune), "Dev environment (+1)"
        refute_includes text(@env, prune: prune, levels: 3), "Git rules"
      end

      test "indents further lines of a body and puts the count on its own line" do
        doc = create("<p>First</p>\n<p>Second</p>")
        create("Child", parent: doc)

        body = text(doc)

        assert_match(/^\[#{doc.id}\] First$/, body)
        assert_match(/^  Second$/, body)
        assert_match(/^  \(\+1\)$/, body)
      end

      test "keeps tables as markdown" do
        doc = create("<table><thead><tr><th>A</th></tr></thead><tbody><tr><td>x</td></tr></tbody></table>")

        assert_match(/^\[#{doc.id}\] \| A \|$/, text(doc))
        assert_match(/^  \| x \|$/, text(doc))
      end

      test "leaves html comments out of bodies and table cells" do
        [ "<!-- hidden\nnote --><p>Shown</p>", "<p>Shown <!-- hidden --></p>",
          "<!-- hidden --><table><tr><th>Shown<!-- hidden --></th></tr><tr><td>x<!-- hidden --></td></tr></table>" ].each do |html|
          doc = create("placeholder")
          doc.update_columns(description: html)

          assert_includes text(doc), "Shown"
          refute_match(/hidden|<!--/, text(doc))
        end
      end

      test "shows only the levels that fit the budget and counts the rest" do
        full = text(@env, levels: 6).delete_prefix("Context Creatives:\n")

        assert_includes text(@env, levels: 6, budget: full.length), "Squash merge"
        shallower = text(@env, levels: 6, budget: full.length - 1)
        refute_includes shallower, "Squash merge"
        assert_includes shallower, "  - Git rules (+2)\n#{FOOTER}"
      end

      test "a creative that takes the budget leaves later ones their titles" do
        huge = create("Huge " + ("h" * 2_000))

        body = text(huge, @env, @preview, budget: 500)

        assert_match(/^\[#{huge.id}\] Huge h+… \(truncated\)$/, body)
        assert_includes body, "[#{@env.id}] Dev environment (+2)"
        assert_includes body, "[#{@preview.id}] PR Preview"
        entries = body.delete_prefix("Context Creatives:\n").delete_suffix("\n#{FOOTER}")
        assert_operator entries.length, :<=, 500 + 2
      end

      test "a truncated body alone brings the read instruction" do
        assert text(create("Long " + ("x" * 500)), budget: 100).end_with?("… (truncated)\n#{FOOTER}")
      end

      test "a spent budget still points at the creative" do
        assert_includes text(@preview, budget: 0), "[#{@preview.id}] … (truncated)"
      end

      test "drops creatives from the back and the instruction with the last omission" do
        contexts = list(@preview, @env)
        message = contexts.message

        assert contexts.drop_last
        assert_equal "Context Creatives:\n[#{@preview.id}] PR Preview", message.dig(:parts, 0, :text)
        assert contexts.drop_last
        assert_nil contexts.message
        refute contexts.drop_last
      end

      test "has no message without creatives" do
        assert_nil list.message
      end
    end
  end
end
