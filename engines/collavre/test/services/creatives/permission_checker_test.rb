require "test_helper"

module Creatives
  class PermissionCheckerTest < ActiveSupport::TestCase
    include ActiveJob::TestHelper

    setup do
      @owner = users(:one)
      @other_user = users(:two)
      perform_enqueued_jobs do
        @creative = Creative.create!(user: @owner, description: "Test Creative", progress: 0.0)
      end
    end

    test "allows access for owner" do
      checker = Creatives::PermissionChecker.new(@creative, @owner)
      assert checker.allowed?(:read)
      assert checker.allowed?(:write)
      assert checker.allowed?(:admin)
    end

    test "denies access for unconnected user" do
      checker = Creatives::PermissionChecker.new(@creative, @other_user)
      refute checker.allowed?(:read)
    end

    test "allows read access for logged-in user via public share" do
      # Create public share
      perform_enqueued_jobs do
        CreativeShare.create!(creative: @creative, user: nil, permission: "read")
      end

      checker = Creatives::PermissionChecker.new(@creative, @other_user)
      assert checker.allowed?(:read)
      refute checker.allowed?(:write)
    end

    test "allows access via user-specific share" do
      perform_enqueued_jobs do
        CreativeShare.create!(creative: @creative, user: @other_user, permission: "write")
      end

      checker = Creatives::PermissionChecker.new(@creative, @other_user)
      assert checker.allowed?(:read)
      assert checker.allowed?(:write)
      refute checker.allowed?(:admin)
    end

    test "live checks and SQL filters agree across inherited grants and denials" do
      child = Creative.create!(parent: @creative, user: @owner, description: "Child")
      public_share = CreativeShare.create!(creative: child, permission: :admin)
      share = CreativeShare.create!(creative: @creative, user: @other_user, permission: :write)
      checker = Creatives::PermissionChecker.new(child, @other_user)
      filter = Creatives::PermissionFilter.new(user: @other_user)
      CreativeShare.permissions.each_key do |permission|
        share.update!(permission: permission)
        %i[read feedback write admin].each do |minimum|
          expected = Creatives::PermissionChecker.current_tree_allowed?(child.id, @other_user, minimum)
          assert_equal expected, checker.allowed?(minimum)
          assert_equal expected, filter.readable_ids([ child.id ], min_permission: minimum).include?(child.id)
        end
      end

      share.destroy!
      assert checker.allowed?(:admin)
      public_share.destroy!
      refute checker.allowed?(:read)
      assert_empty filter.readable_ids([ child.id ])
    end
  end
end
