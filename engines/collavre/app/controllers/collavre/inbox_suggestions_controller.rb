# frozen_string_literal: true

module Collavre
  class InboxSuggestionsController < ApplicationController
    def create
      render json: Search::InboxSuggestions.new(Current.user, params[:search_tokens]).call
    end
  end
end
