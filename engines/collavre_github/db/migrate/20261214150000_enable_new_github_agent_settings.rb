class EnableNewGithubAgentSettings < ActiveRecord::Migration[8.1]
  def change
    change_column_default :github_accounts, :agent_access_enabled, from: false, to: true
    change_column_default :github_repository_links, :owner_delegation_enabled, from: false, to: true
  end
end
