# frozen_string_literal: true

module Collavre
  # Latest-first browsing can leave unread gaps above the topic watermark.
  class InboxNoticeRead < ApplicationRecord
    self.table_name = "inbox_notice_reads"
  end
end
