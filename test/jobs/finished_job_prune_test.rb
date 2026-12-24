require "test_helper"

class FinishedJobPruneTest < ActiveSupport::TestCase
  setup do
    @tasks = YAML.load_file(Rails.root.join("config/recurring.yml"), aliases: true)
                 .transform_values { |tasks| tasks.fetch("finished_job_prune") }
  end

  test "is scheduled daily on a served queue in every queue environment" do
    assert_equal %w[desktop development production], @tasks.keys.sort
    workers = YAML.load(ERB.new(Rails.root.join("config/queue.yml").read).result, aliases: true)

    @tasks.each do |environment, task|
      assert_equal "at 5am every day", task.fetch("schedule")
      served = workers.fetch(environment).fetch("workers").flat_map { |worker| Array(worker["queues"]) }
      assert_includes served, task.fetch("queue")
      assert SolidQueue::RecurringTask.from_configuration("finished_job_prune", **task.symbolize_keys).valid?
    end
  end

  test "deletes only jobs that finished more than seven days ago" do
    expired = create_job(finished_at: 8.days.ago)
    recent = create_job(finished_at: 6.days.ago)
    unfinished = create_job(finished_at: nil, created_at: 30.days.ago)
    failed = create_job(finished_at: nil, created_at: 30.days.ago)
    SolidQueue::FailedExecution.create!(job: failed, error: "boom")

    SolidQueue::RecurringJob.perform_now(@tasks.fetch("production").fetch("command"))

    assert_not SolidQueue::Job.exists?(expired.id)
    [ recent, unfinished, failed ].each { |job| assert SolidQueue::Job.exists?(job.id) }
    assert SolidQueue::FailedExecution.exists?(job_id: failed.id)
  end

  private

  # insert! skips the callbacks that would dispatch the job.
  def create_job(finished_at:, created_at: finished_at)
    active_job_id = SecureRandom.uuid
    SolidQueue::Job.insert!({
      active_job_id: active_job_id, class_name: "TestJob", queue_name: "default",
      finished_at: finished_at, created_at: created_at, updated_at: created_at
    })
    SolidQueue::Job.find_by!(active_job_id: active_job_id)
  end
end
