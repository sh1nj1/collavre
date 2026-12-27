# frozen_string_literal: true

module Collavre
  class InboxConclusionsController < ApplicationController
    def index
      query = params[:search].to_s.strip.first(100)
      candidates = search(query)
      render json: candidates.select { |row| Creatives::InboxConclusion.editable?(row) }.first(15).map { |row|
        { id: row.id, title: Search::SourceText.title(row) }
      }
    end

    def show
      with_destination { |destination| render json: destination.preview }
    end

    def update
      Creative.transaction do
        with_destination { |destination| head destination.apply(params[:conclusion], params[:version]) }
      end
    end

    private

    def destinations
      Creatives::InboxConclusion.destinations(Current.user)
    end

    def search(query)
      if query.present? && Search::Hybrid.enabled?
        return Search::Hybrid.new(user: Current.user, scope: destinations, query: query).call
      end

      rows = destinations.reorder(updated_at: :desc, id: :desc)
      query.split.first(5).each do |word|
        rows = rows.where("LOWER(description) LIKE ?", "%#{Creative.sanitize_sql_like(word.downcase)}%")
      end
      rows.limit(30)
    end

    def with_destination
      creative = destinations.lock(request.patch? || request.put?).find_by(id: params[:id])
      return head :not_found unless creative && Creatives::InboxConclusion.editable?(creative)

      yield Creatives::InboxConclusion.new(creative)
    end
  end
end
