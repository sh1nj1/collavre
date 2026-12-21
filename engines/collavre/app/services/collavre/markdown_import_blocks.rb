module Collavre
  class MarkdownImportBlocks
    PRESERVED_DESCENDANT_TYPES = %i[code_block taskitem].freeze
    MULTILINE_INLINE_TYPES = %i[link image emph strong strikethrough code].freeze

    def self.find(content)
      parse(content).each_with_object({}) do |block, blocks|
        blocks[block.source_position[:start_line] - 1] = block if preserve_block?(block)
      end
    end

    def self.inline_crosses_line?(content, line)
      parse(content).walk.any? { |node| multiline_inline?(node, line: line) }
    rescue Commonmarker::NestingDepthExceededError
      true
    end

    def self.parse_heading(lines, index, block)
      if block&.type == :heading
        end_line = block.source_position[:end_line]
        [ block.header_level, lines[index...(end_line - 1)].join.strip, end_line ]
      elsif (match = lines[index].match(/^ {0,3}(#+)\s+(.*)$/))
        [ match[1].length, inline_heading(match[2]), index + 1 ]
      end
    end

    # Keep ordinary Markdown (including reference links) verbatim. When the
    # title would become a block, serialize its inline nodes as a paragraph.
    def self.inline_heading(content)
      title = content.sub(/(?:\A|[ \t]+)#+[ \t]*\z/, "").strip
      return title if title.empty? || parse(title).first_child&.type == :paragraph

      heading = parse("# #{content}", smart: true).first_child
      paragraph = Commonmarker::Node.new(:paragraph)
      paragraph.append_child(heading.first_child) while heading.first_child
      paragraph.to_commonmark.strip
    end

    def self.heading_lines(content)
      parse(content).filter_map do |block|
        block.source_position[:start_line] - 1 if block.type == :heading
      end
    end

    def self.parse(content, smart: false)
      Commonmarker.parse(content, options: { parse: { smart: smart }, extension: { table: true, tasklist: true, strikethrough: true } })
    end
    private_class_method :parse

    def self.preserve_block?(block)
      return !block.fenced? if block.type == :code_block
      # Setext headings span the title and its underline.
      return block.source_position[:end_line] > block.source_position[:start_line] if block.type == :heading
      return true if block.type == :html_block

      block.walk.any? { |node| PRESERVED_DESCENDANT_TYPES.include?(node.type) || multiline_inline?(node) }
    end
    private_class_method :preserve_block?

    def self.multiline_inline?(node, line: nil)
      return false unless MULTILINE_INLINE_TYPES.include?(node.type)

      position = node.source_position
      line ||= position[:start_line]
      position[:start_line] <= line && line < position[:end_line]
    end
    private_class_method :multiline_inline?
  end
end
