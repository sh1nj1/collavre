# frozen_string_literal: true

class AddApprovalRequestHistory < ActiveRecord::Migration[8.1]
  def change
    add_column :comments, :request_key, :string
    add_index :comments, :request_key, unique: true, where: "request_key IS NOT NULL"
    add_column :comment_versions, :external_version_id, :string
    add_column :comment_versions, :action_snapshot, :json
    add_index :workflow_executions, "(context ->> 'approval_key')",
      name: "index_workflow_executions_on_approval_key", where: "(context ->> 'approval_key') IS NOT NULL"
  end
end
