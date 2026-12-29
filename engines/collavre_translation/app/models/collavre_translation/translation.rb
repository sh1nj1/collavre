module CollavreTranslation
  class Translation < Collavre::ApplicationRecord
    CLAIM_TIMEOUT = 5.minutes
    RETRY_COOLDOWN = 1.minute
    SUPPORTED_LOCALES = %w[en ko].freeze

    belongs_to :translatable, polymorphic: true
    validates :target_locale, inclusion: { in: SUPPORTED_LOCALES }
    validates :status, inclusion: { in: %w[pending processing translating completed skipped failed] }
    validates :source_digest, presence: true

    def stale_claim?
      status == "translating" && updated_at < CLAIM_TIMEOUT.ago
    end

    def retry_due?
      status == "failed" && updated_at <= RETRY_COOLDOWN.ago
    end

    def self.digest(content)
      Glossary.digest(content.to_s)
    end

    def self.digest_for(record)
      Glossary.digest(source(record).to_s, html: record.is_a?(Collavre::Creative))
    end

    # Identifies the source a page rendered. Unlike the cache key, it must not
    # change with the glossary, or open pages would reject the new translation.
    def self.source_identity(content)
      Digest::SHA256.hexdigest(content.to_s)
    end

    def self.source(record)
      record.is_a?(Collavre::Creative) ? record.effective_description : record.content
    end

    def self.for_creative(creative, locale)
      for_comment(creative.effective_origin, locale)
    end

    def self.for_comment(comment, locale)
      record = find_by(translatable: comment, target_locale: locale, source_digest: digest_for(comment))
      record&.stale_claim? ? request!(comment, locale) : record
    end

    def self.retryable_failures(record, source)
      failures = where(id: record.id, status: "failed")
      source.is_a?(Collavre::Creative) ? failures.where("updated_at <= ?", RETRY_COOLDOWN.ago) : failures
    end

    def self.request!(comment, locale)
      record = create_or_find_by!(translatable: comment, target_locale: locale,
        source_digest: digest_for(comment))
      # A compare-and-swap also recovers an enqueue failure without duplicate jobs.
      claimed = where(id: record.id, status: "pending").or(retryable_failures(record, comment)).or(where(id: record.id, status: "translating")
        .where("updated_at < ?", CLAIM_TIMEOUT.ago)).update_all(status: "processing", updated_at: Time.current)
      if claimed == 1
        begin
          TranslateJob.perform_later(record.id)
        rescue StandardError
          where(id: record.id, status: "processing").update_all(status: "pending", updated_at: Time.current)
          raise
        end
      end
      record.reload
    end
  end
end
