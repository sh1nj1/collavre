# frozen_string_literal: true

module Collavre
  module PublicDocs
    # A rendered page and what its script needs: page addresses by id, where to
    # search, and how many blocks are still being translated.
    Document = Struct.new(:html, :title, :page_urls, :search_url, :translating, keyword_init: true)
  end
end
