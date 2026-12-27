# frozen_string_literal: true

module Collavre
  module Creatives
    # The only write is the reviewed text. No link, source comment or topic
    # crosses from the Inbox into the destination's audience.
    class InboxConclusion
      def self.destinations(user)
        ordinary = Creative.active.where(origin_id: nil)
          .where("COALESCE(data->>'kind', '') NOT IN (?)", CreativeTypes.all.map(&:key))
        PermissionResolver.new(user).visible(ordinary, minimum: :write)
      end

      def self.editable?(creative)
        !creative.read_only_source? && !SlideDescriptionGuard.slide?(creative.description)
      end

      def initialize(creative)
        @creative = creative
        @readers = creative.all_shared_users(:read)
      end

      def preview
        { before: Search::SourceText.creative(@creative), audience: audience, version: version }
      end

      def apply(text, revision)
        return :conflict unless revision == version
        return :unprocessable_entity unless text.is_a?(String) && text.present? && text.length <= 1200

        @creative.update(attributes(text.strip)) ? :ok : :unprocessable_entity
      end

      private

      def version
        members = @readers.map(&:user_id).sort_by(&:to_s)
        ActiveSupport::Digest.hexdigest([ @creative.cache_key_with_version, @creative.user_id, members ].to_json)
      end

      def audience
        return I18n.t("collavre.inbox_chat.public") if @readers.any? { |share| share.user_id.nil? }

        ([ @creative.user ] + @readers.map(&:user)).compact.uniq.map(&:name).join(", ")
      end

      def attributes(text)
        source = @creative.data&.dig("markdown_source")
        if source && @creative.data["content_type"] == "markdown"
          { content_type_input: "markdown", markdown_source: "#{source}\n\n#{HtmlText.escape_markdown(text)}" }
        else
          safe = ERB::Util.html_escape(text).gsub("\n", "<br>")
          { description: "#{@creative.description}<p>#{safe}</p>" }
        end
      end
    end
  end
end
