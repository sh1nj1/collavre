module Collavre
  module Concerns
    module TreeManageable
      extend ActiveSupport::Concern

      def reorder
        dragged_ids = Array(params[:dragged_ids]).map(&:presence).compact
        target_id = params[:target_id]
        direction = params[:direction]
        moved_ids = dragged_ids.presence || [ params[:dragged_id] ]
        parents_before = moved_parent_ids(moved_ids)

        if dragged_ids.any?
          reorderer.reorder_multiple(
            dragged_ids: dragged_ids,
            target_id: target_id,
            direction: direction
          )
        else
          reorderer.reorder(
            dragged_id: params[:dragged_id],
            target_id: target_id,
            direction: direction
          )
        end
        render json: { ancestor_ids: rolled_up_ancestor_ids(parents_before, moved_parent_ids(moved_ids)) }
      rescue ::Creatives::Reorderer::PermissionError
        head :forbidden
      rescue ::Creatives::Reorderer::Error
        head :unprocessable_entity
      end

      def link_drop
        result = reorderer.link_drop(
          dragged_id: params[:dragged_id],
          target_id: params[:target_id],
          direction: params[:direction]
        )

        new_creative = result.new_creative
        level = new_creative.ancestors.count + 1
        nodes = build_tree(
          [ new_creative ],
          params: params,
          expanded_state_map: {},
          level: level
        )

        render json: {
          nodes: nodes,
          creative_id: new_creative.id,
          parent_id: result.parent&.id,
          direction: result.direction
        }
      rescue ::Creatives::Reorderer::PermissionError
        head :forbidden
      rescue ::Creatives::Reorderer::Error
        head :unprocessable_entity
      end

      def children
        parent = Creative.find(params[:id])
        effective = parent.effective_origin
        # user_id for expanded_state lookup - use owner's state for anonymous users
        state_user_id = Current.user&.id || effective.user_id

        # HTTP caching disabled for children endpoint:
        # Response depends on child updates, permission changes,
        # and UserCreativePreference. Tracking all dependencies reliably is expensive
        # (requires descendant_ids query). Stale 304 responses could leak data after
        # permission revocation. Re-enable when a cheap version key mechanism exists.
        # Use private + no-store to prevent any caching (proxy or browser).
        response.headers["Cache-Control"] = "private, no-store"

        return render_filtered_branch(parent) if filtered_continuation?

        has_filters = params[:tags].present? || params[:min_progress].present? || params[:max_progress].present?
        if has_filters
          result = Collavre::Creatives::IndexQuery.new(user: Current.user, params: params.merge(id: params[:id])).call
          render_children_json(parent, state_user_id, result.allowed_creative_ids, result.progress_map)
        else
          render_children_json(parent, state_user_id, nil, nil)
        end
      end

      def unconvert
        base_creative = @creative.effective_origin
        parent = base_creative.parent
        if parent.nil?
          render json: { error: t("collavre.creatives.index.unconvert_no_parent") }, status: :unprocessable_entity and return
        end

        unless parent.has_permission?(Current.user, :feedback)
          render json: { error: t("collavre.creatives.errors.no_permission") }, status: :forbidden and return
        end

        unless base_creative.has_permission?(Current.user, :admin)
          render json: { error: t("collavre.creatives.errors.no_permission") }, status: :forbidden and return
        end

        markdown = helpers.render_creative_tree_markdown([ base_creative ])
        comment = nil

        ActiveRecord::Base.transaction do
          comment = parent.effective_origin.comments.create!(content: markdown, user: Current.user)
          base_creative.descendants.each(&:destroy!)
          base_creative.destroy!
        end

        render json: { comment_id: comment.id }, status: :created
      rescue ActiveRecord::RecordInvalid => e
        render json: { error: e.record.errors.full_messages.to_sentence }, status: :unprocessable_entity
      end

      private

      def render_workspace_tree(index_result)
        expires_now
        render json: {
          workspace_parent_id: @parent_creative&.id,
          creatives: Collavre::Creatives::WorkspaceTreeBuilder.new(
            user: Current.user,
            view_context: view_context,
            expanded_ids: workspace_tree_expanded_ids
          ).build(index_result.creatives)
        }
      end

      def index_query_params
        query = params.permit(
          :id, :simple, :search, :search_mode, :comment, :has_comments, :has_cron, :reaction_emoji,
          :min_progress, :max_progress, :due_before, :due_after, :has_due_date,
          :assignee_id, :unassigned, :show_archived, :page, :per_page,
          tags: []
        ).to_h
        if request.headers["X-Tree-Page"] == "1" && params[:workspace_tree] != "1" && params[:simple].blank?
          query[:tree_page] = true
          query[:cursor] = params[:cursor]
        end
        query
      end

      def moved_parent_ids(ids)
        Creative.where(id: ids).pluck(:id, :parent_id).to_h
      end

      # The rows whose progress a move changed: everything above the parent a
      # creative left and the one it joined. The reorder answers with them
      # because the client that asked is left out of the broadcast, and it can
      # only walk up the branches it has on screen. A move within one parent
      # changes no roll-up, and ids the user cannot read are not named.
      def rolled_up_ancestor_ids(parents_before, parents_after)
        changed = parents_after.reject { |id, parent_id| parents_before[id] == parent_id }
        parent_ids = (changed.values + parents_before.values_at(*changed.keys)).compact.uniq
        return [] if parent_ids.empty?

        ancestor_ids = Creative.where(id: parent_ids).flat_map { |parent| [ parent.id, *parent.ancestor_ids ] }.uniq
        ::Creatives::PermissionFilter.new(user: Current.user).readable_ids(ancestor_ids)
      end

      def continuation_children(parent)
        scope = Creative.where(parent_id: parent.effective_origin.id).order(:sequence, :id)
        Creatives::PermissionResolver.new(Current.user).visible(scope)
      end

      def filtered_continuation?
        params.key?(:tree_root_id) && request.headers["X-Tree-Page"] == "1" && Creatives::FilterState.new(params).active?
      end

      def render_filtered_branch(parent)
        root = Creative.find(params[:tree_root_id]) if params[:tree_root_id].present?
        return head :forbidden if root && !root.has_permission?(Current.user, :read)

        query = index_query_params.merge(id: root&.id)
        result = Creatives::IndexQuery.new(user: Current.user, params: query).tree_filter
        return render json: { creatives: [] } unless result.allowed_ids.include?(parent.id.to_s)

        render_filtered_page(parent, result)
      end

      def render_filtered_page(parent, result)
        scope = continuation_children(parent).where(id: result.allowed_ids.to_a)
        scope = scope.active unless params[:show_archived] == "true"
        rows, cursor = Creatives::ChildPage.call(scope, cursor: params[:cursor])
        page = { next_cursor: cursor }
        nodes = build_tree(rows, params: params, expanded_state_map: {}, level: params[:level].to_i,
          pagination: page, allowed_creative_ids: result.allowed_ids, progress_map: result.progress_map)
        render json: page.merge(creatives: nodes)
      end

      def render_children_json(parent, user_id, allowed_ids, progress_map)
        # Continuations inherit expansion preferences from the original tree.
        if params[:tree_root_id].present? && request.headers["X-Tree-Page"] == "1"
          root = Creative.find(params[:tree_root_id])
          return head :forbidden unless root.has_permission?(Current.user, :read)

          user_id = Current.user&.id || root.effective_origin.user_id
        end
        state = UserCreativePreference.expanded_status_for(user_id: user_id, creative_id: (root || parent).id)
        children = root ? continuation_children(parent) : parent.visible_children(Current.user)
        render_child_page(children, state, allowed_ids, progress_map)
      end

      def render_child_page(children, expanded_state_map, allowed_ids, progress_map)
        children = children.active unless params[:show_archived] == "true"
        children = children.where(id: allowed_ids.to_a) if allowed_ids
        page = {}
        if request.headers["X-Tree-Page"] == "1" || params[:cursor].present?
          children, cursor = Creatives::ChildPage.call(children, cursor: params[:cursor])
          page = { next_cursor: cursor, more_label: t("collavre.creatives.more_children") } if cursor
        end

        level = params[:level].to_i
        json_level = level.zero? ? 1 : level
        render json: {
          **page,
          creatives: build_tree(
            children.to_a,
            params: params,
            expanded_state_map: expanded_state_map,
            level: json_level,
            select_mode: params[:select_mode] == "1",
            allowed_creative_ids: allowed_ids,
            progress_map: progress_map
          )
        }
      end
    end
  end
end
