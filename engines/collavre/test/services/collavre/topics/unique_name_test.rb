# frozen_string_literal: true

require "test_helper"

module Collavre
  module Topics
    class UniqueNameTest < ActiveSupport::TestCase
      setup do
        @creative = Creative.create!(description: "Names", user: users(:one))
        @creative.topics.create!(name: "Taken", user: users(:one))
      end

      test "keeps a free name and numbers a taken or reserved one" do
        assert_equal "Free", UniqueName.for(@creative, "Free")
        assert_equal "Taken 2", UniqueName.for(@creative, "Taken")
        assert_equal "Taken 3", UniqueName.for(@creative, "Taken", also_taken: [ "Taken 2" ])
        assert_equal "Main 2", UniqueName.for(@creative, Creative::MAIN_TOPIC_NAME)
      end
    end
  end
end
