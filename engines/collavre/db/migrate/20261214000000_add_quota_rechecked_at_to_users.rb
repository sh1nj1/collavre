# frozen_string_literal: true

class AddQuotaRecheckedAtToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :quota_rechecked_at, :datetime
  end
end
