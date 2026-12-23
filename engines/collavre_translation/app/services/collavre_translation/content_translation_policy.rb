module CollavreTranslation
  class ContentTranslationPolicy
    def self.enabled?(record, reader, automatic: record.is_a?(Collavre::Comment))
      return false unless CollavreTranslation.enabled?

      if author_gated?(record)
        return public_creative_enabled?(record.effective_origin, reader, automatic) if record.is_a?(Collavre::Creative)
        return false if automatic && reader && !CreativeTranslationPolicy.enabled?(reader)

        return CollavreTranslation.enabled_for?(record.user)
      end

      return false unless reader

      creative = record.is_a?(Collavre::Comment) ? record.creative : record.effective_origin
      ChatPreference.settings(reader, creative, default: CreativeTranslationPolicy.enabled?(reader))[:enabled]
    end

    def self.public_creative_enabled?(creative, reader, automatic)
      owner = creative.user
      return false unless owner && ChatPreference.settings(owner, creative)[:enabled]
      return true unless automatic && reader && reader != owner

      ChatPreference.settings(reader, creative)[:enabled]
    end
    private_class_method :public_creative_enabled?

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
