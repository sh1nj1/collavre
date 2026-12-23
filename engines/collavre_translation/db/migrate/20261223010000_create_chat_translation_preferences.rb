class CreateChatTranslationPreferences < ActiveRecord::Migration[8.1]
  def change
    create_table :collavre_translation_chat_preferences do |t|
      t.references :user, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :creative, null: false, foreign_key: { on_delete: :cascade }
      t.boolean :enabled, null: false
      t.index [ :user_id, :creative_id ], unique: true
    end
  end
end
