# frozen_string_literal: true

module Collavre
  module InboxChat
    module Destinations
      module_function

      def creatives(user)
        Creatives::InboxConclusion.destinations(user).where.not(id: Creative.inboxes.select(:id))
      end

      def topics(scope)
        scope.active.where(system_kind: nil, session_id: nil, parent_topic_id: nil)
          .where.not(name: [ Creative::MAIN_TOPIC_NAME, Creative::SYSTEM_TOPIC_NAME, Creative::CONTENT_TOPIC_NAME ])
      end

      def preview(creative)
        Creatives::InboxConclusion.new(creative).preview.slice(:audience, :version)
      end

      def valid?(user, creative, version)
        return true if creative == user.inbox_creative

        creatives(user).exists?(creative.id) && Creatives::InboxConclusion.editable?(creative) &&
          preview(creative)[:version] == version
      end
    end
  end
end
