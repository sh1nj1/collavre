module CollavreTranslation
  class ContentTranslationPolicy
    def self.enabled?(record, reader, automatic: record.is_a?(Collavre::Comment))
      if author_gated?(record)
        return false if automatic && reader && !CreativeTranslationPolicy.enabled?(reader)

        return CollavreTranslation.enabled_for?(record.user)
      end

      return false unless reader && CollavreTranslation.enabled?

      creative = record.is_a?(Collavre::Comment) ? record.creative : record.effective_origin
      ChatPreference.settings(reader, creative, default: CreativeTranslationPolicy.enabled?(reader))[:enabled]
    end

    # Agents without public opt-in still participate in signed-in readers' chat
    # preferences. Keep their shared template inert for anonymous readers.
    def self.author_gated?(record)
      creative = record.is_a?(Collavre::Comment) ? record.creative : record.effective_origin
      if record.is_a?(Collavre::Comment)
        return false if record.private?
        return false if record.user&.ai_user? && !record.user.auto_translation_enabled?
      end

      creative.has_permission?(nil, :read)
    end
  end
end
