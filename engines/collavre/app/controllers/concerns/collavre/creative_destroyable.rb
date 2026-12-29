# frozen_string_literal: true

module Collavre
  module CreativeDestroyable
    extend ActiveSupport::Concern

    FLASHED_DESTROYED_IDS_LIMIT = 100

    def destroy
      parent = @creative.parent
      unless @creative.destroyable_by?(Current.user)
        redirect_to @creative, alert: t("collavre.creatives.errors.no_permission") and return
      end
      if params[:background] == "true" && params[:delete_with_children] == "true" && @creative.origin_id.nil?
        return enqueue_subtree_destroy(parent)
      end

      destroyed_ids = Creatives::DestroyService.new(
        creative: @creative,
        user: Current.user,
        delete_with_children: params[:delete_with_children].present?
      ).call
      respond_to do |format|
        format.html do
          # Only a confirmed delete reaches the page, so the sidebar never drops a live node.
          # The cookie-backed flash holds 4 KB, so a large delete asks the sidebar to refetch.
          flash[:destroyed_creative_ids] =
            destroyed_ids.size > FLASHED_DESTROYED_IDS_LIMIT ? "refresh" : destroyed_ids.join(",")
          redirect_to destroy_redirect_path(parent), status: :see_other
        end
        format.json do
          response.set_header("X-Destroyed-Creative-Ids", destroyed_ids.join(","))
          head :no_content
        end
      end
    end

    private

    def enqueue_subtree_destroy(parent)
      job = CreativeSubtreeDestroyJob.perform_later(@creative.id, Current.user.id)
      unless job
        return head :service_unavailable if request.format.json?

        return redirect_to @creative, alert: t("collavre.creatives.index.delete_failed"), status: :see_other
      end

      response.set_header("X-Subtree-Job", job.job_id)
      return head :accepted if request.format.json?

      # The parent can render before the worker commits. Hide just the pending root.
      flash[:pending_subtree_job] = job.job_id
      flash[:pending_subtree_id] = @creative.id
      redirect_to destroy_redirect_path(parent), status: :see_other
    end

    def destroy_redirect_path(parent)
      parent_id = parent.id if parent&.has_permission?(Current.user, :read)
      creatives_path(id: parent_id)
    end
  end
end
