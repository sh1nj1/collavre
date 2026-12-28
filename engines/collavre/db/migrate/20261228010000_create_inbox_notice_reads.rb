# frozen_string_literal: true

class CreateInboxNoticeReads < ActiveRecord::Migration[8.1]
  def change
    create_table :inbox_notice_reads do |t|
      t.references :user, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :comment, null: false, foreign_key: { on_delete: :cascade }
      t.index %i[user_id comment_id], unique: true
    end
  end
end
