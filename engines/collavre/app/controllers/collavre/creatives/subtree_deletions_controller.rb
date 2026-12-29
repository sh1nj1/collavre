# frozen_string_literal: true

module Collavre
  module Creatives
    # The outcome of a background subtree delete, for a browser that may have
    # missed its broadcast. Outcomes are stored per requesting user, so another
    # user's job is indistinguishable from one that has not finished.
    class SubtreeDeletionsController < ApplicationController
      def show
        outcome = CreativeSubtreeDestroyJob.outcome(Current.user, params[:id])
        outcome ? render(json: outcome) : head(:no_content)
      end
    end
  end
end
