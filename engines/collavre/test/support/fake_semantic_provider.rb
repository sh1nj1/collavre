# frozen_string_literal: true

# Stands in for an embedding engine: ranks whatever the block returns.
class FakeSemanticProvider
  def initialize(&ranking)
    @ranking = ranking
  end

  def rank(_query, sources, limit:)
    ids = @ranking.call(sources).uniq
    limit ? ids.first(limit) : ids
  end
end
