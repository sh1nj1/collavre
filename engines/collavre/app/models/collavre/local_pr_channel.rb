# frozen_string_literal: true

module Collavre
  # Topic chip for a pull request recorded in Collavre (Collavre::ChangeRequest).
  # There is no external event source: pr_create, pr_merge and pr_state_set
  # move the record, and the record moves its chips.
  class LocalPrChannel < ChangeRequestChannel
    self.table_name = "channels"

    def pr_url
      Collavre::Engine.routes.url_helpers.change_request_path(pr_number)
    end
  end
end
