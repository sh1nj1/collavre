# frozen_string_literal: true

module Collavre
  class UserAddedJob < ApplicationJob
    SOURCE = "user_added"

    queue_as :default

    def perform(contact_id)
      contact = Contact.find_by(id: contact_id)
      return unless contact && !contact.user.ai_user?

      owned = Creative.active.where(user_id: contact.user_id)
      # A linked row may carry its own rule metadata, but only origins are targets.
      return unless owned.where("data -> 'workflow_rule' ->> 'on' = ?", SOURCE).exists?

      owned.where(origin_id: nil).where("data ->> 'context_ids' IS NOT NULL").find_each do |creative|
        next if creative.workflow_rule? || creative.inbox? || creative.context_ids.empty?

        dispatch(contact, creative)
      end
    end

    private

    def dispatch(contact, creative)
      context = {
        "event_name" => SOURCE,
        "workspace_user_id" => contact.user_id,
        "creative" => { "id" => creative.id, "description" => creative.description },
        "contact" => { "id" => contact.id, "user_id" => contact.contact_user_id }
      }
      return unless Workflow::Resolver.new(context).rules.any? { |rule| rule.event_name == SOURCE }

      SystemEvents::Dispatcher.dispatch_with_outcome(
        SOURCE, context, source: SOURCE, invocation: { source: SOURCE, job_id: "#{contact.id}:#{creative.id}" }
      )
    end
  end
end
