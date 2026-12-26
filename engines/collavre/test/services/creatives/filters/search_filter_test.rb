require "test_helper"

module Creatives
  module Filters
    class SearchFilterTest < ActiveSupport::TestCase
      setup do
        @owner = users(:one)
        @creative1 = Creative.create!(user: @owner, description: "Apple pie recipe", progress: 0.0)
        @creative2 = Creative.create!(user: @owner, description: "Banana bread", progress: 0.0)
        @creative3 = Creative.create!(user: @owner, description: "Apple sauce", progress: 0.0)
        @scope = Creative.where(id: [ @creative1.id, @creative2.id, @creative3.id ])
      end

      test "active? returns true when search param is present" do
        filter = SearchFilter.new(params: { search: "apple" }, scope: @scope)
        assert filter.active?
      end

      test "active? returns false when search param is absent" do
        filter = SearchFilter.new(params: {}, scope: @scope)
        refute filter.active?
      end

      test "active? returns false when search param is blank" do
        filter = SearchFilter.new(params: { search: "" }, scope: @scope)
        refute filter.active?
      end

      test "match returns creatives with matching description" do
        filter = SearchFilter.new(params: { search: "Apple" }, scope: @scope)
        result = filter.match

        assert_includes result, @creative1.id
        assert_includes result, @creative3.id
        refute_includes result, @creative2.id
      end

      test "match is case sensitive by default" do
        filter = SearchFilter.new(params: { search: "apple" }, scope: @scope)
        result = filter.match

        # LIKE is case-insensitive in SQLite by default
        assert_includes result, @creative1.id
        assert_includes result, @creative3.id
      end

      test "match returns empty when no matches found" do
        filter = SearchFilter.new(params: { search: "Cherry" }, scope: @scope)
        result = filter.match

        assert_empty result
      end

      test "match handles partial matches" do
        filter = SearchFilter.new(params: { search: "bread" }, scope: @scope)
        result = filter.match

        assert_equal [ @creative2.id ], result
      end

      # Multi-word AND search tests

      test "multi-word search matches only creatives containing all words" do
        filter = SearchFilter.new(params: { search: "Apple pie" }, scope: @scope)
        result = filter.match

        assert_includes result, @creative1.id       # "Apple pie recipe" contains both
        refute_includes result, @creative3.id        # "Apple sauce" missing "pie"
        refute_includes result, @creative2.id        # "Banana bread" missing both
      end

      test "multi-word search returns empty when words span different creatives" do
        filter = SearchFilter.new(params: { search: "Apple bread" }, scope: @scope)
        result = filter.match

        # "Apple" is in creative1/3, "bread" is in creative2 — no single creative has both
        assert_empty result
      end

      test "multi-word search with more than MAX_SEARCH_WORDS uses only first words" do
        # 6 words, only first 5 should be used
        filter = SearchFilter.new(
          params: { search: "Apple pie recipe extra words ignored" },
          scope: @scope
        )
        result = filter.match

        # "Apple pie recipe" matches first 5 words: Apple, pie, recipe, extra, words
        # creative1 = "Apple pie recipe" — has Apple, pie, recipe but NOT "extra" or "words"
        assert_empty result
      end

      test "single word search still works (backward compatibility)" do
        filter = SearchFilter.new(params: { search: "Banana" }, scope: @scope)
        result = filter.match

        assert_equal [ @creative2.id ], result
      end

      test "whitespace-only search returns empty" do
        filter = SearchFilter.new(params: { search: "   " }, scope: @scope)
        result = filter.match

        assert_empty result
      end

      test "multi-word search works across description and comments" do
        # Word1 in description, word2 in comment of same creative
        comment_creative = Creative.create!(user: @owner, description: "Project plan", progress: 0.0)
        Comment.create!(
          creative: comment_creative,
          user: @owner,
          content: "Need to review timeline"
        )
        scope_with_comment = Creative.where(id: [ comment_creative.id, @creative1.id ])

        filter = SearchFilter.new(user: @owner, params: { search: "plan timeline" }, scope: scope_with_comment)
        result = filter.match

        # "plan" in description, "timeline" in comment — same creative matches
        assert_includes result, comment_creative.id
        refute_includes result, @creative1.id
      end

      test "multi-word search with special characters is sanitized" do
        special_creative = Creative.create!(user: @owner, description: "100% complete_task", progress: 0.0)
        scope_special = Creative.where(id: [ special_creative.id ])

        filter = SearchFilter.new(params: { search: "100% complete_task" }, scope: scope_special)
        result = filter.match

        assert_includes result, special_creative.id
      end

      test "single-word candidates match comments once and respect the scope" do
        Comment.create!(creative: @creative2, user: @owner, content: "Apple")
        Comment.create!(creative: @creative2, user: @owner, content: "More apple")
        filter = SearchFilter.new(user: @owner, params: { search: "apple" }, scope: @scope.where.not(id: @creative3.id))

        assert_equal [ @creative1.id, @creative2.id ], filter.match.sort
        refute_match(/\bJOIN comments\b|\bDISTINCT\b/i, filter.matched_relation.to_sql)
      end

      test "multi-word search requires words to match within the same comment and description" do
        Comment.create!(creative: @creative2, user: @owner, content: "Timeline")
        Comment.create!(creative: @creative2, user: @owner, content: "Plan")
        Comment.create!(creative: @creative3, user: @owner, content: "Plan timeline")
        filter = SearchFilter.new(user: @owner, params: { search: "plan timeline" }, scope: @scope)

        assert_equal [ @creative3.id ], filter.match
      end

      test "single-word candidates treat LIKE wildcard characters literally" do
        Comment.create!(creative: @creative1, user: @owner, content: "100%_done")
        Comment.create!(creative: @creative2, user: @owner, content: "100xyzXdone")
        @creative3.update!(description: "100%_done")
        filter = SearchFilter.new(user: @owner, params: { search: "100%_done" }, scope: @scope)

        assert_equal [ @creative1.id, @creative3.id ], filter.match.sort
      end

      test "MAX_SEARCH_WORDS constant is 5" do
        assert_equal 5, SearchFilter::MAX_SEARCH_WORDS
      end

      test "private comments match only for people who can see them" do
        author = users(:two)
        approver = users(:three)
        [ author, approver ].each { |user| CreativeShare.create!(creative: @creative2, user: user, permission: :feedback) }
        @creative2.comments.create!(user: author, content: "hidden zebra stripes", private: true, approver: approver)

        [ "zebra", "zebra stripes" ].each do |search|
          matches = ->(user) { SearchFilter.new(params: { search: search }, scope: @scope, user: user).match }
          assert_equal [ @creative2.id ], matches.(author)
          assert_equal [ @creative2.id ], matches.(approver)
          assert_empty matches.(@owner)
          assert_empty matches.(nil)
        end
      end

      test "read-only shares cannot match comment content" do
        @creative2.comments.create!(user: @owner, content: "visible zebra stripes")

        CreativeShare.create!(creative: @creative2, user: nil, permission: :read)
        [ "zebra", "zebra stripes", "banana zebra" ].each do |query|
          assert_empty SearchFilter.new(params: { search: query }, scope: @scope).match
        end
      end
    end
  end
end
