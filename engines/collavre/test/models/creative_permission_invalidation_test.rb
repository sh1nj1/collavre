require "test_helper"

module Collavre
  class CreativePermissionInvalidationTest < ActiveSupport::TestCase
    include ActiveJob::TestHelper

    setup do
      @owner = users(:one)
      @other = users(:two)
      perform_enqueued_jobs do
        @root = Creative.create!(user: @owner, description: "Root", progress: 0.0)
        @other_parent = Creative.create!(user: @owner, description: "Other parent", progress: 0.0)
        @creative = Creative.create!(user: @owner, description: "Child", progress: 0.0, parent: @root)
      end
    end

    test "moves replace external paths while preserving internal depths and grants" do
      leaf = Creative.create!(parent: @creative, user: @owner, description: "Leaf")
      outer = Creative.create!(user: @owner, description: "Outer")
      @other_parent.update!(parent: outer)
      CreativeShare.create!(creative: @root, user: @other, permission: :write)
      CreativeShare.create!(creative: outer, user: @other, permission: :read)
      assert leaf.has_permission?(@other, :write)

      @creative.update!(parent: @other_parent)
      paths = CreativeHierarchy.where(descendant_id: leaf.id)
      assert_equal({ leaf.id => 0, @creative.id => 1, @other_parent.id => 2, outer.id => 3 },
        paths.pluck(:ancestor_id, :generations).to_h)
      assert leaf.has_permission?(@other, :read)
      refute leaf.has_permission?(@other, :write)
      assert_raises(ActiveRecord::RecordInvalid) { @creative.update!(parent: leaf) }
      @creative.reload.update!(parent: nil)
      assert_equal [ leaf.id, @creative.id ], paths.order(:generations).pluck(:ancestor_id)
      refute leaf.has_permission?(@other)
    end

    test "rolling back a move restores the old grants" do
      CreativeShare.create!(creative: @root, user: @other, permission: :read)
      Creative.transaction(requires_new: true) do
        @creative.update!(parent: @other_parent)
        refute @creative.has_permission?(@other)
        raise ActiveRecord::Rollback
      end

      assert @creative.reload.has_permission?(@other)
    end

    test "changing owner reconciles that owner's stranded topic pointer" do
      source = Creative.create!(user: @owner, description: "Pointer source", progress: 0.0)
      topic = @creative.topics.create!(name: "Moved topic", user: @owner)
      comment = Comment.create!(creative: @creative, topic: topic, user: @owner, content: "read comment")
      pointer = CommentReadPointer.create!(user: @other, creative: source, topic: topic, last_read_comment: comment)

      @creative.update!(user: @other)

      assert_equal @creative.id, pointer.reload.creative_id
    end

    test "origin_id is immutable once persisted" do
      origin_a = @root
      origin_b = @other_parent
      linked = nil
      perform_enqueued_jobs do
        linked = Creative.create!(origin: origin_a, user: @other, parent_id: nil)
      end

      # attr_readonly promotes the "origin_id is immutable" invariant to a
      # model-level guard that rejects any repoint of a persisted link.
      assert_raises(ActiveRecord::ReadonlyAttributeError) do
        linked.update!(origin_id: origin_b.id)
      end

      linked.reload
      assert_equal origin_a.id, linked.origin_id,
        "origin_id must not change on a persisted record (attr_readonly guard)"
    end
  end
end
