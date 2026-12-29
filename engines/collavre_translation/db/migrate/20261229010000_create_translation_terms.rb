class CreateTranslationTerms < ActiveRecord::Migration[8.1]
  def change
    create_table :collavre_translation_terms do |t|
      t.string :ko, null: false
      t.string :en, null: false
      t.timestamps
      t.index "lower(ko)", unique: true, name: "translation_terms_ko"
      t.index "lower(en)", unique: true, name: "translation_terms_en"
    end

    reversible do |dir|
      dir.up do
        execute <<~SQL
          INSERT INTO collavre_translation_terms (ko, en, created_at, updated_at)
          VALUES ('콜라브', 'Collavre', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
        SQL
      end
    end
  end
end
