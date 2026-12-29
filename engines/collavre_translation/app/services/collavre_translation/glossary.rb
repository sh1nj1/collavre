module CollavreTranslation
  # Compile once per request or job, including when a page renders many comments.
  class Glossary < ActiveSupport::CurrentAttributes
    attribute :entries, :matchers

    # Leave postpositions and copulas outside the token for the translator.
    SUFFIX = /(?:
      에서|에게|으로|부터|까지|처럼|보다|이랑|이란|이며|이다|입니다|인가요|이죠|라고|란|라는|
      와|과|은|는|이|가|을|를|에|의|로|도|만|랑|죠|야|다|인|라면|라서|라|하고|인데|인가|이에요|예요|이지|이야|일|들|나
    ){0,3}/x

    def self.pairs
      self.entries ||= Term.order(:id).pluck(:ko, :en)
    end

    def self.for_target(locale)
      self.matchers ||= {}
      matchers[locale] ||= Matcher.new(locale == "ko" ? pairs.map(&:reverse) : pairs, locale)
    end

    def self.digest(content, html: false)
      return Digest::SHA256.hexdigest(content) if pairs.empty?

      text = html ? HtmlTranslator.segmented_text(HtmlTranslator.texts(content)).first : content
      parts = ProtectedContent.new(text).prose_parts
      matches = %w[ko en].flat_map do |locale|
        matcher = for_target(locale)
        parts.flat_map { |part| matcher.matches(part) }.uniq
      end
      Digest::SHA256.hexdigest(matches.empty? ? content : [ content, matches ].to_json)
    end

    class Matcher
      def initialize(pairs, locale)
        @terms = pairs.to_h.transform_keys { |word| word.downcase(:fold) }
        words = Regexp.union(@terms.keys.sort_by { |key| -key.length })
        suffix = locale == "en" ? SUFFIX : nil
        @pattern = /(?<![[:alnum:]_])(?:#{words.source})(?=#{suffix}(?![[:alnum:]_]))/i
      end

      def matches(text)
        text.scan(@pattern).uniq.map { |word| [ word, @terms.fetch(word.downcase(:fold)) ] }
      end

      def replace(text)
        text.gsub(@pattern) { |word| yield @terms.fetch(word.downcase(:fold)) }
      end
    end
  end
end
