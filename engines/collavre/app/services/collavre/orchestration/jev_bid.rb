# frozen_string_literal: true

module Collavre
  module Orchestration
    # The "jev_bid" arbitration strategy: the Jev routing judge decides who
    # answers an ambient comment, or that nobody should. Forced routing (review
    # author, @mention, a topic's pinned primary agent) never reaches here.
    #
    #   1. CandidateFilter drops agents that cannot run now; none left => [].
    #   2. One judge call (RelevanceScorers::Jev) over the kept candidates.
    #   3. Suppress low action probability and high-confidence "none". A
    #      person's message is not suppressed on the action score alone: it
    #      stays unanswered only when the judge also picked "none". A channel
    #      event (CI failure, merge, review comment, ...) is never suppressed:
    #      it always goes to the best ranked agent.
    #      Rank only kept agents by Jev probability. A pick lacking a required
    #      capability or machine feature triggers a bid among matching agents
    #      (all kept agents if none match).
    #   4. The judge failing (timeout, error, no credentials) fails open to the
    #      heuristic bid.
    #
    # The judged difficulty only orders the heuristic fallback: agents whose
    # model tier covers it come first, lowest such tier first, so ties and the
    # bid fallback go to the cheapest capable agent.
    #
    # Each decision the judge actually made is written to ActivityLog as
    # "routing_decision"; a cached decision is not logged again.
    class JevBid
      ACTIVITY = "routing_decision"

      Outcome = Data.define(:agents, :name, :reason)

      # fallback: the heuristic bid strategy, called with the candidates to rank.
      def initialize(context, policy_resolver:, fallback:)
        @context = context
        @policy_resolver = policy_resolver
        @fallback = fallback
      end

      def call(candidates)
        filtered = CandidateFilter.new.call(candidates)
        return [] if filtered.kept.empty?

        scorer = RelevanceScorer.fetch(:jev).new(@context, policy_resolver: @policy_resolver)
        scores = scorer.score_all(filtered.kept)
        decision = scorer.decision
        outcome = gate(decision, scores)
        log(filtered, decision, outcome) if decision.fresh
        outcome.agents
      end

      private

      def gate(decision, scores)
        kept = scores.keys
        return heuristic(kept, decision, "fail_open", decision.error) if decision.failed?

        action = decision.needs_agent_action
        return heuristic(kept, decision, "fallback_heuristic", "no_action_score") if action.nil?
        reason = silence_reason(action, decision)
        return silent(reason) if reason

        pick, score = scores.max_by { |agent, probability| [ probability, agent.id == decision.responder_id ? 1 : 0 ] }
        return heuristic(kept, decision, "fallback_heuristic", "no_ranking") unless score.positive?

        assign(pick, decision, kept)
      end

      def assign(pick, decision, kept)
        return heuristic(kept, decision, "fallback_heuristic", "pick_lacks_capability") unless capable?(pick, decision)
        return heuristic(kept, decision, "fallback_heuristic", "pick_lacks_runtime") unless equipped?(pick, decision)

        reason = pick.id == decision.responder_id ? "jev_pick" : "jev_probability"
        Outcome.new([ pick ], "assigned", reason)
      end

      # Why nobody should answer, or nil. A channel event skips both checks.
      def silence_reason(action, decision)
        return if always_route?
        return "low_action_probability" if low_action?(action, decision)

        "jev_none" if decision.responder_id.nil? && decision.responder_confidence.to_f > SystemSetting.jev_routing_high_confidence
      end

      def always_route?
        @context.dig("comment", "always_route") == true
      end

      # Below the threshold, bot notices and agent messages stay unanswered. A
      # person's message does so only when the judge picked "none" as well.
      def low_action?(action, decision)
        action < SystemSetting.jev_routing_action_threshold && (decision.responder_id.nil? || !human_author?)
      end

      def human_author?
        author = User.find_by(id: @context.dig("comment", "user_id"))
        author.present? && !author.ai_user? && author.email != Channel::BOT_EMAIL
      end

      def silent(reason)
        Outcome.new([], "silent", reason)
      end

      def heuristic(kept, decision, name, reason)
        pool = kept.select { |agent| capable?(agent, decision) && equipped?(agent, decision) }.presence || kept
        Outcome.new(@fallback.call(by_difficulty(pool, decision.difficulty)), name, reason)
      end

      def capable?(agent, decision)
        decision.required_capability.nil? ||
          RelevanceScorers::Jev.categories_for(agent).include?(decision.required_capability)
      end

      # An agent whose gateway reported nothing counts as lacking the condition.
      def equipped?(agent, decision)
        decision.required_runtime.nil? ||
          RelevanceScorers::Jev.runtime_features_for(agent).include?(decision.required_runtime)
      end

      # Agents whose tier covers the difficulty first, lowest tier first; then
      # the rest, strongest first. Stable within a tier.
      def by_difficulty(agents, difficulty)
        levels = RoutingJudge::DIFFICULTY_LEVELS.map(&:to_s)
        target = levels.index(difficulty)
        return agents unless target

        agents.each_with_index.sort_by do |agent, index|
          rank = levels.index(LlmTier.for(agent.llm_model).to_s)
          rank >= target ? [ 0, rank, index ] : [ 1, -rank, index ]
        end.map(&:first)
      end

      def log(filtered, decision, outcome)
        ActivityLog.create!(
          activity: ACTIVITY, comment_id: @context.dig("comment", "id"), creative_id: @context.dig("creative", "id"),
          log: {
            "strategy" => "jev_bid",
            "candidates" => filtered.kept.map(&:id),
            "rejections" => filtered.rejections.to_h { |id, reason| [ id.to_s, reason.to_s ] },
            "jev" => decision.to_log.merge("choice" => choice(decision)),
            "latency_ms" => decision.latency_ms,
            "always_route" => always_route?,
            "outcome" => outcome.name, "reason" => outcome.reason,
            "selected" => outcome.agents.map(&:id)
          }
        )
      rescue StandardError => e
        Rails.logger.error("[JevBid] failed to log routing decision: #{e.class}: #{e.message}")
      end

      def choice(decision)
        return if decision.failed?

        decision.responder_id ? RoutingDecision.option_key(decision.responder_id) : RoutingJudge::NONE
      end
    end
  end
end
