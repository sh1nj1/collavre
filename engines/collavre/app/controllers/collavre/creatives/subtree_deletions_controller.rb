# frozen_string_literal: true

module Collavre
  module Creatives
    # The outcome of a background subtree delete, for a browser that may have
    # missed its broadcast. Outcomes are stored per requesting user, so another
    # user's job is indistinguishable from one that has not finished.
    class SubtreeDeletionsController < ApplicationController
      def show
        outcome = CreativeSubtreeDestroyJob.outcome(Current.user, params[:id])
        return head(:no_content) unless outcome

        # The ancestors may have changed since the job stored them.
        ids = Array(outcome[:ancestors]).pluck(:id)
        render json: outcome.merge(ancestors: AncestorProgress.new(Current.user).call(ids))
      end
    end
  end
end
