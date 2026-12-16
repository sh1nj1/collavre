class CreateChangeRequests < ActiveRecord::Migration[8.1]
  def change
    create_table :change_requests do |t|
      t.references :creative, null: false, foreign_key: { on_delete: :cascade }
      t.references :author, foreign_key: { to_table: :users, on_delete: :nullify }
      t.references :merged_by, index: false, foreign_key: { to_table: :users, on_delete: :nullify }
      t.string :repository, null: false
      t.string :base_branch, null: false
      t.string :head_branch, null: false
      t.string :title, null: false
      t.text :body
      t.string :state, null: false, default: "open"
      t.text :diff
      t.json :commits, null: false, default: []
      t.string :merge_commit_sha
      t.datetime :merged_at
      t.datetime :closed_at
      t.timestamps
    end

    add_index :change_requests, [ :creative_id, :repository, :head_branch, :state ],
      name: "index_change_requests_on_creative_repo_head_state"
  end
end
