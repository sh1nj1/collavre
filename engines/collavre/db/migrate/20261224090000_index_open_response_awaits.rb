class IndexOpenResponseAwaits < ActiveRecord::Migration[8.1]
  # Every finished turn asks whether someone awaits its answer.
  def change
    add_index :task_actions, :task_id, name: "index_task_actions_on_open_response_awaits",
              where: "action_type = 'response_awaited' AND status = 'pending'"
  end
end
