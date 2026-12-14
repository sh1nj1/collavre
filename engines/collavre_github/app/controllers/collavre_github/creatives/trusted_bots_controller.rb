module CollavreGithub
  module Creatives
    # A link's admins name the GitHub Apps whose PR comments may reach the AI.
    class TrustedBotsController < ApplicationController
      include Collavre::IntegrationSetup

      before_action :set_creative, :set_link

      def create
        alert = t("collavre_github.memberships.trusted_bots.invalid") unless @link.trust_bot!(params[:login])
        redirect_to creative_memberships_path(@creative), alert: alert, status: :see_other
      end

      def destroy
        @link.untrust_bot!(params[:login])
        redirect_to creative_memberships_path(@creative), status: :see_other
      end

      private

      def set_link
        @link = RepositoryMembership.links_for(@creative).find(params[:id] || params.expect(:link_id))
        head :forbidden unless @link.creative.has_permission?(Current.user, :admin)
      end
    end
  end
end
