# Search text of every creative and comment, cut into chunks an embedding model
# can read. The foreign keys remove entries with their source even when a
# delete skips model callbacks.
class CreateSearchEntries < ActiveRecord::Migration[8.1]
  def change
    create_table :search_entries do |t|
      t.references :creative, index: false, foreign_key: { on_delete: :cascade }
      t.references :comment, index: false, foreign_key: { on_delete: :cascade }
      t.integer :chunk_index, null: false
      t.text :context, null: false, default: ""
      t.text :body, null: false, default: ""
      t.string :digest, null: false
      t.datetime :source_updated_at
      t.timestamps

      t.index [ :creative_id, :chunk_index ], unique: true
      t.index [ :comment_id, :chunk_index ], unique: true
      t.check_constraint "(creative_id IS NULL) <> (comment_id IS NULL)", name: "search_entries_one_source"
    end
  end
end
