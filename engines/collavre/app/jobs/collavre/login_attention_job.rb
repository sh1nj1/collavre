# frozen_string_literal: true

module Collavre
  class LoginAttentionJob < ApplicationJob
    def perform(task_id)
      task = Task.find_by(id: task_id)
      return unless task

      # Serialize delivery with authorization and abandonment, including delayed jobs.
      task.with_lock do
        data = task.trigger_event_payload["engine_login"]
        next if !data || data["authorized"] || data["resumed"] || data["replay_abandoned"]

        comment = task.reply_comment
        next if !comment || comment.private?

        workspace = AgentWorkspace.find_by(id: data["workspace_id"])
        next unless workspace

        recipient = workspace.agent_gateway.shared? ? task.agent&.creator : workspace.user
        next unless recipient && CliProxy::InlineLogin.new(comment, recipient).manageable?

        deliver(comment, recipient, data.fetch("engine"))
      end
    end

    private

    def deliver(comment, recipient, engine)
      locale = recipient.locale.presence_in(%w[en ko]) || "en"
      text = I18n.t("collavre.inline_agent_login.required", locale: locale, engine: engine)
      link = Collavre::Engine.routes.url_helpers.creative_path(comment.creative_id, comment_id: comment.id)
      notice = Workflow::InboxNotice.persist!(inbox: Creative.inbox_for(recipient), owner: recipient,
        key: "engine_login:#{comment.id}:recipient:#{recipient.id}", content: "[#{text}](#{link})")
      InboxAttention.track!(inbox_comment: notice, recipient: recipient, kind: "login", source_comment: comment)
    end
  end
end
