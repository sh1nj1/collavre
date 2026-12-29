module CollavreTranslation
  # Compile once per request or job, including when a page renders many comments.
  class Glossary < ActiveSupport::CurrentAttributes
    attribute :entries, :matchers

    # Leave postpositions and copulas outside the token for the translator.
    SUFFIX = /(?:
      에서|에게|으로|부터|까지|처럼|보다|이랑|이란|이며|이다|입니다|인가요|이죠|라고|란|라는|
      와|과|은|는|이|가|을|를|에|의|로|도|만|랑|죠|야|다|인|라면|라서|라|하고|인데|인가|이에요|예요|이지|이야|일|들|나
    ){0,3}/x

    def self.groups
      self.entries ||= TermLabel.order(:term_id, :id).pluck(:term_id, :locale, :word)
        .group_by(&:first).values.map { |rows| rows.to_h { |_id, locale, word| [ locale, word ] } }
    end

    def self.for_target(locale)
      self.matchers ||= {}
      matchers[locale] ||= Matcher.new(groups, locale)
    end

    def self.digest(content, html: false)
      return Digest::SHA256.hexdigest(content) if groups.empty?

      text = html ? HtmlTranslator.segmented_text(HtmlTranslator.texts(content)).first : content
      parts = ProtectedContent.new(text).prose_parts
      matches = Translation::SUPPORTED_LOCALES.flat_map do |locale|
        matcher = for_target(locale)
        parts.flat_map { |part| matcher.matches(part) }.uniq.map { |match| [ locale, *match ] }
      end
      Digest::SHA256.hexdigest(matches.empty? ? content : [ content, matches ].to_json)
    end

    class Matcher
      def initialize(entries, locale)
        @terms = {}
        entries.each { |entry| register(entry, locale) }
        @terms.compact!
        words = @terms.keys.sort_by { |key| -key.length }.map do |key|
          suffix = SUFFIX if @terms[key].first == "ko"
          /#{Regexp.escape(key)}(?=#{suffix}(?![[:alnum:]_]))/i
        end
        @pattern = /(?<![[:alnum:]_])#{Regexp.union(words)}/
      end

      def matches(text)
        text.scan(@pattern).uniq.map { |word| [ word, *@terms.fetch(word.downcase(:fold)) ] }
      end

      def replace(text)
        text.gsub(@pattern) { |word| yield(*@terms.fetch(word.downcase(:fold))) }
      end

      private

      def register(entry, locale)
        target = entry[locale]
        return unless target

        entry.except(locale).each do |source, word|
          key = word.downcase(:fold)
          # Leave ambiguous homographs to the provider.
          if @terms.key?(key)
            @terms[key] = nil unless @terms[key]&.last == target
          else
            @terms[key] = [ source, target ]
          end
        end
      end
    end
  end
end
