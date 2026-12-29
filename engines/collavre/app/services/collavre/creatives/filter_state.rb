# frozen_string_literal: true

module Collavre
module Creatives
  class FilterState
    FILTER_KEYS = %i[
      tags min_progress max_progress search has_comments has_cron reaction_emoji due_before
      due_after has_due_date assignee_id unassigned
    ].freeze

    def initialize(params, include_archived: false)
      @params = params
      @keys = include_archived ? FILTER_KEYS + [ :show_archived ] : FILTER_KEYS
    end

    def active?
      params[:comment] == "true" || keys.any? { |key| params[key].present? }
    end

    def progress?
      params[:min_progress].present? || params[:max_progress].present?
    end

    # A collapsed branch is read later, by its own request. It has to search
    # what its page searched: a linked branch reaches further on its own.
    # An empty root denotes a global search.
    def branch_params
      filters = params.slice(*FILTER_KEYS).compact_blank
      return {} if filters.empty?

      root_id = params.values_at(:tree_root_id, :filter_root_id, :id).compact.first
      filters.merge(params.slice(:search_mode), filter_root_id: root_id.to_s)
    end

    private

    attr_reader :params, :keys
  end
end
end
