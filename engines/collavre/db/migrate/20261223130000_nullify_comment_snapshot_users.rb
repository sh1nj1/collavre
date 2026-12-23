# Deleting a user failed when they had compressed or merged messages in someone
# else's creative.
class NullifyCommentSnapshotUsers < ActiveRecord::Migration[8.1]
  def up
    change_column_null :comment_snapshots, :user_id, true
    remove_foreign_key :comment_snapshots, :users
    add_foreign_key :comment_snapshots, :users, on_delete: :nullify
  end

  def down
    remove_foreign_key :comment_snapshots, :users
    add_foreign_key :comment_snapshots, :users
    execute "DELETE FROM comment_snapshots WHERE user_id IS NULL"
    change_column_null :comment_snapshots, :user_id, false
  end
end
