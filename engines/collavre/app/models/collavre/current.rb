# frozen_string_literal: true

module Collavre
  class Current < ActiveSupport::CurrentAttributes
    attribute :session
    attribute :mcp_request
    attribute :mcp_agent_workspace
    attribute :mcp_task_id
    attribute :user
    attribute :agent_lifecycle
    attribute :agent_turn
    attribute :authoritative_permissions
    attribute :draft_capture_turn
    attribute :draft_blob_keys
    attribute :change_set
    attribute :creative_history_context
    attribute :screening
    attribute :runtime_reads

    def user
      super || session&.user
    end
  end
end
