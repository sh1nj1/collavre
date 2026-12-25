# frozen_string_literal: true

module Collavre
  # One searchable chunk of a creative or a comment. See docs/features/search-index.md.
  #
  # Entries hold no permissions: a reader must join the live source row and
  # check access there. `context` can name ancestors the reader may not see, so
  # it is input for embeddings only — never match it by keyword or display it.
  class SearchEntry < ApplicationRecord
    self.table_name = "search_entries"

    belongs_to :creative, class_name: "Collavre::Creative", optional: true
    belongs_to :comment, class_name: "Collavre::Comment", optional: true
  end
end
