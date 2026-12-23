# frozen_string_literal: true

module Collavre
  # Swaps the code in an HTML fragment for tokens and returns the Markdown each
  # token stands for. Code inside tables is left to the table conversion.
  module HtmlCodeExtractor
    PATTERN = %r{<table\b[^>]*>.*?</table>|<pre\b[^>]*>\s*<code\b([^>]*)>(.*?)</code>\s*</pre>|<code\b[^>]*>(.*?)</code>}im

    class << self
      def extract!(html)
        code = {}
        html.gsub!(PATTERN) do |match|
          attributes, block, inline = $1, $2, $3
          next match unless block || inline

          token = "__CODE#{code.size}__"
          code[token] = block ? fence(block, attributes) : span(inline)
          token
        end
        code
      end

      private

      # The delimiter must be longer than any backtick run inside the code.
      def fence(html, attributes)
        source = text(html).chomp
        language = attributes[/language-([\w+#.-]+)/, 1]
        delimiter = "`" * [ 3, longest_backtick_run(source) + 1 ].max
        "\n#{delimiter}#{language}\n#{source}\n#{delimiter}\n"
      end

      def span(html)
        source = text(html)
        delimiter = "`" * (longest_backtick_run(source) + 1)
        padding = source.start_with?("`") || source.end_with?("`") ? " " : ""
        "#{delimiter}#{padding}#{source}#{padding}#{delimiter}"
      end

      def text(html)
        CGI.unescapeHTML(html.gsub(/<[^>]+>/, ""))
      end

      def longest_backtick_run(text)
        text.scan(/`+/).map(&:length).max.to_i
      end
    end
  end
end
