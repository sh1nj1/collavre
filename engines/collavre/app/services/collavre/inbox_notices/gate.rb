# frozen_string_literal: true

module Collavre
  module InboxNotices
    # Decides whether a new message is announced to everyone who can write in
    # its creative. Mentions and approval requests are announced separately and
    # never pass through here. See docs/inbox_notices.md.
    class Gate
      ACTIVITY = "inbox_notice_decision"
      # Below 0.5 on purpose: a needless notice costs less than a missed request.
      THRESHOLD = 0.3

      def initialize(comment, content)
        @comment = comment
        @content = content.to_s
      end

      # Yields when the message is to be announced.
      def deliver
        return if Channel.bot?(@comment.user)

        mode = exempt? ? "disabled" : SystemSetting.inbox_notice_judge
        yield if mode != "enabled" || needs_person?(mode)
        # In a trial the notice must not wait for the judge.
        needs_person?(mode) if mode == "trial"
      end

      private

      def exempt?
        !@comment.user.ai_user? || @comment.question_card.present? || @comment.action.present? ||
          @content.include?(ProviderFailure::BANNER) || PersonRequest.started?(@comment.task)
      end

      # A judge that fails announces the message. The decision is kept, so a
      # retried job cannot reach a different one.
      def needs_person?(mode)
        recorded = recorded_decision
        return recorded["notify"] if recorded

        probability = DecisionJudge.new(@comment, @content).probability
        record(mode, "notify" => probability >= THRESHOLD, "probability" => probability)
      rescue DecisionJudge::MissingCredentialsError
        true
      rescue StandardError => e
        record(mode, "notify" => true, "error" => e.class.name)
      end

      def recorded_decision
        @comment.activity_logs.where(activity: ACTIVITY).order(id: :desc).map(&:log)
                .find { |log| log["revision"] == @comment.notification_revision }
      end

      def record(mode, decision)
        ActivityLog.create!(activity: ACTIVITY, comment: @comment, creative: @comment.creative,
                            log: decision.merge("mode" => mode, "threshold" => THRESHOLD, "revision" => @comment.notification_revision))
        decision["notify"]
      rescue StandardError => e
        Rails.logger.error("[InboxNotices] failed to record a decision for comment #{@comment.id}: #{e.class}")
        decision["notify"]
      end
    end
  end
end
