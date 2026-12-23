module Collavre
  class CreativeImportsController < ApplicationController
    # Allow unauthenticated access so we can return JSON 401 instead of HTML redirect
    # for API/fetch callers (import_controller.js uses csrfFetch with Accept: application/json)
    allow_unauthenticated_access only: :create

    def create
      unless authenticated?
        render json: { error: I18n.t("collavre.creatives.import.errors.unauthorized") }, status: :unauthorized and return
      end

      parent = import_parent
      return if performed?

      created = Creatives::History.track(
        actor: Current.user,
        origin: :import,
        anchor: parent,
        anchor_source: :import_target,
        change_group_token: params[:change_group_token]
      ) do
        ::Creatives::Importer.new(file: params[:markdown], user: Current.user, parent: parent).call
      end

      if created.any?
        render json: { success: true, created: created.map(&:id) }
      else
        render json: { error: I18n.t("collavre.creatives.import.errors.empty") }, status: :unprocessable_entity
      end
    rescue ::Creatives::Importer::Error => e
      render json: { error: e.message }, status: :unprocessable_entity
    end

    private

    # Renders the refusal itself when the named parent cannot be used.
    def import_parent
      return if params[:parent_id].blank?

      parent = Creative.find_by(id: params[:parent_id])
      return parent if parent&.has_permission?(Current.user, :write)

      key, status = parent ? [ "no_permission", :forbidden ] : [ "parent_not_found", :not_found ]
      render json: { error: I18n.t("collavre.creatives.errors.#{key}") }, status: status
      nil
    end
  end
end
