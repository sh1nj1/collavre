require "test_helper"

module Collavre
  module Crons
    class RecurringTaskRepositoryTest < ActiveSupport::TestCase
      test "an empty origin set never scans all schedules" do
        assert_no_queries do
          assert_empty RecurringTaskRepository.for_origins([]).to_a
        end
      end
    end
  end
end
