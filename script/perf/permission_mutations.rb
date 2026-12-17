# Exercise the Rails write path in a rolled-back transaction on permission_tree's dataset.
require "benchmark"

db = ActiveRecord::Base.connection
abort unless Rails.env.test? && db.current_database.end_with?("_test")
reader = User.find_by!(id: 3, email: "3@example.invalid")
abort unless Creative.count == 1_000_000
ActiveJob::Base.queue_adapter = :test
Creative.transaction do
  # The subtree starts outside the shared tree. Keep the setup off the clock.
  db.execute <<~SQL
    INSERT INTO creatives(id,user_id,description,parent_id,sequence,created_at,updated_at)
    SELECT n,1,'Branch',CASE WHEN n>1000001 THEN 1000001 END,n,now(),now() FROM generate_series(1000001,1100000) n;
    INSERT INTO creative_hierarchies(ancestor_id,descendant_id,generations)
    SELECT id,id,0 FROM creatives WHERE id>=1000001 UNION ALL
    SELECT parent_id,id,1 FROM creatives WHERE id>1000001;
  SQL
  tree = Creative.find(1_000_001)
  leaf = Creative.find(1_100_000)
  share = nil
  grant = Benchmark.realtime { share = CreativeShare.create!(creative: tree, user: reader, permission: :read) }
  raise unless leaf.has_permission?(reader)
  revoke = Benchmark.realtime { share.destroy! }
  leaked = tree.visible_children(reader).count
  raise unless leaked.zero? && !leaf.has_permission?(reader)
  puts "share_ms=#{grant * 1000} revoke_ms=#{revoke * 1000} stale_grants=#{leaked}"
  move = Benchmark.realtime { tree.update!(parent: Creative.find(1)) }
  raise unless leaf.has_permission?(User.find(2))
  puts "move_ms=#{move * 1000}"
  raise ActiveRecord::Rollback
end
