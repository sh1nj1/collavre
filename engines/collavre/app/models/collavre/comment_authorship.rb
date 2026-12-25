# frozen_string_literal: true

module Collavre
  # How a message came to be written when its displayed author (Comment#user)
  # did not write it, or when a feature posted it for them. Only the server sets
  # this; no request parameter reaches it.
  #
  # No record means the displayed author wrote the message, except for messages
  # older than this table, whose origin is unknown. Tell delegated and generated
  # messages apart by +source+: +authored_by+ is also nil when the writer of a
  # delegated message is unknown.
  class CommentAuthorship < ApplicationRecord
    self.table_name = "comment_authorships"

    KINDS = {
      "workflow_start" => "automatic",
      "loop_continue" => "automatic",
      "loop_retry" => "automatic",
      "loop_verification_failed" => "automatic",
      "loop_auto_resume" => "automatic",
      "loop_manual_resume" => "automatic",
      "loop_manual_restart" => "automatic",
      "pdd_start" => "automatic",
      "ai_merge" => "delegated",
      "mcp_user_token" => "delegated",
      "cron" => "scheduled"
    }.freeze
    SOURCES = KINDS.keys.freeze
    COPIED_ATTRIBUTES = %w[source authored_by_id source_task_id].freeze

    belongs_to :comment, class_name: "Collavre::Comment", inverse_of: :authorship
    belongs_to :authored_by, class_name: Collavre.configuration.user_class_name, optional: true
    belongs_to :source_task, class_name: "Collavre::Task", optional: true

    validates :source, inclusion: { in: SOURCES }

    # Builds a record from stored values (a snapshot or cron arguments), whose
    # user or task may have been deleted since.
    def self.from_stored(values)
      values = values.stringify_keys.slice(*COPIED_ATTRIBUTES)
      new(source: values["source"], authored_by: Collavre.user_class.find_by(id: values["authored_by_id"]),
          source_task: Task.find_by(id: values["source_task_id"]))
    end

    # A person's token used over MCP: an agent is writing in that person's name.
    def self.delegated_request?
      Current.mcp_request.present? && Current.user.present? && !Current.user.ai_user?
    end

    # The user or agent writing in the current request. nil when a person's MCP
    # token does not identify the agent using it.
    def self.current_writer_id
      delegated_request? ? Current.mcp_agent_workspace&.agent&.id : Current.user&.id
    end

    def kind
      KINDS[source]
    end

    def copied_values
      attributes.slice(*COPIED_ATTRIBUTES)
    end

    # An unsaved copy for a comment that replaces or duplicates this one's.
    def copy
      self.class.new(copied_values)
    end
  end
end
