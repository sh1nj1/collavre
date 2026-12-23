# frozen_string_literal: true

module Collavre
  module AiAgent
    # Renders all Context Creatives as one message: a "[id] body" line each,
    # with +levels+ of children as bullets underneath. A line whose children
    # are left out ends with "(+N)", N being its direct children, and a single
    # closing line says how to read them. With nothing left out there is no
    # closing line, so the agent is not sent to read what it already has.
    #
    # The creatives share +budget+ characters in display order. One that does
    # not fit loses its deepest levels first, then the end of its own text.
    # Room for a title is held back for each later creative.
    class ContextCreativeList
      KIND = :context_creative
      HEADER = "Context Creatives:"
      CUT_MARK = "… (truncated)"
      TITLE_RESERVE = 100

      Entry = Data.define(:text, :partial)

      def initialize(creatives, levels:, budget:, prune:)
        @levels = [ levels, 0 ].max
        @prune = prune
        @children = {}.compare_by_identity
        @bodies = {}.compare_by_identity
        @entries = build_entries(creatives, budget)
      end

      # The prompt message, or nil once there is nothing to list.
      def message
        return if @entries.empty?

        @message ||= { role: "user", kind: KIND, parts: [ { text: text } ] }
      end

      # Removes the last creative for PromptBudget, updating #message in
      # place. Returns whether there was one to remove.
      def drop_last
        return false unless @entries.pop

        @message[:parts].first[:text] = text if @message
        true
      end

      private

      def text
        footer = InternalPrompt.fetch(:context_list) if @entries.any?(&:partial)
        [ HEADER, *@entries.map(&:text), footer ].compact.join("\n")
      end

      def build_entries(creatives, budget)
        creatives.each_with_index.map do |creative, index|
          reserved = TITLE_RESERVE * (creatives.size - index - 1)
          share = [ budget - reserved, TITLE_RESERVE ].max.clamp(0, [ budget, 0 ].max)
          entry(creative, share).tap { |built| budget -= built.text.length }
        end
      end

      # One level deeper at a time, so an oversized level is abandoned after
      # about one budget's worth of nodes.
      def entry(creative, budget)
        fitting = nil
        0.upto(@levels) do |levels|
          deeper = outline(creative, levels, budget)
          break unless deeper

          fitting = deeper
          break unless fitting.partial
        end
        fitting || cut(creative, budget)
      end

      # The creative down to +levels+, or nil once it exceeds +budget+.
      def outline(creative, levels, budget)
        lines = []
        size = -1
        partial = false
        each_line(creative, "[#{creative.id}] ", 0, levels) do |line, omitted|
          size += line.length + 1
          return if size > budget

          lines << line
          partial ||= omitted
        end
        Entry.new(text: lines.join("\n"), partial: partial)
      end

      def each_line(node, label, depth, levels, &block)
        children = children_of(node)
        omitted = depth >= levels && children.any?
        block.call(line(node, label, depth, omitted ? children.size : 0), omitted)
        return if omitted

        children.each { |child| each_line(child, "#{'  ' * (depth + 1)}- ", depth + 1, levels, &block) }
      end

      # Further lines of a body are indented under its first one, and its count
      # goes on a line of its own so it cannot land inside a table or code.
      def line(node, label, depth, omitted_count)
        body = body_of(node)
        indented = body.gsub(/\n(?=[^\n])/, "\n#{'  ' * (depth + 1)}")
        return "#{label}#{indented}" if omitted_count.zero?

        separator = body.include?("\n") ? "\n#{'  ' * (depth + 1)}" : " "
        "#{label}#{indented}#{separator}(+#{omitted_count})"
      end

      def cut(creative, budget)
        label = "[#{creative.id}] "
        room = [ budget - label.length - CUT_MARK.length, 0 ].max
        Entry.new(text: "#{label}#{body_of(creative)[0, room]}#{CUT_MARK}", partial: true)
      end

      def children_of(node)
        @children[node] ||= node.linked_children.reject(&@prune)
      end

      def body_of(node)
        @bodies[node] ||= begin
          html = node.effective_description(nil, true).to_s.gsub(/<!--.*?-->/m, "").strip
          markdown = MarkdownConverter.html_to_markdown(html).strip
          MarkdownConverter.table_block?(markdown) ? markdown : ActionView::Base.full_sanitizer.sanitize(markdown).strip
        end
      end
    end
  end
end
