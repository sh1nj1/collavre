# frozen_string_literal: true

module Collavre
  # The open await is the durable recovery record if an enqueue is lost.
  class ResponseAwaitSweepJob < ApplicationJob
    queue_as :default

    def perform
      Orchestration::ResponseAwait.open.pluck(:id).each do |await_id|
        ResponseCallbackJob.perform_now(await_id)
      rescue StandardError => e
        Rails.logger.error("[ResponseAwaitSweepJob] Failed await #{await_id}: #{e.class}: #{e.message}")
      end
    end
  end
end
