# frozen_string_literal: true

module Collavre
  # Indexes sources whose entries are missing or stale, newest first, one batch
  # per job. This is the first-time backfill, the repair for writes that skip
  # callbacks, and the pass that refreshes entries whose context changed.
  class SearchIndexSweepJob < ApplicationJob
    queue_as :default

    BATCH_SIZE = 200
    PAUSE = 1.second

    # `before_id` keeps a pass moving down the ids, so a source that fails is
    # not retried until the next. Comments follow creatives because indexing a
    # creative for the first time marks its comments stale.
    def perform(kind = "creative", before_id = nil)
      ids = Search::StaleSources.ids(kind, before_id: before_id, limit: BATCH_SIZE)
      ids.each { |id| index(kind, id) }
      if ids.size == BATCH_SIZE
        self.class.set(wait: PAUSE).perform_later(kind, ids.last)
      elsif kind == "creative"
        self.class.perform_later("comment")
      else
        Search::IndexReadiness.mark
      end
    end

    private

    def index(kind, id)
      Search::SourceIndexer.public_send(kind, id)
    rescue StandardError => e
      Rails.logger.error("[SearchIndexSweepJob] #{kind} #{id} failed: #{e.class}: #{e.message}")
    end
  end
end
