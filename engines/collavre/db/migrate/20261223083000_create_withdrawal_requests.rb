class CreateWithdrawalRequests < ActiveRecord::Migration[8.1]
  def change
    create_table :withdrawal_requests do |t|
      t.references :user, null: false, index: { unique: true }, foreign_key: { on_delete: :cascade }
      t.datetime :held_at
      t.timestamps
    end
  end
end
