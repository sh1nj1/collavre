# frozen_string_literal: true

module Collavre
  module Workflow
    # The caller owns the per-subject lock and commits the returned state
    # together with any downstream workflow admissions.
    class EmissionHooks
      def initialize(event, creative, topic, source:)
        @creative = creative
        @envelope = SystemEvents::Envelope.root(event, source: source)
        @context = { "creative" => { "id" => creative.id }, "topic" => { "id" => topic.id },
                     "event_name" => event, "event" => @envelope.to_h }
      end

      def any?
        emitters.any?
      end

      def call(previous, payload)
        context = @context.merge(payload)
        emitters.each_with_object({}) do |rule, state|
          next unless HookAuthorization.current?(rule, @creative)

          key = rule.creative_id.to_s
          conditions = Conditions.new(rule.conditions, context, rule_id: rule.creative_id)
          matched = conditions.match?
          if rule.transition
            current = transition_state(rule, context, matched) unless conditions.liquid_error
            if current.nil?
              state[key] = previous[key] if previous.key?(key)
              next
            end
            state[key] = current
            next if already_matched?(previous[key], current)
          end
          next unless matched

          SystemEvents::Dispatcher.dispatch(rule.emits, context, parent: @envelope, source: "workflow")
        end
      end

      private

      def transition_state(rule, context, matched)
        return matched unless rule.transition_key

        template = Liquid::Template.parse(rule.transition_key, error_mode: :strict)
        template.resource_limits.render_length_limit = 1024
        template.resource_limits.render_score_limit = 10_000
        value = template.render!(context.except("agent", :agent).deep_dup, strict_variables: true, strict_filters: true)
        { "key" => value, "matched" => matched } if value.present?
      rescue StandardError => e
        Rails.logger.error("[Workflow::EmissionHooks] Liquid error=#{e.class.name} rule_id=#{rule.creative_id}")
        nil
      end

      def already_matched?(previous, current)
        return previous == current if current.is_a?(Hash)

        previous.is_a?(Hash) ? previous["matched"] : previous
      end

      # Resolve again after the remote read in case the rule was unlinked.
      def emitters
        Resolver.new(@context).rules.select { |rule| rule.event_name == @envelope.name && rule.handler_type == "emit" }
      end
    end
  end
end
