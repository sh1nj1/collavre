# frozen_string_literal: true

module Collavre
  module Workflow
    # A rule describes a logical request. Only the immutable execution snapshot
    # binds a later task to the generation it was admitted for.
    class ApprovalRequest
      def self.valid?(config)
        return false unless config.is_a?(Hash) && (config.keys - %w[request_id version_id action reason reissue approver_user_id]).empty?
        return false unless %w[request_id version_id].all? { |key| config[key].is_a?(String) && config[key].present? }
        return false unless [ true, false ].include?(config.fetch("reissue", false))
        return false if config.key?("approver_user_id") && !config["approver_user_id"].to_s.match?(/\A[1-9]\d*\z/)

        config["action"] == "request" ||
          (config["action"] == "invalidate" && config["reason"].is_a?(String) && config["reason"].present?)
      end

      def self.key_for(topic_id, author_id, agent_id, approver_id, identifier)
        Digest::SHA256.hexdigest([ topic_id, author_id, agent_id, approver_id, identifier ].to_json)
      end

      def self.generations(key)
        Execution.where("workflow_executions.context ->> 'approval_key' = ?", key)
      end

      def self.latest(key)
        generations(key).order(id: :desc).first
      end

      def self.current?(execution)
        key = execution.context["approval_key"]
        !key || latest(key)&.id == execution.id
      end

      # The approver a task's rule was admitted for, or nil for unkeyed work.
      def self.recipient_id(task)
        task.workflow_execution&.context&.fetch("approval_recipient", nil) if task.workflow_execution_id
      end

      def initialize(row, topic, author_id, agent)
        @row, @topic, @agent = row, topic, agent
        @config = row.rule_snapshot.fetch("request")
        recipient = row.rule_snapshot.dig("handler", "arguments", "approver_user_id")
        @approver = recipient ? render(recipient) : @config.fetch("approver_user_id", author_id)
        @version = render(@config["version_id"])
        identifier = render(@config["request_id"])
        return if identifier.blank? || @version.blank? || !@approver.to_s.match?(/\A[1-9]\d*\z/)

        @key = self.class.key_for(topic.id, author_id, agent.id, @approver.to_i, identifier)
      end

      # Called under the topic lock in the admission transaction.
      def admit
        return "invalid_request" unless @key && Safety.new(@row).permitted?(@agent)
        return "invalid_request" unless occurred_at(@row)
        previous = self.class.latest(@key)
        gate = lock_gate
        return "ignored" if obsolete?(previous, gate)

        @row.context = @row.context.merge("approval_key" => @key, "approval_version" => @version,
          "approval_recipient" => @approver.to_i)
        gate&.invalidate_approval!(invalidate? ? @config["reason"] : "superseded")
        "invalidated" if invalidate?
      end

      private

      # Decisions lock the task before its gate comment, so take them in the same
      # order. A gate and its paused task commit together under the topic lock
      # held here, so the unlocked read cannot miss a task that starts waiting.
      def lock_gate
        gates = @topic.comments.where(request_key: @key)
        gates.first&.pending_gate_task&.lock!
        gates.lock.first
      end

      def invalidate? = @config["action"] == "invalidate"

      def occurred_at(row)
        Time.iso8601(row.context.dig("event", "occurred_at").to_s)
      rescue ArgumentError
        nil
      end

      def obsolete?(previous, gate)
        return true if previous && occurred_at(@row) < occurred_at(previous)
        return false if !invalidate? && (@config["reissue"] || stranded_version?(gate))
        return previous_request?(previous, gate) if previous

        # Chat can have delivered this version before the first workflow event.
        !invalidate? && gate && gate.comment_versions.exists?(external_version_id: @version)
      end

      def stranded_version?(gate)
        gate && gate.selected_version.external_version_id == @version && gate.stranded_approval?
      end

      def previous_request?(previous, gate)
        same = previous.context["approval_version"] == @version
        return true if same && previous.rule_snapshot.dig("request", "action") == @config["action"]
        return false if invalidate? && same

        return true if gate && gate.comment_versions.exists?(external_version_id: @version)

        !same && self.class.generations(@key).where("context ->> 'approval_version' = ?", @version).exists?
      end

      def render(template)
        return if template.nil?

        parsed = Liquid::Template.parse(template.to_s, error_mode: :strict)
        parsed.resource_limits.render_length_limit = 1024
        parsed.resource_limits.render_score_limit = 10_000
        parsed.resource_limits.assign_score_limit = 65_536
        parsed.render!(@row.context.deep_dup, strict_variables: true).strip.presence
      rescue Liquid::Error
        nil
      end
    end
  end
end
