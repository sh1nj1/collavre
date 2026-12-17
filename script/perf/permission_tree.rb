require "benchmark"
# Run via bin/rails runner in a dedicated, schema-loaded PostgreSQL test database.
abort unless Rails.env.test?
db = ActiveRecord::Base.connection
abort unless db.adapter_name == "PostgreSQL" && db.current_database.end_with?("_test")
size = Integer(ARGV.first || 1_000_000)
abort unless [ 10_000, 100_000, 1_000_000 ].include?(size)

if Creative.count.zero? && User.count.zero?
  db.transaction do
    db.execute <<~SQL
      INSERT INTO users(id, email, name, password_digest, created_at, updated_at)
      SELECT n, n || '@example.invalid', 'reader', 'disabled', now(), now() FROM generate_series(1,10000) n;
      INSERT INTO creatives(id, user_id, parent_id, sequence, created_at, updated_at)
      SELECT n, 1, CASE WHEN n=1 THEN NULL WHEN n<=10001 THEN 1 ELSE 2+(n-10002)/100 END,
        n, now(), now() FROM generate_series(1,#{size}) n;
      INSERT INTO creative_hierarchies(ancestor_id, descendant_id, generations)
      SELECT id,id,0 FROM creatives UNION ALL SELECT parent_id,id,1 FROM creatives WHERE parent_id IS NOT NULL
      UNION ALL SELECT 1,id,2 FROM creatives WHERE id>10001;
      INSERT INTO creative_shares(creative_id,user_id,permission,created_at,updated_at) VALUES(1,2,1,now(),now());
    SQL
    if db.table_exists?(:creative_shares_caches)
      db.execute "INSERT INTO creative_shares_caches(creative_id,user_id,permission) SELECT id,2,1 FROM creatives"
    end
  end
  db.execute "ANALYZE creatives"
  db.execute "ANALYZE creative_hierarchies"
end
abort unless Creative.count == size
reader = User.find(2)
[ 1, 2 ].each do |id|
  parent = Creative.find(id)
  samples = 23.times.map do
    Benchmark.realtime do
      rows = if parent.respond_to?(:visible_children)
        parent.visible_children(reader).limit(51).to_a
      else
        parent.children_with_permission(reader)
      end
      raise "incomplete result" if rows.size < 51 && (id == 1 || size > 10_000)
    end * 1000
  end
  puts "parent=#{id} p95_ms=#{samples.drop(3).sort[18].round(2)}"
end

leaf = Creative.find(size)
checks = 105.times.map do
  Benchmark.realtime { raise "missing inherited grant" unless leaf.has_permission?(reader) } * 1000
end
puts "single_check_p95_ms=#{checks.drop(5).sort[94].round(3)}"
