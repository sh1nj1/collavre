module CollavreTranslation
  # Translate only prose. Attributes, protected subtrees and markup never reach the provider.
  class HtmlTranslator
    PROTECTED = "pre, code, script, style, textarea, .mention, [data-mention], [data-lexical-mention], [contenteditable], [data-ppt-slide]"

    def self.texts(html)
      fragment = Nokogiri::HTML.fragment(html)
      fragment.css(PROTECTED).each(&:remove)
      fragment.xpath(".//text()").map(&:text).reject(&:blank?).uniq
    end

    def self.segmented_text(texts)
      separator = segment_separator(texts)
      [ texts.map(&:strip).join(separator), separator ]
    end

    def self.call(html, locale, **options)
      texts = texts(html)
      return "[]" if texts.empty?

      options[:source] = LanguageDetector.detect(texts.join(" ")) unless options.key?(:source)
      prose, separator = segmented_text(texts)
      result = Translator.call(prose, locale, **options)
        .split(/\s*#{Regexp.escape(separator.strip)}\s*/, -1)
      raise ArgumentError, "Translation changed text segments" unless result.length == texts.length

      texts.zip(result).map do |original, translated|
        { original: original, translated: preserve_whitespace(original, translated) }
      end.to_json
    end

    # The server-side counterpart of the reader's in-place text replacement.
    def self.apply(html, pairs)
      translated = pairs.to_h { |pair| pair.values_at("original", "translated") }
      fragment = Nokogiri::HTML.fragment(html)
      kept = fragment.css(PROTECTED).flat_map { |node| node.xpath(".//text()").map(&:pointer_id) }.to_set
      before = ""
      fragment.xpath(".//text()").each do |node|
        if translated.key?(node.text) && !kept.include?(node.pointer_id)
          node.content = spaced(before, node.text, translated[node.text])
        end
        before = node.text
      end
      fragment.to_html
    end

    # A Korean particle follows its word directly, also after a closing tag;
    # the English that replaces it needs a space there.
    def self.spaced(before, original, translated)
      particle = original.match?(/\A\p{Hangul}/) && translated.match?(/\A[A-Za-z0-9]/)
      particle && before.match?(/[A-Za-z0-9]\z/) ? " #{translated}" : translated
    end
    private_class_method :spaced

    def self.preserve_whitespace(original, translated)
      "#{original[/\A\s*/]}#{translated.strip}#{original[/\s*\z/]}"
    end
    private_class_method :preserve_whitespace

    # Restored source literals must never be mistaken for inserted boundaries.
    def self.segment_separator(texts)
      index = 999999
      index += 1 while texts.any? { |text| text.include?("COLLAVRE_TOKEN_#{index}_END") }
      "\nCOLLAVRE_TOKEN_#{index}_END\n"
    end
    private_class_method :segment_separator
  end
end
