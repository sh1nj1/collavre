require "test_helper"

module Collavre
  module Orchestration
    class TaskCancellationNoticeTest < ActiveSupport::TestCase
      test "cancelling queued waiters removes their waiting notice" do
        creative = Creative.create!(user: users(:one), description: "Host")
        topic = creative.topics.create!(name: "Work", user: users(:one))
        agent = User.create!(email: "waiter@example.com", password: "password123", name: "Waiter", llm_vendor: "openai")
        task = Task.create!(name: "Queued", agent: agent, status: "queued", topic_id: topic.id, creative_id: creative.id)
        notice = Comment.create!(
          creative: creative, topic: topic, user: nil, skip_default_user: true, content: "⏳ waiting",
          topic_concurrency_defer: true, waiting_notice_scope: Comment::WAITING_NOTICE_TASK, waiting_notice_task_id: task.id
        )

        TaskCancellation.cancel_pending_tasks(Task.where(id: task.id), agent)

        assert_equal "cancelled", task.reload.status
        assert_not Comment.exists?(notice.id)
      end
    end
  end
end
