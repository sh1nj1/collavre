module CollavreTranslation
  class Translator
    def self.call(content, locale, source: LanguageDetector.detect(content), vendor: CollavreTranslation.vendor, model: CollavreTranslation.model)
      protected = ProtectedContent.new(content, locale: locale, source: source)
      if protected.terms? && !protected.masked.gsub(/COLLAVRE_TOKEN_\d+_END/, "").match?(/\p{L}/)
        return protected.restore(protected.masked)
      end

      client = Collavre::AiClient.new(vendor: vendor, model: model,
        system_prompt: system_prompt(locale, protected),
        log_interactions: false, request_timeout_seconds: -> { 60 })
      result = client.chat([ { role: "user", text: protected.masked } ])
      raise ArgumentError, "Translation returned no content" if result.blank?

      protected.restore(result)
    end

    # Naming a placeholder the text does not contain makes models append the literal name.
    def self.system_prompt(locale, protected)
      language = { "ko" => "Korean", "en" => "English" }.fetch(locale, locale)
      prompt = Collavre::InternalPrompt.fetch(:translation, language: language)
      return prompt unless protected.tokens?

      if protected.terms?
        prompt += " Treat glossary placeholders as nouns. Translate attached Korean particles and copulas naturally, and attach Korean particles without spaces."
      end

      [ prompt, Collavre::InternalPrompt.fetch(:tokens) ].join(" ")
    end
    private_class_method :system_prompt
  end
end
