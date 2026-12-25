# frozen_string_literal: true

module Collavre
  # Queues a search index refresh when an attribute its entries are built from
  # changes. The flag is taken as the row is written because a later save in the same
  # transaction clears the saved changes before the commit hook runs.
  module SearchIndexable
    extend ActiveSupport::Concern

    class_methods do
      def refreshes_search_index_on(*attributes, events: [ :create, :update ])
        flag = -> { @search_index_pending = true if attributes.any? { |name| saved_change_to_attribute?(name) } }
        events.each { |event| set_callback(event, :after, flag) }
        after_rollback { @search_index_pending = false }
        after_commit :enqueue_search_index, on: events, if: -> { @search_index_pending }
      end
    end

    private

    def enqueue_search_index
      @search_index_pending = false
      SearchIndexJob.perform_later(self.class.name.demodulize.underscore, id)
    end
  end
end
