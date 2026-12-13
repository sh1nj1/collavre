# frozen_string_literal: true

module Collavre
  module Orchestration
    # Coarse capability tier (:light / :standard / :deep) of an agent's model,
    # a heuristic over model-family names for AI routing. The marker lists are
    # a SystemSetting an administrator edits at runtime; config/llm_tiers.yml
    # holds the defaults. See that file for how a marker matches.
    module LlmTier
      CONFIG_PATH = Collavre::Engine.root.join("config/llm_tiers.yml")
      TOKEN_SEPARATOR = /[^a-z0-9.]+/
      MARKER_SEPARATOR = /[\s,]+/

      module_function

      def for(model)
        tokens = tokenize(model)
        match = markers.find { |_tier, list| list.any? { |marker| tokens.each_cons(marker.size).include?(marker) } }
        match ? match.first : defaults[:default]
      end

      # The marker lists in effect, as text for the settings form.
      def marker_lists
        defaults[:tiers].to_h { |tier, list| [ tier, SystemSetting.llm_tier_markers(tier) || list.join(", ") ] }
      end

      # Normalizes what an administrator typed: lowercased, de-duplicated,
      # comma-separated. Blank means "use the defaults".
      def normalize(text)
        text.to_s.downcase.split(MARKER_SEPARATOR).select { |marker| tokenize(marker).any? }.uniq.join(", ")
      end

      # Changes whenever the lists in effect do, for caches that hold a tier.
      def fingerprint
        Digest::SHA256.hexdigest(marker_lists.to_json).first(16)
      end

      def tiers
        defaults[:tiers].keys
      end

      def markers
        marker_lists.transform_values { |text| text.split(MARKER_SEPARATOR).map { |marker| tokenize(marker) }.reject(&:empty?) }
      end

      def tokenize(text)
        text.to_s.downcase.split(TOKEN_SEPARATOR).reject(&:empty?)
      end

      def defaults
        @defaults ||= begin
          raw = YAML.safe_load_file(CONFIG_PATH)
          tiers = raw.fetch("tiers").to_h { |tier, list| [ tier.to_sym, Array(list).map { |m| m.to_s.downcase } ] }
          { default: raw.fetch("default").to_sym, tiers: tiers }.freeze
        end
      end
    end
  end
end
