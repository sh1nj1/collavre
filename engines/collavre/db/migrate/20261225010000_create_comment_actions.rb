class CreateCommentActions < ActiveRecord::Migration[8.1]
  # Execution and recovery state of a comment's action, kept apart from the
  # message itself. The foreign keys act in the database because a release that
  # predates this table may still delete comments and users during a rollback.
  def change
    create_table :comment_actions do |t|
      t.references :comment, null: false, index: { unique: true },
        foreign_key: { to_table: :comments, on_delete: :cascade }
      t.text :payload
      t.datetime :executed_at
      t.references :executed_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.boolean :recovery_pending, null: false, default: false
      t.bigint :approval_task_id
      t.timestamps
    end

    add_index :comment_actions, :approval_task_id
    add_index :comment_actions, :recovery_pending, where: "recovery_pending",
      name: "index_comment_actions_on_pending_recovery"
  end
end
