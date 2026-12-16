# frozen_string_literal: true

module Collavre
  module Tools
    # Shared entry for the pr_* tools: pick the provider from the pull request
    # URL, authorize the caller on the topic, and turn "this provider cannot do
    # that" into an error result instead of an exception.
    module ChangeRequestTool
      private

      def with_pull_request(topic_id, pr_url, level)
        provider, ref = Collavre::ChangeRequests::Registry.for_url(pr_url)
        with_topic(topic_id, level) { |topic| yield provider, topic, ref }
      end

      def with_topic(topic_id, level)
        topic = Collavre::Topic.find(topic_id)
        Collavre::Tools::TopicAuthorizer.public_send(:"authorize_#{level}!", topic)
        yield topic
      rescue Collavre::ChangeRequests::Provider::Unsupported, ActiveRecord::RecordInvalid => e
        { ok: false, error: e.message }
      end
    end
  end
end
