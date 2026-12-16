# frozen_string_literal: true

module Collavre
  # Where people read a local pull request: the description, the commits and
  # the uploaded diff. Review itself happens in the topic that follows it.
  class ChangeRequestsController < ApplicationController
    include Collavre::CreativePermissionGuard

    before_action :set_change_request
    before_action :require_creative_read!

    def show
    end

    private

    def set_change_request
      @change_request = ChangeRequest.find(params[:id])
      @creative = @change_request.creative.effective_origin
    end
  end
end
