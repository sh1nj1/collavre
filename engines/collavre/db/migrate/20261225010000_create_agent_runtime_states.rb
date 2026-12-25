class CreateAgentRuntimeStates < ActiveRecord::Migration[8.1]
  def change
    create_table :agent_runtime_states do |t|
      t.references :user, null: false, index: { unique: true }, foreign_key: { on_delete: :cascade }
      t.datetime :quota_blocked_until
      t.integer :quota_retry_count, default: 0, null: false
      t.boolean :quota_retry_exhausted, default: false, null: false
      t.datetime :quota_rechecked_at
      t.bigint :quota_probe_task_id
      t.string :quota_probe_generation
      t.datetime :endpoint_health_checked_at
      t.string :endpoint_health_error
      t.integer :endpoint_health_status, default: 0, null: false
    end
  end
end
