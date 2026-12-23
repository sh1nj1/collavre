require_relative "test_helper"
require_relative "../db/migrate/20261223020000_retry_undetected_comment_translations"

module CollavreTranslation
  class RetryUndetectedCommentTranslationsTest < ActiveSupport::TestCase
    test "forgets only comment translations skipped without a detected language" do
      creative = creatives(:tshirt)
      undetected = translation(comment(creative, "undetected"), status: "skipped")
      kept = [
        translation(comment(creative, "same language"), status: "skipped", source_lang: "ko"),
        translation(comment(creative, "completed"), status: "completed", source_lang: "en"),
        translation(comment(creative, "failed"), status: "failed"),
        translation(creative, status: "skipped")
      ]

      ActiveRecord::Migration.suppress_messages { RetryUndetectedCommentTranslations.new.migrate(:up) }

      refute Translation.exists?(undetected.id)
      kept.each { |record| assert Translation.exists?(record.id) }
      assert_nothing_raised do
        ActiveRecord::Migration.suppress_messages { RetryUndetectedCommentTranslations.new.migrate(:down) }
      end
    end

    private

    def comment(creative, content)
      creative.comments.create!(user: users(:one), content: content)
    end

    def translation(source, **attributes)
      Translation.create!(translatable: source, target_locale: "en",
        source_digest: Translation.digest(Translation.source(source)), **attributes)
    end
  end
end
