# frozen_string_literal: true

module Collavre
  module Workflow
    # Decide once for the incoming comment, before any responder is chosen.
    # Only the selected agent can render task-specific directives or ask its owner.
    class PreRoutingHooks
      EVENT = "pre_routing"
      SOURCE = "agent_turn"
      KEY = "pre_routing_matches"

      attr_reader :resolver

      def initialize(trigger, judgments: {})
        @judgments = judgments
        @trigger = trigger
        @matches = {}
      end

      def blocked?
        return false unless @trigger["comment"] && @trigger.dig("creative", "id")

        @resolver = Resolver.new(@trigger)
        @block = resolver.rules.find do |rule|
          next unless rule.event_name == EVENT && authorized?(rule)

          key = self.class.fingerprint(rule, resolver, context)
          matched = matches_rule?(rule, key)
          # Liquid can refer to the task, available only at delivery.
          @matches[key] = matched unless rule.conditions.key?("liquid")
          matched && rule.handler_type == "block"
        end
        @block.present?
      rescue StandardError => e
        @resolver = nil
        Rails.logger.error("[Workflow::PreRoutingHooks] error=#{e.class.name}")
        false
      end

      # Selection can be a dry run. Only a real dispatch leaves a trace.
      def commit!
        return unless @block

        record(@block)
        notify_sender(@block)
      end

      def receipt
        self.class.verifier.generate(@matches) if @matches.any?
      end

      def self.verifier
        Rails.application.message_verifier(KEY)
      end

      # Never trust an unsigned trigger to suppress a delivery check. Recheck
      # authorization independently, and re-evaluate changed rules or content.
      def self.matches(trigger)
        token = trigger[KEY]
        (verifier.verified(token) if token.is_a?(String)) || {}
      end

      def self.fingerprint(rule, resolver, context)
        # A2A routing omits delivery metadata such as from_ai. Bind the
        # judgment to the comment, its scope and the inputs used by Conditions.
        comment = context["comment"]&.slice("id", "creative_id", "topic_id", "user_id", "content")
        HookAuthorization.digest([ rule.creative_id, resolver.anchor_for(rule.creative_id),
          resolver.snapshot_for(rule.creative_id), context.dig("creative", "id"),
          context["topic"], comment ])
      end

      private

      # Recheck cheap conditions and authorization on each selection. Only
      # the model answer is shared within one topic message creation.
      def matches_rule?(rule, key)
        conditions = Conditions.new({}, routing_context) do |config|
          @judgments.fetch(key) do
            @judgments[key] = Judge.new(config, context, rule_id: rule.creative_id).pass?
          end
        end
        catch(:defer_to_delivery) do
          conditions.match?(rule.conditions, rule_id: rule.creative_id, anchor_id: resolver.anchor_for(rule.creative_id))
        end
      end

      # Liquid resolves Proc values lazily. Stop at the first actual task
      # lookup, before a missing ID can match or trigger a judge call.
      def routing_context
        @routing_context ||= context.merge("task" => -> { throw :defer_to_delivery, false })
      end

      def context
        @context ||= {
          "event_name" => EVENT,
          "creative" => @trigger["creative"],
          "topic" => @trigger["topic"] || { "id" => nil },
          "comment" => @trigger["comment"].merge("creative_id" => @trigger.dig("creative", "id"),
            "topic_id" => @trigger.dig("topic", "id")),
          SystemEvents::Envelope::KEY => SystemEvents::Envelope.root(EVENT, source: SOURCE).to_h.stringify_keys
        }
      end

      def authorized?(rule)
        @target ||= Creative.find_by(id: context.dig("creative", "id"))&.effective_origin(Set.new)
        HookAuthorization.current?(rule, @target)
      end

      def notify_sender(rule)
        template = rule.directive&.dig("reason")
        return if template.blank?

        comment = Comment.public_only.find_by(id: context.dig("comment", "id"),
          creative_id: context.dig("creative", "id"), topic_id: context.dig("topic", "id"))
        return unless comment&.topic_id && comment.content == context.dig("comment", "content")

        reason = render_reason(template)
        return if reason.blank?

        Comment.create!(creative_id: comment.creative_id, topic_id: comment.topic_id,
          user: nil, skip_default_user: true, skip_dispatch: true,
          content: I18n.t("collavre.workflow.hooks.pre_routing_blocked", locale: comment.user&.locale.presence || I18n.default_locale,
            reason: reason))
      rescue StandardError => e
        Rails.logger.error("[Workflow::PreRoutingHooks] notice failed rule_id=#{rule.creative_id} error=#{e.class.name}")
      end

      def render_reason(template)
        Liquid::Template.parse(template, error_mode: :strict)
          .render!(context, strict_variables: true, strict_filters: true).strip.truncate(Rule::DIRECTIVE_LIMITS.fetch("reason"))
      end

      def record(rule)
        ActivityLog.create!(activity: "routing_decision", creative_id: context.dig("creative", "id"),
          comment_id: context.dig("comment", "id"),
          log: { strategy: EVENT, outcome: "filtered", rule_id: rule.creative_id, selected: [] })
      rescue StandardError => e
        Rails.logger.error("[Workflow::PreRoutingHooks] record failed rule_id=#{rule.creative_id} error=#{e.class.name}")
      end
    end
  end
end
