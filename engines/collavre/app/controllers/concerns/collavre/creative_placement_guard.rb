# frozen_string_literal: true

module Collavre
  # Authorizes the ids a client names when it creates or moves a creative.
  # Permissions inherit from ancestors, so moving somebody else's creative under
  # one's own parent would grant access to its content.
  module CreativePlacementGuard
    extend ActiveSupport::Concern

    included do
      before_action :require_creation_placement!, only: :create
    end

    private

    # Origin content (description, progress, sequence) needs write access; a
    # placement change has its own rule.
    def creative_update_permitted?(attributes)
      content_changed = attributes.except("parent_id").any?
      return false if content_changed && !@creative.has_permission?(Current.user, :write)

      placement_change_permitted?(attributes)
    end

    def require_creation_placement!
      attributes = creative_params
      child = Creative.find_by(id: params[:child_id]) if params[:child_id].present?
      return if permitted_id?(attributes[:parent_id], :write) &&
                permitted_id?(attributes[:origin_id], :read) &&
                (child.nil? || movable_creative?(child))

      render json: { error: t("collavre.creatives.errors.no_permission") }, status: :forbidden
    end

    # The inline editor always posts parent_id, so an unchanged one is not a move.
    def placement_change_permitted?(attributes)
      return true unless attributes.key?("parent_id")

      parent_id = attributes["parent_id"]
      return true if parent_id.to_s == @creative.parent_id.to_s

      permitted_id?(parent_id, :write) && movable_creative?(@creative)
    end

    # A link shell only places content, so whoever owns the shell or can write
    # where it sits may move it without write access to the linked origin.
    def movable_creative?(creative)
      return true if permitted_id?(creative.id, :write)
      return false if creative.origin_id.nil?

      creative[:user_id] == Current.user&.id ||
        (creative.parent_id.present? && permitted_id?(creative.parent_id, :write))
    end

    def permitted_id?(id, level)
      return true if id.blank?

      Creatives::PermissionFilter.new(user: Current.user).all_readable?([ id ], min_permission: level)
    end
  end
end
