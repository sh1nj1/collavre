# Records who or what wrote a message that is stored under someone else's name.
class CreateCommentAuthorships < ActiveRecord::Migration[8.1]
  def change
    create_table :comment_authorships do |t|
      t.references :comment, null: false, index: { unique: true }, foreign_key: { on_delete: :cascade }
      t.string :source, null: false
      t.references :authored_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.references :source_task, foreign_key: { to_table: :tasks, on_delete: :nullify }
      t.timestamps
    end
  end
end
