# frozen_string_literal: true

module Collavre
  module Topics
    # Moves a topic to another creative together with its sub-topics, or none of
    # them. A sub-topic moved on its own leaves its parent and becomes an
    # ordinary topic.
    class TopicMove
      class SourceChangedError < StandardError; end
      MoveBlockedError = MoveBlocker::MoveBlockedError
      ActiveTaskError = MoveBlocker::ActiveTaskError
      PendingDeliveryError = MoveBlocker::PendingDeliveryError
      RecurringTaskError = MoveBlocker::RecurringTaskError
      TriggerLoopError = MoveBlocker::TriggerLoopError

      def initialize(topic:, target_creative:)
        @topic = topic
        @target_creative = target_creative
        @source_creative_id = topic.creative_id
      end

      # Returns the primary agents the move had to release, as unique
      # [ agent, rejection ] pairs with the topic's own agent first.
      #
      # after_commit receives the topic as it is after the commit (nil once
      # deleted), followed by [ id, current topic or nil ] for each sub-topic
      # that moved with it.
      def call(after_commit: nil)
        result = Topic.transaction do
          # TopicBranchService locks the source before reading its comments.
          # Take the same parent-first lock order here so a branch cannot
          # authorize the old creative while this transaction has already
          # relocated the topic's comment rows to the new one.
          lock_family_rows
          topic.lock!
          reject_changed_source!
          @sub_topics = lock_sub_topics
          lock_creative_memberships!
          yield topic if block_given?
          reject_blocked_family!
          relocate_family
          [ topic, *sub_topics ].filter_map { |moved| release_unroutable_primary_agent(moved) }.uniq
        end
        schedule_after_commit(&after_commit)
        result
      end

      private

      attr_reader :topic, :sub_topics, :target_creative, :source_creative_id

      # CommentMoveService locks topics in id order, and a parent can have a
      # higher id than its sub-topic. Take the family in that same order.
      def lock_family_rows
        topics = Topic.unscoped
        topics.where(id: topic.id).or(topics.where(parent_topic_id: topic.id)).order(:id).lock.pluck(:id)
      end

      # Read again under the parent lock, which every writer that adds a
      # sub-topic also takes.
      def lock_sub_topics
        Topic.unscoped.where(parent_topic_id: topic.id, creative_id: source_creative_id).order(:id).lock.to_a
      end

      def family_ids = [ topic, *sub_topics ].map(&:id)

      def reject_blocked_family!
        MoveBlocker.new(topic).call
        sub_topics.each do |sub_topic|
          MoveBlocker.new(sub_topic).call
        rescue MoveBlockedError => e
          raise e.class, I18n.t("collavre.topics.move.sub_topic_blocked", name: sub_topic.name, reason: e.message)
        end
      end

      def relocate_family
        names = [ topic, *sub_topics ].map(&:name)
        sub_topics.each do |sub_topic|
          sub_topic.moving_with_parent = true
          name = UniqueName.for(target_creative, sub_topic.name, also_taken: names - [ sub_topic.name ])
          relocate(sub_topic, name: name)
        end
        relocate(topic)
      end

      def relocate(moved, **attributes)
        clear_source_last_topic_preferences(moved)
        Comment.invalidate_public_images_of(moved.comments)
        moved.comments.update_all(creative_id: target_creative.id)
        moved.comment_snapshots.update_all(creative_id: target_creative.id)
        ReadPointerRelocator.new(topic: moved, target_creative: target_creative).call
        moved.update!(creative: target_creative, **attributes)
      end

      def reject_changed_source!
        return if topic.creative_id == source_creative_id

        raise SourceChangedError, I18n.t("collavre.topics.move.source_changed")
      end

      def lock_creative_memberships!
        Creative.where(id: [ source_creative_id, target_creative.id ].uniq).order(:id).lock.load
      end

      def schedule_after_commit(&callback)
        ActiveRecord.after_all_transactions_commit do
          abandon_moved_logins
          next unless callback

          Topic.transaction do
            current = Topic.unscoped.where(id: family_ids).order(:id).lock.index_by(&:id)
            callback.call(current[topic.id], *sub_topics.map { |moved| [ moved.id, current[moved.id] ] })
          end
        end
      end

      def abandon_moved_logins
        # Bulk comment relocation bypasses DispatchRevocation. Settle the old
        # scope after commit, without holding the topic lock while locking tasks.
        Task.where(creative_id: source_creative_id, topic_id: family_ids, status: :done)
          .where("CAST(trigger_event_payload -> 'engine_login' -> 'retryable' AS TEXT) = 'true' OR " \
                 "CAST(trigger_event_payload -> 'engine_login' -> 'resumed' AS TEXT) = 'true'")
          .where("COALESCE(CAST(trigger_event_payload -> 'engine_login' -> 'replay_completed' AS TEXT), 'false') <> 'true'")
          .find_each do |task|
          CliProxy::InlineLogin.abandon_replay!(task, pending: true)
        end
      end

      def clear_source_last_topic_preferences(moved)
        moved.user_creative_preferences_as_last_topic
             .where(creative_id: source_creative_id)
             .update_all(
               "last_topic_id = NULL, last_topic_all_messages = FALSE, " \
                 "last_topic_revision = last_topic_revision + 1"
             )
      end

      def release_unroutable_primary_agent(moved)
        agent = moved.primary_agent
        rejection = agent && Topic.primary_agent_rejection(target_creative, agent, topic: moved)
        return unless rejection

        moved.set_primary_agent!(nil)
        [ agent, rejection ]
      end
    end
  end
end
