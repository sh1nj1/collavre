class ExpandTranslationTerms < ActiveRecord::Migration[8.1]
  def up
    create_table :collavre_translation_term_labels do |t|
      t.references :term, null: false, index: false, foreign_key: { to_table: :collavre_translation_terms }
      t.string :locale, null: false
      t.string :word, null: false
      t.index [ :term_id, :locale ], unique: true
      t.index "locale, lower(word)", unique: true, name: "translation_labels_word"
    end

    %w[ko en].each do |locale|
      execute <<~SQL
        INSERT INTO collavre_translation_term_labels (term_id, locale, word)
        SELECT id, '#{locale}', #{locale} FROM collavre_translation_terms
      SQL
      remove_index :collavre_translation_terms, name: "translation_terms_#{locale}"
      remove_column :collavre_translation_terms, locale
    end
  end
end
