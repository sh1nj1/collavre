# frozen_string_literal: true

module Collavre
  module InboxAttentionsHelper
    def visible_approval_ids(attentions, user)
      sources = attentions.select { |item| item.kind == "approval" }.filter_map(&:source_comment)
      readable = Creatives::PermissionFilter.new(user: user).readable_ids(sources.map(&:creative_id), min_permission: :feedback)
      Comment.visible_to(user).where(id: sources.map(&:id), creative_id: readable).pluck(:id).to_set
    end

    # Where the request was made: the source message, else the creative's chat.
    def attention_source_link(attention)
      if attention.source_comment
        link_to t("collavre.comments.inbox_view_original"),
          collavre.creatives_path(id: attention.source_comment.creative_id, comment_id: attention.source_comment_id)
      elsif attention.source_creative
        link_to t("collavre.comments.inbox_view_chat"),
          collavre.creative_path(attention.source_creative, open_comments: true, topic_id: attention.source_topic_id)
      end
    end

    # The decision buttons the viewer may use on the source approval, if any.
    def attention_decisions(attention, user)
      source = attention.source_comment
      return [] unless attention.kind == "approval" && source && source.approval_status(user) == :ok

      return %w[cancel deny approve] if source.approval_gate? || source.claude_channel_approval_request?

      source.claude_channel_permission? ? %w[deny approve] : %w[approve]
    end

    def attention_decision_path(attention, decision)
      source = attention.source_comment
      collavre.public_send("#{decision}_creative_comment_path", source.creative_id, source)
    end

    def attention_repliable?(attention)
      attention.kind != "approval" && attention.inbox_comment.quoted_comment_id.present?
    end

    # Snooze choices as [ label, time of day or date, url ].
    def attention_snooze_options(attention)
      InboxAttention::SnoozePreset.options(Time.zone.now).map do |key, time|
        format = key.in?(%w[hour evening]) ? "%H:%M" : "%m-%d %H:%M"
        [ t("collavre.inbox_attention.snooze.#{key}"), time.strftime(format),
          collavre.snooze_inbox_attention_path(attention, preset: key) ]
      end
    end

    def attention_outcome(attention)
      via = attention.resolved_via.presence_in(%w[approved denied replied granted cancelled signed_in]) || "manual"
      [ t("collavre.inbox_attention.outcome.#{via}"),
        (l(attention.resolved_at.in_time_zone, format: :chat_timestamp) if attention.resolved_at) ].compact.join(" · ")
    end
  end
end
