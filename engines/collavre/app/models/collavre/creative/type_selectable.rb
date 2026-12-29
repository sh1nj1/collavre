# frozen_string_literal: true

module Collavre
  class Creative
    module TypeSelectable
      extend ActiveSupport::Concern

      included do
        attr_writer :creative_type, :template_preset
        attr_accessor :creative_type_placement
        validate :validate_creative_type, if: -> { instance_variable_defined?(:@creative_type) }
        validate :apply_template_preset, if: -> { instance_variable_defined?(:@template_preset) }
      end

      def creative_type
        data.is_a?(Hash) ? data.fetch("kind", "") : ""
      end

      # The part of the description that names the creative. A template also
      # stores its layout code there, which is not part of its name.
      def title_html
        origin = effective_origin
        return origin.description.to_s unless origin.creative_type == "template"

        PublicDocs::TemplateSource.title_html(origin)
      end

      # Linked creatives take their origin's type.
      def counts_toward_progress?
        CreativeTypes.counts_toward_progress?(effective_origin(Set.new).creative_type)
      end

      def progress_attachment?
        effective_origin.creative_type == Creatives::AttachmentChild::TYPE
      end

      # Attachment metadata edits should preserve a manual completion.
      def affects_parent_progress?
        return true if counts_toward_progress?
        if progress_attachment?
          return destroyed? || previously_new_record? || saved_change_to_progress? ||
            saved_change_to_parent_id? || saved_change_to_archived_at? || saved_change_to_data?
        end
        return false if destroyed? || previously_new_record? || !saved_change_to_data?

        previous = saved_change_to_data.first
        kind = previous.is_a?(Hash) ? previous["kind"] : nil
        kind == Creatives::AttachmentChild::TYPE || CreativeTypes.counts_toward_progress?(kind)
      end

      private

      def apply_template_preset
        if creative_type == "template" && (PublicDocs::TemplateSource::BUILT_IN.include?(@template_preset) || @template_preset == "custom")
          self.data = data.merge("template_preset" => @template_preset)
        else
          errors.add(:base, I18n.t("collavre.creatives.types.errors.invalid"))
        end
      end

      def validate_creative_type
        Creatives::TypeTransition.new(self, @creative_type, Current.user, placement: creative_type_placement).apply
      end
    end
  end
end
