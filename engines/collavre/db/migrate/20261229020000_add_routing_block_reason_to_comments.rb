# frozen_string_literal: true

class AddRoutingBlockReasonToComments < ActiveRecord::Migration[8.1]
  def change
    # NULL means unblocked. An empty string records a block without a reason.
    add_column :comments, :routing_block_reason, :text
  end
end
