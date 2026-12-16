# frozen_string_literal: true

module Collavre
  module Screening
    # Asks every resolved screener about the turn's texts and returns the
    # strictest Verdict. A failure is an "error" verdict, never a pass. Each
    # screener's answer is audited on the task; nothing is cached.
    class Gate
      # A judge rejecting an input as over its token limit. The limit is in
      # tokens while Input packs by characters, so dense scripts can exceed it.
      TOO_LARGE = /max_tokens_exceeded|context_length_exceeded/
      def call(texts, agent:, creative:, task:)
        generation = Orchestration::ExecutionFence.generation(task)
        chunks = Input.chunks(texts)
        return Verdict.new(verdict: "passed", screener_id: "none") if chunks.empty?

        Current.set(screening: true) do
          screeners = ScreenerResolver.for(agent: agent, creative: creative, task: task)
          verdicts_by_screener = screeners.map do |screener|
            chunks.flat_map { |chunk| scan(screener, chunk) }
          end
          task.with_lock do
            raise CancelledError if Orchestration::ExecutionFence.superseded?(task, generation)

            record!(task, verdicts_by_screener.map { |verdicts| Verdict.strictest(verdicts) }, Screening.digest(texts))
          end
          verdicts = verdicts_by_screener.flatten
          answered = Verdict.strictest(verdicts.reject { |v| v.verdict == "error" })
          Verdict.strictest(verdicts).tap { |v| v.residual = answered&.verdict || "passed" }
        end
      end

      private

      # Verdicts for one input. An input over the judge's token limit is
      # halved and each half judged, instead of failing the whole turn.
      def scan(screener, chunk)
        [ Verdict.from(screener.judge(chunk), screener) ]
      rescue StandardError => e
        halves = Input.halves(chunk) if e.message.to_s.match?(TOO_LARGE)
        return halves.flat_map { |half| scan(screener, half) } if halves

        Rails.logger.warn("[Screening] #{screener.id} failed: #{e.class}")
        [ Verdict.error(screener, e) ]
      end

      def record!(task, verdicts, digest)
        verdicts.each do |verdict|
          task.task_actions.create!(action_type: ACTION_TYPE, status: "done",
            payload: verdict.to_h.merge("policy_version" => POLICY_VERSION, "content_digest" => digest))
        end
      end
    end
  end
end
