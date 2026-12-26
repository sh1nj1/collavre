# frozen_string_literal: true

namespace :collavre do
  namespace :comment_actions do
    desc "Compare action state on comments with comment_actions; fails when they differ"
    task verify: :environment do
      audit = Collavre::CommentActionAudit.new
      differences = audit.differences
      audit.totals.each { |side, counts| puts "#{side}: #{counts.map { |name, count| "#{name}=#{count}" }.join(" ")}" }
      puts "differences: #{differences.map { |name, count| "#{name}=#{count}" }.join(" ")}"
      abort "comment_actions differs from comments. Run collavre:comment_actions:reconcile." if differences.values.any?(&:positive?)
    end

    desc "Copy action state from comments to every missing or differing comment_actions row"
    task reconcile: :environment do
      puts "Reconciled #{Collavre::CommentActionAudit.new.reconcile!} rows."
    end
  end
end
