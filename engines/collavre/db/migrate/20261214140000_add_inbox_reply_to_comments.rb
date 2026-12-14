class AddInboxReplyToComments < ActiveRecord::Migration[8.1]
  def change
    add_reference :comments, :inbox_reply, foreign_key: { to_table: :comments, on_delete: :nullify }
  end
end
