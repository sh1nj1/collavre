class ResolvePermissionsFromShares < ActiveRecord::Migration[8.1]
  def up
    add_index :creatives, [ :parent_id, :sequence, :id ]
    add_index :creative_hierarchies, [ :descendant_id, :generations, :ancestor_id ], name: :creative_nearest_ancestor
    drop_table :creative_shares_caches
  end
end
