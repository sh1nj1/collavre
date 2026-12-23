require "cld3"

module CollavreTranslation
  class LanguageDetector
    # Only Korean uses Hangul, but CLD3 often reads Korean prose with Latin
    # technical terms as Hindi or Marathi, or finds nothing reliable. One
    # syllable block spells what takes Latin script two or three letters, so
    # this share already means mostly Korean words.
    KOREAN_HANGUL_SHARE = 0.3

    def self.translatable?(content)
      unprotected_prose(content).match?(/\p{L}/)
    end

    def self.unprotected_prose(content)
      ProtectedContent.new(content).masked.gsub(/COLLAVRE_TOKEN_\d+_END/, "")
    end
    private_class_method :unprotected_prose

    def self.detect(content)
      prose = unprotected_prose(content)
      letters = prose.scan(/\p{L}/).join
      return "ko" if letters.present? && letters.scan(/\p{Hangul}/).length >= letters.length * KOREAN_HANGUL_SHARE
      return if letters.length < 20

      result = CLD3::NNetLanguageIdentifier.new(0, 10_000).find_language(prose)
      result.language.to_s if result&.reliable? && result.probability >= 0.8
    end
  end
end
