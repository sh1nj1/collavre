module CollavreTranslation
  # Structural tokens are restored locally instead of trusting the model to copy them.
  class ProtectedContent
    FENCES = /^ {0,3}(?<ticks>`{3,})[^`\n]*\n.*?(?:^ {0,3}\k<ticks>`*[ \t]*\r?$|\z)|^ {0,3}(?<tildes>~{3,})[^\n]*\n.*?(?:^ {0,3}\k<tildes>~*[ \t]*\r?$|\z)/m
    TOKENS = /COLLAVRE_TOKEN_[A-Za-z0-9_]*|https?:\/\/[^\s<>)]*|@[^@:\n]{1,255}:(?!\/\/)|@\[[^\]]+\]|@[\p{L}\p{N}_.-]+:?|!?\[[^\]]*\]\([^)]*\)|<[^>]+>/
    CODE_SPANS = /(?<!`)(?<delimiter>`+)(?!`).*?(?<!`)\k<delimiter>(?!`)/m
    PATTERN = Regexp.union(FENCES, CODE_SPANS, TOKENS)
    PLACEHOLDER = /COLLAVRE_TOKEN_\d+_END/
    attr_reader :masked, :term_locale

    def prose_parts
      @masked.split(PLACEHOLDER)
    end

    def initialize(content, locale: nil, source: (LanguageDetector.detect(content) if locale))
      @tokens = []
      @masked = content.to_s.gsub(PATTERN) { |token| protect(token) }
      return unless locale

      matcher = Glossary.for_target(locale, source)
      @masked = @masked.split(/(#{PLACEHOLDER})/).each_with_index.map do |part, index|
        next part if index.odd?

        matcher.replace(part) do |source, translation|
          @term_locale ||= source
          @terms = true
          protect(translation)
        end
      end.join
    end

    def terms?
      !!@terms
    end

    def protect(token)
      @tokens << token
      "COLLAVRE_TOKEN_#{@tokens.length - 1}_END"
    end
    private :protect

    def tokens?
      @tokens.any?
    end

    def restore(result)
      expected = @tokens.each_index.map { |i| "COLLAVRE_TOKEN_#{i}_END" }
      # Non-numeric suffixes are matched so a literal the model invents ("COLLAVRE_TOKEN_N") is rejected too.
      actual = result.scan(/COLLAVRE_TOKEN_(?:\d+_END|[A-Za-z0-9_]*)/)
      raise ArgumentError, "Translation changed protected tokens" unless actual.sort == expected.sort

      result.gsub(/COLLAVRE_TOKEN_(\d+)_END/) { @tokens[Regexp.last_match(1).to_i] }
    end
  end
end
