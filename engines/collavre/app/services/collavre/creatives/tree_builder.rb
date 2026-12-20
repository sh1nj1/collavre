module Collavre
module Creatives
  class TreeBuilder
    def initialize(user:, params:, view_context:, expanded_state_map:, select_mode: false, max_level:, allowed_creative_ids: nil, progress_map: nil)
      @user = user
      @view_context = view_context
      @raw_params = params.respond_to?(:to_unsafe_h) ? params.to_unsafe_h : params.to_h
      @expanded_state_map = expanded_state_map || {}
      @select_mode = select_mode
      @max_level = max_level
      @allowed_creative_ids = allowed_creative_ids
      @progress_map = progress_map
      @permission_rank = {}
      @automation_payloads = {}
      # A display mode can outlive the search. Only active filters need the
      # paths to matches inside collapsed branches.
      @filters_applied = allowed_creative_ids.present? || FilterState.new(raw_params.with_indifferent_access, include_archived: true).active?
    end

    def build(collection, level: 1, pagination: nil)
      return [] if collection.blank? || level > max_level

      roots = initial_rows(Array(collection), level, pagination)
      descriptions = prepare_tree(roots, level)
      build_nodes(roots, level: level, descriptions: descriptions)
    end

    private

    attr_reader :user, :view_context, :raw_params, :expanded_state_map, :select_mode, :max_level, :allowed_creative_ids, :progress_map

    def children_index
      @children_index ||= ChildrenIndex.new(
        user: user,
        show_archived: raw_params["show_archived"].present?,
        allowed_creative_ids: allowed_creative_ids
      )
    end

    def comment_badge_index
      @comment_badge_index ||= CommentBadgeIndex.new(user: user)
    end

    def initial_rows(rows, level, pagination)
      return rows unless pagination&.key?(:next_cursor) && raw_params["cursor"].blank?
      return rows if level >= max_level || @filters_applied || rows.none? { |row| expanded?(row.id) }

      @initial_page = ChildPage.new(pagination, rows.size, children_index)
      ChildPage.limit_expanded(rows, children_index) { |row| expanded?(row.id) }
    end

    # Prepare siblings across all branches together. The final depth-first
    # walk only reads these indexes, preserving the original row order.
    def prepare_tree(roots, level)
      pending = roots.index_with { level }
      rendered = []
      while pending.any?
        rows = pending.keys
        prepare_level(rows)
        rendered.concat(rows.reject { |row| skip_creative?(row) })
        break if children_suppressed?

        pending = next_level(pending)
      end
      DescriptionImageDimensions.new(rendered, variation_id: raw_params["tags"]&.first)
    end

    def next_level(pending)
      depths = {}
      pending.each do |row, level|
        depth = skip_creative?(row) ? level : level + 1
        depths[row] = depth if depth <= max_level && load_children_now?(row)
      end
      children_index.index_presence(pending.keys - depths.keys)
      children_index.index(depths.keys)
      children_index.load(depths.keys, limit: @initial_page && ChildPage::INITIAL_ROW_TARGET)
      depths.each_with_object({}) do |(row, depth), children|
        children_index.children_for(row).each { |child| children[child] = [ children.fetch(child, depth), depth ].min }
      end
    end

    def prepare_level(creatives)
      ActiveRecord::Associations::Preloader.new(
        records: creatives,
        associations: [ :origin, { tags: :label } ]
      ).call
      preload_permissions(creatives)
      preload_comment_badges(creatives)
      preload_cron_tasks(creatives)
      preload_automation(creatives)
    end

    # Batch effective-origin permission ranks via the single PermissionFilter
    # read path (owner wins, then the user's own cache entry incl. a no_access
    # deny, then the public entry). Every pending creative gets an explicit
    # entry — nil when no share resolves — so #allowed? can trust
    # @permission_rank.key? and never falls back per-item for absent ids.
    def preload_permissions(creatives)
      pending = creatives.reject { |creative| @permission_rank.key?(creative.id) }
      return if pending.empty?

      ranks = PermissionFilter.new(user: user).ranks_for(pending.map(&:id))
      pending.each { |creative| @permission_rank[creative.id] = ranks[creative.id] }
    end

    # Equivalent to `creative.has_permission?(user, permission)`, served from the
    # level's batched ranks. Falls back for a creative the batch never saw.
    def allowed?(creative, permission)
      return creative.has_permission?(user, permission) unless @permission_rank.key?(creative.id)

      rank = @permission_rank[creative.id]
      return false if rank.nil?

      rank >= CreativeShare.permissions[permission.to_s]
    end

    def can_write?(creative)
      # Linked shells inherit their effective origin's read-only capability.
      return false if !user || creative.effective_origin.read_only_source?

      allowed?(creative, :write)
    end

    def can_feedback?(creative)
      allowed?(creative, :feedback)
    end

    # Only rows that will actually render a badge are worth batching.
    def preload_comment_badges(creatives)
      visible = creatives.reject(&:archived?).select { |creative| can_feedback?(creative) }
      return if visible.empty?

      comment_badge_index.index(visible.map(&:effective_origin), include_visible_counts: false)
    end

    # ⚡ badges and loop indicators of the rows this level renders.
    def preload_automation(creatives)
      rendered = creatives.reject { |creative| skip_creative?(creative) }
      index = AutomationIndex.new(rendered)
      rendered.each { |creative| @automation_payloads[creative.id] = index.payload_for(creative) }
    end

    def cron_filter_active?
      raw_params["has_cron"].present?
    end

    def preload_cron_tasks(creatives)
      return unless cron_filter_active?

      index = Collavre::Crons::RecurringTaskIndex.for_creatives(creatives)
      creatives.each do |creative|
        origin_id = creative.effective_origin.id
        cron_tasks_by_creative_id[origin_id] = index.tasks_for(origin_id)
      end
    end

    def cron_tasks_by_creative_id
      @cron_tasks_by_creative_id ||= {}
    end

    def build_nodes(creatives, level:, descriptions:, parent: nil)
      return [] if level > max_level

      if @initial_page
        return @initial_page.render(creatives, parent) do |creative|
          build_nodes_for_creative(creative, level: level, descriptions: descriptions)
        end
      end

      creatives.flat_map do |creative|
        build_nodes_for_creative(creative, level: level, descriptions: descriptions)
      end
    end

    def build_nodes_for_creative(creative, level:, descriptions:)
      if progress_map && progress_map.key?(creative.id.to_s)
        creative.filtered_progress = progress_map[creative.id.to_s]
      end

      expanded = expanded?(creative.id)
      skip = skip_creative?(creative)
      child_level = level + 1
      child_render_level = skip ? level : child_level
      load_children_now = load_children_now?(creative)
      has_children = !children_suppressed? && children_index.has_children?(creative)
      children_nodes = load_children_now ? build_nodes(children_index.children_for(creative), parent: creative, level: child_render_level, descriptions: descriptions) : []

      return children_nodes if skip

      can_write = can_write?(creative)

      [
        {
          id: creative.id,
          dom_id: "creative-#{creative.id}",
          parent_id: creative.parent_id,
          level: level,
          select_mode: !!select_mode,
          can_write: can_write,
          has_children: has_children,
          expanded: expanded,
          is_root: creative.parent_id.nil?,
          archived: creative.archived?,
          # `github_source` is the wire key the tree renderer JS reads; its value
          # is now the neutral read-only-source flag (GitHub-synced content is one
          # such source) so core names no vendor here.
          github_source: creative.read_only_source?,
          sequence: creative.sequence,
          link_url: view_context.collavre.creative_path(creative),
          templates: template_payload_for(creative, descriptions:, has_children: has_children, can_write: can_write),
          inline_editor_payload: inline_editor_payload_for(creative, can_write: can_write),
          children_container: children_container_payload(
            creative,
            has_children: has_children,
            child_level: child_level,
            children_nodes: children_nodes,
            expanded: expanded,
            load_children_now: load_children_now
          )
        }
      ]
    end

    def skip_creative?(creative)
      # With FilterPipeline, allowed_creative_ids contains all creatives that should be shown
      # (matched items + their ancestors). No need for duplicate filter logic here.
      !allowed_creative_ids.nil? && !allowed_creative_ids.include?(creative.id.to_s)
    end

    # The chats feed and flat text/reaction searches render rows: no node has children
    # there, so the whole child resolution is skipped.
    def children_suppressed?
      return @children_suppressed if defined?(@children_suppressed)

      @children_suppressed = raw_params["comment"] == "true" ||
        ((raw_params["search"].present? || raw_params["reaction_emoji"].present?) && raw_params["search_mode"] != "tree")
    end

    def load_children_now?(creative)
      @filters_applied || expanded?(creative.id) || skip_creative?(creative)
    end

    def expanded?(creative_id)
      expanded_state_map[creative_id.to_s].present?
    end

    def template_payload_for(creative, descriptions:, has_children: nil, can_write: nil)
      description_html = view_context.embed_youtube_iframe(descriptions.html_for(creative))
      can_feedback = can_feedback?(creative)
      cron_tasks = cron_filter_active? ? cron_tasks_by_creative_id.fetch(creative.effective_origin.id, []) : []
      progress_options = {
        select_mode: !!select_mode,
        has_children: has_children,
        can_write: can_write,
        can_feedback: can_feedback,
        unread_count: can_feedback ? comment_badge_index.unread_count_for(creative.effective_origin) : nil
      }
      if cron_tasks.any?
        progress_options[:cron_tasks] = cron_tasks
        progress_options[:can_delete_cron] = allowed?(creative, :write)
      end
      progress_html = view_context.render_creative_progress(creative, **progress_options)

      {
        description_html: description_html,
        progress_html: progress_html,
        edit_icon_html: edit_icon_html,
        edit_off_icon_html: edit_off_icon_html,
        origin_link_html: origin_link_html_for(creative)
      }
    end

    def inline_editor_payload_for(creative, can_write:)
      effective = creative.effective_origin(Set.new)
      origin_writable = effective.id == creative.id ? can_write : allowed?(creative, :write)
      {
        description_raw_html: creative.effective_description(nil, true),
        progress: creative.progress,
        origin_id: creative.origin_id,
        content_type: effective.data&.dig("content_type"),
        markdown_source: origin_writable ? effective.data&.dig("markdown_source") : nil,
        markdown_editor: effective.data&.dig("editor"),
        creative_type: effective.creative_type,
        **CreativeTypes.tree_icon_payload(effective.creative_type),
        automation: @automation_payloads[creative.id]
      }
    end

    def children_container_payload(creative, has_children:, child_level:, children_nodes:, expanded:, load_children_now:)
      return nil unless has_children

      {
        id: "creative-children-#{creative.id}",
        expanded: expanded,
        loaded: load_children_now,
        load_url: view_context.collavre.children_creative_path(
          creative,
          level: child_level,
          show_archived: raw_params["show_archived"] == "true" ? true : nil,
          select_mode: select_mode ? 1 : 0
        ),
        level: child_level,
        nodes: children_nodes
      }
    end

    def edit_icon_html
      @edit_icon_html ||= view_context.svg_tag("edit.svg", className: "icon-edit")
    end

    def edit_off_icon_html
      @edit_off_icon_html ||= view_context.svg_tag("edit-off.svg", className: "icon-edit")
    end

    def origin_link_html_for(creative)
      return unless creative.origin_id.present?

      view_context.link_to(
        view_context.collavre.creative_path(creative.origin),
        class: "creative-origin-link creative-action-btn unstyled-link",
        title: I18n.t("collavre.creatives.index.view_origin"),
        aria: { label: I18n.t("collavre.creatives.index.view_origin") }
      ) do
        @origin_icon ||= view_context.svg_tag("arrow-right.svg", class: "creative-origin-link-icon", width: 16, height: 16)
      end
    end
  end
end
end
