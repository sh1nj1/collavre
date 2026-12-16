class CreateInboxAttentions < ActiveRecord::Migration[8.1]
  def change
    create_table :inbox_attentions do |t|
      t.references :inbox_comment, null: false, index: { unique: true },
        foreign_key: { to_table: :comments, on_delete: :cascade }
      t.references :recipient, null: false, index: false, foreign_key: { to_table: :users, on_delete: :cascade }
      t.references :source_comment, foreign_key: { to_table: :comments, on_delete: :cascade }
      t.references :source_creative, index: false, foreign_key: { to_table: :creatives, on_delete: :cascade }
      t.references :source_topic, index: false, foreign_key: { to_table: :topics, on_delete: :nullify }
      t.references :actor, index: false, foreign_key: { to_table: :users, on_delete: :nullify }
      t.string :kind, null: false
      t.string :state, null: false, default: "pending"
      t.datetime :snoozed_until
      t.datetime :resolved_at
      t.string :resolved_via
      t.string :requested_permission
      t.timestamps
    end

    add_index :inbox_attentions, [ :recipient_id, :state, :created_at ],
      name: "index_inbox_attentions_on_recipient_state_created"
    add_index :inbox_attentions, [ :source_creative_id, :recipient_id, :state ],
      name: "index_inbox_attentions_on_source_creative_recipient_state"
  end
end
