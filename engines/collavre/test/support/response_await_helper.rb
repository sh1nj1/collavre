# frozen_string_literal: true

# A parent agent turn in one topic that delegates to a child agent in another.
module ResponseAwaitHelper
  def setup_response_await
    @previous_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @owner = users(:one)
    @creative = Collavre::Creative.create!(description: "Await host", user: @owner)
    @home = @creative.topics.create!(name: "Home", user: @owner)
    @parent_agent = await_agent("Parent")
    @child_agent = await_agent("Child")
    @work = @creative.topics.create!(name: "Work", user: @owner, primary_agent: @child_agent)
    @request = @home.comments.create!(creative: @creative, user: @owner, content: "Plan the release", skip_dispatch: true)
    @parent = await_task(@parent_agent, @home, @request, status: "running")
    Collavre::Current.user = @parent_agent
    Collavre::Current.agent_turn = { user: @owner, task: @parent }
  end

  def teardown_response_await
    Collavre::Current.reset
    ActiveJob::Base.queue_adapter = @previous_adapter
  end

  def await_agent(name)
    Collavre::User.create!(name: name, email: "#{name.downcase}-#{SecureRandom.hex(4)}@test.test", password: "password123",
      llm_vendor: "google", llm_model: "gemini-1.5-flash", endpoint_health_status: :online,
      endpoint_health_checked_at: Time.current, searchable: true, creator: @owner,
      tools: %w[topic_message_create]).tap do |agent|
      Collavre::CreativeShare.create!(creative: @creative, user: agent, permission: :write, shared_by: @owner)
    end
  end

  def await_task(agent, topic, comment, status: "running", payload: {})
    event = Collavre::SystemEvents::Envelope.root("comment_created", source: "a2a")
    Collavre::Task.create!(name: "Turn", agent: agent, creative: @creative, topic_id: topic.id, status: status,
      trigger_event_name: "comment_created",
      trigger_event_payload: Collavre::Orchestration::ExecutionFence.stamp(
        comment.dispatch_payload.deep_stringify_keys.merge("event" => event.to_h, "workspace_user_id" => @owner.id).merge(payload)
      ))
  end

  def post_message(**args)
    Collavre::Tools::TopicMessageCreateService.new.call(topic_id: @work.id, content: "Research the options", **args)
  end

  # Delegates from the parent turn and returns the instruction comment.
  def delegate(**args)
    Collavre::Comment.find(post_message(await_response: true, **args)[:comment_id])
  end

  def the_await = Collavre::Orchestration::ResponseAwait.for_task(@parent)

  # Ends a turn the way AiAgentJob does, optionally with a recorded reply.
  def finish(task, answer = nil, status: "done")
    if answer
      reply = Collavre::Comment.create!(creative_id: task.creative_id, topic_id: task.topic_id, user: task.agent,
        content: answer, task: task, skip_dispatch: true)
      task.task_actions.create!(action_type: "reply_created", status: "done",
        payload: Collavre::Orchestration::ExecutionFence.tag(task, comment_id: reply.id))
    end
    task.update!(status: status)
    reply
  end

  def continuation(await = the_await)
    Collavre::Task.find_by(id: await.reload.payload["resume_task_id"])
  end

  def run_callbacks_now
    perform_enqueued_jobs(only: Collavre::ResponseCallbackJob)
  end
end
