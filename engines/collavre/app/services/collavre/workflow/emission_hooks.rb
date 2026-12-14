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
          state[key] = conditions.liquid_error ? previous[key] : matched if rule.transition
          next unless matched && !(rule.transition && previous[key])

          SystemEvents::Dispatcher.dispatch(rule.emits, context, parent: @envelope, source: "workflow")
        end
      end

      private

      # Resolve again after the remote read in case the rule was unlinked.
      def emitters
        Resolver.new(@context).rules.select { |rule| rule.event_name == @envelope.name && rule.handler_type == "emit" }
      end
    end
  end
end
