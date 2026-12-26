# frozen_string_literal: true

module Collavre
require "sorbet-runtime"
require "rails_mcp_engine"
module Tools
  # Posts one public message into an existing topic and starts the topic's
  # normal orchestration route.
  class TopicMessageCreateService
    extend T::Sig
    extend ToolMeta

    tool_name "topic_message_create"
    tool_description <<~DESC.strip
      Post a public message to an existing Collavre topic.

      Use this after topic_create to give the topic's primary agent its initial
      instruction. A primary-agent pin is exclusive, so an ambient message here
      starts that agent and no other agent. Messages posted to different topics
      can run concurrently; messages posted to the same topic queue behind the
      topic's current work.

      The caller remains the message author. Human-authored messages use normal
      comment dispatch, while agent-authored messages are dispatched as A2A work
      so an agent can fan work out without impersonating a human. The content is
      stored as written and may use Markdown. An agent cannot post to the topic
      it is currently handling; continue that work in the current turn instead.

      Returns comment_id as a tracking key. Task creation is asynchronous;
      use task_status(comment_id:) to check execution and read reply summaries.
      A done task means a turn ended, not that the requested outcome was verified.

      To delegate work and continue when it is answered, set await_response:
      end your turn after posting, and Collavre starts a new turn for you in
      your current topic with the other agent's final answer. No polling is
      needed. One turn can await one response. A turn that fails or is
      cancelled sends no answer; check it with task_status. Outside a native
      agent turn, also pass task_id from the prompt.

      To put a request in front of a person, quote the message it is about with
      quoted_comment_id, set review_type ("question" to ask, "review" to request
      a review) and @mention that person. Such a request appears in the person's
      Needs attention list until they answer; it starts no agent work, so an
      agent may post it to its own current topic. A message without these
      parameters is an ordinary message and an ordinary notification.

      Requires feedback permission or better on the topic's creative. Archived
      creatives, archived topics, History topics, and an inbox's reserved System
      topic do not accept messages through this tool.
    DESC

    tool_param :topic_id, description: "The topic to post the message to."
    tool_param :content, description: "The public message body or initial instruction. Markdown is supported."
    tool_param :quoted_comment_id, required: false,
      description: "A message in the same creative that this message is about. Required with review_type."
    tool_param :review_type, required: false,
      description: "question or review: asks the mentioned person to answer. Requires quoted_comment_id."
    tool_param :await_response, required: false,
      description: "true: resume you in your current topic with the answer to this message. End your turn after posting."
    tool_param :task_id, required: false,
      description: "Your current task ID supplied by Collavre in the prompt. Only used with await_response."

    sig do
      params(topic_id: Integer, content: String, quoted_comment_id: T.nilable(Integer),
        review_type: T.nilable(String), await_response: T.nilable(T::Boolean), task_id: T.nilable(Integer)).returns(T::Hash[Symbol, T.untyped])
    end
    def call(topic_id:, content:, quoted_comment_id: nil, review_type: nil, await_response: nil, task_id: nil)
      user = Current.user || raise(I18n.t("collavre.tools.topic_message_create.errors.current_user_required"))
      topic = Topic.find(topic_id)
      TopicAuthorizer.authorize_feedback!(topic, user: user)
      principal = workspace_user(user)
      @request = TopicMessageRequest.new(topic, quoted_comment_id, review_type)
      @await = ResponseAwaitRequest.build(await_response, task_id, topic: topic, person_request: @request.present?)
      envelope = agent_envelope if user.ai_user?

      judgments = {}
      comment = create_comment(topic, content, user, principal) do |saved|
        prepare_selection(saved, principal, envelope, judgments)
      end
      if user.ai_user? && !@request.present?
        selection = prepare_selection(comment, principal, envelope, judgments)
        reject_selected_self_route!(selection.agents, user, principal)
        # The queue is a separate database: a worker could otherwise run the job
        # before a caller's transaction (new_task) makes the topic visible.
        ActiveRecord.after_all_transactions_commit do
          dispatch_agent_message(comment, user, principal, selection, envelope)
        end
      end

      serialize(comment).merge(@await&.result.to_h)
    end

    private

    def create_comment(topic, content, user, principal)
      Comment.transaction do
        topic.lock!
        TopicAuthorizer.authorize_feedback!(topic, user: user)
        reject_closed_topic!(topic)
        reject_unrunnable_self_dispatch!(topic, user, principal)

        comment = topic.comments.build(
          creative: topic.creative,
          content: content,
          user: user,
          private: false,
          skip_dispatch: user.ai_user?,
          authorship: delegated_authorship
        )
        prepare_comment!(comment)
        comment.save!
        @await&.register!(comment)
        verify_responders!(comment, user, principal) { yield(comment).agents } unless @request.present?

        comment
      end
    end

    # An agent holding a person's token posts under that person's name.
    def delegated_authorship
      return unless CommentAuthorship.delegated_request?

      CommentAuthorship.new(source: "mcp_user_token", authored_by_id: CommentAuthorship.current_writer_id,
        source_task: @await&.task || named_task)
    end

    # The task the caller names in the X-Collavre-Task header, if it may act for it.
    def named_task
      task = Task.find_by(id: Current.mcp_task_id) if Current.mcp_task_id
      task if task&.agent && TaskCaller.authorized?(task, Current.user)
    end

    # Only a principal-less self-route or an awaited message nobody would
    # answer needs to roll back the comment.
    def verify_responders!(comment, user, principal)
      if user.ai_user?
        return unless principal.nil? || @await

        agents = yield
        reject_selected_self_route!(agents, user, principal)
        @await&.reject_unanswerable!(agents)
      elsif @await
        # Posted with the creator's token: Comment dispatches it after commit,
        # as a person's message, so ask with that payload.
        @await.reject_unanswerable!(Orchestration::AgentOrchestrator.prepare_selection("comment_created", comment.dispatch_payload).agents)
      end
    end

    def prepare_comment!(comment)
      @request.apply(comment)
    end

    def reject_closed_topic!(topic)
      if topic.creative.archived?
        raise ArgumentError, I18n.t("collavre.tools.topic_message_create.errors.archived_creative")
      end
      if topic.archived?
        raise ArgumentError, I18n.t("collavre.tools.topic_message_create.errors.archived_topic")
      end
      if topic.read_only_feed?
        raise ArgumentError, topic.attention? ? topic.read_only_message : I18n.t("collavre.tools.topic_message_create.errors.history_topic")
      end
      return unless topic.creative.inbox? && topic.name == Creative::SYSTEM_TOPIC_NAME

      raise ArgumentError, I18n.t("collavre.tools.topic_message_create.errors.system_topic")
    end

    def reject_unrunnable_self_dispatch!(topic, user, principal)
      return unless user.ai_user?
      # A request to a person starts no agent work, so it cannot loop back.
      return if @request.present?

      same_topic = Current.agent_turn&.dig(:task)&.topic_id == topic.id
      return unless same_topic || (principal.nil? && topic.primary_agent_id == user.id)

      raise ArgumentError, I18n.t("collavre.tools.topic_message_create.errors.current_topic")
    end

    def prepare_selection(comment, principal, envelope, judgments)
      Orchestration::AgentOrchestrator.prepare_selection(
        "comment_created", dispatch_payload(comment, principal, envelope),
        candidate_overrides: candidate_overrides(comment.user, principal), routing_judgments: judgments
      )
    end

    def dispatch_agent_message(comment, user, principal, selection, envelope)
      selected_agents = selection.agents
      context_for = lambda do |agent|
        next {} unless agent.id == user.id && principal

        { "sender" => SystemEvents::ContextBuilder.sender_context_for(principal) }
      end
      payload = dispatch_payload(comment, principal, envelope)
      # Keep workflow selection aligned with Comment#dispatch_payload. Only
      # loop tracking needs to count non-searchable agents as AI authors.
      payload[:comment][:from_ai] = user.ai_user?
      if selected_agents.any? { |agent| agent.id == user.id }
        payload[Orchestration::DeferredTriggerScope::SELF_AUTHORED_COMMENT_ID_KEY] = comment.id
      end
      SystemEvents::Dispatcher.dispatch(
        "comment_created", payload, source: "a2a",
        selection: selection, context_for: context_for,
        scheduling_hooks: scheduling_hooks(user, comment),
        require_enqueue_ack: comment.keep_loop_options.present?
      )
    end

    def scheduling_hooks(user, comment)
      Orchestration::SchedulingHooks.new(
        interaction_callback: ->(agent) { interaction_for(agent, user, comment.creative_id) },
        scheduled_callback: ->(agents) { record_interactions(agents, user, comment.creative_id) }
      )
    end

    def candidate_overrides(user, principal)
      return {} unless principal

      { user.id => { "sender" => SystemEvents::ContextBuilder.sender_context_for(principal) } }
    end

    def dispatch_payload(comment, principal, envelope)
      comment.dispatch_payload.merge(workspace_user_id: principal&.id).tap do |payload|
        payload[SystemEvents::Envelope::KEY] = envelope.to_h
        payload[:usage_requester_attribution] = LlmUsage::Attribution.current_requesters
      end
    end

    def reject_selected_self_route!(selected_agents, user, principal)
      return if selected_agents.nil?

      self_selected = selected_agents.any? { |agent| agent.id == user.id }
      return unless self_selected && principal.nil?

      raise ArgumentError, I18n.t("collavre.tools.topic_message_create.errors.self_route")
    end

    def agent_envelope
      task = @await&.task || Current.agent_turn&.dig(:task)
      parent = SystemEvents::Envelope.in(task&.trigger_event_payload)
      SystemEvents::Envelope.child("comment_created", parent: parent, source: "a2a")
    end

    def record_interactions(selected_agents, user, creative_id)
      context = { "creative" => { "id" => creative_id } }
      selected_agents.each do |agent|
        interaction = interaction_for(agent, user, creative_id)
        next unless interaction

        Orchestration::LoopBreaker.new(context).record_interaction(
          interaction[:from_agent_id], interaction[:to_agent_id], creative_id
        )
      end
    end

    def interaction_for(agent, user, creative_id)
      return if agent.id == user.id

      { from_agent_id: user.id, to_agent_id: agent.id, creative_id: creative_id }
    end

    def workspace_user(user)
      return Current.agent_turn[:user] if Current.agent_turn

      creator = user.creator
      creator if creator && !creator.ai_user?
    end

    def serialize(comment)
      {
        id: comment.id,
        comment_id: comment.id,
        topic_id: comment.topic_id,
        creative_id: comment.creative_id,
        content: comment.content,
        author: { id: comment.user_id, name: comment.user.display_name },
        created_at: comment.created_at.iso8601
      }
    end
  end
end
end
