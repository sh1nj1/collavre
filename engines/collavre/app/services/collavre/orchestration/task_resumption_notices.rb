# frozen_string_literal: true

module Collavre
  module Orchestration
    # Topic notices for task recovery and inbox handoffs when recovery fails.
    module TaskResumptionNotices
      NOTICE_SCOPE = "collavre.orchestration.suspension"

      private

      def post_escalation(task, cause)
        cause_key = "#{NOTICE_SCOPE}.escalation_causes.#{cause}"
        notice = post_notice(task, "escalated", cause: I18n.t(cause_key))
        return unless notice

        recipient = escalation_recipient(task, notice)
        return unless recipient

        locale = recipient.locale.presence_in(%w[en ko]) || "en"
        text = I18n.t("#{NOTICE_SCOPE}.escalated", locale: locale, agent: task.agent&.display_name,
          cause: I18n.t(cause_key, locale: locale))
        link = Collavre::Engine.routes.url_helpers.creative_path(notice.creative_id, open_comments: true, topic_id: notice.topic_id)
        inbox_notice = Workflow::InboxNotice.persist!(inbox: Creative.inbox_for(recipient), owner: recipient,
          key: "task_escalation:#{task.id}:recipient:#{recipient.id}", content: "[#{text}](#{link})")
        # Resend deletes both the trigger and the notice. Keep the handoff on
        # the topic so the replacement message resolves it and retains history.
        InboxAttention.track!(inbox_comment: inbox_notice, recipient: recipient, kind: "handoff",
          source_creative: notice.creative, source_topic: notice.topic, actor: task.agent)
      rescue StandardError => e
        Rails.logger.error("[TaskResumer] Could not deliver escalation for task #{task.id}: #{e.class}: #{e.message}")
      end

      def escalation_recipient(task, notice)
        trigger = notice.creative.comments.find_by(id: task.trigger_comment_id, topic_id: notice.topic_id)
        recipient = trigger&.user
        return if !recipient || recipient.ai_user?

        recipient if notice.creative.has_permission?(recipient, :feedback)
      end

      def post_suspended_notice(task)
        stop_control = { waiting_notice_scope: Comment::SuspensionNotice::SCOPE, waiting_notice_task_id: task.id }
        if task.suspend_reason == "quota" && task.resume_not_before
          post_notice(task, "suspended.quota_until", time: notice_time(task.resume_not_before), **stop_control)
        else
          post_notice(task, "suspended.#{task.suspend_reason}", **stop_control)
        end
      end

      # Server time with its zone named, since readers may be anywhere.
      def notice_time(time)
        time.in_time_zone.strftime("%Y-%m-%d %H:%M %Z")
      end

      # Authorless and non-dispatching: the notice must not wake any agent,
      # including the one it is about.
      def post_notice(task, key, waiting_notice_scope: nil, waiting_notice_task_id: nil, **params)
        creative = Creative.find_by(id: task.creative_id || task.trigger_event_payload&.dig("creative", "id"))
        return unless creative

        creative.effective_origin.comments.create!(
          content: I18n.t("#{NOTICE_SCOPE}.#{key}", agent: task.agent&.display_name, **params),
          topic_id: task.topic_id,
          private: false,
          skip_default_user: true,
          skip_dispatch: true,
          waiting_notice_scope: waiting_notice_scope,
          waiting_notice_task_id: waiting_notice_task_id
        )
      rescue StandardError => e
        Rails.logger.error("[TaskResumer] Could not post #{key} notice for task #{task.id}: #{e.class}: #{e.message}")
      end
    end
  end
end
