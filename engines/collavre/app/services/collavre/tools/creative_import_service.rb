module Collavre
  require "sorbet-runtime"
  require "rails_mcp_engine"

  module Tools
    class CreativeImportService
      extend T::Sig
      extend ToolMeta

      tool_name "creative_import_service"
      tool_description "Import a readable .md or .pptx Creative attachment by attachment_id, or supply inline Markdown. Import a markdown document as a Creative tree structure using the built-in MarkdownImporter. " \
                       "Headings (# through ######) become nested Creatives, preserving the hierarchy. " \
                       "Bullet lists (-, *, +) become nested children with indent-based depth. " \
                       "Tables, fenced code blocks, and inline images are also supported.\n\n" \
                       "Example input:\n" \
                       "```\n# Project Plan\n## Phase 1\n- Setup infrastructure\n- Configure CI\n## Phase 2\n- Build features\n```\n\n" \
                       "This creates a tree under the specified parent Creative. Use it to put the detail of a one-line " \
                       "title Creative under that title, so the title stays shaped like its siblings.\n\n" \
                       "A parent with inherited ai_write_policy=review stores a draft in History for approval instead of applying immediately."

      def self.requires_approval?
        false
      end

      tool_param :markdown, description: "The markdown text to import. Headings and bullet lists define the tree structure. Omit when importing an attachment.", required: false
      tool_param :attachment_id, description: "Numeric attachment_id from creative_list_attachments_service. Omit when passing markdown.", required: false
      tool_param :parent_id, description: "ID of the parent Creative to import under. The entire markdown tree will be created as children of this Creative.", required: true

      sig { params(parent_id: Integer, markdown: T.nilable(String), attachment_id: T.nilable(Integer)).returns(T::Hash[Symbol, T.untyped]) }
      def call(parent_id:, markdown: nil, attachment_id: nil)
        raise "Current.user is required" unless Current.user

        parent = Creative.find_by(id: parent_id)
        return { error: "Parent Creative not found", id: parent_id } unless parent
        return { error: "No write permission on parent Creative", id: parent_id } unless parent.has_permission?(Current.user, :write)

        return import_error(:source) if markdown.nil? == attachment_id.nil?

        attachment = readable_attachment(attachment_id) if attachment_id
        return import_error(:unavailable) if attachment_id && !attachment

        Creatives::AiWritePolicy.capture(
          creatives: review_targets(parent), anchor: parent, origin: :import
        ) { perform_import(markdown, parent, attachment) }
      rescue Creatives::Importer::Error, ActiveStorage::FileNotFoundError, ActiveStorage::IntegrityError, ActiveRecord::RecordInvalid
        import_error(:failed)
      end

      private

      def review_targets(parent)
        [
          parent,
          parent.effective_origin,
          *Creatives::ProgressPropagationTargets.new(parent.effective_origin).call
        ]
      end

      def import_error(key)
        { error: I18n.t("collavre.tools.creative_import.#{key}") }
      end

      def readable_attachment(id)
        attachment = ActiveStorage::Attachment.find_by(id: id, record_type: Creative.polymorphic_name, name: "files")
        attachment if attachment&.record&.has_permission?(Current.user, :read)
      end

      def import_file(attachment, parent)
        attachment.blob.open do |tempfile|
          file = ActionDispatch::Http::UploadedFile.new(
            tempfile: tempfile, filename: attachment.filename.to_s, type: attachment.content_type
          )
          Creatives::Importer.new(file: file, parent: parent, user: Current.user, strict: true).call
        end
      end

      def perform_import(markdown, parent, attachment)
        created = Creatives::History.track(
          actor: Current.user,
          origin: :import,
          anchor: parent,
          anchor_source: :import_target
        ) do
          attachment ? import_file(attachment, parent) : MarkdownImporter.import(markdown, parent: parent, user: Current.user)
        end

        {
          success: true,
          parent_id: parent.id,
          created_count: created.size,
          tree: created.map { |c| { id: c.id, description: c.description.to_s.truncate(100), parent_id: c.parent_id } }
        }
      end
    end
  end
end
