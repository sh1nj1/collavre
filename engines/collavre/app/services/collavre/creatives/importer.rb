require "nokogiri"
require "zip"

module Collavre
module Creatives
  class Importer
    class Error < StandardError; end
    class UnsupportedFile < Error; end

    MARKDOWN_MIME_TYPES = %w[text/markdown text/plain text/x-markdown application/octet-stream].freeze
    PPTX_MIME_TYPES = %w[
      application/vnd.openxmlformats-officedocument.presentationml.presentation
      application/octet-stream
      application/vnd.ms-powerpoint
    ].freeze

    def initialize(file:, user:, parent: nil, strict: false)
      @strict = strict
      @file = file
      @user = user
      @parent = parent
    end

    def call
      raise Error, I18n.t("collavre.creatives.import.errors.file_required") if file.blank?

      case extension
      when ".md"
        raise UnsupportedFile, I18n.t("collavre.creatives.import.errors.invalid_file_type") unless MARKDOWN_MIME_TYPES.include?(mime_type)

        content = read_file_content
        raise UnsupportedFile, I18n.t("collavre.creatives.import.errors.invalid_encoding") unless content.valid_encoding?

        Creative.transaction(requires_new: true) do
          MarkdownImporter.import(content, parent: parent, user: user, create_root: true, strict: @strict)
        end
      when ".pptx"
        raise UnsupportedFile, I18n.t("collavre.creatives.import.errors.invalid_file_type") unless PPTX_MIME_TYPES.include?(mime_type)

        PptImporter.import(file.tempfile, parent: parent, user: user, create_root: true, filename: file.original_filename)
      else
        raise UnsupportedFile, I18n.t("collavre.creatives.import.errors.invalid_file_type")
      end
    rescue Zip::Error, Nokogiri::XML::SyntaxError, PptImporter::InvalidArchive
      raise UnsupportedFile, I18n.t("collavre.creatives.import.errors.invalid_file_type")
    end

    private

    attr_reader :file, :user, :parent

    def extension
      File.extname(file.original_filename.to_s).downcase
    end

    def mime_type
      file.content_type.presence || Rack::Mime.mime_type(File.extname(file.original_filename.to_s))
    end

    def read_file_content
      file.rewind
      file.read.to_s.force_encoding("UTF-8")
    end
  end
end
end
