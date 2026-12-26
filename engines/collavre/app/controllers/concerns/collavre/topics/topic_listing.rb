module Collavre
  module Topics
    module TopicListing
      def index
        return render_topic_errors(creative_permission_denied_message, status: :forbidden) unless @creative.has_permission?(Current.user, :feedback)
        return render_counts if params.key?(:count_ids)

        is_owner = @creative.user == Current.user
        can_manage = @creative.has_permission?(Current.user, :admin) || is_owner
        # Mirrors require_creative_write! — the gate on #create and
        # #set_primary_agent. Reported as two capabilities because the client gates
        # two separate controls on it, and only #update/#destroy/#move/#reorder
        # need :admin.
        can_write = can_manage || @creative.has_permission?(Current.user, :write)

        unread_counts_by_topic = badge_index.unread_counts_by_topic(@creative) unless defer_counts?

        return render_archive(can_write, unread_counts_by_topic) if params[:archive] == "only"

        render_snapshot(can_manage, can_write, unread_counts_by_topic)
      end

      private

      def badge_index
        Creatives::CommentBadgeIndex.new(user: Current.user)
      end

      def defer_counts?
        @creative.inbox? && params[:counts] == "defer"
      end

      def render_counts
        ids = params[:count_ids].to_s.split(",")
        return head :bad_request if ids.size > 100

        topics = @creative.topics.where(id: ids).select(:id, :parent_topic_id)
        counts = badge_index.unread_counts_by_topic(@creative, topic_ids: topics.map(&:id))
        messages = Topics::Serializer.sub_topic_message_counts(topics)
        rows = topics.map do |topic|
          { id: topic.id, unread_count: counts.fetch(topic.id, 0), message_count: messages[topic.id] }.compact
        end
        render json: { topics: rows }
      end

      def render_archive(can_write, counts)
        main_id = @creative.main_topic(fallback_user: Current.user).id
        @cron_badge_decorator = Topics::CronBadgeDecorator.new(@creative, main_id, can_write, view_context)
        render json: archived_payload(counts)
      end

      def render_snapshot(can_manage, can_write, unread_counts_by_topic)
        snapshot = Topics::ActiveTopicSnapshot.new(creative: @creative, user: Current.user)
        main_topic_id = snapshot.main_topic.id
        @cron_badge_decorator = Topics::CronBadgeDecorator.new(@creative, main_topic_id, can_write, view_context)

        render json: {
          counts_deferred: defer_counts?,
          topics: listed_topics_json(snapshot.topics, unread_counts_by_topic),
          **archived_payload(unread_counts_by_topic),
          can_manage: can_manage,
          can_create_topic: can_write,
          can_set_primary_agent: can_write,
          **Topics::LastTopicPreferencePayload.new(creative: @creative, user: Current.user).call,
          is_inbox: @creative.inbox?,
          **snapshot.attention_payload,
          system_topic_id: snapshot.system_topic&.id,
          main_topic_id: main_topic_id,
          effective_creative_id: @creative.id
        }
      end

      def archived_payload(unread_counts)
        archived = @creative.topics.archived.order(:created_at)
        # Keep membership available for selection and notification routing.
        if params[:archive] == "ids" && @creative.inbox?
          return { archived_topic_ids: archived.pluck(:id) }
        end

        { archived_topics: listed_topics_json(archived.includes(primary_agent: { avatar_attachment: :blob }), unread_counts) }
      end

      # The sidebar entries, each with its unread count and its loop (⚡ marker).
      def listed_topics_json(topics, unread_counts)
        loop_runs = LoopRun.live.where(topic_id: topics.map(&:id)).index_by(&:topic_id)
        message_counts = unread_counts ? Topics::Serializer.sub_topic_message_counts(topics) : {}
        topics.map { |t| topic_json(t, unread_count: unread_counts&.fetch(t.id, 0), loop_run: loop_runs[t.id], message_count: message_counts[t.id]) }
      end

      # Delegated to Topics::Serializer so the topic MCP tools, which broadcast the
      # same events from outside a request, cannot describe a topic differently
      # from this controller.
      def topic_json(topic, **listed)
        data = Topics::Serializer.call(topic, **listed)
        @cron_badge_decorator ? @cron_badge_decorator.call(data, topic) : data
      end
    end
  end
end
