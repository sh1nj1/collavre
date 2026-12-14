module CollavreGithub
  module Creatives
    class MembershipsController < ApplicationController
      include Collavre::IntegrationSetup
      include Collavre::IntegrationPermission

      before_action :set_creative, :ensure_read_permission, :load_memberships

      def index
        @registered = @memberships.pluck(:github_repository_link_id)
      end

      def create
        link = @links.find(params.expect(:link_id))
        unless RepositoryMembership.accessible?(@account, link)
          return redirect_to creative_memberships_path(@creative), alert: t("collavre_github.memberships.denied")
        end

        @memberships.find_or_create_by!(github_repository_link: link)
        redirect_to creative_memberships_path(@creative), status: :see_other
      end

      def destroy
        @memberships.find_by!(github_repository_link: @links.find(params[:id])).destroy!
        redirect_to creative_memberships_path(@creative), status: :see_other
      end

      private

      def load_memberships
        @account = Current.user.github_account
        @links = RepositoryMembership.links_for(@creative)
        @memberships = RepositoryMembership.where(github_account: @account)
      end
    end
  end
end
