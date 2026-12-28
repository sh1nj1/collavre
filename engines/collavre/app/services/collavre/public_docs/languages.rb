# frozen_string_literal: true

module Collavre
  module PublicDocs
    # The languages a reader can switch a public page to.
    module Languages
      CODES = %w[ko en].freeze

      module_function

      # The current address in every language, for a template to link.
      def links(view)
        query = view.request.query_parameters.except("lang")
        CODES.map do |code|
          { "code" => code, "label" => I18n.t("collavre.public_docs.language", locale: code),
            "url" => "#{view.request.path}?#{query.merge("locale" => code).to_query}",
            "current" => code == I18n.locale.to_s }
        end
      end

      # The language to show content in. Nil keeps the original, which is also
      # what crawlers get: they state no language, and the canonical address
      # has to index the original text.
      def target(view)
        code = view.params[:lang].presence || view.params[:locale].presence
        code ||= I18n.locale if view.request.headers["Accept-Language"].present?
        code.to_s.split(/[-_]/).first.presence_in(CODES)
      end
    end
  end
end
