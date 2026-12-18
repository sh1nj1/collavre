class AddResendCountToComments < ActiveRecord::Migration[8.1]
  def change
    add_column :comments, :resend_count, :integer, null: false, default: 0
  end
end
