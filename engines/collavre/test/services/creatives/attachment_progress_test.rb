# frozen_string_literal: true

require "test_helper"
require_relative "../../../db/migrate/20261214010000_recompute_attachment_progress"

module Creatives
  class AttachmentProgressTest < ActiveSupport::TestCase
    setup do
      @user = users(:one)
      @root = node(nil)
      @parent = node(@root)
      @file = node(@parent, "attachment", 1.0)
    end

    test "completing five files propagates their average through ancestors" do
      files = Array.new(4) { node(@parent, "attachment") }
      node(@parent, "workflow_rule")
      assert_in_delta 0.2, @root.reload.progress
      files.each { |file| file.update!(progress: 1.0) }
      assert_equal 1, @parent.reload.progress
      assert_equal 1, @root.reload.progress
      files.first.destroy!
      @file.update!(progress: 0)
      assert_in_delta 0.75, @root.reload.progress
    end

    test "work takes priority until archived or moved" do
      work = node(@parent, "project", 0.25)
      @file.update!(progress: 0.5)
      assert_in_delta 0.25, @parent.reload.progress
      work.archive!
      assert_in_delta 0.5, @parent.reload.progress
      work.unarchive!
      assert_in_delta 0.25, @parent.reload.progress
      work.update!(parent: nil)
      assert_in_delta 0.5, @parent.reload.progress
    end

    test "moving, archiving and retyping files refreshes the affected parents" do
      other = node(nil)
      @file.update!(parent: other)
      assert_equal 0, @parent.reload.progress
      assert_equal 1, other.reload.progress
      @file.archive!
      assert_equal 0, other.reload.progress
      @file.unarchive!
      assert_equal 1, other.reload.progress
      @file.update!(data: { "kind" => "workflow_rule" })
      assert_equal 0, other.reload.progress
    end

    test "plan and tag averages use files only without work" do
      node(@parent, "attachment")
      label = Label.create!(creative: node(nil), owner: @user)
      Tag.create!(creative_id: @file.id, label: label)
      assert_equal 1, @parent.reload.progress_for_plan(Set[@file.id])
      assert_equal 1, @parent.progress_for_tags([ label.id ], @user)
      node(@parent)
      assert_nil @parent.reload.progress_for_plan(Set[@file.id])
      assert_nil @parent.progress_for_tags([ label.id ], @user)
    end

    test "filtered progress prefers matching work within each sibling group" do
      work = node(@parent)
      other = node(node(nil), "attachment", 0.5)
      scope = Creative.where(id: [ @file, work, other ])
      result = FilterPipeline.new(user: @user, params: {}, scope: scope).call
      assert_in_delta 0.25, result.overall_progress
      assert_equal 0, result.progress_map[@parent.id.to_s]
    end

    test "backfill repairs direct and linked placements and skips mixed parents" do
      holder = node(nil)
      shell = Creative.create!(user: @user, origin: @file, parent: holder)
      mixed = node(nil)
      node(mixed, "attachment")
      node(mixed, "project", 0.25)
      Creative.where(id: [ @root, @parent, holder ]).update_all(progress: 0)
      RecomputeAttachmentProgress.new.up
      assert_equal 1, @root.reload.progress
      assert_equal 1, holder.reload.progress
      assert_in_delta 0.25, mixed.reload.progress
      shell.archive_placement_subtree!
      assert_equal 0, holder.reload.progress
      assert_nothing_raised { RecomputeAttachmentProgress.new.down }
    end

    private

    def node(parent, kind = "", progress = 0.0)
      Creative.create!(user: @user, parent:, description: "Node", data: { "kind" => kind }, progress:)
    end
  end
end
