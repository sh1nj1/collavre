module CollavreGithub
  class RepositoryMembership < ApplicationRecord
    self.table_name = "github_repository_memberships"

    belongs_to :github_account, class_name: "CollavreGithub::Account"
    belongs_to :github_repository_link, class_name: "CollavreGithub::RepositoryLink"

    def self.links_for(creative)
      origin = creative.effective_origin
      ids = [ origin.id ] + origin.ancestors.pluck(:id)
      RepositoryLink.where(creative_id: ids).where.not(repository_id: nil)
    end

    # A link merge keeps one row per repository; registrations follow the
    # survivor instead of being removed with the obsolete row.
    def self.transfer!(from:, to:)
      taken = where(github_repository_link_id: to.id).pluck(:github_account_id)
      where(github_repository_link_id: from.id)
        .where.not(github_account_id: taken)
        .update_all(github_repository_link_id: to.id)
    end

    def self.accessible?(account, link)
      return false unless account && !account.reconnect_required? && link.repository_id.present?

      identity = Client.new(account).repository_identity(link.repository_full_name)
      identity.id.to_s == link.repository_id.to_s
    rescue Octokit::Error, Faraday::Error
      false
    end

    # nil keeps ordinary routing. An enabled link with no members must
    # produce an empty scope, never an unrestricted dispatch.
    def self.routing_owner_ids(creative, repo)
      links = links_for(creative).joins(:github_account)
        .where("LOWER(repository_full_name) = ?", repo.downcase)
        .where(owner_delegation_enabled: true, github_accounts: { agent_access_enabled: true, token_revoked_at: nil })
      return unless links.exists?

      where(github_repository_link_id: links.select(:id)).joins(:github_account)
        .where(github_accounts: { token_revoked_at: nil }).distinct.pluck("github_accounts.user_id")
    end

    def self.discussion_author(creative, repo, uid)
      return if uid.blank?

      account = Account.find_by(github_uid: uid.to_s)
      return unless account && creative.has_permission?(account.user, :feedback)

      links = links_for(creative).where("LOWER(repository_full_name) = ?", repo.downcase)
      membership = find_by(github_account: account, github_repository_link_id: links.select(:id))
      return unless membership && accessible?(account, membership.github_repository_link)

      account.user
    end
  end
end
