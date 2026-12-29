# frozen_string_literal: true

module Collavre
  module Comments
    # The inbox notices stay in System. Only their attention metadata determines
    # the order here, so a chat message id alone cannot identify a page boundary.
    class AttentionPage
      def initialize(creative:, user:, params:)
        @creative = creative
        @user = user
        @params = params
        @state = params[:state].presence_in(InboxAttention::STATES) || "pending"
        @kind = params[:kind].presence_in(InboxAttention::KINDS)
      end

      def render_options
        items = page.limit(ListResponse::LIMIT + 1).to_a
        more = items.size > ListResponse::LIMIT
        items.pop if more
        {
          partial: "collavre/inbox_attentions/list",
          locals: {
            notices: ordinary_notices(more), attentions: items, state: @state, filtered: @kind.present?,
            count: waiting_count, frame_id: frame_id,
            next_cursor: more ? cursor_for(items.last) : nil
          }
        }
      end

      private

      def ordinary_notices(more)
        return unless @params[:state] == "all" && !more && !@kind

        InboxNoticesPage.new(@creative, @user)
      end

      # The topic snapshot supplies the total and badge streams keep it current.
      def waiting_count
        InboxAttention.waiting_count_for(@user) unless @params[:topic_id].present? || @params[:cursor].present?
      end

      def page
        notices = @creative.comments.visible_to(@user)
        scope = InboxAttention.for_recipient(@user).of_kind(@kind).joins(:inbox_comment).merge(notices)
        scope = case @state
        when "done" then scope.done
        when "snoozed" then scope.snoozed
        else scope.waiting
        end
        scope = after_cursor(scope) if @params[:cursor].present?
        source = CommentAction.read_enabled? ? { source_comment: :comment_action } : :source_comment
        scope.order(column => direction, id: direction)
          .preload(:inbox_comment, source, :source_creative, actor: { avatar_attachment: :blob })
      end

      def column
        { "done" => :resolved_at, "snoozed" => :snoozed_until }.fetch(@state, :created_at)
      end

      def direction
        return :desc if @state == "done" || (@state == "pending" && @params[:sort] == "newest")

        :asc
      end

      def cursor_for(item)
        "#{item.public_send(column).iso8601(6)},#{item.id}"
      end

      def frame_id
        @params[:cursor].present? ? "attention-after-#{@params[:cursor].to_s.split(",").last.to_i}" : "inbox-attention-list"
      end

      def after_cursor(scope)
        timestamp, id = @params[:cursor].to_s.split(",", 2)
        table = InboxAttention.arel_table
        comparison = direction == :asc ? :gt : :lt
        time = Time.iso8601(timestamp)
        scope.where(table[column].public_send(comparison, time).or(
          table[column].eq(time).and(table[:id].public_send(comparison, Integer(id)))
        ))
      rescue ArgumentError, TypeError
        scope.none
      end
    end
  end
end
