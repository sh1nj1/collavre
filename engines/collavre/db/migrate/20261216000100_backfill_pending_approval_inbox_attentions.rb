# One-time backfill: approval requests that are still undecided become pending
# attentions. Other past notifications stay ordinary notifications.
class BackfillPendingApprovalInboxAttentions < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def up
    Collavre::InboxAttention.reset_column_information
    Collavre::InboxAttention.backfill_pending_approvals
  end

  def down
    # Rows are indistinguishable from live ones; dropping the table removes them.
  end
end
