# Comments whose language could not be detected were cached as skipped, which
# readers never request again. Forget them so the next view detects them anew.
class RetryUndetectedCommentTranslations < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL.squish
      DELETE FROM collavre_translation_translations
      WHERE translatable_type = 'Collavre::Comment' AND status = 'skipped' AND source_lang IS NULL
    SQL
  end

  def down
    # Skipped rows are a cache and are recreated on demand.
  end
end
