# frozen_string_literal: true

module Collavre
  module Topics
    # The topic payload the client merges into its cached sidebar entry, built
    # outside a controller so TopicsController and the topic MCP tools cannot
    # describe the same topic two different ways.
    #
    # The client merges rather than replaces, so a key that is sometimes omitted
    # leaves stale state on screen. That is why #with_agent always carries
    # :primary_agent, explicitly nil when the pin was cleared.
    module Serializer
      # Loop states that no longer run in the topic: its sidebar marker goes back to "#".
      FINISHED_LOOP_STATES = %w[completed max_reached].freeze

      # parent_topic_id marks a sub-topic: the client folds it under that chip.
      IDENTITY_KEYS = %i[id name source_topic_id parent_topic_id].freeze

      module_function

      # +loop_run+ is the topic's live LoopRun (nil without one). Only callers that
      # looked it up pass it, so the payload carries :loop only when it is known.
      # +message_count+ is passed only by callers that counted a sub-topic's
      # messages (the sub-topic list shows it beside the quoted passage).
      def call(topic, unread_count: nil, loop_run: :unknown, message_count: nil)
        data = topic.slice(*IDENTITY_KEYS)
        data.merge!(sub_topic_json(topic, message_count)) if topic.sub_topic?
        agent = topic.effective_primary_agent
        data[:primary_agent] = agent ? agent_json(agent) : nil if topic.primary_agent
        data[:agent_locked] = topic.session_id.present?
        data[:read_only] = topic.read_only_feed?
        data[:display_name] = feed_name(topic) if data[:read_only]
        data[:archived_at] = topic.archived_at if topic.archived_at
        data[:unread_count] = unread_count unless unread_count.nil?
        data[:loop] = loop_json(loop_run) unless loop_run == :unknown
        data
      end

      # What the sub-topic list shows about a sub-topic: the message it hangs
      # off and the passage of it the discussion is about.
      def sub_topic_json(topic, message_count)
        data = { anchor_comment_id: topic.anchor_comment_id, anchor_quote: topic.anchor_quote }
        data[:message_count] = message_count unless message_count.nil?
        data
      end

      # How many messages each sub-topic among +topics+ holds, by topic id,
      # counted the way the badges on the anchored message count them. Topics
      # that are not sub-topics have no entry.
      def sub_topic_message_counts(topics)
        sub_topic_ids = topics.select(&:sub_topic?).map(&:id)
        return {} if sub_topic_ids.empty?

        sub_topic_ids.index_with(0).merge(Comment.public_only.where(topic_id: sub_topic_ids).group(:topic_id).count)
      end

      # The topic's loop as the sidebar shows it (the ⚡ marker), nil when no
      # loop is in progress there.
      def loop_json(run)
        return if run.nil? || run.archived_at || FINISHED_LOOP_STATES.include?(run.state)

        { state: run.state, source: run.source }
      end

      def with_agent(topic, agent)
        agent = topic.effective_primary_agent(agent)
        data = topic.slice(*IDENTITY_KEYS)
        data[:primary_agent] = agent ? agent_json(agent) : nil
        data[:agent_locked] = topic.session_id.present?
        data[:read_only] = topic.read_only_feed?
        data[:display_name] = feed_name(topic) if data[:read_only]
        data
      end

      # Matches ApplicationHelper#user_json's shape, but resolves the avatar
      # itself. user_json reaches main_app.url_for, which needs the request that
      # only the controller path has — the MCP tools broadcast this same event
      # from outside one, and calling it there raises NameError. An attached
      # avatar therefore resolves to a path, the way CreativesChannel already
      # does for its out-of-request broadcasts; the client is same-origin, so a
      # path merges into the sidebar the same as an absolute URL did.
      AVATAR_SIZE = 20

      def agent_json(agent)
        {
          id: agent.id,
          name: agent.display_name,
          avatar_url: avatar_url_for(agent),
          default_avatar: !agent.avatar.attached? && agent.avatar_url.blank?,
          initial: agent.display_name&.at(0)&.upcase || "?"
        }
      end

      def avatar_url_for(agent)
        if agent.avatar.attached?
          variant = agent.avatar.variant(resize_to_fill: [ AVATAR_SIZE, AVATAR_SIZE ])
          ::Rails.application.routes.url_helpers.rails_representation_path(variant, only_path: true)
        elsif agent.avatar_url.present?
          agent.avatar_url
        else
          ::ApplicationController.helpers.asset_path("default_avatar.svg")
        end
      end

      def feed_name(topic)
        I18n.t(topic.attention? ? "collavre.inbox_attention.title" : "collavre.topics.history_name")
      end

      def tool_name(topic)
        return Creative::HISTORY_TOPIC_NAME if topic.history?

        topic.attention? ? feed_name(topic) : topic.name
      end

      # The compact shape the MCP tools return. Deliberately not the broadcast
      # payload: an agent wants names and counts it can reason about, not the
      # avatar URLs and merge-semantics keys the sidebar needs.
      def for_tool(topic, message_count: nil, message_chars: nil, last_message_at: nil)
        {
          id: topic.id,
          name: tool_name(topic),
          creative_id: topic.creative_id,
          archived: topic.archived?,
          main: topic.name == Creative::MAIN_TOPIC_NAME,
          read_only: topic.read_only_feed?,
          system: topic.creative.inbox? && topic.name == Creative::SYSTEM_TOPIC_NAME,
          source_topic_id: topic.source_topic_id,
          parent_topic_id: topic.parent_topic_id,
          anchor_comment_id: topic.anchor_comment_id,
          primary_agent: primary_agent_for_tool(topic),
          # A session topic's pin is session identity, not a routing choice, and
          # topic_update refuses to rewrite it. Say so here so an agent does not
          # plan a reassignment that is going to be rejected.
          agent_locked: topic.session_id.present?,
          message_count: message_count,
          message_chars: message_chars,
          last_message_at: last_message_at&.iso8601
        }.compact
      end

      def primary_agent_for_tool(topic)
        agent = topic.effective_primary_agent
        return nil unless agent

        { id: agent.id, name: agent.display_name }
      end
    end
  end
end
