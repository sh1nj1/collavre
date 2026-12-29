module Collavre
require "sorbet-runtime"
require "rails_mcp_engine"
module Tools
  class CreativeCreateService
    extend T::Sig
    extend ToolMeta
    include CreativeTypeFields
    include CreativeBlockSplit
    include CreativeTemplateSample

    tool_name "creative_create_service"
    tool_description "Start with Markdown headings to create sibling sections in order (returned in sections for multiple roots). Create a new Creative (task/content block) in the hierarchical structure. Creatives function like tasks in a tree structure, with automatic progress calculation.\n\nUse this to:\n- Create new tasks under a parent Creative\n- Add sub-items to organize work\n- Build hierarchical project structures\n\nMatch the shape of the siblings: where they are one-line titles, write a one-line title. Content longer than one block is split into a title and child Creatives (see the description parameter).\n\nNote: The description field is written as Markdown. It may also be raw `.ppt-slide` HTML for a slide layout (see the description parameter). A parent with inherited ai_write_policy=review stores a draft in History for approval. To create a Ruby MCP tool, put a fenced ruby code block using the rails_mcp_engine ToolMeta DSL in description. Saving only requests owner approval; discover and run the approved tool with meta_tool.\n\nTo create an automation rule, pass creative_type: \"workflow_rule\" and rule settings under a document (Automation, a workflow stage, ...). Rules cannot be created where ai_write_policy=review applies."

    tool_param :description, description: "The content/title of the Creative, written in Markdown (GitHub-Flavored: headings, bold/italic, lists, links, tables, code blocks, task lists). A single newline is a line break. Plain text is stored as-is. Example: 'Short one-line title'. #{BLOCK_GUIDE} #{SlideHtmlGuide::DESCRIPTION}", required: true
    tool_param :parent_id, description: "ID of the parent Creative. Required to create under a specific parent. If omitted, creates a root Creative.", required: false
    tool_param :progress, description: "Initial progress value (0.0 to 1.0). Default is 0.", required: false
    tool_param :after_id, description: "ID of a sibling Creative to insert after. Used for ordering.", required: false
    tool_param :before_id, description: "ID of a sibling Creative to insert before. Used for ordering.", required: false
    tool_param :creative_type, description: TYPE_PARAM_DESCRIPTION, required: false
    tool_param :rule, description: RULE_PARAM_DESCRIPTION, required: false
    tool_param :template_sample, description: SAMPLE_PARAM_DESCRIPTION, required: false

    # Check only the request itself. Permissions and placement are evaluated
    # against live records when the approved call executes.
    def approval_error(arguments)
      args = arguments.is_a?(Hash) ? arguments.symbolize_keys : {}
      invalid = invalid_argument(args)
      return { error: I18n.t("collavre.tools.invalid_argument", name: invalid) } if invalid

      if workflow_type?(args[:creative_type])
        return workflow_error(args[:rule]) if args[:rule]

        return
      end
      return { error: type_error_message(:rule_type_required, type: RULE_TYPE) } if args[:rule].present?

      template_sample_error(args[:template_sample], args[:creative_type]) ||
        block_split_plan(args[:description], whole: template_type?(args[:creative_type]), id: args[:parent_id], multiple: true).last
    end

    sig do
      params(
        description: String, parent_id: T.nilable(Integer), progress: T.nilable(Numeric),
        after_id: T.nilable(Integer), before_id: T.nilable(Integer),
        creative_type: T.nilable(String), rule: T.nilable(T::Hash[String, T.untyped]),
        template_sample: T.nilable(T::Hash[String, T.untyped])
      ).returns(T::Hash[Symbol, T.untyped])
    end
    def call(description:, parent_id: nil, progress: nil, after_id: nil, before_id: nil, creative_type: nil, rule: nil, template_sample: nil)
      raise "Current.user is required" unless Current.user

      if parent_id.blank? && Kollavy::AccessScope.restricted?
        return { error: I18n.t("collavre.kollavy.parent_required") }
      end

      parent, parent_error = writable_parent(parent_id)
      return parent_error if parent_error

      rule = nil if rule == {} && !workflow_type?(creative_type)
      targets = review_targets(parent, before_id, after_id)
      return type_review_error(parent_id) if type_change_under_review?(targets, creative_type, rule, template_sample)

      sample_error = template_sample_error(template_sample, creative_type)
      return sample_error if sample_error

      shape, title_error = block_split_plan(description, whole: !rule.nil? || whole_type?(creative_type), id: parent_id, multiple: true)
      return title_error if title_error

      Creatives::AiWritePolicy.capture(creatives: targets, anchor: parent) do
        create_block(
          shape, description: description, parent: parent, progress: progress,
          after_id: after_id, before_id: before_id, rule: rule,
          type: { creative_type: creative_type, template_sample: template_sample }
        )
      end
    end

    private

    # [parent, error]; both nil for a root Creative.
    def writable_parent(parent_id)
      return if parent_id.blank?

      parent = Creative.find_by(id: parent_id)
      return [ nil, { error: "Parent Creative not found", id: parent_id } ] unless parent
      return [ parent, nil ] if parent.has_permission?(Current.user, :write)

      [ nil, { error: "No write permission on parent Creative", id: parent_id } ]
    end

    def invalid_argument(args)
      signature = T::Private::Methods.signature_for_method(self.class.instance_method(:call))
      types = signature.kwarg_types
      invalid = (args.keys - types.keys).first || types.keys.find { |key| !types[key].valid?(args[key]) }
      return invalid if invalid
      :progress if args[:progress] && !args[:progress].between?(0, 1)
    end

    # Creates the Creative and, when the content is longer than one block,
    # files everything after its title line under it.
    def create_block(shapes, description:, **attributes)
      return Creative.transaction(requires_new: true) { perform_create(description: description, **attributes) } unless shapes

      results = []
      Creative.transaction(requires_new: true) do
        start = append_sequence(attributes) if shapes.many?
        shapes.each_with_index do |shape, index|
          attributes[:sequence] = start + index if start
          result = create_section(shape, attributes)
          results << result
          raise ActiveRecord::Rollback unless result[:success]

          attributes[:after_id] = result[:id] if attributes[:after_id] && !attributes[:before_id]
        end
      end
      return results.last if results.last[:error] || results.one?

      results.first.merge(sections: results)
    rescue ActiveRecord::RecordInvalid => error
      { error: block_split_message(:child_save_failed), details: error.record.errors.full_messages, id: attributes[:parent]&.id }
    end

    def create_section(shape, attributes)
      result = perform_create(description: shape.title_with_references, **attributes)
      return result unless result[:success] && shape.body.present?

      result.merge(file_block_body(shape, under: Creative.find(result[:id])))
    end

    def append_sequence(attributes)
      return if attributes[:before_id] || attributes[:after_id]

      siblings = attributes[:parent]&.children || Creative.roots
      (siblings.maximum(:sequence) || -1) + 1
    end

    # A workflow rule cannot have children, so its body is never split.
    def workflow_type?(creative_type)
      creative_type&.valid_encoding? && Creatives::TypeTransition.normalize(creative_type) == RULE_TYPE
    end

    # A template is one source, so its body is never split either.
    def whole_type?(creative_type)
      workflow_type?(creative_type) || template_type?(creative_type)
    end

    def workflow_error(rule)
      draft = Creative.new(data: { "kind" => RULE_TYPE, "workflow_rule" => rule.deep_stringify_keys })
      parsed, errors = Workflow::Rule.parse(draft, validate_liquid: true)
      { error: type_error_message(:invalid_rule), details: errors } unless parsed
    end

    def review_targets(parent, before_id, after_id)
      targets = [ parent, parent&.effective_origin ]
      targets.concat(Creatives::ProgressPropagationTargets.new(parent.effective_origin).call) if parent
      return targets unless before_id.present? || after_id.present?

      targets.concat(parent ? parent.children.to_a : Creative.roots.to_a)
    end

    def perform_create(description:, parent:, progress:, after_id:, before_id:, rule:, type:, sequence: nil)
      # Build the creative. The description is authored as Markdown: store it as
      # the canonical markdown_source and let Describable#convert_markdown_to_html
      # render it to the HTML description (markdown_editor defaults to the
      # advanced "source" surface for tool/MCP writes).
      creative = Creative.new(
        parent: parent,
        progress: progress || 0
      )
      creative.sequence = sequence if sequence
      creative.content_type_input = "markdown"
      creative.markdown_source = description

      # Set user based on parent or current user
      creative.user = parent ? parent.user : Current.user
      creative.creative_type = type[:creative_type] unless type[:creative_type].nil?
      assign_template_sample(creative, type[:template_sample])

      error = save_with_rule(creative, rule)
      return error if error

      # Handle ordering
      handle_ordering(creative, before_id: before_id, after_id: after_id)

      # Broadcast after ordering so sequence and previous_sibling are correct
      creative.reload
      creative.broadcast_creative_created(after_id: after_id)

      {
        success: true,
        id: creative.id,
        description: creative.description,
        parent_id: creative.parent_id,
        progress: creative.progress,
        **type_result(creative)
      }
    end

    # The type is validated on the first save; rule settings need the saved
    # rule (TypeTransition refuses a non-rule that already carries settings),
    # so both saves share one transaction.
    def save_with_rule(creative, rule)
      error = nil
      Creative.transaction(requires_new: true) do
        unless creative.save
          error = { error: "Failed to create Creative", details: creative.errors.full_messages }
          raise ActiveRecord::Rollback
        end
        error = save_rule(creative, rule, created: true) unless rule.nil?
        raise ActiveRecord::Rollback if error
      end
      error
    end

    def handle_ordering(creative, before_id:, after_id:)
      return unless before_id.present? || after_id.present?

      siblings = siblings_of(creative)

      if before_id.present?
        before_creative = Creative.find_by(id: before_id)
        if before_creative && before_creative.parent_id == creative.parent_id
          index = siblings.index { |s| s.id == before_creative.id } || 0
          siblings.insert(index, creative)
        end
      elsif after_id.present?
        after_creative = Creative.find_by(id: after_id)
        if after_creative && after_creative.parent_id == creative.parent_id
          index = siblings.index { |s| s.id == after_creative.id } || -1
          siblings.insert(index + 1, creative)
        end
      end

      resequence(siblings)
    end

    # Every user has their own top level.
    def siblings_of(creative)
      scope = creative.parent ? creative.parent.children : Creative.roots.where(user_id: creative[:user_id])
      scope.where.not(id: creative.id).order(:sequence).to_a
    end

    def resequence(siblings)
      Creatives::History.record_bulk(siblings, operation: "reorder") do
        siblings.each_with_index { |creative, index| creative.update_column(:sequence, index) }
      end
    end
  end
end
end
