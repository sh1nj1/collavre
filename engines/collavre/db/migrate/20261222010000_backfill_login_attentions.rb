class BackfillLoginAttentions < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def up
    Collavre::Task.where(status: :done)
      .where("CAST(trigger_event_payload -> 'engine_login' -> 'retryable' AS TEXT) = 'true'")
      .find_each { |task| Collavre::LoginAttentionJob.perform_later(task.id) }
  end

  def down
    # Keep recipient state, including manually resolved notices.
  end
end
