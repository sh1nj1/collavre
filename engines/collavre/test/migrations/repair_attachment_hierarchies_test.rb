require "test_helper"
require_relative "../../db/migrate/20261221140000_repair_attachment_hierarchies"

module Collavre
  class RepairAttachmentHierarchiesTest < ActiveSupport::TestCase
    test "restores inherited access while retaining explicit denials and private attachments" do
      owner = users(:one)
      parent = Creative.create!(user: owner, description: "Guide")
      private_parent = Creative.create!(user: owner, description: "Private")
      CreativeShare.create!(creative: parent, user: nil, permission: :read)
      visible, denied, private_file = [ parent, parent, private_parent ].map do |target|
        blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("notes"), filename: "notes.txt")
        Creatives::AttachmentChild.create!(parent: target, blob: blob)
      end
      CreativeShare.create!(creative: denied, user: nil, permission: :no_access)
      Creative.hierarchy_class.where(descendant_id: [ visible.id, denied.id, private_file.id ]).delete_all
      assert_not visible.has_permission?(nil, :read)

      2.times { RepairAttachmentHierarchies.new.up }

      assert visible.has_permission?(nil, :read)
      assert_not denied.has_permission?(nil, :read)
      assert_not private_file.has_permission?(nil, :read)
      assert_equal [ private_parent.id ], private_file.reload.ancestor_ids
    end
  end
end
