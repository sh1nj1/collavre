class AddAdminLockedAtToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :admin_locked_at, :datetime
  end
end
