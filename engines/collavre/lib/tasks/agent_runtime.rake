namespace :agent_runtime do
  desc "Insert missing agent states without replacing live writes"
  task backfill: :environment do
    Collavre::AgentRuntimeRollout.backfill
  end

  desc "Compare users and agent runtime states"
  task verify: :environment do
    counts = Collavre::AgentRuntimeRollout.verify
    puts counts
    abort "Agent runtime mismatch" unless counts.values.all?(&:zero?)
  end

  desc "Verify parity and enable agent runtime reads"
  task enable: :environment do
    Collavre::AgentRuntimeRollout.switch_reads!(true)
  end

  desc "Return reads to users while preserving dual writes"
  task rollback: :environment do
    Collavre::AgentRuntimeRollout.switch_reads!(false)
  end
end
