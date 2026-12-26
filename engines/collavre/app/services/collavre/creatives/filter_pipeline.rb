module Collavre
module Creatives
  class FilterPipeline
    Result = Struct.new(
      :matched_ids,
      :allowed_ids,
      :progress_map,
      :overall_progress,
      keyword_init: true
    )

    # 필터 클래스 목록 - 순서대로 적용
    FILTERS = [
      Filters::ProgressFilter,
      Filters::TagFilter,
      Filters::SearchFilter,
      Filters::CommentFilter,
      Filters::ReactionFilter,
      Filters::CronFilter,
      Filters::DateFilter,
      Filters::AssigneeFilter
    ].freeze

    def initialize(user:, params:, scope:)
      @user = user
      @params = params
      @scope = scope
    end

    def call
      # Denied matches must not reveal readable ancestors or affect progress.
      matched_ids = filter_by_permission(apply_filters)
      return empty_result if matched_ids.empty?

      # 조상 포함
      allowed_ids = resolve_ancestors(matched_ids)

      # O(1) 권한 필터링
      allowed_ids = filter_by_permission(allowed_ids)

      progress_map, overall = calculate_progress(allowed_ids, matched_ids)

      Result.new(
        matched_ids: matched_ids.to_set,
        allowed_ids: allowed_ids.map(&:to_s).to_set,
        progress_map: progress_map,
        overall_progress: overall
      )
    end

    # Public: the raw filter/search matches, skipping ancestor + progress
    # resolution. Lets lightweight callers (the picker's flat search) avoid the
    # full-page work in #call when they only need the matched rows.
    def matched_ids
      apply_filters
    end

    # Public: the search match as a relation, but only when the flat search is
    # the *sole* active filter. Lets the picker order + window the matches in
    # SQL (via a subquery) instead of plucking every id into Ruby. Returns nil
    # when other filters are active — the matched set is then a Ruby
    # intersection of several filters, which has no single-relation form, so
    # callers must fall back to #matched_ids.
    def search_only_relation
      active = FILTERS
        .map { |klass| klass.new(params: params, scope: scope, user: user) }
        .select(&:active?)
      return nil unless active.size == 1 && active.first.is_a?(Filters::SearchFilter)

      active.first.matched_relation
    end

    private

    attr_reader :user, :params, :scope

    def apply_filters
      active_filters = FILTERS
        .map { |klass| klass.new(params: params, scope: scope, user: user) }
        .select(&:active?)

      # 필터가 없으면 전체 반환
      return scope.pluck(:id) if active_filters.empty?

      # 모든 필터의 교집합
      matched_sets = active_filters.map { |f| f.match.to_set }
      matched_sets.reduce(:&).to_a
    end

    def resolve_ancestors(matched_ids)
      ancestors = CreativeHierarchy
        .where(descendant_id: matched_ids)
        .pluck(:ancestor_id)

      all_related = (matched_ids + ancestors).uniq

      # Include Linked Creatives that reference any of these as origin
      # (so they appear as virtual parents in the tree)
      linked_to_related = Creative
        .where(origin_id: all_related)
        .pluck(:id)

      return all_related if linked_to_related.empty?

      # Also include ancestors of those Linked Creatives
      linked_ancestors = CreativeHierarchy
        .where(descendant_id: linked_to_related)
        .pluck(:ancestor_id)

      (all_related + linked_to_related + linked_ancestors).uniq
    end

    def filter_by_permission(ids)
      # O(1) 캐시 테이블 조회. no_access가 public share보다 우선.
      # Canonical batch permission logic lives in PermissionFilter so the picker
      # can reuse the exact same posture (see PermissionFilter).
      PermissionFilter.new(user: user).readable_ids(ids)
    end

    def calculate_progress(allowed_ids, matched_ids)
      return [ {}, 0.0 ] if allowed_ids.empty?

      progress = counted_progress(matched_ids & allowed_ids)
      # Two large IN lists can cause a lookup per ancestor/descendant pair.
      # Fetch proper ancestors once. Removing them leaves only the deepest matches.
      relationships = CreativeHierarchy.where(descendant_id: progress.keys)
        .where("generations > 0")
        .pluck(:ancestor_id, :descendant_id)
      relationships.each { |ancestor, _| progress.delete(ancestor) }

      allowed = allowed_ids.to_set
      aggregation = Hash.new { |h, k| h[k] = [] }
      relationships.each do |ancestor, descendant|
        next unless allowed.include?(ancestor) && progress.key?(descendant)

        aggregation[ancestor.to_s] << progress[descendant]
      end

      progress_map = aggregation.transform_values { |values| values.sum / values.size }
      overall = progress.empty? ? 0.0 : progress.values.sum / progress.size
      [ progress_map.merge(progress.transform_keys(&:to_s)), overall ]
    end

    # Reuse the matches and their origins loaded for sibling eligibility.
    def counted_progress(ids)
      matches = Creative.where(id: ids).includes(:origin)
      matches.group_by(&:parent_id).flat_map do |_, siblings|
        ProgressService.progress_children(siblings)
      end.to_h do |creative|
        value = creative.origin_id ? creative.origin&.progress : creative.progress
        [ creative.id, value || 0.0 ]
      end
    end

    def empty_result
      Result.new(
        matched_ids: Set.new,
        allowed_ids: Set.new,
        progress_map: {},
        overall_progress: 0.0
      )
    end
  end
end
end
