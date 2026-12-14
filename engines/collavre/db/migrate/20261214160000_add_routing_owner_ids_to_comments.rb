# frozen_string_literal: true

class AddRoutingOwnerIdsToComments < ActiveRecord::Migration[8.1]
  def change
    add_column :comments, :routing_owner_ids, :json
  end
end
