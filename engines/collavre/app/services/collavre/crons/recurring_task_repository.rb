module Collavre
  module Crons
    module RecurringTaskRepository
      module_function

      def dynamic
        SolidQueue::RecurringTask.where(static: false)
      end

      def find_dynamic(key)
        SolidQueue::RecurringTask.find_by(key: key, static: false)
      end

      def find_by_id(id)
        SolidQueue::RecurringTask.find_by(id: id)
      end

      def for_origins(origin_ids)
        return dynamic.none if origin_ids.empty?

        creative_ids = origin_ids + Creative.where(origin_id: origin_ids).pluck(:id)
        patterns = creative_ids.map do |creative_id|
          "#{SolidQueue::RecurringTask.sanitize_sql_like("cron_#{creative_id}_")}%"
        end
        key_matches = SolidQueue::RecurringTask.arel_table[:key].matches_any(patterns, "\\")

        dynamic.where(key_matches)
      end

      def create!(topic_id:, creative_id:, key:, schedule:, agent_id:, requesters:, message:, description:, once:)
        SolidQueue::RecurringTask.create!(
          key: key,
          class_name: "Collavre::CronActionJob",
          schedule: schedule,
          queue_name: "default",
          static: false,
          description: description || "Cron job for creative #{creative_id}",
          arguments: [ {
            creative_id: creative_id,
            topic_id: topic_id,
            agent_id: agent_id,
            usage_requester_attribution: requesters,
            message: message,
            once: once
          } ]
        )
      end
    end
  end
end
